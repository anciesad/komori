import AppKit
import Observation

/// Now Playing from the system (MediaRemote) through the perl bridge.
/// Works with any player that reports to Control Centre: Spotify, Music, Yandex Music, browsers.
@Observable
final class NowPlaying {
  static let shared = NowPlaying()

  var title = ""
  var artist = ""
  var album = ""
  var duration: Double = 0
  /// The moment of pausing: the 5 s before the compact view leaves count from it (it used to take the last event time, and the compact view vanished at once).
  var playing = false { didSet { if oldValue && !playing { lastPlayingAt = Date() } } }
  var bundleID: String?
  var artwork: NSImage?
  var artworkID: String?
  var shuffle = false
  /// The time elapsed is anchored to: position = elapsed + (now − timestamp) while playing.
  var elapsed: Double = 0
  var elapsedStamp = Date()
  /// The rate at which the position advances (from MediaRemote). A browser first sends "playing, rate 0" with an old
  /// timestamp; extrapolating it makes the bar jump ahead by tens of seconds.
  var rate: Double = 1
  /// When music last played (for auto-hiding the compact view on a long pause).
  /// Survives a Komori restart: the "paused less than 5 minutes → open the player" rule.
  var lastPlayingAt = UserDefaults.standard.object(forKey: "lastPlayingAt") as? Date ?? .distantPast {
    didSet { if lastPlayingAt.timeIntervalSince(oldValue) > 5 { UserDefaults.standard.set(lastPlayingAt, forKey: "lastPlayingAt") } }
  }
  /// The bridge didn't start: show "no access".
  var bridgeFailed = false

  var hasSession: Bool { !title.isEmpty }

  /// Live: no duration (Twitch) or an infinite one. Then "LIVE" replaces the progress bar; nothing to seek.
  /// If the source provides a seek window (a YouTube stream with DVR comes with a finite duration), the bar stays.
  var isLive: Bool { hasSession && !title.isEmpty && duration <= 0 }

  /// The Now Playing compact view stays while playing and for 2 s after a pause: the notch on a Mac is always in view,
  /// and a paused track hanging there gets in the way (Alex: 5 s on Dec 16, still "very long" on Dec 21).
  /// A click still opens the player for 5 minutes.
  static let pauseLinger: TimeInterval = 2
  var showsCompact: Bool { hasSession && (playing || Date().timeIntervalSince(lastPlayingAt) < Self.pauseLinger) }

