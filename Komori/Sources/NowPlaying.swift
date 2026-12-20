import AppKit
import Observation

/// «Сейчас играет» из системы (MediaRemote) через perl-мост.
/// Работает с любым плеером, который отдаёт данные в Пункт управления: Spotify, Музыка, Яндекс Музыка, браузеры.
@Observable
final class NowPlaying {
  static let shared = NowPlaying()

  var title = ""
  var artist = ""
  var album = ""
  var duration: Double = 0
  /// Момент паузы — от него считаем 5 с до ухода компакта (раньше брали время последнего события, и компакт пропадал сразу).
  var playing = false { didSet { if oldValue && !playing { lastPlayingAt = Date() } } }
  var bundleID: String?
  var artwork: NSImage?
  var artworkID: String?
  var shuffle = false
  /// Время, к которому привязано elapsed: позиция = elapsed + (сейчас − timestamp), пока играет.
  var elapsed: Double = 0
  var elapsedStamp = Date()
  /// Скорость, с которой идёт позиция (из MediaRemote). Браузер сначала шлёт «играет, rate 0» со старой меткой
  /// времени — если её экстраполировать, полоса прыгает вперёд на десятки секунд.
  var rate: Double = 1
  /// Когда музыка последний раз играла (для автоскрытия compact на долгой паузе).
  /// Переживает перезапуск Komori: правило «пауза меньше 5 минут — открыть плеер».
  var lastPlayingAt = UserDefaults.standard.object(forKey: "lastPlayingAt") as? Date ?? .distantPast {
    didSet { if lastPlayingAt.timeIntervalSince(oldValue) > 5 { UserDefaults.standard.set(lastPlayingAt, forKey: "lastPlayingAt") } }
  }
  /// Мост не поднялся: показываем «нет доступа».
  var bridgeFailed = false

  var hasSession: Bool { !title.isEmpty }

  /// Эфир: длительности нет (Twitch) или она бесконечная. Тогда вместо полосы — «LIVE», мотать нечего.
  /// Если источник отдаёт окно перемотки (YouTube-эфир с DVR приходит с конечной длительностью) — полоса остаётся.
  var isLive: Bool { hasSession && !title.isEmpty && duration <= 0 }

  /// Compact «Сейчас играет» держится, пока играет, и 5 с после паузы (Alex, 16.12): чёлка на Маке
  /// всегда на виду, долго висящий трек на паузе мешает. Плеер по клику всё так же откроется 5 минут.
  static let pauseLinger: TimeInterval = 5
  var showsCompact: Bool { hasSession && (playing || Date().timeIntervalSince(lastPlayingAt) < Self.pauseLinger) }

