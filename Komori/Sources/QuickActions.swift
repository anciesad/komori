import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// Быстрые действия с файлом (Figma, флоу 11 «Полка+», вариант A — Alex, 17.12): подменю в системном меню строки.
/// Всё на устройстве. Результат — новая строка рядом, оригинал остаётся.
enum QuickAction: CaseIterable {
  case compress, lossless, toWebP, toJPG, toPNG, half, to1x

  var title: String {
    switch self {
    case .compress: L("Сжать")
    case .lossless: L("Сжать без потерь")
    case .toWebP: L("Конвертировать в WebP")
    case .toJPG: L("Конвертировать в JPG")
    case .toPNG: L("Конвертировать в PNG")
    case .half: L("Уменьшить в 2 раза")
    case .to1x: L("Уменьшить до 1x")
    }
  }

  /// Что показываем в строке, пока идёт работа.
  var verb: String {
    switch self {
    case .compress, .lossless: L("Сжимаю")
    case .toWebP, .toJPG, .toPNG: L("Конвертирую")
    case .half, .to1x: L("Уменьшаю")
    }
  }
}

enum ImageFormat: String {
  case png, jpg, webp, heic, other

  static func of(_ url: URL) -> ImageFormat {
    switch url.pathExtension.lowercased() {
    case "png": .png
    case "jpg", "jpeg": .jpg
    case "webp": .webp
    case "heic": .heic
    default: .other
    }
  }
}

