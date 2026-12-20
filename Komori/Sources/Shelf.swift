import AppKit
import CoreImage
import Observation
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers
import Vision
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Элемент полки. Отвечает на два вопроса: что это и как попало.
@Observable
final class ShelfItem: Identifiable {
  enum Kind: String, Codable {
    case component, frame, png, jpg, svg, pdf, screenshot, image, color, text, file

    var title: String {
      switch self {
      case .component: L("Компонент")
      case .frame: L("Фрейм")
      case .png: "PNG"
      case .jpg: "JPG"
      case .svg: "SVG"
      case .pdf: "PDF"
      case .screenshot: L("Скриншот")
      case .image: L("Картинка")
      case .color: L("Цвет")
      case .text: L("Текст")
      case .file: L("Файл")
      }
    }

    var icon: String {
      switch self {
      case .component: "component-figma"
      case .frame: "figma-linear"
      case .png, .jpg, .image: "gallery-linear"
      case .svg: "code-square-linear"
      case .pdf, .file: "folder-open-linear"
      case .screenshot: "camera-minimalistic-linear"
      case .color: "pipette-linear"
      case .text: "text-selection-linear"
      }
    }

    var isImage: Bool { [.png, .jpg, .screenshot, .image].contains(self) }
  }

  enum Source: String, Codable {
    case figma, downloads, screenshot, clipboard, dropped, eyedropper, iphone
    case komori = "shima"  // старое имя приложения: так записано в сохранённой полке

    var short: String {
      switch self {
      case .figma: "Figma"
      case .downloads: L("Загрузки")
      case .screenshot: "⌘⇧4"
      case .clipboard: L("Буфер")
      case .dropped: L("Нотч")
      case .eyedropper: L("Пипетка")
      case .komori: "Komori"
      case .iphone: "iPhone"
      }
    }

    var long: String {
      switch self {
      case .figma: L("скопировано в Figma")
      case .downloads: L("экспорт в Загрузки")
      case .screenshot: L("снимок экрана")
      case .clipboard: L("из буфера")
      case .dropped: L("перетащено к камере")
      case .eyedropper: L("пипетка")
      case .komori: L("сделано на полке")
      case .iphone: L("с iPhone")
      }
    }

    var icon: String {
      switch self {
      case .figma: "figma-linear"
      case .downloads: "download-minimalistic-linear"
      case .screenshot: "camera-minimalistic-linear"
      case .clipboard: "clipboard-linear"
      case .dropped: "inbox-in-linear"
      case .eyedropper: "pipette-linear"
      case .komori: "stars-linear"
      case .iphone: "i-phone-linear"
      }
    }
  }

  let id: UUID
  var kind: Kind
  var source: Source
  var name: String
  var detail: String
  var fileURL: URL?
  var text: String?
  var hex: String?
  var created: Date
  /// Имя придумано по содержимому (рядом показываем ✦).
  var autoNamed = false
  var transparentBG = false
  /// Копия из Figma: тип слоя словами («Экземпляр», «Текст») вместо kind.title и главный цвет для заглушки.
  var label: String?
  var tint: String?
  /// Копия из Figma: исходный HTML буфера (в нём слои fig-kiwi) — чтобы вставить или перетащить слой обратно в Figma.
  var clipURL: URL?
  var figmaHTML: String? { clipURL.flatMap { try? String(contentsOf: $0, encoding: .utf8) } }

  // Результаты анализа (на устройстве)
  var thumbnail: NSImage?
  var lines: [String]?
  var qr: URL?
  var hasSubject = false
  /// Куда смотреть при кадрировании превью (0…1, от левого верхнего угла). nil — центр.
  /// Скриншоты и UI — (0, 0): текст начинается слева сверху. Фото — центр главного объекта по Vision.
  var focus: CGPoint?
  var busy = false
  /// Быстрое действие в работе: 0…1 и что делаем («Сжимаю»).
  var progress: Double?
  var progressLabel: String?
  var flash: String?

  @ObservationIgnored var subjectObservation: VNInstanceMaskObservation?
  @ObservationIgnored var visionHandler: VNImageRequestHandler?

  init(id: UUID = UUID(), kind: Kind, source: Source, name: String, detail: String, fileURL: URL? = nil, text: String? = nil, hex: String? = nil, created: Date = Date()) {
    self.id = id
    self.kind = kind
    self.source = source
    self.name = name
    self.detail = detail
    self.fileURL = fileURL
    self.text = text
    self.hex = hex
    self.created = created
  }

  var color: NSColor? { hex.flatMap(NSColor.init(hex:)) }

  var subtitle: String {
    [label ?? kind.title, detail, source.long].filter { !$0.isEmpty }.joined(separator: " · ")
  }

  var cgImage: CGImage? {
    guard kind.isImage || kind == .component || kind == .frame, let url = fileURL, let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
    return CGImageSourceCreateImageAtIndex(src, 0, nil)
  }

  struct Stored: Codable {
    var id: UUID, kind: Kind, source: Source, name: String, detail: String, fileURL: URL?, text: String?, hex: String?, created: Date, autoNamed: Bool, transparentBG: Bool?
    var label: String?, tint: String?, clipURL: URL?
  }

  var stored: Stored {
    Stored(id: id, kind: kind, source: source, name: name, detail: detail, fileURL: fileURL, text: text, hex: hex, created: created, autoNamed: autoNamed, transparentBG: transparentBG, label: label, tint: tint, clipURL: clipURL)
  }

  convenience init(_ s: Stored) {
    self.init(id: s.id, kind: s.kind, source: s.source, name: s.name, detail: s.detail, fileURL: s.fileURL, text: s.text, hex: s.hex, created: s.created)
    autoNamed = s.autoNamed
    transparentBG = s.transparentBG ?? false
    label = s.label
    tint = s.tint
    clipURL = s.clipURL
  }
}

/// Полка: ловит буфер, экспорт в Загрузки, скриншоты, файлы, брошенные на нотч, и цвета с пипетки.
@Observable
final class ShelfStore {
  static let shared = ShelfStore()

