import KomoriCore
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

/// A shelf item. It answers two questions: what it is and how it got here.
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
    case komori = "shima"  // the app's old name: this is how it's stored in the saved shelf

    var short: String {
      switch self {
      case .figma: "Figma"
      case .downloads: L("Загрузки")
      case .screenshot: "⌘⇧4"
      case .clipboard: L("Буфер")
      case .dropped: L("Вырез")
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
      case .dropped: L("Добавлено вручную")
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
  var pinned = false
  /// The name was generated from the content (shown with ✦ next to it).
  var autoNamed = false
  var transparentBG = false
  /// Copy from Figma: the layer type in words ("Instance", "Text") instead of kind.title, and the main colour for the placeholder.
  var label: String?
  var tint: String?
  /// Copy from Figma: the original clipboard HTML (it holds the fig-kiwi layers), to paste or drag the layer back into Figma.
  var clipURL: URL?
  var figmaHTML: String? { clipURL.flatMap { try? String(contentsOf: $0, encoding: .utf8) } }

  // Analysis results (on device)
  var thumbnail: NSImage?
  var lines: [String]?
  var qr: URL?
  var hasSubject = false
  /// Where to look when cropping the preview (0…1, from the top left corner). nil = centre.
  /// Screenshots and UI: (0, 0), text starts at the top left. Photos: the centre of the main object per Vision.
  var focus: CGPoint?
  var busy = false
  /// A quick action in progress: 0…1 and what we're doing ("Compressing").
  var progress: Double?
  var progressLabel: String?
  var flash: String?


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
    var label: String?, tint: String?, clipURL: URL?, pinned: Bool?
  }

  var stored: Stored {
    Stored(id: id, kind: kind, source: source, name: name, detail: detail, fileURL: fileURL, text: text, hex: hex, created: created, autoNamed: autoNamed, transparentBG: transparentBG, label: label, tint: tint, clipURL: clipURL, pinned: pinned)
  }

  convenience init(_ s: Stored) {
    self.init(id: s.id, kind: s.kind, source: s.source, name: s.name, detail: s.detail, fileURL: s.fileURL, text: s.text, hex: s.hex, created: s.created)
    pinned = s.pinned ?? false
    autoNamed = s.autoNamed
    transparentBG = s.transparentBG ?? false
    label = s.label
    tint = s.tint
    clipURL = s.clipURL
  }
}

/// Shelf: catches the clipboard, exports to Downloads, screenshots, files dropped on the notch, and eyedropper colours.
@Observable
final class ShelfStore {
  static let shared = ShelfStore()

  var items: [ShelfItem] = []
  /// A new item arrived: the island shows a banner.
  @ObservationIgnored var onArrive: ((ShelfItem, Int) -> Void)?
  /// A copy Komori recognised (hints after ⌘C).
  @ObservationIgnored var onHint: ((CopyHint) -> Void)?
  /// The same text copied again: true if it accepted a hint.
  @ObservationIgnored var onRepeat: ((String) -> Bool)?
  /// No arrival banner: a file from iPhone has its own banner.
  @ObservationIgnored var quietArrivals = false
  /// A batch of files dropped at once: one notification for the whole batch, not one per file.
  @ObservationIgnored private var batch: (left: Int, total: Int, item: ShelfItem?)?

  private func flushBatch() {
    guard let b = batch else { return }
    batch = nil
    if let it = b.item { onArrive?(it, b.total - max(0, b.left)) }
  }
  /// The item count changed: the page height is recomputed with a spring.
  @ObservationIgnored var onChange: (() -> Void)?
  /// A row is being dragged out of the shelf: don't show the drop zone.
  @ObservationIgnored var draggingOut = false
  /// Files the folder watchers have already caught: a deleted row must not come back with the next change in the folder.
  @ObservationIgnored private var caught: Set<String> = []
  /// Where a row's file came from, and files still being copied: the same file isn't added twice while it is on the shelf.
  @ObservationIgnored private var originOf: [UUID: String] = [:]
  @ObservationIgnored private var arriving: Set<String> = []
  var lastPicked: NSColor?