extension ShelfStore {
  /// Какие действия есть у файла. Недоступные (конвертировать в свой же формат) — в меню серым.
  static func quickActions(for item: ShelfItem) -> [(QuickAction, Bool)] {
    guard let url = item.fileURL, Self.canDecode(url) else { return [] }
    let f = ImageFormat.of(url)
    let scaled = url.lastPathComponent.range(of: #"@[23]x"#, options: .regularExpression) != nil
    var list: [(QuickAction, Bool)] = [(.compress, true)]
    if f != .jpg { list.append((.lossless, true)) }
    list += [(.toWebP, f != .webp), (.toJPG, f != .jpg), (.toPNG, f != .png), (.half, true)]
    if scaled { list.append((.to1x, true)) }
    return list
  }

  static func canDecode(_ url: URL) -> Bool {
    let e = url.pathExtension.lowercased()
    return ["png", "jpg", "jpeg", "webp", "heic", "tiff", "tif", "gif", "bmp", "svg", "pdf"].contains(e)
  }

  func run(_ a: QuickAction, on item: ShelfItem) {
    guard let url = item.fileURL, item.progress == nil else { return }
    let inSize = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
    item.progress = 0
    item.progressLabel = a.verb
    let started = Date()
    // Кодирование занимает доли секунды — полоска идёт плавно сама и дожидается конца работы.
    let tick = Timer(timeInterval: 0.04, repeats: true) { _ in
      guard let p = item.progress, p < 0.9 else { return }
      item.progress = min(0.9, p + 0.04 * (0.95 - p))
    }
    RunLoop.main.add(tick, forMode: .common)
    let dir = self.dir
    Task.detached(priority: .userInitiated) {
      var noGain = false
      let out = Self.perform(a, url: url, dir: dir, noGain: &noGain)
      let gainless = noGain
      let wait = max(0, 0.9 - Date().timeIntervalSince(started))
      try? await Task.sleep(for: .seconds(wait))
      await MainActor.run {
        tick.invalidate()
        withAnimation(.easeOut(duration: 0.2)) { item.progress = 1 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
          item.progress = nil
          item.progressLabel = nil
          guard let out else {
            // Сжатие не дало выигрыша — новую строку не добавляем (Alex, 17.12: «сжатый» файл вышел больше).
            if gainless {
              self.flash(item, L("Уже оптимально"))
              komoriLog("быстрое действие \(a): \(url.lastPathComponent) уже оптимален")
              return
            }
            self.flash(item, L("Не получилось"))
            komoriLog("быстрое действие \(a): не вышло для \(url.lastPathComponent)")
            return
          }
          let outSize = (try? out.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
          let fmt = ByteCountFormatter()
          fmt.countStyle = .file
          var detail = "\(fmt.string(fromByteCount: Int64(inSize))) → \(fmt.string(fromByteCount: Int64(outSize)))"
          if inSize > 0 {
            let pct = Int((Double(outSize) / Double(inSize) - 1) * 100)
            detail += pct <= 0 ? " · −\(-pct)%" : " · +\(pct)%"
          }
          let kind: ShelfItem.Kind = switch ImageFormat.of(out) {
          case .png: .png
          case .jpg: .jpg
          default: .image
          }
          let n = ShelfItem(kind: kind, source: .komori, name: out.lastPathComponent, detail: detail, fileURL: out)
          self.add(n, after: item)
          komoriLog("быстрое действие \(a): \(url.lastPathComponent) → \(out.lastPathComponent), \(detail)")
        }
      }
    }
  }

  // MARK: - Кодирование

  /// Сжатие перебирает варианты от лучшего качества к худшему и берёт первый, что заметно меньше исходника.
  /// Ниже качества 0.5 не опускаемся; если меньше не вышло — nil и noGain.
  nonisolated static func smaller(_ img: CGImage, src: ImageFormat, alpha: Bool, inSize: Int, lossless: Bool) -> (Data, ImageFormat)? {
    var tries: [(ImageFormat, Double)] = []
    if lossless {
      tries = [(.webp, 1)]
    } else {
      switch src {
      case .jpg: tries = [(.jpg, 0.72), (.webp, 0.78), (.jpg, 0.6), (.webp, 0.68), (.jpg, 0.5), (.webp, 0.58)]
      case .heic: tries = [(.heic, 0.6), (.heic, 0.5)]
      case .webp: tries = [(.webp, 0.75), (.webp, 0.65), (.webp, 0.55)]
      default: tries = [(.webp, 0.78), (.webp, 0.68), (.webp, 0.58)]
      }
    }
    var best: (Data, ImageFormat)?
    for (f, q) in tries {
      let i = f == .jpg && alpha ? (flatten(img) ?? img) : img
      guard let d = encode(i, f, quality: q, lossless: lossless) else { continue }
      if best == nil || d.count < best!.0.count { best = (d, f) }
      // Хватит, если сэкономили хотя бы 15%.
      if inSize > 0 && Double(d.count) <= Double(inSize) * 0.85 { return (d, f) }
    }
    // Иначе — лучший вариант, но только если он меньше хотя бы на 3%.
    if let b = best, inSize > 0, Double(b.0.count) <= Double(inSize) * 0.97 { return b }
    return nil
  }

  nonisolated static func perform(_ a: QuickAction, url: URL, dir: URL, noGain: inout Bool) -> URL? {
    guard var img = decode(url) else { return nil }
    let inSize = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
    var ready: Data?
    let src = ImageFormat.of(url)
    let base = url.deletingPathExtension().lastPathComponent
    let alpha = hasAlpha(img)
    var name = base
    var format: ImageFormat
    var quality: Double = 0.85
    var lossless = false
    switch a {
    case .compress:
      // JPG, WebP, HEIC — тот же формат; PNG и прочее — WebP (сохраняет прозрачность, обычно в разы меньше).
      guard let r = smaller(img, src: src, alpha: alpha, inSize: inSize, lossless: false) else { noGain = true; return nil }
      ready = r.0; format = r.1
      name += " " + L("сжато")
    case .lossless:
      format = .webp; lossless = true
      guard let r = smaller(img, src: src, alpha: alpha, inSize: inSize, lossless: true) else { noGain = true; return nil }
      ready = r.0
      name += " " + L("без потерь")
    case .toWebP: format = .webp
    case .toJPG: format = .jpg; quality = 0.9
    case .toPNG: format = .png
    case .half:
      img = resize(img, 0.5) ?? img
      format = src == .other ? .png : src
      name = base.replacingOccurrences(of: "@2x", with: "@1x").replacingOccurrences(of: "@3x", with: "@1.5x")
      if name == base { name += " ½" }
    case .to1x:
      let s = base.contains("@3x") ? 1.0 / 3 : 0.5
      img = resize(img, s) ?? img
      format = src == .other ? .png : src
      name = base.replacingOccurrences(of: #"@[23]x"#, with: "", options: .regularExpression)
    }
    if ready == nil && format == .jpg && alpha { img = flatten(img) ?? img }
    guard let data = ready ?? encode(img, format, quality: quality, lossless: lossless) else { return nil }
    let ext = format == .jpg ? "jpg" : format.rawValue
    var dst = dir.appendingPathComponent("\(name).\(ext)")
    var n = 2
    while FileManager.default.fileExists(atPath: dst.path) {
      dst = dir.appendingPathComponent("\(name) \(n).\(ext)")
      n += 1
    }
    return (try? data.write(to: dst)) != nil ? dst : nil
  }

  nonisolated static func decode(_ url: URL) -> CGImage? {
    if let s = CGImageSourceCreateWithURL(url as CFURL, nil), let i = CGImageSourceCreateImageAtIndex(s, 0, nil) { return i }
    // SVG и PDF — через NSImage, в 2× от их размера.
    guard let ns = NSImage(contentsOf: url) else { return nil }
    var r = CGRect(origin: .zero, size: CGSize(width: ns.size.width * 2, height: ns.size.height * 2))
    return ns.cgImage(forProposedRect: &r, context: nil, hints: nil)
  }

  nonisolated static func hasAlpha(_ i: CGImage) -> Bool {
    switch i.alphaInfo {
    case .none, .noneSkipFirst, .noneSkipLast: false
    default: true
    }
  }

  nonisolated static func rgbaContext(_ w: Int, _ h: Int) -> CGContext? {
    CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
  }

  nonisolated static func resize(_ i: CGImage, _ s: Double) -> CGImage? {
    let w = max(1, Int((Double(i.width) * s).rounded())), h = max(1, Int((Double(i.height) * s).rounded()))
    guard let c = rgbaContext(w, h) else { return nil }
    c.interpolationQuality = .high
    c.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h))
    return c.makeImage()
  }

  /// JPG без прозрачности — подкладываем белый.
  nonisolated static func flatten(_ i: CGImage) -> CGImage? {
    guard let c = rgbaContext(i.width, i.height) else { return nil }
    c.setFillColor(.white)
    c.fill(CGRect(x: 0, y: 0, width: i.width, height: i.height))
    c.draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height))
    return c.makeImage()
  }

  nonisolated static func encode(_ i: CGImage, _ f: ImageFormat, quality: Double, lossless: Bool) -> Data? {
    if f == .webp { return WebP.encode(i, quality: Float(quality * 100), lossless: lossless) }
    let type: UTType = switch f {
    case .jpg: .jpeg
    case .heic: .heic
    default: .png
    }
    let data = NSMutableData()
    guard let d = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else { return nil }
    CGImageDestinationAddImage(d, i, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
    return CGImageDestinationFinalize(d) ? data as Data : nil
  }
}