  var items: [ShelfItem] = []
  /// Новый элемент прилетел — остров показывает баннер.
  @ObservationIgnored var onArrive: ((ShelfItem, Int) -> Void)?
  /// Без баннера прилёта: у файла с iPhone свой баннер.
  @ObservationIgnored var quietArrivals = false
  /// Пачка файлов, брошенная разом: одно уведомление на всю пачку, а не по файлу.
  @ObservationIgnored private var batch: (left: Int, total: Int, item: ShelfItem?)?

  private func flushBatch() {
    guard let b = batch else { return }
    batch = nil
    if let it = b.item { onArrive?(it, b.total - max(0, b.left)) }
  }
  /// Число элементов изменилось — высота страницы пересчитывается пружиной.
  @ObservationIgnored var onChange: (() -> Void)?
  /// Тащим строку с полки наружу — зону приёма не показываем.
  @ObservationIgnored var draggingOut = false
  @ObservationIgnored private var origins: Set<String> = []
  var lastPicked: NSColor?

  @ObservationIgnored private var pbCount = NSPasteboard.general.changeCount
  @ObservationIgnored private var ownCount = -1
  /// Перевод копирует и возвращает буфер сам — эти изменения на полку не ловим.
  @ObservationIgnored private var ignoreUntil = Date.distantPast
  func ignoreClipboard(for t: TimeInterval) { ignoreUntil = Date().addingTimeInterval(t) }
  @ObservationIgnored private var pbTimer: Timer?
  @ObservationIgnored private var watchers: [FolderWatcher] = []

  let dir: URL = {
    let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Komori/Shelf", isDirectory: true)
    try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    return d
  }()

  func start() {
    load()
    pbTimer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.pollPasteboard() }
    RunLoop.main.add(pbTimer!, forMode: .common)