  @ObservationIgnored private var pbCount = NSPasteboard.general.changeCount
  @ObservationIgnored private var ownCount = -1
  /// Translate copies and restores the clipboard itself: those changes aren't caught by the shelf.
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

    // Reading Downloads or Desktop makes macOS ask for them: wait until the user has been asked on purpose.
    if Permissions.foldersSettled { startWatching() }
  }

  /// Watch Downloads and the screenshot folder. Called at launch once folder access has been asked,
  /// and right after the user answers the prompt.
  func startWatching() {
    // To debug without system permission prompts: defaults write io.github.anciesad.komori noFolderWatch -bool YES
    guard watchers.isEmpty, !UserDefaults.standard.bool(forKey: "noFolderWatch") else { return }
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
    if n.hasPrefix("снимок экрана") || n.hasPrefix("screenshot") || n.hasPrefix("screen shot") { return true }
    // Other languages and a name of one's own: macOS marks its screenshots with an attribute.
    return getxattr(url.path, "com.apple.metadata:kMDItemIsScreenCapture", nil, 0, 0, 0) > 0
  }

  // MARK: - Clipboard

  private func pollPasteboard() {
    let pb = NSPasteboard.general
    guard pb.changeCount != pbCount else { return }
    pbCount = pb.changeCount
    guard pbCount != ownCount else { return }
    guard Date() >= ignoreUntil else { return }
    let types = pb.types ?? []
    let raw = types.map(\.rawValue)
    // A copy from iPhone (Universal Clipboard): macOS marks it with the com.apple.is-remote-clipboard type (checked Dec 18).
    // Always catch it if "iPhone clipboard to shelf" is on, even when the regular clipboard isn't caught.
    let remote = raw.contains("com.apple.is-remote-clipboard") && Prefs.shared.iphoneClipboard
    let src: ShelfItem.Source = remote ? .iphone : .clipboard
    // Passwords and other concealed content are left alone.
    if raw.contains(where: { $0.contains("Concealed") || $0.contains("Transient") || $0.contains("onepassword") || $0.contains("AutoGenerated") }) { return }

    let html = pb.string(forType: .html) ?? ""
    let isFigma = raw.contains { $0.lowercased().contains("figma") } || html.contains("figmeta")
    if isFigma {
      guard Prefs.shared.catchFigma else { return }
      // Name, type, size, layers, text and colour come from the binary copy of the layers on the clipboard (fig-kiwi), no internet.
      let clip = FigmaClip.parse(html: html)
      if clip == nil { komoriLog("figma: couldn't parse the clipboard, \(html.count) characters") }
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
        komoriLog("figma: \(c.type) \"\(c.name)\" \(item.detail) colour \(item.tint ?? "—")")
      }
      // Figma also puts the layer's image on the clipboard: if it's there, save the preview.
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

    if let s = pb.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
      // The same text again while its hint shows: that is "accept", not a new copy, so nothing new lands on the shelf.
      if onRepeat?(s) == true { return }
      let wantShelf = Prefs.shared.catchClipboard || remote
      let count = pbCount
      // One copy, one card (Alex, Dec 21): a recognised copy shows its hint instead of "copied".
      Task { @MainActor in
        let hint = await CopyHints.detect(s)
        let current = NSPasteboard.general.changeCount == count
        if wantShelf {
          self.quietArrivals = hint != nil && current
          self.addText(s, src)
          self.quietArrivals = false
        }
        if var hint, current {
          hint.remote = remote
          self.onHint?(hint)
        }
      }
    }
  }

  private func addText(_ s: String, _ src: ShelfItem.Source) {
    if let hex = Self.normalizeHex(s) {
      let c = NSColor(hex: hex) ?? .black
      add(ShelfItem(kind: .color, source: src, name: hex, detail: c.rgbString, hex: hex))
    } else {
      let first = s.split(whereSeparator: \.isNewline).first.map(String.init) ?? s
      let name = first.count > 42 ? String(first.prefix(40)) + "…" : first
      add(ShelfItem(kind: .text, source: src, name: name, detail: Self.webLink(s) != nil ? L("ссылка") : L("%d символов", s.count), text: s))
    }
  }

  static func figmaName(html: String) -> String? {
    // In Figma's HTML the layer name is sometimes in data-metadata/figmeta (base64 JSON). Extract it if possible.
    guard let r = html.range(of: "(figmeta)"), let e = html.range(of: "(/figmeta)", range: r.upperBound..<html.endIndex) else { return nil }
    let b64 = String(html[r.upperBound..<e.lowerBound])
    guard let data = Data(base64Encoded: b64), let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
    if let name = j["name"] as? String { return name }
    if let nodes = j["nodes"] as? [[String: Any]], let n = nodes.first?["name"] as? String { return n }
    return nil
  }

  /// The string is a single web link (links are what people often copy on iPhone).
  static func webLink(_ s: String) -> URL? {
    let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !t.contains(" "), !t.contains("\n"), let u = URL(string: t), let sc = u.scheme?.lowercased(), ["http", "https"].contains(sc), u.host != nil else { return nil }
    return u
  }

  static func normalizeHex(_ s: String) -> String? {
    let t = s.trimmingCharacters(in: .whitespaces)
    // With a hash: 3/6/8 characters; without it: only 6 characters and at least one letter a–f (otherwise it's just a number).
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

  // MARK: - Adding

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
    // In Downloads we only catch image exports (png, jpg, svg, pdf).
    if source == .downloads && ![.png, .jpg, .svg, .pdf].contains(kind) { return }
    let key = url.standardizedFileURL.path
    let watched = source == .downloads || source == .screenshot
    if watched && !caught.insert(key).inserted { return }
    // Dropped or copied by hand: again after it was deleted is fine.
    if arriving.contains(key) || items.contains(where: { originOf[$0.id] == key }) { return }
    arriving.insert(key)
    let name = url.deletingPathExtension().lastPathComponent
    let dir = self.dir
    // Images are copied into our folder: the original can be moved and deleted, and the shelf doesn't need folder access again.
    // All reads run in the background (the first access to Desktop/Downloads waits for the answer to the system prompt).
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
        let item = ShelfItem(kind: kind, source: source, name: name, detail: detail, fileURL: local)
        self.arriving.remove(key)
        self.originOf[item.id] = key
        self.add(item)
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
    // Something new on the shelf: the previous clear can no longer be undone, so delete the files.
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

  /// The last removal (one row or the whole shelf) can be undone for 6 s: "Undo" on the shelf or ⌘Z.
  /// Files are only deleted afterwards.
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
  /// Rows currently melting away while the shelf is cleared: id → order (0 = first from the top).
  var vanish: [UUID: Int] = [:]
  @ObservationIgnored private var gen = 0
  /// Restoring a cleared shelf: rows that haven't appeared yet and their order.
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

  /// Delete a batch: one "Deleted · N items · Undo" bar.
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

  /// Something Komori itself just put on the clipboard (diagnostics): don't catch it onto the shelf.
  func ignoreOwnClipboardWrite() {
    ownCount = NSPasteboard.general.changeCount
    pbCount = ownCount
  }

  /// Copy a batch: all files and texts in one copy.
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

  /// Clear the whole shelf: no confirmation, but with "Undo".
  func removeAll() {
    guard !items.isEmpty, vanish.isEmpty else { return }
    if items.contains(where: { $0.pinned }) {
      remove(items.filter { !$0.pinned })
      return
    }
    commitUndo()
    appear = [:]
    appearOrder = [:]
    let all = items
    // Disappearing (Alex, Dec 16): rows melt one by one from top to bottom: transparency, a light blur,
    // slightly smaller and floating up 6 pt; then the island smoothly settles down to the empty shelf.
    let visible = 6
    vanish = Dictionary(uniqueKeysWithValues: all.enumerated().map { ($1.id, min($0, visible)) })
    // The island starts settling while the last rows are still fading, with no empty pause.
    let total = Double(min(all.count, visible) - 1) * Self.vanishStep + Self.vanishDur * 0.7
    // Generation (Alex, Dec 16): frequent Clear/Undo must not pick up someone else's pending steps:
    // a stale timer from a previous clear reset the flag in the middle of a new one, and the island height got stuck.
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
      // Reset the flag once the rows are already gone from the layout, otherwise they reappear for a frame.
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { if g == self.gen { self.vanish = [:] } }
      self.save()
      self.onChange?()
      // Recompute the height once more after everything has settled.
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { self.onChange?() }
    }
    // Clearing the whole shelf can be undone until something new lands on the shelf (Alex, Dec 16), with no timer.
  }

  private func armUndo() {
    let w = DispatchWorkItem { [weak self] in self?.commitUndo() }
    undoWork = w
    DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: w)
    save()
    onChange?()
  }

  func restoreRemoved() {
    // "Undo" while the rows are still melting: just cancel the clear and the rows come back.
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
      // Mirror of disappearing (Alex, Dec 16): the island grows, the empty-shelf text fades, then the rows
      // appear top to bottom with the same step: out of a blur, slightly smaller and from above, settling into place.
      let order = Dictionary(uniqueKeysWithValues: u.items.enumerated().map { ($1.id, min($0, 6)) })
      appearOrder = order
      appear = order
      withAnimation(T.spring(T.contentIn)) {
        for (it, i) in zip(u.items, u.indices) { items.insert(it, at: min(i, items.count)) }
        undo = nil
      }
      // Rows start appearing while the empty-shelf text is still fading, with no black pause between them.
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { if g == self.gen { self.appear = [:] } }
      DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { if g == self.gen { self.appearOrder = [:] } }
    } else {
      withAnimation(T.spring(T.contentIn)) {
        for (it, i) in zip(u.items, u.indices) { items.insert(it, at: min(i, items.count)) }
        undo = nil
      }
    }
    if let first = u.items.first { flash(first, L("Восстановлено")) }
    save()
    onChange?()
  }

  /// Final deletion: remove the file from our folder.
  private func commitUndo() {
    undoWork?.cancel()
    guard let u = undo else { return }
    let used = Set(items.flatMap { [$0.fileURL, $0.clipURL].compactMap { $0?.standardizedFileURL.path } })
    for file in u.items.compactMap(\.fileURL) where ShelfStorage.canDiscard(file, in: dir, referenced: used) {
      guard (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
      try? FileManager.default.removeItem(at: file)
    }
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
    do { try data.write(to: url, options: .withoutOverwriting) } catch { return nil }
    return url
  }

  // MARK: - Retention (24 hours)

  private var indexURL: URL { dir.appendingPathComponent("shelf.json") }

  private(set) var storageUnavailable = false

  func save() {
    guard !storageUnavailable else { return }
    // Atomic: a crash or a full disk in the middle must not leave half a list, which would read as an empty shelf.
    do { try JSONEncoder().encode(items.map(\.stored)).write(to: indexURL, options: .atomic) }
    catch { komoriLog("shelf: not saved, \(error.localizedDescription)") }
  }

  private func load() {
    // Copy cleanup (Alex, Dec 17): at launch and every 10 minutes, also when the shelf starts out empty.
    DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in self?.sweep() }
    let t = Timer(timeInterval: 600, repeats: true) { [weak self] _ in self?.sweep() }
    RunLoop.main.add(t, forMode: .common)
    guard FileManager.default.fileExists(atPath: indexURL.path) else { return }
    guard let data = try? Data(contentsOf: indexURL), let list = try? JSONDecoder().decode([ShelfItem.Stored].self, from: data) else {
      storageUnavailable = true
      komoriLog("shelf: unreadable index, preserving stored files")
      return
    }
    let keep = Double(Prefs.shared.keepHours) * 3600
    let fresh = list.filter { InteractionPolicy.keep(pinned: $0.pinned == true, age: Date().timeIntervalSince($0.created), lifetime: keep) }
    items = fresh.map(ShelfItem.init)
    // One image at a time: eleven Vision runs at once peaked at ~200 MB, and malloc kept those pages afterwards.
    let restored = items
    for i in restored { Task { await makeThumbnail(i) } }
    Task {
      for i in restored { await prepare(i, quiet: true) }
      malloc_zone_pressure_relief(nil, 0)
    }
    if fresh.count != list.count { save() }
  }

  /// Rows older than the retention period leave the shelf, and Komori's copies no longer referenced by any row
  /// (and not waiting for "Undo") go to the Trash. Only files inside the Komori/Shelf folder are touched, never the originals.
  /// Files that entered the folder less than 10 minutes ago are left alone: a background task may still be copying them.
  func sweep() {
    guard !storageUnavailable else { return }
    let keep = Double(Prefs.shared.keepHours) * 3600
    let old = items.filter { !InteractionPolicy.keep(pinned: $0.pinned, age: Date().timeIntervalSince($0.created), lifetime: keep) }
    if !old.isEmpty, vanish.isEmpty {
      let expired = Set(old.map(\.id))
      items.removeAll { expired.contains($0.id) }
      save()
      onChange?()
      komoriLog("shelf: \(old.count) expired, removed")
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
    if n > 0 { komoriLog("shelf: \(n) old copies moved to the Trash") }
  }

  // MARK: - On-device analysis

  /// Preview, text (Vision), QR, the object for "Remove background", auto-naming screenshots.
  func prepare(_ item: ShelfItem, quiet: Bool = false) async {
    await makeThumbnail(item)
    guard let url = item.cgImage != nil ? item.fileURL : nil else { return }
    let text = VNRecognizeTextRequest()
    text.recognitionLevel = .accurate
    text.recognitionLanguages = ["ru-RU", "en-US"]
    text.usesLanguageCorrection = true
    let qr = VNDetectBarcodesRequest()
    qr.symbologies = [.qr]
    let fg = VNGenerateForegroundInstanceMaskRequest()
    let sal = VNGenerateObjectnessBasedSaliencyImageRequest()
    // Our own queue, not the Swift concurrency pool: text recognition sometimes hangs for good,
    // and in the pool that stalled everything else (shelf previews, the eyedropper).
    await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
      Self.visionQueue.async {
        // At most two images at a time, each decoded at no more than 4096 px: eighteen 6K photos dropped at once
        // used to be decoded together and took Komori past 1 GB. Two slots, so one hung text request doesn't stop the rest.
        Self.visionSlots.wait()
        defer { Self.visionSlots.signal(); malloc_zone_pressure_relief(nil, 0); cont.resume() }
        guard let cg = Self.visionImage(url) else { return }
        let handler = VNImageRequestHandler(cgImage: cg)
        // Separately: if one request fails, the others still run.
        for r in [text, qr, fg, sal] as [VNRequest] {
          do { try handler.perform([r]) } catch { komoriLog("Vision \(type(of: r)) — \(error.localizedDescription)") }
        }
      }
    }
    komoriLog("analysis \(item.name): text \(text.results?.count ?? -1), qr \(qr.results?.count ?? -1), object \(fg.results?.first?.allInstances.count ?? -1)")
    let lines = (text.results ?? []).compactMap { $0.topCandidates(1).first?.string }
    let qrURL = (qr.results ?? []).compactMap { $0.payloadStringValue }.compactMap { URL(string: $0) }.first { $0.scheme != nil }
    let subject = fg.results?.first
    await MainActor.run {
      item.lines = lines
      item.qr = qrURL
      item.hasSubject = subject.map { Self.subjectIsReal($0) } ?? false
      item.focus = Self.focus(for: item, lines: lines.count, salient: sal.results?.first?.salientObjects ?? [])
    }
    // Screenshot auto-name: after ~1 s "Screenshot 14.52" changes to a name based on the content.
    if item.kind == .screenshot && !item.autoNamed && !quiet && !lines.isEmpty {
      try? await Task.sleep(for: .milliseconds(900))
      await rename(item)
    }
  }

  /// Preview crop point: interfaces from the top left corner, photos at the centre of the salient objects.
  static func focus(for item: ShelfItem, lines: Int, salient: [VNRectangleObservation]) -> CGPoint? {
    if item.kind == .screenshot || item.kind == .frame || item.kind == .component || lines >= 6 { return .zero }
    guard !salient.isEmpty else { return nil }
    let box = salient.map(\.boundingBox).reduce(salient[0].boundingBox) { $0.union($1) }
    // Vision counts from the bottom left corner.
    return CGPoint(x: box.midX, y: 1 - box.midY)
  }

  /// On interface screenshots an "object" is found almost always: treat it as real only if it doesn't fill the whole frame.
  static func subjectIsReal(_ o: VNInstanceMaskObservation) -> Bool {
    !o.allInstances.isEmpty && o.allInstances.count <= 3
  }

  static let visionQueue = DispatchQueue(label: "komori.vision", qos: .utility, attributes: .concurrent)

  static let visionSlots = DispatchSemaphore(value: 2)

  /// The picture Vision looks at: the long side capped at 4096 px (text in screenshots stays readable), orientation applied.
  static func visionImage(_ url: URL) -> CGImage? {
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
    return CGImageSourceCreateThumbnailAtIndex(src, 0, [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceThumbnailMaxPixelSize: 4096,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceShouldCacheImmediately: true,
    ] as CFDictionary)
  }

  /// Fast image preview through ImageIO: no Quick Look, in milliseconds.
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
    // Crop interfaces from the top left corner right away, before Vision, so the arrival banner is already correct.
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

  /// "Rename from content": on-device Foundation Models using the text from Vision, otherwise the first meaningful line.
  func rename(_ item: ShelfItem) async {
    let lines = item.lines ?? []
    guard !lines.isEmpty, Prefs.shared.aiNames else { return }
    var name: String?
    #if canImport(FoundationModels)
    if #available(macOS 26.0, *) {
      let model = SystemLanguageModel.default
      if model.isAvailable {
        let session = LanguageModelSession(instructions: "You come up with short, clear file names for a designer. Reply with the name only: 2–5 words \(Lang.ru ? "in Russian (по-русски)" : "in English"), dashes are fine, no quotes, no extension and no trailing period.")
        let text = lines.prefix(40).joined(separator: "\n")
        do {
          let r = try await session.respond(to: "This is text from an interface screenshot. Come up with a file name that says what the screen is about, for example \(Lang.ru ? "«Тарифы — карточка Pro» or «Настройки — уведомления»" : "“Pricing — Pro card” or “Settings — notifications”").\n\n\(text)")
          name = r.content.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"«».*"))).components(separatedBy: .newlines).first
          komoriLog("auto-name (Foundation Models): \(name ?? "-")")
        } catch {
          komoriLog("Foundation Models: \(error)")
        }
      } else {
        komoriLog("Foundation Models unavailable: \(model.availability)")
      }
    }
    #endif
    if name == nil || name!.isEmpty || name!.count > 48 {
      // Fallback: the first "human" line, with at least two words and 6 letters.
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

  // MARK: - Actions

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
    // A layer from Figma: the same HTML Figma puts there itself, so ⌘V in Figma pastes the layer, not an image.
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

  /// "Remove background": VNGenerateForegroundInstanceMaskRequest → PNG on a transparent background. The original stays.
  /// The mask is computed again on click: keeping Vision's handler and mask for every image held ~13 MB per shelf image.
  func removeBackground(_ item: ShelfItem) {
    guard item.hasSubject, let cg = item.cgImage else { return }
    item.busy = true
    let started = Date()
    Task.detached(priority: .userInitiated) {
      let handler = VNImageRequestHandler(cgImage: cg)
      let fg = VNGenerateForegroundInstanceMaskRequest()
      try? handler.perform([fg])
      let obs = fg.results?.first
      let buf = obs.flatMap { try? $0.generateMaskedImage(ofInstances: $0.allInstances, from: handler, croppedToInstancesExtent: true) }
      var png: Data?
      if let buf {
        let ci = CIImage(cvPixelBuffer: buf)
        let ctx = CIContext()
        png = ctx.pngRepresentation(of: ci, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
      }
      // The progress ring spins for at least 650 ms, so it's visible that something happened.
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

  /// Dragging out: a real file, or text / HEX.
  func provider(for item: ShelfItem) -> NSItemProvider {
    // A Figma layer is dragged as Figma's clipboard HTML (which holds the layers themselves), not as the preview image.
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

  /// The file being carried is already on the shelf (a shelf row is being dragged): don't show the drop zone.
  func isOnShelf(_ pb: NSPasteboard) -> Bool {
    guard let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty else { return false }
    let have = Set(items.compactMap { $0.fileURL?.standardizedFileURL.path })
    return urls.allSatisfy { have.contains($0.standardizedFileURL.path) }
  }

  /// Accept what was dropped on the notch straight from the drag pasteboard.
  func accept(_ pb: NSPasteboard) -> Bool {
    if var urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
      // Don't add what's already on the shelf a second time.
      let have = Set(items.compactMap { $0.fileURL?.standardizedFileURL.path })
      urls.removeAll { have.contains($0.standardizedFileURL.path) }
      if urls.isEmpty { return false }
      if urls.count > 1 {
        batch = (urls.count, urls.count, nil)
        // Safety net: if some file didn't land on the shelf, show what arrived.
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

  /// What's being carried to the notch (before release): type, details and preview.
  static func kind(of u: URL) -> ShelfItem.Kind {
    let ext = u.pathExtension.lowercased()
    return ["png"].contains(ext) ? .png : ["jpg", "jpeg"].contains(ext) ? .jpg : ext == "svg" ? .svg : ext == "pdf" ? .pdf : ["heic", "gif", "tiff", "webp"].contains(ext) ? .image : .file
  }

  /// Drop zone from the file list. Several files show a fan: "3 × PNG · 4.8 MB", or for mixed types "2 PNG · 1 PDF · 4.8 MB".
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

  /// Accept what was dropped on the notch.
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

/// Folder watching: new files (not hidden, not partially downloaded).
final class FolderWatcher {
  private var source: DispatchSourceFileSystemObject?
  private var seen: Set<String> = []
  private let url: URL
  private let onNew: (URL) -> Void

  private let queue = DispatchQueue(label: "komori.folder", qos: .utility)

  /// All folder reads run in the background: the first access to Downloads/Desktop waits for the answer to the system permission prompt.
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
        // Let the file finish writing.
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

// MARK: - Colour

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

  /// OKLCH (Björn Ottosson): L in %, C, h in degrees.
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

/// Debug log: ~/Library/Application Support/Komori/log.txt
func komoriLog(_ s: String) {
  let url = ShelfStore.shared.dir.deletingLastPathComponent().appendingPathComponent("log.txt")
  let line = Data("\(Date()) \(s)\n".utf8)
  // Called from background queues too: one line at a time.
  logLock.lock(); defer { logLock.unlock() }
  if let h = try? FileHandle(forUpdating: url) {
    let size = (try? h.seekToEnd()) ?? 0
    // It used to grow for as long as Komori was installed. Only the end is ever read (diagnostics).
    if size > 1_000_000 {
      try? h.seek(toOffset: size - 300_000)
      if let tail = try? h.readToEnd() {
        try? h.truncate(atOffset: 0)
        try? h.write(contentsOf: tail.drop { $0 != 0x0A }.dropFirst())
      }
    }
    try? h.write(contentsOf: line)
    try? h.close()
  } else {
    try? line.write(to: url, options: .atomic)
  }
}
private let logLock = NSLock()