/// libwebp из Resources/libKomoriWebP.dylib (ImageIO на macOS WebP только читает).
enum WebP {
  private typealias Enc = @convention(c) (UnsafePointer<UInt8>, Int32, Int32, Int32, Float, Int32, UnsafeMutablePointer<UnsafeMutablePointer<UInt8>?>) -> Int
  private typealias Free = @convention(c) (UnsafeMutableRawPointer?) -> Void
  nonisolated(unsafe) private static var lib: UnsafeMutableRawPointer? = {
    guard let p = Bundle.main.path(forResource: "libKomoriWebP", ofType: "dylib") else { return nil }
    return dlopen(p, RTLD_NOW)
  }()

  static func encode(_ i: CGImage, quality: Float, lossless: Bool) -> Data? {
    guard let lib, let e = dlsym(lib, "komori_webp_encode"), let fr = dlsym(lib, "komori_webp_free") else { return nil }
    let enc = unsafeBitCast(e, to: Enc.self), free = unsafeBitCast(fr, to: Free.self)
    let w = i.width, h = i.height
    // WebP ждёт RGBA без премультипликации.
    guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    c.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h))
    guard let raw = c.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
    for p in stride(from: 0, to: w * h * 4, by: 4) {
      let a = raw[p + 3]
      if a > 0 && a < 255 {
        for k in 0..<3 { raw[p + k] = UInt8(min(255, Int(raw[p + k]) * 255 / Int(a))) }
      }
    }
    var out: UnsafeMutablePointer<UInt8>?
    let n = enc(raw, Int32(w), Int32(h), Int32(w * 4), quality, lossless ? 1 : 0, &out)
    guard n > 0, let out else { return nil }
    defer { free(out) }
    return Data(bytes: out, count: n)
  }
}