    // Для отладки без системных запросов доступа: defaults write io.github.anciesad.komori noFolderWatch -bool YES
    guard !UserDefaults.standard.bool(forKey: "noFolderWatch") else { return }
    let fm = FileManager.default
    let downloads = fm.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
    watchers.append(FolderWatcher(url: downloads) { [weak self] url in
      guard Prefs.shared.catchDownloads else { return }
      self?.addFile(url, source: .downloads)
    })
    let shots = Self.screenshotFolder()
    if shots.standardizedFileURL != downloads.standardizedFileURL {
      watchers.append(FolderWatcher(url: shots) { [weak self] url in
        guard Self.looksLikeScreenshot(url), Prefs.shared.catchScreens else { return }
        self?.addFile(url, source: .screenshot)
      })
    }
  }

  static func screenshotFolder() -> URL {
    if let loc = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location") {
      return URL(fileURLWithPath: (loc as NSString).expandingTildeInPath, isDirectory: true)
    }
    return FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
  }

  static func looksLikeScreenshot(_ url: URL) -> Bool {
    let n = url.lastPathComponent.lowercased()
    let ext = url.pathExtension.lowercased()
    guard ["png", "jpg", "jpeg", "heic"].contains(ext) else { return false }
    return n.hasPrefix("снимок экрана") || n.hasPrefix("screenshot") || n.hasPrefix("screen shot")
  }

  // MARK: - Буфер

  private func pollPasteboard() {
    let pb = NSPasteboard.general
    guard pb.changeCount != pbCount else { return }
    pbCount = pb.changeCount
    guard pbCount != ownCount else { return }
    guard Date() >= ignoreUntil else { return }
    let types = pb.types ?? []
    let raw = types.map(\.rawValue)
    // Копия с iPhone (общий буфер): macOS помечает её типом com.apple.is-remote-clipboard (проверено 18.12).
    // Ловим её всегда, если включено «Буфер с iPhone на полку», даже когда обычный буфер не ловим.
    let remote = raw.contains("com.apple.is-remote-clipboard") && Prefs.shared.iphoneClipboard
    let src: ShelfItem.Source = remote ? .iphone : .clipboard
    // Пароли и прочее скрытое не трогаем.
    if raw.contains(where: { $0.contains("Concealed") || $0.contains("Transient") || $0.contains("onepassword") || $0.contains("AutoGenerated") }) { return }

    let html = pb.string(forType: .html) ?? ""
    let isFigma = raw.contains { $0.lowercased().contains("figma") } || html.contains("figmeta")
    if isFigma {
      guard Prefs.shared.catchFigma else { return }
      // Имя, тип, размер, слои, текст и цвет — из бинарной копии слоёв в буфере (fig-kiwi), без интернета.
      let clip = FigmaClip.parse(html: html)
      if clip == nil { komoriLog("figma: не разобрал буфер, \(html.count) символов") }
      let name = clip?.name ?? Self.figmaName(html: html) ?? L("Слой из Figma")
      let isComponent = clip?.isComponent ?? (html.contains("\"componentId\"") || html.lowercased().contains("component"))
      let item = ShelfItem(kind: isComponent ? .component : .frame, source: .figma, name: name, detail: L("вставится слоем"))
      let clipFile = dir.appendingPathComponent("\(item.id.uuidString).figma.html")
      if (try? html.write(to: clipFile, atomically: true, encoding: .utf8)) != nil { item.clipURL = clipFile }
      if let c = clip {
        item.label = c.typeTitle
        item.tint = c.color?.hexString
        var parts: [String] = []
        if c.count > 1 { parts.append(L("выделено: %d", c.count)) }
        if c.type == "TEXT", let t = c.text {
          let one = t.replacingOccurrences(of: "\n", with: " ")
          parts.append("«" + (one.count > 40 ? String(one.prefix(38)) + "…" : one) + "»")
        } else if let s = c.size {
          parts.append("\(Int(s.width.rounded()))×\(Int(s.height.rounded()))")
          if c.layers > 1 { parts.append(FigmaClip.layersNoun(c.layers)) }
        }
        item.detail = parts.joined(separator: " · ")
        komoriLog("figma: \(c.type) «\(c.name)» \(item.detail) цвет \(item.tint ?? "—")")
      }
      // Figma кладёт в буфер и картинку слоя — если есть, сохраняем превью.
      if let img = NSImage(pasteboard: pb), let url = savePNG(img, name: name) {
        item.fileURL = url
        item.detail = "\(Int(img.pixelSize.width))×\(Int(img.pixelSize.height)) · " + L("вставится слоем")
      }
      add(item)
      return
    }

    if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], let url = urls.first {
      addFile(url, source: src)
      return
    }

    if types.contains(.png) || types.contains(.tiff), let img = NSImage(pasteboard: pb) {
      let stamp = Self.timeName()
      guard let url = savePNG(img, name: L("Картинка %@", stamp)) else { return }
      let px = img.pixelSize
      let item = ShelfItem(kind: .image, source: src, name: L("Картинка %@", stamp), detail: "\(Int(px.width))×\(Int(px.height))", fileURL: url)
      item.thumbnail = Self.quickThumb(url)
      add(item)
      return
    }

    if Prefs.shared.catchClipboard || remote, let s = pb.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
      if let hex = Self.normalizeHex(s) {
        let c = NSColor(hex: hex) ?? .black
        add(ShelfItem(kind: .color, source: src, name: hex, detail: c.rgbString, hex: hex))
      } else {
        let first = s.split(whereSeparator: \.isNewline).first.map(String.init) ?? s
        let name = first.count > 42 ? String(first.prefix(40)) + "…" : first
        add(ShelfItem(kind: .text, source: src, name: name, detail: Self.webLink(s) != nil ? L("ссылка") : L("%d символов", s.count), text: s))
      }
    }
  }

  static func figmaName(html: String) -> String? {
    // В HTML от Figma имя слоя иногда лежит в data-metadata/figmeta (base64 JSON). Достаём, если получится.
    guard let r = html.range(of: "(figmeta)"), let e = html.range(of: "(/figmeta)", range: r.upperBound..<html.endIndex) else { return nil }
    let b64 = String(html[r.upperBound..<e.lowerBound])
    guard let data = Data(base64Encoded: b64), let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
    if let name = j["name"] as? String { return name }
    if let nodes = j["nodes"] as? [[String: Any]], let n = nodes.first?["name"] as? String { return n }
    return nil
  }

  /// Строка — одна веб-ссылка (с iPhone часто копируют именно ссылки).
  static func webLink(_ s: String) -> URL? {
    let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !t.contains(" "), !t.contains("\n"), let u = URL(string: t), let sc = u.scheme?.lowercased(), ["http", "https"].contains(sc), u.host != nil else { return nil }
    return u
  }

  static func normalizeHex(_ s: String) -> String? {
    let t = s.trimmingCharacters(in: .whitespaces)
    // С решёткой — 3/6/8 знаков; без неё — только 6 знаков и хотя бы одна буква a–f (иначе это просто число).
    let withHash = t.range(of: "^#([0-9a-fA-F]{3}|[0-9a-fA-F]{6}|[0-9a-fA-F]{8})$", options: .regularExpression) != nil
    let bare = t.range(of: "^[0-9a-fA-F]{6}$", options: .regularExpression) != nil && t.rangeOfCharacter(from: CharacterSet(charactersIn: "abcdefABCDEF")) != nil
    guard withHash || bare else { return nil }
    var h = t.hasPrefix("#") ? String(t.dropFirst()) : t
    if h.count == 3 { h = h.map { "\($0)\($0)" }.joined() }
    return "#" + h.uppercased()
  }

  static func timeName() -> String {
    let f = DateFormatter()
    f.dateFormat = "HH.mm"
    return f.string(from: Date())
  }

  // MARK: - Добавление

  func addFile(_ url: URL, source: ShelfItem.Source) {
    var source = source
    if source == .downloads && Self.looksLikeScreenshot(url) { source = .screenshot }
    if items.contains(where: { $0.fileURL?.standardizedFileURL == url.standardizedFileURL }) { return }
    let ext = url.pathExtension.lowercased()
    let kind: ShelfItem.Kind
    switch ext {
    case "png": kind = source == .screenshot ? .screenshot : .png
    case "jpg", "jpeg": kind = .jpg
    case "svg": kind = .svg
    case "pdf": kind = .pdf
    case "heic", "tiff", "gif", "webp": kind = .image
    default: kind = .file
    }
    // В Загрузках ловим только экспорт картинок (png, jpg, svg, pdf).
    if source == .downloads && ![.png, .jpg, .svg, .pdf].contains(kind) { return }
    let key = url.standardizedFileURL.path
    guard !origins.contains(key) else { return }
    origins.insert(key)
    let name = url.deletingPathExtension().lastPathComponent
    let dir = self.dir
    // Картинки копируем к себе: оригинал можно двигать и удалять, а полке не нужен доступ к папке повторно.
    // Всё чтение — в фоне (первый доступ к Рабочему столу/Загрузкам ждёт ответа на системный запрос).
    Task.detached(priority: .userInitiated) {
      var local = url
      if kind != .file {
        var dst = dir.appendingPathComponent(url.lastPathComponent)
        var n = 2
        while FileManager.default.fileExists(atPath: dst.path) {
          dst = dir.appendingPathComponent("\(name) \(n).\(url.pathExtension)")
          n += 1
        }
        if (try? FileManager.default.copyItem(at: url, to: dst)) != nil { local = dst }
      }
      let detail = Self.fileDetail(local)
      await MainActor.run {
        self.add(ShelfItem(kind: kind, source: source, name: name, detail: detail, fileURL: local))
      }
    }
  }

  static func fileDetail(_ url: URL) -> String {
    var parts: [String] = []
    if let src = CGImageSourceCreateWithURL(url as CFURL, nil), let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
       let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int {
      parts.append("\(w)×\(h)")
      let dpi = p[kCGImagePropertyDPIWidth] as? Double ?? 72
      if url.lastPathComponent.contains("@2x") || dpi >= 144 { parts.append("@2x") }
    }
    if let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize {
      parts.append(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))
    }
    return parts.joined(separator: " · ")
  }

  func add(_ item: ShelfItem, after original: ShelfItem? = nil) {
    // Новое на полке — прошлую очистку уже не вернуть: стираем файлы.
    if undo?.all == true { commitUndo() }
    withAnimation(T.spring(original == nil ? T.contentIn : T.released)) {
      if let o = original, let i = items.firstIndex(where: { $0.id == o.id }) {
        items.insert(item, at: i)
      } else {
        items.insert(item, at: 0)
      }
    }
    save()
    Task { await prepare(item) }
    onChange?()
    if original == nil {
      if var b = batch {
        b.left -= 1
        b.item = item
        batch = b
        if b.left <= 0 { flushBatch() }
      } else if !quietArrivals {
        onArrive?(item, 1)
      }
    }
  }

  /// Последнее удалённое (одна строка или вся полка) — можно вернуть 6 с: «Вернуть» на полке или ⌘Z.
  /// Файлы стираем только потом.
  struct Removed { var items: [ShelfItem]; var indices: [Int]; var all = false
    var label: String { items.count == 1 ? items[0].name : "\(items.count) \(Self.plural(items.count))" }
    static func plural(_ n: Int) -> String {
      if !Lang.ru { return n == 1 ? "item" : "items" }
      let m10 = n % 10, m100 = n % 100
      if m10 == 1 && m100 != 11 { return L("элемент") }
      if (2...4).contains(m10) && !(12...14).contains(m100) { return L("элемента") }
      return L("элементов")
    }
  }
  var undo: Removed?
  /// Строки, которые сейчас тают при очистке полки: id → очередь (0 — первая сверху).
  var vanish: [UUID: Int] = [:]
  @ObservationIgnored private var gen = 0
  /// Возврат очищенной полки: строки, которые ещё не проявились, и их очередь.
  var appear: [UUID: Int] = [:]
  var appearOrder: [UUID: Int] = [:]
  static let vanishStep = 0.04
  static let vanishDur = 0.28
  @ObservationIgnored private var undoWork: DispatchWorkItem?

  func remove(_ item: ShelfItem) {
    guard let i = items.firstIndex(where: { $0.id == item.id }) else { return }
    commitUndo()
    withAnimation(T.spring(T.contentOut)) { items.remove(at: i); undo = Removed(items: [item], indices: [i]) }
    armUndo()
  }

  /// Удалить пачку: одна плашка «Удалено · N элементов · Вернуть».
  func remove(_ some: [ShelfItem]) {
    let ids = Set(some.map(\.id))
    let pairs = items.enumerated().filter { ids.contains($1.id) }
    guard !pairs.isEmpty else { return }
    commitUndo()
    withAnimation(T.spring(T.contentOut)) {
      items.removeAll { ids.contains($0.id) }
      undo = Removed(items: pairs.map(\.element), indices: pairs.map(\.offset))
    }
    armUndo()
  }

  /// Скопировать пачку: все файлы и тексты одним копированием.
  func copy(_ some: [ShelfItem]) {
    let pb = NSPasteboard.general
    pb.clearContents()
    var objs: [NSPasteboardWriting] = []
    for it in some {
      if let u = it.fileURL { objs.append(u as NSURL) }
      else if let t = it.hex ?? it.text { objs.append(t as NSString) }
    }
    pb.writeObjects(objs)
    ownCount = pb.changeCount
    pbCount = pb.changeCount
  }

  /// Очистить всю полку — без подтверждения, но с «Вернуть».
  func removeAll() {
    guard !items.isEmpty, vanish.isEmpty else { return }
    commitUndo()
    appear = [:]
    appearOrder = [:]
    let all = items
    // Исчезновение (Alex, 16.12): строки по очереди сверху вниз тают — прозрачность, лёгкое размытие,
    // чуть уменьшаются и всплывают на 6 pt; потом остров плавно садится до пустой полки.
    let visible = 6
    vanish = Dictionary(uniqueKeysWithValues: all.enumerated().map { ($1.id, min($0, visible)) })
    // Остров начинает садиться, пока последние строки ещё догорают, — без пустой паузы.
    let total = Double(min(all.count, visible) - 1) * Self.vanishStep + Self.vanishDur * 0.7
    // Поколение (Alex, 16.12): частые «Очистить»/«Вернуть» не должны ловить чужие отложенные шаги —
    // устаревший таймер прошлой очистки снимал флаг посреди новой, и высота острова застревала.
    gen += 1
    let g = gen
    DispatchQueue.main.asyncAfter(deadline: .now() + total) { [weak self] in
      guard let self, g == self.gen else { return }
      var t = Transaction(animation: T.spring(T.contentOut))
      t.disablesAnimations = false
      withTransaction(t) {
        self.items.removeAll { all.map(\.id).contains($0.id) }
        self.undo = Removed(items: all, indices: Array(all.indices), all: true)
      }
      // Флаг снимаем, когда строк уже нет в раскладке — иначе они на кадр проявляются снова.
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { if g == self.gen { self.vanish = [:] } }
      self.save()
      self.onChange?()
      // Высоту пересчитываем ещё раз, когда всё улеглось.
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { self.onChange?() }
    }
    // Очистку всей полки можно вернуть, пока на полку не легло новое (Alex, 16.12) — без таймера.
  }

  private func armUndo() {
    let w = DispatchWorkItem { [weak self] in self?.commitUndo() }
    undoWork = w
    DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: w)
    save()
    onChange?()
  }

  func restoreRemoved() {
    // «Вернуть», пока строки ещё тают: просто отменяем очистку, строки проявляются обратно.
    if undo == nil, !vanish.isEmpty, items.contains(where: { vanish[$0.id] != nil }) {
      gen += 1
      withAnimation(T.spring(T.contentIn)) { vanish = [:] }
      onChange?()
      return
    }
    guard let u = undo else { return }
    undoWork?.cancel()
    gen += 1
    let g = gen
    vanish = [:]
    if u.all {
      // Зеркало исчезновения (Alex, 16.12): остров вырастает, текст пустой полки гаснет, потом строки
      // проявляются сверху вниз с тем же шагом — из размытия, чуть меньше и сверху, оседая на место.
      let order = Dictionary(uniqueKeysWithValues: u.items.enumerated().map { ($1.id, min($0, 6)) })
      appearOrder = order
      appear = order
      withAnimation(T.spring(T.contentIn)) {
        for (it, i) in zip(u.items, u.indices) { items.insert(it, at: min(i, items.count)) }
        undo = nil
      }
      // Строки начинают проявляться, пока текст пустой полки ещё гаснет, — без чёрной паузы между ними.
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { if g == self.gen { self.appear = [:] } }
      DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { if g == self.gen { self.appearOrder = [:] } }
    } else {
      withAnimation(T.spring(T.contentIn)) {
        for (it, i) in zip(u.items, u.indices) { items.insert(it, at: min(i, items.count)) }
        undo = nil
      }
    }
    save()
    onChange?()
  }

  /// Удаление окончательное: убираем файл из своей папки.
  private func commitUndo() {
    undoWork?.cancel()
    guard let u = undo else { return }
    for it in u.items { if let f = it.fileURL, f.path.hasPrefix(dir.path) { try? FileManager.default.removeItem(at: f) } }
    withAnimation(T.spring(T.contentOut)) { undo = nil }
  }

  func savePNG(_ img: NSImage, name: String) -> URL? {
    guard let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) else { return nil }
    return write(png, name: name, ext: "png")
  }

  func write(_ data: Data, name: String, ext: String) -> URL? {
    let safe = name.replacingOccurrences(of: "/", with: "-")
    var url = dir.appendingPathComponent("\(safe).\(ext)")
    var n = 2
    while FileManager.default.fileExists(atPath: url.path) {
      url = dir.appendingPathComponent("\(safe) \(n).\(ext)")
      n += 1
    }
    do { try data.write(to: url) } catch { return nil }
    return url
  }

  // MARK: - Хранение (24 часа)

  private var indexURL: URL { dir.appendingPathComponent("shelf.json") }

  func save() {
    let data = try? JSONEncoder().encode(items.map(\.stored))
    try? data?.write(to: indexURL)
  }

  private func load() {
    guard let data = try? Data(contentsOf: indexURL), let list = try? JSONDecoder().decode([ShelfItem.Stored].self, from: data) else { return }
    let keep = Double(Prefs.shared.keepHours) * 3600
    let fresh = list.filter { Date().timeIntervalSince($0.created) < keep }
    items = fresh.map(ShelfItem.init)
    for i in items { Task { await prepare(i, quiet: true) } }
    if fresh.count != list.count { save() }
    // Подчистка копий (Alex, 17.12): при запуске и раз в 10 минут.
    DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in self?.sweep() }
    let t = Timer(timeInterval: 600, repeats: true) { [weak self] _ in self?.sweep() }
    RunLoop.main.add(t, forMode: .common)
  }

  /// Строки старше «хранить» уходят с полки, а копии Komori, на которые больше не ссылается ни одна строка
  /// (и не ждут «Вернуть»), — в Корзину. Трогаем только файлы внутри папки Komori/Shelf, оригиналы — никогда.
  /// Файлы, попавшие в папку меньше 10 минут назад, не трогаем: их может ещё копировать фон.
  func sweep() {
    let keep = Double(Prefs.shared.keepHours) * 3600
    let old = items.filter { Date().timeIntervalSince($0.created) >= keep }
    if !old.isEmpty, vanish.isEmpty {
      items.removeAll { Date().timeIntervalSince($0.created) >= keep }
      save()
      onChange?()
      komoriLog("полка: истекло \(old.count), убрал")
    }
    var used = Set(items.compactMap { $0.fileURL?.standardizedFileURL.path })
    for it in items { if let c = it.clipURL { used.insert(c.standardizedFileURL.path) } }
    for it in undo?.items ?? [] { for f in [it.fileURL, it.clipURL].compactMap({ $0 }) { used.insert(f.standardizedFileURL.path) } }
    let fm = FileManager.default
    guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.addedToDirectoryDateKey, .creationDateKey], options: [.skipsHiddenFiles]) else { return }
    var n = 0
    for f in files where f.lastPathComponent != "shelf.json" && !used.contains(f.standardizedFileURL.path) {
      let v = try? f.resourceValues(forKeys: [.addedToDirectoryDateKey, .creationDateKey])
      let added = v?.addedToDirectoryDate ?? v?.creationDate ?? Date()
      guard Date().timeIntervalSince(added) > 600 else { continue }
      if (try? fm.trashItem(at: f, resultingItemURL: nil)) != nil { n += 1 }
    }
    if n > 0 { komoriLog("полка: в Корзину \(n) старых копий") }
  }

  // MARK: - Анализ на устройстве

  /// Превью, текст (Vision), QR, объект для «Удалить фон», авто-имя скриншота.
  func prepare(_ item: ShelfItem, quiet: Bool = false) async {
    await makeThumbnail(item)
    guard let cg = item.cgImage else { return }
    let handler = VNImageRequestHandler(cgImage: cg)
    let text = VNRecognizeTextRequest()
    text.recognitionLevel = .accurate
    text.recognitionLanguages = ["ru-RU", "en-US"]
    text.usesLanguageCorrection = true
    let qr = VNDetectBarcodesRequest()
    qr.symbologies = [.qr]
    let fg = VNGenerateForegroundInstanceMaskRequest()
    let sal = VNGenerateObjectnessBasedSaliencyImageRequest()
    // Своя очередь, а не пул Swift concurrency: распознавание текста иногда зависает намертво,
    // и в пуле это останавливало всё остальное (превью полки, пипетку).
    await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
      Self.visionQueue.async {
        // По отдельности: если один запрос упадёт, остальные всё равно отработают.
        for r in [text, qr, fg, sal] as [VNRequest] {
          do { try handler.perform([r]) } catch { komoriLog("Vision \(type(of: r)) — \(error.localizedDescription)") }
        }
        cont.resume()
      }
    }
    komoriLog("анализ \(item.name): текст \(text.results?.count ?? -1), qr \(qr.results?.count ?? -1), объект \(fg.results?.first?.allInstances.count ?? -1)")
    let lines = (text.results ?? []).compactMap { $0.topCandidates(1).first?.string }
    let qrURL = (qr.results ?? []).compactMap { $0.payloadStringValue }.compactMap { URL(string: $0) }.first { $0.scheme != nil }
    let subject = fg.results?.first
    await MainActor.run {
      item.lines = lines
      item.qr = qrURL
      item.visionHandler = handler
      item.subjectObservation = subject
      item.hasSubject = subject.map { Self.subjectIsReal($0) } ?? false
      item.focus = Self.focus(for: item, lines: lines.count, salient: sal.results?.first?.salientObjects ?? [])
    }
    // Авто-имя скриншота: через ~1 с «Снимок экрана 14.52» меняется на имя по содержимому.
    if item.kind == .screenshot && !item.autoNamed && !quiet && !lines.isEmpty {
      try? await Task.sleep(for: .milliseconds(900))
      await rename(item)
    }
  }

  /// Точка кадрирования превью: интерфейс — от левого верхнего угла, фото — по центру заметных объектов.
  static func focus(for item: ShelfItem, lines: Int, salient: [VNRectangleObservation]) -> CGPoint? {
    if item.kind == .screenshot || item.kind == .frame || item.kind == .component || lines >= 6 { return .zero }
    guard !salient.isEmpty else { return nil }
    let box = salient.map(\.boundingBox).reduce(salient[0].boundingBox) { $0.union($1) }
    // Vision считает от левого нижнего угла.
    return CGPoint(x: box.midX, y: 1 - box.midY)
  }

  /// На скриншотах интерфейса «объект» находится почти всегда — считаем его настоящим, только если он не на весь кадр.
  static func subjectIsReal(_ o: VNInstanceMaskObservation) -> Bool {
    !o.allInstances.isEmpty && o.allInstances.count <= 3
  }

  static let visionQueue = DispatchQueue(label: "komori.vision", qos: .utility, attributes: .concurrent)

  /// Быстрое превью картинки через ImageIO — без Quick Look, за миллисекунды.
  static func quickThumb(_ url: URL, max: Int = 320) -> NSImage? {
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
          let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: max,
            kCGImageSourceCreateThumbnailWithTransform: true,
          ] as CFDictionary) else { return nil }
    return NSImage(cgImage: cg, size: NSSize(width: cg.width / 2, height: cg.height / 2))
  }

  func makeThumbnail(_ item: ShelfItem) async {
    // Интерфейс кадрируем от левого верхнего угла сразу, ещё до Vision — чтобы баннер прилёта уже был правильным.
    if item.focus == nil && [.screenshot, .frame, .component].contains(item.kind) {
      await MainActor.run { item.focus = .zero }
    }
    if let url = item.fileURL, [.png, .jpg, .image, .screenshot, .frame, .component].contains(item.kind),
       let img = Self.quickThumb(url) {
      await MainActor.run { item.thumbnail = img }
      return
    }
    if let url = item.fileURL {
      let req = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 160, height: 120), scale: 2, representationTypes: .thumbnail)
      if let rep = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: req) {
        await MainActor.run { item.thumbnail = rep.nsImage }
        return
      }
      let icon = NSWorkspace.shared.icon(forFile: url.path)
      await MainActor.run { item.thumbnail = icon }
    }
  }

  /// «Переименовать по содержимому»: Foundation Models на устройстве по тексту из Vision, иначе — первая осмысленная строка.
  func rename(_ item: ShelfItem) async {
    let lines = item.lines ?? []
    guard !lines.isEmpty, Prefs.shared.aiNames else { return }
    var name: String?
    #if canImport(FoundationModels)
    if #available(macOS 26.0, *) {
      let model = SystemLanguageModel.default
      if model.isAvailable {
        let session = LanguageModelSession(instructions: "Ты придумываешь короткие понятные имена файлов для дизайнера. Отвечай только именем: 2–5 слов \(Lang.ru ? "по-русски" : "по-английски (in English)"), можно с тире, без кавычек, без расширения и без точки в конце.")
        let text = lines.prefix(40).joined(separator: "\n")
        do {
          let r = try await session.respond(to: "Это текст со скриншота интерфейса. Придумай имя файла по смыслу экрана, например \(Lang.ru ? "«Тарифы — карточка Pro» или «Настройки — уведомления»" : "“Pricing — Pro card” or “Settings — notifications”").\n\n\(text)")
          name = r.content.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"«».*"))).components(separatedBy: .newlines).first
          komoriLog("авто-имя (Foundation Models): \(name ?? "-")")
        } catch {
          komoriLog("Foundation Models: \(error)")
        }
      } else {
        komoriLog("Foundation Models недоступна: \(model.availability)")
      }
    }
    #endif
    if name == nil || name!.isEmpty || name!.count > 48 {
      // Запасной путь: первая «человеческая» строка — хотя бы два слова и 6 букв.
      let good = lines.first { l in
        let letters = l.unicodeScalars.filter { CharacterSet.letters.contains($0) }.count
        return letters >= 6 && l.split(separator: " ").count >= 2 && l.count <= 48
      }
      name = good ?? lines.first { $0.count >= 4 && $0.rangeOfCharacter(from: .letters) != nil }.map { $0.count > 36 ? String($0.prefix(34)) + "…" : $0 }
    }
    guard let n = name, !n.isEmpty else { return }
    await MainActor.run {
      item.name = n
      item.autoNamed = true
      save()
    }
  }

  // MARK: - Действия

  @discardableResult
  func copy(_ item: ShelfItem) -> Bool {
    let pb = NSPasteboard.general
    pb.clearContents()
    var objs: [NSPasteboardWriting] = []
    if let u = item.fileURL {
      objs.append(u as NSURL)
      if item.kind.isImage, let img = NSImage(contentsOf: u) { objs.append(img) }
    }
    if let h = item.hex { objs.append(h as NSString) }
    if let t = item.text { objs.append(t as NSString) }
    // Слой из Figma — тот же HTML, что Figma кладёт сама: ⌘V в Figma вставит слой, а не картинку.
    if let html = item.figmaHTML {
      let pi = NSPasteboardItem()
      pi.setString(html, forType: .html)
      objs.insert(pi, at: 0)
    }
    let ok = pb.writeObjects(objs)
    ownCount = pb.changeCount
    pbCount = pb.changeCount
    return ok
  }

  func copyText(_ item: ShelfItem) {
    guard let lines = item.lines, !lines.isEmpty else { return }
    let pb = NSPasteboard.general
    pb.clearContents()
    pb.setString(lines.joined(separator: "\n"), forType: .string)
    ownCount = pb.changeCount
    pbCount = pb.changeCount
    flash(item, L("Текст скопирован · %d стр.", lines.count))
  }

  func copyHex(_ hex: String) {
    let pb = NSPasteboard.general
    pb.clearContents()
    pb.setString(hex, forType: .string)
    ownCount = pb.changeCount
    pbCount = pb.changeCount
  }

  func flash(_ item: ShelfItem, _ text: String) {
    withAnimation(T.spring(T.contentIn)) { item.flash = text }
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
      withAnimation(T.spring(T.contentOut)) { if item.flash == text { item.flash = nil } }
    }
  }

  /// «Удалить фон»: VNGenerateForegroundInstanceMaskRequest → PNG на прозрачном фоне. Исходник остаётся.
  func removeBackground(_ item: ShelfItem) {
    guard let obs = item.subjectObservation, let handler = item.visionHandler else { return }
    item.busy = true
    let started = Date()
    Task.detached(priority: .userInitiated) {
      let buf = try? obs.generateMaskedImage(ofInstances: obs.allInstances, from: handler, croppedToInstancesExtent: true)
      var png: Data?
      if let buf {
        let ci = CIImage(cvPixelBuffer: buf)
        let ctx = CIContext()
        png = ctx.pngRepresentation(of: ci, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
      }
      // Кольцо обработки крутится не меньше 650 мс — так видно, что что-то произошло.
      let wait = max(0, 0.65 - Date().timeIntervalSince(started))
      try? await Task.sleep(for: .seconds(wait))
      await MainActor.run {
        item.busy = false
        guard let png, let url = self.write(png, name: L("%@ — без фона", item.name), ext: "png") else { return }
        let n = ShelfItem(kind: .png, source: .komori, name: L("%@ — без фона", item.name), detail: Self.fileDetail(url), fileURL: url)
        n.transparentBG = true
        self.add(n, after: item)
      }
    }
  }

  func addColor(_ c: NSColor) {
    let rgb = c.usingColorSpace(.sRGB) ?? c
    lastPicked = rgb
    let hex = rgb.hexString
    copyHex(hex)
    add(ShelfItem(kind: .color, source: .eyedropper, name: hex, detail: "\(rgb.rgbString) · \(rgb.oklchString)", hex: hex))
  }

  /// Перетаскивание наружу: настоящий файл, или текст / HEX.
  func provider(for item: ShelfItem) -> NSItemProvider {
    // Слой из Figma тащим как HTML буфера Figma (в нём сами слои), а не как картинку-превью.
    if let html = item.figmaHTML, let data = html.data(using: .utf8) {
      let p = NSItemProvider()
      p.registerDataRepresentation(forTypeIdentifier: UTType.html.identifier, visibility: .all) { done in done(data, nil); return nil }
      p.suggestedName = item.name
      return p
    }
    if let u = item.fileURL, let p = NSItemProvider(contentsOf: u) {
      p.suggestedName = item.name
      return p
    }
    return NSItemProvider(object: (item.hex ?? item.text ?? item.name) as NSString)
  }

  /// Несут файл, который и так лежит на полке (тащат строку полки) — зону приёма не показываем.
  func isOnShelf(_ pb: NSPasteboard) -> Bool {
    guard let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty else { return false }
    let have = Set(items.compactMap { $0.fileURL?.standardizedFileURL.path })
    return urls.allSatisfy { have.contains($0.standardizedFileURL.path) }
  }

  /// Принять брошенное на нотч прямо из pasteboard перетаскивания.
  func accept(_ pb: NSPasteboard) -> Bool {
    if var urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
      // То, что уже лежит на полке, второй раз не кладём.
      let have = Set(items.compactMap { $0.fileURL?.standardizedFileURL.path })
      urls.removeAll { have.contains($0.standardizedFileURL.path) }
      if urls.isEmpty { return false }
      if urls.count > 1 {
        batch = (urls.count, urls.count, nil)
        // Страховка: если какой-то файл не лёг на полку, показываем то, что пришло.
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.flushBatch() }
      }
      for u in urls.reversed() { addFile(u, source: .dropped) }
      return true
    }
    if let img = NSImage(pasteboard: pb) {
      let name = L("Картинка %@", Self.timeName())
      if let url = savePNG(img, name: name) {
        add(ShelfItem(kind: .image, source: .dropped, name: name, detail: Self.fileDetail(url), fileURL: url))
        return true
      }
    }
    if let s = pb.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
      if let hex = Self.normalizeHex(s) {
        add(ShelfItem(kind: .color, source: .dropped, name: hex, detail: (NSColor(hex: hex) ?? .black).rgbString, hex: hex))
      } else {
        add(ShelfItem(kind: .text, source: .dropped, name: s.count > 42 ? String(s.prefix(40)) + "…" : s, detail: L("%d символов", s.count), text: s))
      }
      return true
    }
    return false
  }

  /// Что несут к нотчу (до отпускания): тип, подробности и превью.
  static func kind(of u: URL) -> ShelfItem.Kind {
    let ext = u.pathExtension.lowercased()
    return ["png"].contains(ext) ? .png : ["jpg", "jpeg"].contains(ext) ? .jpg : ext == "svg" ? .svg : ext == "pdf" ? .pdf : ["heic", "gif", "tiff", "webp"].contains(ext) ? .image : .file
  }

  /// Зона приёма по списку файлов. Несколько — веер: «3 × PNG · 4,8 МБ», а если типы разные — «2 PNG · 1 PDF · 4,8 МБ».
  static func dropState(_ urls: [URL], over: Bool) -> DropState? {
    guard let u = urls.first else { return nil }
    if urls.count == 1 { return DropState(over: over, kind: kind(of: u), detail: fileDetail(u), url: u, count: 1, urls: [u], allImages: kind(of: u) != .file) }
    var order: [String] = []; var n: [String: Int] = [:]
    for x in urls {
      let e = x.pathExtension.isEmpty ? L("файл") : x.pathExtension.uppercased().replacingOccurrences(of: "JPEG", with: "JPG")
      if n[e] == nil { order.append(e) }
      n[e, default: 0] += 1
    }
    let comp = order.count == 1 ? "\(urls.count) × \(order[0])" : order.map { "\(n[$0]!) \($0)" }.joined(separator: " · ")
    let bytes = urls.reduce(Int64(0)) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
    let size = bytes > 0 ? " · " + ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) : ""
    let imgs = urls.allSatisfy { [.png, .jpg, .image].contains(kind(of: $0)) }
    return DropState(over: over, kind: imgs ? .image : kind(of: u), detail: comp + size, url: u, count: urls.count, urls: Array(urls.prefix(3)), allImages: imgs)
  }

  static func peekDrag(_ pb: NSPasteboard) -> (kind: ShelfItem.Kind, detail: String, url: URL?, count: Int)? {
    if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], let u = urls.first {
      return (kind(of: u), fileDetail(u), u, urls.count)
    }
    let types = pb.types ?? []
    if types.contains(.png) || types.contains(.tiff) { return (.image, L("картинка"), nil, 1) }
    if types.contains(.string) { return (.text, L("текст"), nil, 1) }
    return nil
  }

  /// Принять брошенное на нотч.
  func accept(_ providers: [NSItemProvider]) -> Bool {
    var any = false
    for p in providers {
      if p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
        any = true
        _ = p.loadObject(ofClass: URL.self) { url, _ in
          guard let url else { return }
          DispatchQueue.main.async { self.addFile(url, source: .dropped) }
        }
      } else if p.canLoadObject(ofClass: NSImage.self) {
        any = true
        _ = p.loadObject(ofClass: NSImage.self) { img, _ in
          guard let img = img as? NSImage else { return }
          DispatchQueue.main.async {
            let name = L("Картинка %@", Self.timeName())
            if let url = self.savePNG(img, name: name) {
              self.add(ShelfItem(kind: .image, source: .dropped, name: name, detail: Self.fileDetail(url), fileURL: url))
            }
          }
        }
      } else if p.canLoadObject(ofClass: NSString.self) {
        any = true
        _ = p.loadObject(ofClass: NSString.self) { s, _ in
          guard let s = s as? String else { return }
          DispatchQueue.main.async {
            if let hex = Self.normalizeHex(s) {
              self.add(ShelfItem(kind: .color, source: .dropped, name: hex, detail: (NSColor(hex: hex) ?? .black).rgbString, hex: hex))
            } else {
              self.add(ShelfItem(kind: .text, source: .dropped, name: String(s.prefix(40)), detail: L("%d символов", s.count), text: s))
            }
          }
        }
      }
    }
    return any
  }
}