  var appName: String {
    guard let id = bundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return "" }
    return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
  }

  /// Open the source that's playing: Spotify, a browser, Music… (bring the app forward with all its windows).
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

  /// Called when "is a compact view needed" changes; the island animates it with its spring.
  @ObservationIgnored var onChange: (() -> Void)?

  @ObservationIgnored private var process: Process?
  @ObservationIgnored private var stdin: FileHandle?
  @ObservationIgnored private var lingerTimer: Timer?
  @ObservationIgnored private var buffer = Data()
  @ObservationIgnored private var optimisticUntil = Date.distantPast
  @ObservationIgnored private var artCache: [String: NSImage] = [:]
  @ObservationIgnored private var artOrder: [String] = []
  /// After seeking, old frames still arrive with the previous position: their position is ignored.
  @ObservationIgnored private var seekUntil = Date.distantPast

  // MARK: - Commands

  func toggle() {
    elapsed = position(); elapsedStamp = Date()
    playing.toggle()
    rate = playing ? 1 : 0
    if playing { lastPlayingAt = Date() }
    optimisticUntil = Date().addingTimeInterval(1.2)
    send("toggle")
    if playing { ensureLiveResumed() }
  }

  /// After a pause a live stream often doesn't resume on command: the site's player (Twitch etc.) releases the stream.
  /// After 1.5 s check: if it isn't playing, send play again; if still not after 3 s, bring the tab forward,
  /// where the player picks up the stream by itself (and the user sees what to press).
  private func ensureLiveResumed() {
    guard isLive else { return }
    let t = title
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
      guard let self, self.title == t, !self.playing || AudioLevels.shared.bands == nil else { return }
      komoriLog("live: didn't resume, sending play again")
      self.send("play")
      DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
        guard let self, self.title == t, !self.playing || AudioLevels.shared.bands == nil else { return }
        komoriLog("live: still stopped, opening the tab")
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
    // The bridge may have just died: a failed write is not a reason to crash, it restarts in 2 s.
    try? stdin?.write(contentsOf: Data((cmd + "\n").utf8))
  }

  // MARK: - Bridge

  @ObservationIgnored private var staleArtID: String?
  /// Which title the image first arrived for.
  @ObservationIgnored private var artOwner: [String: String] = [:]

  /// What's playing, for the "end of track / video / stream" label (Alex, Dec 17).
  enum Kind { case track, video, stream }
  var kind: Kind {
    if isLive { return .stream }
    let id = bundleID?.lowercased() ?? ""
    let videoApps = ["com.apple.tv", "com.apple.quicktimeplayerx", "com.colliderli.iina", "org.videolan.vlc", "com.firecore.infuse", "com.netflix", "tv.twitch", "com.google.youtube"]
    if videoApps.contains(where: { id.hasPrefix($0) }) { return .video }
    // In a browser it's almost always video (YouTube etc.); music sites are the exception.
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
    // Every half second: is it time to remove the compact view after a pause.
    // start() runs again whenever the bridge restarts, so the timer is made only once.
    if lingerTimer == nil {
      lingerTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.tick() }
    }
    guard process == nil else { return }
    guard let script = Res.url("bridge.pl"), let lib = Res.url("libKomoriMediaBridge.dylib") else {
      NSLog("Komori: bridge.pl or libKomoriMediaBridge.dylib is missing")
      bridgeFailed = true
      return
    }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
    p.arguments = [script.path, lib.path]
    let out = Pipe(), inp = Pipe()
    p.standardOutput = out
    p.standardInput = inp
    // The bridge can quit between two commands: writing to it then is an error here, not a signal that ends Komori.
    _ = fcntl(inp.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
    p.standardError = FileHandle.nullDevice
    out.fileHandleForReading.readabilityHandler = { [weak self] h in
      let data = h.availableData
      guard !data.isEmpty else { h.readabilityHandler = nil; return }
      DispatchQueue.main.async { self?.consume(data) }
    }
    p.terminationHandler = { [weak self] _ in
      DispatchQueue.main.async {
        self?.process = nil
        self?.stdin = nil
        // A line cut off by the bridge's end must not stick to the first line of the next one.
        self?.buffer = Data()
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self?.start() }
      }
    }
    do {
      try p.run()
      process = p
      stdin = inp.fileHandleForWriting
      bridgeFailed = false
    } catch {
      NSLog("Komori: the bridge didn't start: \(error)")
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

  // MARK: - Transitional frames

  @ObservationIgnored private var pending: [String: Any]?
  @ObservationIgnored private var pendingWork: DispatchWorkItem?

  /// When switching a stream/tab, the browser briefly releases Now Playing and macOS substitutes
  /// the previous source (a paused Spotify track), then an empty frame, then the new stream. Such frames are held
  /// for 1.5 s: if a new "playing" arrives, the old ones are dropped; if not, the change is real and is applied.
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

  /// Still remember the image from a held frame: the bridge may not send it a second time.
  private func cacheArt(_ o: [String: Any]) {
    guard let id = o["artworkId"] as? String, let b64 = o["artwork"] as? String,
          let d = Data(base64Encoded: b64), let img = NSImage(data: d) else { return }
    artCache[id] = Self.tidyArtwork(img)
    artOwner[id] = o["title"] as? String ?? ""
    artOrder.removeAll { $0 == id }; artOrder.append(id)
    if artOrder.count > 12 { artCache[artOrder.removeFirst()] = nil }
  }

  /// A Twitch channel avatar comes as a circle with a yellow "live" ring and a play badge at the bottom.
  /// Detect the ring (the same saturated colour around the circle, dark corners) and take the middle of the circle.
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
    // Look for the ring at several radii (it's slightly offset for different avatar sizes).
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
    // Square inside the circle (without the ring and the play badge at the bottom).
    let side = Int(Double(w) * 0.6)
    let o = (w - side) / 2
    guard let crop = cg.cropping(to: CGRect(x: o, y: o - Int(Double(w) * 0.03), width: side, height: side)) else { return img }
    komoriLog("artwork: Twitch avatar with a ring, taking the middle")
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
    // The browser sends transitional frames: "playing, rate 0" or "paused, rate 1" with the position and timestamp
    // of a previous event (sometimes a minute old). Such a frame doesn't touch the position: we keep our own.
    let settled = isPlaying == (r > 0)
    // For 1.2 s after a button press we trust our own state, but take the position from a frame that agrees with it right away,
    // otherwise the bar drifted away from the video and the pause landed in the wrong place.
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
    // When switching tabs/videos the browser sometimes gives the previous video's image under the new title
    // (Twitch after YouTube). The same image under a new title from the browser is considered stale.
    // It's stale if this image first arrived under a different title (going back to the same stream is not stale).
    let inID = o["artworkId"] as? String
    let staleBrowserArt = titleChanged && Self.isBrowser(bundleID) && inID != nil && inID == artworkID
      && (artOwner[inID!] ?? "") != newTitle
    if staleBrowserArt {
      komoriLog("artwork: the browser left the previous video's image for \"\(newTitle)\", using the placeholder")
      artwork = nil
      staleArtID = artworkID
    } else if let sid = staleArtID, (o["artworkId"] as? String) == sid {
      // Still the same stale image: keep the placeholder.
    } else if let id = inID, id == artworkID, artwork != nil {
      // The same image arrived again (Spotify/browsers resend it after seeking): leave it alone:
      // a new NSImage instance redrew the artwork with an animation and it flickered.
    } else if let b64 = o["artwork"] as? String, let d = Data(base64Encoded: b64), let raw = NSImage(data: d) {
      let img = Self.tidyArtwork(raw)
      staleArtID = nil
      artwork = img
      artworkID = o["artworkId"] as? String
      if let id = artworkID, artOwner[id] == nil { artOwner[id] = newTitle }
      komoriLog("artwork: arrived \(artworkID ?? "-") for \"\(newTitle)\"")
      if let id = artworkID { artCache[id] = img; artOrder.removeAll { $0 == id }; artOrder.append(id) }
      if artOrder.count > 12 { artCache[artOrder.removeFirst()] = nil }
    } else if let id = o["artworkId"] as? String, id != artworkID, let img = artCache[id] {
      staleArtID = nil
      // We've already seen an image with this id: take it from memory, the bridge may not send it a second time.
      artwork = img
      artworkID = id
    } else {
      // The previous track's image must not stay on the new one: until the new one arrives, show the placeholder.
      let newID = o["artworkId"] as? String
      if newID != artworkID || (titleChanged && newID == nil) || newTitle.isEmpty {
        komoriLog("artwork: placeholder, id \(artworkID ?? "-") → \(newID ?? "-") for \"\(newTitle)\"")
        artwork = nil
        artworkID = newID
      }
    }
    if wasCompact != showsCompact { onChange?() }
  }

  /// Every few seconds, check whether it's time to hide the compact view after a long pause.
  func tick() {
    let since = Date().timeIntervalSince(lastPlayingAt)
    if !playing && hasSession && since > Self.pauseLinger && since < Self.pauseLinger + 3 {
      onChange?()
    }
  }
}