  var appName: String {
    guard let id = bundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return "" }
    return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
  }

  /// Открыть то, откуда играет: Spotify, браузер, Музыку… (вывести приложение вперёд со всеми окнами).
  func openSource() {
    guard let id = bundleID else { return }
    if let app = NSRunningApplication.runningApplications(withBundleIdentifier: id).first {
      app.unhide()
      app.activate(options: [.activateAllWindows])
    } else if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
      NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }
  }

  var appIcon: NSImage? {
    guard let id = bundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
    return NSWorkspace.shared.icon(forFile: url.path)
  }

  func position(at date: Date = Date()) -> Double {
    let p = playing ? elapsed + max(0, date.timeIntervalSince(elapsedStamp)) * rate : elapsed
    return max(0, min(duration > 0 ? duration : p, p))
  }

  /// Вызывается при смене «нужен ли compact» — остров анимирует это своей пружиной.
  @ObservationIgnored var onChange: (() -> Void)?

  @ObservationIgnored private var process: Process?
  @ObservationIgnored private var stdin: FileHandle?
  @ObservationIgnored private var buffer = Data()
  @ObservationIgnored private var optimisticUntil = Date.distantPast
  @ObservationIgnored private var artCache: [String: NSImage] = [:]
  @ObservationIgnored private var artOrder: [String] = []
  /// После перемотки старые кадры ещё приходят с прежней позицией — их позицию не берём.
  @ObservationIgnored private var seekUntil = Date.distantPast

  // MARK: - Команды

  func toggle() {
    elapsed = position(); elapsedStamp = Date()
    playing.toggle()
    rate = playing ? 1 : 0
    if playing { lastPlayingAt = Date() }
    optimisticUntil = Date().addingTimeInterval(1.2)
    send("toggle")
    if playing { ensureLiveResumed() }
  }

  /// Эфир после паузы часто не продолжает играть по команде: плеер сайта (Twitch и др.) отпускает поток.
  /// Через 1,5 с проверяем: не заиграло — шлём play ещё раз; через 3 с всё ещё нет — выводим вкладку вперёд,
  /// где плеер сам подхватывает эфир (и человек видит, что нажать).
  private func ensureLiveResumed() {
    guard isLive else { return }
    let t = title
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
      guard let self, self.title == t, !self.playing || AudioLevels.shared.bands == nil else { return }
      komoriLog("эфир: не продолжился, повторяю play")
      self.send("play")
      DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
        guard let self, self.title == t, !self.playing || AudioLevels.shared.bands == nil else { return }
        komoriLog("эфир: всё ещё стоит, открываю вкладку")
        self.openSource()
      }
    }
  }

  func play() {
    elapsed = position(); elapsedStamp = Date()
    playing = true
    rate = 1
    optimisticUntil = Date().addingTimeInterval(1.2)
    send("play")
    ensureLiveResumed()
  }

  func pause() {
    guard playing else { return }
    elapsed = position(); elapsedStamp = Date()
    playing = false
    rate = 0
    optimisticUntil = Date().addingTimeInterval(1.2)
    send("pause")
  }

  func next() { send("next") }
  func prev() { send("prev") }

  func seek(to t: Double) {
    elapsed = t
    elapsedStamp = Date()
    optimisticUntil = Date().addingTimeInterval(1.2)
    seekUntil = Date().addingTimeInterval(1.2)
    send("seek \(t)")
  }

  func setShuffle(_ on: Bool) {
    shuffle = on
    send("shuffle \(on ? 1 : 0)")
  }

  private func send(_ cmd: String) {
    stdin?.write((cmd + "\n").data(using: .utf8)!)
  }

  // MARK: - Мост

  @ObservationIgnored private var staleArtID: String?
  /// Для какого названия картинка пришла впервые.
  @ObservationIgnored private var artOwner: [String: String] = [:]

  /// Что играет — для подписи «до конца трека / видео / стрима» (Alex, 17.12).
  enum Kind { case track, video, stream }
  var kind: Kind {
    if isLive { return .stream }
    let id = bundleID?.lowercased() ?? ""
    let videoApps = ["com.apple.tv", "com.apple.quicktimeplayerx", "com.colliderli.iina", "org.videolan.vlc", "com.firecore.infuse", "com.netflix", "tv.twitch", "com.google.youtube"]
    if videoApps.contains(where: { id.hasPrefix($0) }) { return .video }
    // В браузере почти всегда видео (YouTube и т. п.); музыкальные сайты — исключение.
    if Self.isBrowser(bundleID) {
      let t = (title + " " + artist).lowercased()
      if ["youtube music", "soundcloud", "bandcamp", "яндекс музыка", "yandex music", "vk музыка"].contains(where: { t.contains($0) }) { return .track }
      return .video
    }
    return .track
  }

  static func isBrowser(_ id: String?) -> Bool {
    guard let id = id?.lowercased() else { return false }
    return ["chrome", "safari", "firefox", "arc", "edge", "brave", "opera", "vivaldi", "yandex", "orion", "browser", "zen"].contains { id.contains($0) }
  }

  func start() {
    // Раз в полсекунды: не пора ли убрать компакт после паузы.
    Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.tick() }
    guard process == nil else { return }
    guard let script = Res.url("bridge.pl"), let lib = Res.url("libKomoriMediaBridge.dylib") else {
      NSLog("Komori: нет bridge.pl или libKomoriMediaBridge.dylib")
      bridgeFailed = true
      return
    }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
    p.arguments = [script.path, lib.path]
    let out = Pipe(), inp = Pipe()
    p.standardOutput = out
    p.standardInput = inp
    p.standardError = FileHandle.nullDevice
    out.fileHandleForReading.readabilityHandler = { [weak self] h in
      let data = h.availableData
      guard !data.isEmpty else { return }
      DispatchQueue.main.async { self?.consume(data) }
    }
    p.terminationHandler = { [weak self] _ in
      DispatchQueue.main.async {
        self?.process = nil
        self?.stdin = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self?.start() }
      }
    }
    do {
      try p.run()
      process = p
      stdin = inp.fileHandleForWriting
    } catch {
      NSLog("Komori: не запустился мост: \(error)")
      bridgeFailed = true
    }
  }

  func stop() {
    process?.terminationHandler = nil
    process?.terminate()
  }

  private func consume(_ data: Data) {
    buffer.append(data)
    while let nl = buffer.firstIndex(of: 0x0A) {
      let line = buffer.subdata(in: buffer.startIndex..<nl)
      buffer.removeSubrange(buffer.startIndex...nl)
      guard let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { continue }
      gate(obj)
    }
  }

  // MARK: - Переходные кадры

  @ObservationIgnored private var pending: [String: Any]?
  @ObservationIgnored private var pendingWork: DispatchWorkItem?

  /// При переключении стрима/вкладки браузер на миг отпускает «сейчас играет», и macOS подсовывает
  /// прошлый источник (трек Spotify на паузе), потом пустой кадр, потом новый эфир. Такие кадры держим
  /// 1,5 с: пришло новое «играет» — старые выбрасываем, не пришло — значит смена настоящая, применяем.
  private func gate(_ o: [String: Any]) {
    let newTitle = o["title"] as? String ?? ""
    let newBundle = o["bundle"] as? String
    let newPlaying = (o["playing"] as? Bool) ?? false
    let wasActive = playing || Date().timeIntervalSince(lastPlayingAt) < 2
    let transitional = !title.isEmpty && wasActive && !newPlaying && (newTitle.isEmpty || newBundle != bundleID)
    if transitional {
      cacheArt(o)
      pending = o
      pendingWork?.cancel()
      let w = DispatchWorkItem { [weak self] in
        guard let self, let p = self.pending else { return }
        self.pending = nil
        self.apply(p)
      }
      pendingWork = w
      DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: w)
      return
    }
    if pending != nil {
      pendingWork?.cancel()
      pending = nil
    }
    apply(o)
  }

  /// Картинку из придержанного кадра всё равно запоминаем: мост второй раз её может не прислать.
  private func cacheArt(_ o: [String: Any]) {
    guard let id = o["artworkId"] as? String, let b64 = o["artwork"] as? String,
          let d = Data(base64Encoded: b64), let img = NSImage(data: d) else { return }
    artCache[id] = Self.tidyArtwork(img)
    artOwner[id] = o["title"] as? String ?? ""
    artOrder.removeAll { $0 == id }; artOrder.append(id)
    if artOrder.count > 12 { artCache[artOrder.removeFirst()] = nil }
  }

  /// Аватар канала Twitch приходит кругом с жёлтым кольцом «в эфире» и значком play внизу.
  /// Узнаём кольцо (одинаковый насыщенный цвет по окружности, тёмные углы) и берём середину круга.
  static func tidyArtwork(_ img: NSImage) -> NSImage {
    guard let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return img }
    let w = cg.width, h = cg.height
    guard w == h, w >= 48 else { return img }
    let n = 64
    guard let ctx = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
          let buf = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return img }
    ctx.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))
    func px(_ x: Double, _ y: Double) -> (Double, Double, Double) {
      let i = (min(n - 1, max(0, Int(y * Double(n)))) * n + min(n - 1, max(0, Int(x * Double(n))))) * 4
      return (Double(buf[i]) / 255, Double(buf[i + 1]) / 255, Double(buf[i + 2]) / 255)
    }
    // Кольцо ищем на нескольких радиусах (у разных размеров аватара оно чуть смещено).
    var found = false
    for r in stride(from: 0.44, through: 0.485, by: 0.015) where !found {
      var cs: [(Double, Double, Double)] = []
      for k in 0..<24 {
        let a = Double(k) / 24 * 2 * .pi
        cs.append(px(0.5 + r * cos(a), 0.5 + r * sin(a)))
      }
      let m = cs.reduce((0.0, 0.0, 0.0)) { ($0.0 + $1.0 / 24, $0.1 + $1.1 / 24, $0.2 + $1.2 / 24) }
      let dev = cs.map { abs($0.0 - m.0) + abs($0.1 - m.1) + abs($0.2 - m.2) }.max() ?? 1
      let sat = max(m.0, m.1, m.2) - min(m.0, m.1, m.2)
      let corners = [px(0.02, 0.02), px(0.98, 0.02), px(0.02, 0.98), px(0.98, 0.98)]
      let cornerDiff = corners.map { abs($0.0 - m.0) + abs($0.1 - m.1) + abs($0.2 - m.2) }.min() ?? 0
      if dev < 0.35 && sat > 0.3 && cornerDiff > 0.5 { found = true }
    }
    guard found else { return img }
    // Квадрат внутри круга (без кольца и значка play внизу).
    let side = Int(Double(w) * 0.6)
    let o = (w - side) / 2
    guard let crop = cg.cropping(to: CGRect(x: o, y: o - Int(Double(w) * 0.03), width: side, height: side)) else { return img }
    komoriLog("обложка: аватар Twitch с кольцом — беру середину")
    return NSImage(cgImage: crop, size: NSSize(width: side, height: side))
  }

  private func apply(_ o: [String: Any]) {
    guard o["type"] as? String == "state" else { return }
    let wasCompact = showsCompact
    let newTitle = o["title"] as? String ?? ""
    let titleChanged = newTitle != title || (o["artist"] as? String ?? "") != artist
    title = newTitle
    artist = o["artist"] as? String ?? ""
    album = o["album"] as? String ?? ""
    duration = o["duration"] as? Double ?? 0
    bundleID = o["bundle"] as? String
    if let s = o["shuffle"] as? Int { shuffle = s > 1 }
    let isPlaying = (o["playing"] as? Bool) ?? false
    let r = o["rate"] as? Double ?? (isPlaying ? 1 : 0)
    // Браузер шлёт переходные кадры: «играет, rate 0» или «пауза, rate 1» — с позицией и меткой времени
    // от прошлого события (бывает, минутной давности). Такой кадр позицию не трогает: держим свою.
    let settled = isPlaying == (r > 0)
    // После нажатия на кнопку 1,2 с верим своему состоянию, но позицию из согласного с ним кадра берём сразу —
    // иначе полоса уезжала от видео, и пауза вставала не там.
    let optimistic = Date() < optimisticUntil
    if !optimistic || isPlaying == playing {
      if settled, Date() > seekUntil, let e = o["elapsed"] as? Double {
        elapsed = e
        if let ts = o["timestamp"] as? Double, r > 0 { elapsedStamp = Date(timeIntervalSince1970: ts) } else { elapsedStamp = Date() }
        rate = isPlaying ? r : 0
      } else if isPlaying != playing {
        elapsed = position(); elapsedStamp = Date()
        rate = isPlaying ? 1 : 0
      }
      playing = isPlaying
    }
    if playing { lastPlayingAt = Date() }
    // Браузер при смене вкладки/видео бывает отдаёт картинку прошлого видео под новым названием
    // (Twitch после YouTube). Та же картинка у нового названия из браузера — считаем устаревшей.
    // Устаревшая — если эта картинка пришла впервые у другого названия (вернулись на тот же стрим — не устаревшая).
    let inID = o["artworkId"] as? String
    let staleBrowserArt = titleChanged && Self.isBrowser(bundleID) && inID != nil && inID == artworkID
      && (artOwner[inID!] ?? "") != newTitle
    if staleBrowserArt {
      komoriLog("обложка: браузер оставил картинку прошлого видео для «\(newTitle)» — заглушка")
      artwork = nil
      staleArtID = artworkID
    } else if let sid = staleArtID, (o["artworkId"] as? String) == sid {
      // Всё ещё та же устаревшая картинка — держим заглушку.
    } else if let id = inID, id == artworkID, artwork != nil {
      // Та же картинка пришла снова (Spotify/браузер шлют её после перемотки) — не трогаем:
      // новый экземпляр NSImage перерисовывал обложку с анимацией, и она мигала.
    } else if let b64 = o["artwork"] as? String, let d = Data(base64Encoded: b64), let raw = NSImage(data: d) {
      let img = Self.tidyArtwork(raw)
      staleArtID = nil
      artwork = img
      artworkID = o["artworkId"] as? String
      if let id = artworkID, artOwner[id] == nil { artOwner[id] = newTitle }
      komoriLog("обложка: пришла \(artworkID ?? "-") для «\(newTitle)»")
      if let id = artworkID { artCache[id] = img; artOrder.removeAll { $0 == id }; artOrder.append(id) }
      if artOrder.count > 12 { artCache[artOrder.removeFirst()] = nil }
    } else if let id = o["artworkId"] as? String, id != artworkID, let img = artCache[id] {
      staleArtID = nil
      // Картинку с этим id уже видели — берём из памяти, мост второй раз её может не прислать.
      artwork = img
      artworkID = id
    } else {
      // Картинка от прошлого трека не должна оставаться на новом: пока новая не пришла — заглушка.
      let newID = o["artworkId"] as? String
      if newID != artworkID || (titleChanged && newID == nil) || newTitle.isEmpty {
        komoriLog("обложка: заглушка, id \(artworkID ?? "-") → \(newID ?? "-") для «\(newTitle)»")
        artwork = nil
        artworkID = newID
      }
    }
    if wasCompact != showsCompact { onChange?() }
  }

  /// Раз в несколько секунд проверяем, не пора ли спрятать compact после долгой паузы.
  func tick() {
    let since = Date().timeIntervalSince(lastPlayingAt)
    if !playing && hasSession && since > Self.pauseLinger && since < Self.pauseLinger + 3 {
      onChange?()
    }
  }
}