/// Слежка за папкой: новые файлы (не скрытые, не недокачанные).
final class FolderWatcher {
  private var source: DispatchSourceFileSystemObject?
  private var seen: Set<String> = []
  private let url: URL
  private let onNew: (URL) -> Void

  private let queue = DispatchQueue(label: "komori.folder", qos: .utility)

  /// Всё чтение папки — в фоне: первое обращение к Загрузкам/Рабочему столу ждёт ответа на системный запрос доступа.
  init(url: URL, onNew: @escaping (URL) -> Void) {
    self.url = url
    self.onNew = onNew
    queue.async { [weak self] in
      guard let self else { return }
      self.seen = Set(self.list().map(\.path))
      let fd = open(url.path, O_EVTONLY)
      guard fd >= 0 else { return }
      let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename], queue: self.queue)
      src.setEventHandler { [weak self] in
        // Даём файлу дописаться.
        self?.queue.asyncAfter(deadline: .now() + 0.6) { self?.scan() }
      }
      src.setCancelHandler { close(fd) }
      src.resume()
      self.source = src
    }
  }

  deinit { source?.cancel() }

  private func list() -> [URL] {
    (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.creationDateKey], options: [.skipsHiddenFiles])) ?? []
  }

  private func scan() {
    for f in list() where !seen.contains(f.path) {
      seen.insert(f.path)
      let ext = f.pathExtension.lowercased()
      if ["crdownload", "download", "part", "tmp"].contains(ext) { continue }
      let created = (try? f.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantPast
      guard Date().timeIntervalSince(created) < 30 else { continue }
      DispatchQueue.main.async { self.onNew(f) }
    }
  }
}

// MARK: - Цвет

extension NSColor {
  convenience init?(hex: String) {
    var h = hex.trimmingCharacters(in: .whitespaces)
    if h.hasPrefix("#") { h.removeFirst() }
    guard let v = UInt64(h, radix: 16) else { return nil }
    let r, g, b, a: CGFloat
    if h.count == 8 {
      r = CGFloat((v >> 24) & 0xFF) / 255; g = CGFloat((v >> 16) & 0xFF) / 255; b = CGFloat((v >> 8) & 0xFF) / 255; a = CGFloat(v & 0xFF) / 255
    } else if h.count == 6 {
      r = CGFloat((v >> 16) & 0xFF) / 255; g = CGFloat((v >> 8) & 0xFF) / 255; b = CGFloat(v & 0xFF) / 255; a = 1
    } else { return nil }
    self.init(srgbRed: r, green: g, blue: b, alpha: a)
  }

  var hexString: String {
    let c = usingColorSpace(.sRGB) ?? self
    return String(format: "#%02X%02X%02X", Int((c.redComponent * 255).rounded()), Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded()))
  }

  var rgbString: String {
    let c = usingColorSpace(.sRGB) ?? self
    return "rgb \(Int((c.redComponent * 255).rounded())) \(Int((c.greenComponent * 255).rounded())) \(Int((c.blueComponent * 255).rounded()))"
  }

  /// OKLCH (Björn Ottosson): L в %, C, h в градусах.
  var oklchString: String {
    let c = usingColorSpace(.sRGB) ?? self
    func lin(_ x: CGFloat) -> Double { let v = Double(x); return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
    let r = lin(c.redComponent), g = lin(c.greenComponent), b = lin(c.blueComponent)
    let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
    let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
    let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
    let L = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
    let A = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
    let B = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
    let C = sqrt(A * A + B * B)
    var h = atan2(B, A) * 180 / .pi
    if h < 0 { h += 360 }
    return String(format: "oklch %.0f%% %.2f %.0f", L * 100, C, h)
  }
}

extension NSImage {
  var pixelSize: CGSize {
    if let rep = representations.first, rep.pixelsWide > 0 { return CGSize(width: rep.pixelsWide, height: rep.pixelsHigh) }
    return size
  }
}

/// Отладочный журнал: ~/Library/Application Support/Komori/log.txt
func komoriLog(_ s: String) {
  let url = ShelfStore.shared.dir.deletingLastPathComponent().appendingPathComponent("log.txt")
  let line = "\(Date()) \(s)\n"
  if let h = try? FileHandle(forWritingTo: url) {
    h.seekToEndOfFile()
    h.write(line.data(using: .utf8)!)
    try? h.close()
  } else {
    try? line.write(to: url, atomically: true, encoding: .utf8)
  }
}
