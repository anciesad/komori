import AppKit
import Observation
import KomoriCore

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
  var isLive: Bool { !tabWithoutTiming && hasSession && !title.isEmpty && duration <= 0 }

  /// The Now Playing compact view stays while playing and for 2 s after a pause: the notch on a Mac is always in view,
  /// and a paused track hanging there gets in the way (Alex: 5 s on Dec 16, still "very long" on Dec 21).
  /// A click still opens the player for 5 minutes.
  static let pauseLinger: TimeInterval = 2
  var showsCompact: Bool { hasSession && (playing || Date().timeIntervalSince(lastPlayingAt) < Self.pauseLinger) }

  private var systemBrowser: MediaBrowser? {
    (systemFrame["bundle"] as? String).flatMap(MediaBrowser.init(rawValue:))
  }
  private var matchedTab: String? {
    guard let browser = systemBrowser, let title = systemFrame["title"] as? String else { return nil }
    return MediaBrowser.match(bundle: browser.id, title: title, tabs: players.compactMapValues { $0["title"] as? String })
  }
  var focusOnly = false
  @ObservationIgnored private var wasAwaitingControls = false
  private var waitingForControlsUntil: Date?
  var loadingPlayback: Bool { pendingTabID != nil || waitingForControlsUntil != nil }
  var needsAccessibility = false
  private func activeTab(in browser: MediaBrowser?) -> String? {
    MediaBrowser.focus(in: browser, candidates: players.keys.filter { players[$0]?["focused"] as? Bool == true })
  }
  private var focusedTab: String? { activeTab(in: MediaBrowser.owner(of: sources.selected)) }

  private var preferredTab: String? {
    let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier.flatMap(MediaBrowser.init(rawValue:))
    if let active = activeTab(in: front) { return active }
    if let systemBrowser { return activeTab(in: systemBrowser) }
    return focusedTab
  }
  var tabWithoutTiming = false
  private var useSystemTab: Bool {
    guard let id = sources.selected else { return false }
    return players[id]?["restricted"] as? Bool == true && matchedTab == id
  }
  var isBrowserTab: Bool { MediaBrowser.owner(of: sources.selected) != nil }
  var appName: String {
    if let name = BrowserPlayer.name(sources.selected) { return name }
    guard let id = bundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return "" }
    return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
  }

  /// Open the source that's playing: Spotify, a browser, Music… (bring the app forward with all its windows).
  func openSource() {
    if isBrowserTab {
      if let id = sources.selected { sources.select(id) }
      browserCommand("focus")
      return
    }
    guard let id = bundleID else { return }
    if let app = NSRunningApplication.runningApplications(withBundleIdentifier: id).first {
      app.unhide()
      app.activate(options: [.activateAllWindows])
    } else if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
      NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }
  }

  var appIcon: NSImage? {
    if let icon = BrowserPlayer.icon(sources.selected) { return icon }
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
  private var artCache: [String: NSImage] = [:]
  @ObservationIgnored private var artOrder: [String] = []
  /// After seeking, old frames still arrive with the previous position: their position is ignored.
  @ObservationIgnored private var seekUntil = Date.distantPast

  typealias Frame = [String: Any]
  private(set) var sources = PlayerSources()
  @ObservationIgnored private var systemFrame: Frame = [:]
  @ObservationIgnored private var players: [String: Frame] = [:]
  @ObservationIgnored private var observers: [NSObjectProtocol] = []
  @ObservationIgnored private let commands = DispatchQueue(label: "komori.player.commands")
  private static let notifications = [
    "com.spotify.client": "com.spotify.client.PlaybackStateChanged",
    "com.apple.Music": "com.apple.Music.playerInfo"
  ]

  @ObservationIgnored private var pausedSince: [String: Date] = [:]

  #if DEBUG
  private var previewing: Bool { CommandLine.arguments.contains("--preview-sources") }

  private func previewSources() {
    let tracks = [("com.spotify.client", "Warm Light"), ("com.apple.Safari", "City ambience"),
                  ("com.apple.Music", "Night Rain"), ("com.apple.podcasts", "Deep Work")]
    for (i, track) in tracks.enumerated() {
      let frame: Frame = ["type": "state", "bundle": track.0, "title": track.1,
                          "artist": "Komori · Preview", "duration": 240.0 + Double(i) * 60,
                          "elapsed": Double(38 + i * 15), "timestamp": Date().timeIntervalSince1970,
                          "rate": 1.0, "playing": true]
      players[track.0] = frame
      if i == 0 { systemFrame = frame }
    }
    sources.update(system: tracks[0].0, others: tracks.dropFirst().map { $0.0 })
    displaySelection()
  }
  #endif

  private func watchPlayers() {
    let center = DistributedNotificationCenter.default()
    for (id, name) in Self.notifications {
      observers.append(center.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] note in
        guard let self, let info = note.userInfo, let state = info["Player State"] as? String else { return }
        if state == "Stopped" {
          self.players[id] = nil
        } else if let name = info["Name"] as? String, !name.isEmpty {
          let old = self.players[id] ?? [:]
          let same = old["title"] as? String == name
          var frame: Frame = same ? old : [:]
          let now = Date().timeIntervalSince1970
          let start = old["timestamp"] as? Double ?? now
          let delta = old["playing"] as? Bool == true ? max(0, now - start) : 0
          frame["elapsed"] = (info["Playback Position"] as? NSNumber)?.doubleValue ?? (same ? (old["elapsed"] as? Double ?? 0) + delta : 0)
          frame["timestamp"] = now
          frame["type"] = "state"
          frame["bundle"] = id
          frame["title"] = name
          frame["artist"] = info["Artist"] as? String ?? ""
          frame["album"] = info["Album"] as? String ?? ""
          if let ms = info["Total Time"] as? NSNumber { frame["duration"] = ms.doubleValue / 1000 }
          frame["playing"] = state == "Playing"
          frame["rate"] = state == "Playing" ? 1.0 : 0.0
          self.players[id] = frame
        }
        self.refreshSources(changed: id)
      })
    }
    observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] note in
      guard let self, let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
            let id = app.bundleIdentifier, self.sources.ids.contains(id) || self.players[id] != nil else { return }
      self.players[id] = nil
      if self.systemFrame["bundle"] as? String == id { self.systemFrame = ["type": "state"] }
      self.refreshSources(changed: id)
    })
  }

  @ObservationIgnored private var tabArtwork = TabArtwork()
  @ObservationIgnored private var missingTabs: Set<String> = []
  @ObservationIgnored private var unmatchedSince: Date?

  @ObservationIgnored private var pendingPreviews = Set<String>()
  @ObservationIgnored private var retryPreview = [String:Date]()
  private let previewSession = URLSession(configuration: .ephemeral)
  private func loadPreview(_ video: String, fallback: Bool = false) {
    let host = fallback ? "img.youtube.com" : "i.ytimg.com"
    let key = "yt:" + video
    guard artCache[key] == nil, Date() >= (retryPreview[key] ?? .distantPast),
          let url = URL(string: "https://\(host)/vi/\(video)/mqdefault.jpg"),
          pendingPreviews.insert(key).inserted else { return }
    previewSession.dataTask(with: URLRequest(url: url, timeoutInterval: 8)) { data, response, error in
      DispatchQueue.main.async {
        self.pendingPreviews.remove(key)
        guard Prefs.shared.browserTabs, self.players.values.contains(where: { $0["videoID"] as? String == video }) else { return }
        guard (response as? HTTPURLResponse)?.statusCode == 200, let data, data.count < 2_000_000,
              let image = NSImage(data: data) else {
          komoriLog("Browser preview: host=\(host) error=\((error as NSError?)?.code ?? 0)")
          if !fallback { self.loadPreview(video, fallback: true); return }
          self.retryPreview[key] = Date().addingTimeInterval(90)
          komoriLog("Browser preview: failed status=\((response as? HTTPURLResponse)?.statusCode ?? 0)")
          return
        }
        komoriLog("Browser preview: loaded")
        self.retryPreview[key] = nil
        self.artCache[key] = image
        self.artOrder.removeAll { $0 == key }
        self.artOrder.append(key)
        if self.artOrder.count > 12 { self.artCache[self.artOrder.removeFirst()] = nil }
        if let id = self.sources.selected, self.players[id]?["videoID"] as? String == video {
          self.displaySelection()
        }
      }
    }.resume()
  }

  private func receiveSystem(_ frame: Frame) {
    guard frame["type"] as? String == "state" else { return }
    let id = frame["bundle"] as? String
    systemFrame = frame
    if systemBrowser != nil, let art = frame["artworkId"] as? String {
      let title = frame["title"] as? String ?? ""
      if tabArtwork.record(tab: matchedTab, title: title, art: art) {
        if frame["artwork"] != nil { cacheArt(frame) }
      } else {
        systemFrame["artworkId"] = nil
        systemFrame["artwork"] = nil
      }
    }
    if let id, Self.notifications[id] != nil { players[id] = frame }
    refreshSources(changed: id)
  }

  private func refreshSources(changed: String?) {
    let raw = systemFrame["bundle"] as? String
    let tabs = players.keys.filter { MediaBrowser.owner(of: $0) != nil }.sorted()
    let match = matchedTab
    if let match, let art = systemFrame["artworkId"] as? String {
      _ = tabArtwork.record(tab: match, title: systemFrame["title"] as? String ?? "", art: art)
    }
    // Keep the generic browser slot out of short metadata gaps. A different
    // site that stays unmatched can still appear as its own player.
    var system = raw
    let localTabs = tabs.filter { MediaBrowser.owner(of: $0) == systemBrowser }
    if !localTabs.isEmpty && match == nil {
      if unmatchedSince == nil { unmatchedSince = Date() }
      if Date().timeIntervalSince(unmatchedSince ?? Date()) < 3 {
        system = activeTab(in: systemBrowser) ?? localTabs.first
      }
    } else {
      unmatchedSince = nil
      system = match ?? raw
    }
    let oldIDs = sources.ids
    let hasTitle = !(systemFrame["title"] as? String ?? "").isEmpty
    for (id, frame) in players {
      if MediaBrowser.owner(of: id) != nil || frame["playing"] as? Bool == true { pausedSince[id] = nil }
      else if pausedSince[id] == nil { pausedSince[id] = Date() }
    }
    let hasPlayback = hasTitle || players.values.contains { $0["playing"] as? Bool == true }
    let other = players.keys.sorted().filter { id in
      guard id != system, let frame = players[id], !(frame["title"] as? String ?? "").isEmpty else { return false }
      return (MediaBrowser.owner(of: id) != nil && hasPlayback) || frame["playing"] as? Bool == true || (sources.ids.contains(id) && Date().timeIntervalSince(pausedSince[id] ?? .distantPast) < 300)
    }
    let previous = sources.selected
    sources.update(system: hasTitle ? system : nil, others: other,
                   browserTabs: Set(tabs + MediaBrowser.allCases.map(\.id)), focus: preferredTab)
    if oldIDs != sources.ids { onChange?() }
    if previous != sources.selected || (isBrowserTab && changed == raw) || (isBrowserTab && changed == MediaBrowser.owner(of: sources.selected)?.id) || changed == sources.selected || sources.selected == nil {
      displaySelection()
    } else if changed == system, systemFrame["artwork"] != nil { cacheArt(systemFrame) }
  }

  func sourceFrame(_ id: String) -> Frame? {
    if systemFrame["bundle"] as? String == id { return systemFrame }
    guard MediaBrowser.owner(of: id) != nil, var frame = players[id] else { return players[id] }
    if matchedTab == id, frame["restricted"] as? Bool == true {
      frame = systemFrame
    }
    if players[id]?["axControl"] as? Bool == true, let playing = players[id]?["playing"] as? Bool,
       matchedTab != id || prefersVideoButton(id) {
      frame["playing"] = playing
      frame["rate"] = playing ? 1.0 : 0.0
    }
    let title = players[id]?["title"] as? String ?? ""
    frame["artwork"] = nil
    if let video = players[id]?["videoID"] as? String {
      let key = "yt:" + video
      frame["artworkId"] = artCache[key] != nil ? key : tabArtwork.cover(tab: id, title: title)
    } else {
      frame["artworkId"] = tabArtwork.cover(tab: id, title: title)
    }
    return frame
  }

  func thumbnail(for id: String) -> NSImage? {
    guard MediaBrowser.owner(of: id) != nil, let key = sourceFrame(id)?["artworkId"] as? String else { return nil }
    return artCache[key]
  }

  func selectSource(_ id: String) {
    guard sources.ids.contains(id), id != sources.selected else { return }
    sources.select(id)
    displaySelection()
  }

  private func displaySelection() {
    let frame = sources.selected.flatMap(sourceFrame) ?? systemFrame
    if displayedID != sources.selected { pendingTabID = nil }
    if displayedID != sources.selected || bundleID != frame["bundle"] as? String {
      optimisticUntil = .distantPast
      seekUntil = .distantPast
      elapsed = 0
      elapsedStamp = Date()
      shuffle = false
      artwork = nil
      artworkID = nil
      staleArtID = nil
    }
    tabWithoutTiming = frame["restricted"] as? Bool == true
    focusOnly = tabWithoutTiming && frame["axControl"] as? Bool != true
    if isBrowserTab, let id = sources.selected {
      focusOnly = TabPlayback.requiresFocus(selected: id, focused: focusedTab,
        system: useSystemTab ? id : nil, hasButton: !focusOnly)
    }
    let awaitingControls = focusOnly && isBrowserTab && sources.selected == focusedTab
    needsAccessibility = awaitingControls && !AXIsProcessTrusted()
    if !awaitingControls || needsAccessibility {
      waitingForControlsUntil = nil
    } else if !wasAwaitingControls || displayedID != sources.selected {
      waitingForControlsUntil = Date().addingTimeInterval(5)
    }
    wasAwaitingControls = awaitingControls && !needsAccessibility
    displayedID = sources.selected
    apply(frame)
  }

  // Only fixed commands and numeric arguments are sent to a running native player.
  private func direct(_ command: String, to id: String) {
    guard Self.notifications[id] != nil else { return }
    let action: String
    switch command {
    case "toggle": action = "playpause"
    case "play", "pause": action = command
    case "next": action = "next track"
    case "prev": action = "previous track"
    case "shuffle 0", "shuffle 1":
      let key = id == "com.apple.Music" ? "shuffle enabled" : "shuffling"
      action = "set \(key) to \(command.hasSuffix("1") ? "true" : "false")"
    default:
      guard command.hasPrefix("seek "), let t = Double(command.dropFirst(5)), t.isFinite else { return }
      action = "set player position to \(max(0, t))"
    }
    let original = players[id]
    players[id]?["elapsed"] = position()
    players[id]?["timestamp"] = Date().timeIntervalSince1970
    players[id]?["playing"] = playing
    players[id]?["rate"] = rate
    players[id]?["shuffle"] = shuffle ? 3 : 1
    commands.async { [weak self] in
      guard !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty else { return }
      let task = Process()
      task.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
      task.arguments = ["-e", "with timeout of 5 seconds\ntell application id \"\(id)\" to \(action)\nend timeout"]
      task.standardOutput = FileHandle.nullDevice
      task.standardError = FileHandle.nullDevice
      do { try task.run(); task.waitUntilExit(); if task.terminationStatus == 0 { return } } catch {}
      DispatchQueue.main.async {
        guard let self, self.sources.selected == id, self.systemFrame["bundle"] as? String != id else { return }
        self.players[id] = original
        self.optimisticUntil = .distantPast
        self.seekUntil = .distantPast
        self.displaySelection()
        NSSound.beep()
      }
    }
  }

  // MARK: - Commands

  private var playbackRequest = 0
  private(set) var pendingTabID: String?
  private func prefersVideoButton(_ id: String) -> Bool {
    TabPlayback.usesVideoButton(selected: id, focused: focusedTab,
      videoID: players[id]?["videoID"] as? String,
      tabCount: players.keys.filter { MediaBrowser.owner(of: $0) == MediaBrowser.owner(of: id) }.count)
  }

  private func requestPlayback(_ desired: Bool) {
    guard let id = sources.selected, pendingTabID == nil else { return }
    playbackRequest += 1
    let request = playbackRequest
    pendingTabID = id
    let action = desired ? "play" : "pause"
    guard focusedTab == id else {
      pendingTabID = nil
      openSource()
      return
    }
    let direct = !useSystemTab || (prefersVideoButton(id) && players[id]?["axControl"] as? Bool == true)
    komoriLog("Browser playback: requested \(action) direct=\(direct)")
    if direct { browserCommand(action) } else { send(action) }
    // Finish as soon as a new frame confirms the command, including when
    // the browser hides its own controls during playback.
    for delay in [0.2, 0.5, 1.0, 1.8] {
      DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
        guard let self, self.playbackRequest == request, self.pendingTabID == id,
              self.sources.selected == id, !self.focusOnly, self.playing == desired else { return }
        self.pendingTabID = nil
        komoriLog("Browser playback: confirmed by updated frame")
      }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
      guard let self, self.playbackRequest == request, self.pendingTabID == id else { return }
      self.pendingTabID = nil
      guard self.sources.selected == id else { return }
      self.displaySelection()
      let confirmed = !self.focusOnly && self.playing == desired
      komoriLog("Browser playback: confirmed=\(confirmed)")
      if !confirmed { NSSound.beep() }
    }
  }

  func toggle() {
    guard !focusOnly else { if isBrowserTab { openSource() }; return }
    if isBrowserTab { requestPlayback(!playing); return }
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
    guard !isBrowserTab else { return }
    guard isLive else { return }
    let id = bundleID
    let t = title
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
      guard let self, self.bundleID == id, self.title == t, !self.playing || AudioLevels.shared.bands == nil else { return }
      komoriLog("live: didn't resume, sending play again")
      self.send("play")
      DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
        guard let self, self.bundleID == id, self.title == t, !self.playing || AudioLevels.shared.bands == nil else { return }
        komoriLog("live: still stopped, opening the tab")
        self.openSource()
      }
    }
  }

  func play() {
    guard !focusOnly else { if isBrowserTab { openSource() }; return }
    if isBrowserTab { requestPlayback(true); return }
    elapsed = position(); elapsedStamp = Date()
    playing = true
    rate = 1
    optimisticUntil = Date().addingTimeInterval(1.2)
    send("play")
    ensureLiveResumed()
  }

  func pause() {
    guard !focusOnly else { if isBrowserTab { openSource() }; return }
    if isBrowserTab { requestPlayback(false); return }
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
    guard !focusOnly else { return }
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
    if isBrowserTab && !useSystemTab { if !focusOnly { browserCommand(cmd) }; return }
    #if DEBUG
    if previewing, let id = bundleID {
      players[id]?["playing"] = playing
      players[id]?["elapsed"] = position()
      players[id]?["timestamp"] = Date().timeIntervalSince1970
      players[id]?["rate"] = rate
      if id == systemFrame["bundle"] as? String { systemFrame = players[id] ?? [:] }
      return
    }
    #endif
    if let id = bundleID, id != systemFrame["bundle"] as? String {
      direct(cmd, to: id)
      return
    }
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
    if let id, MediaBrowser(rawValue: id) != nil { return true }
    guard let id = id?.lowercased() else { return false }
    return ["chrome", "safari", "firefox", "arc", "edge", "brave", "opera", "vivaldi", "yandex", "orion", "browser", "zen"].contains { id.contains($0) }
  }

  func start() {
    #if DEBUG
    if previewing { previewSources(); return }
    #endif
    if observers.isEmpty { watchPlayers() }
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
    guard o["type"] as? String == "state" else { return }
    let newTitle = o["title"] as? String ?? ""
    let newBundle = o["bundle"] as? String
    let newPlaying = (o["playing"] as? Bool) ?? false
    let wasActive = systemFrame["playing"] as? Bool == true || Date().timeIntervalSince(lastPlayingAt) < 2
    let transitional = !title.isEmpty && wasActive && !newPlaying && (newTitle.isEmpty || newBundle != systemFrame["bundle"] as? String)
    if transitional {
      cacheArt(o)
      pending = o
      pendingWork?.cancel()
      let w = DispatchWorkItem { [weak self] in
        guard let self, let p = self.pending else { return }
        self.pending = nil
        self.receiveSystem(p)
      }
      pendingWork = w
      DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: w)
      return
    }
    if pending != nil {
      pendingWork?.cancel()
      pending = nil
    }
    receiveSystem(o)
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
    let verifiedCover = VideoPreview.matchesCover(inID, videoID: sources.selected.flatMap { players[$0]?["videoID"] as? String })
    let staleBrowserArt = !verifiedCover && titleChanged && Self.isBrowser(bundleID) && inID != nil && inID == artworkID
      && (artOwner[inID!] ?? "") != newTitle
    if staleBrowserArt {
      komoriLog("artwork: the browser left the previous video's image for \"\(newTitle)\", using the placeholder")
      artwork = nil
      staleArtID = artworkID
    } else if !verifiedCover, let sid = staleArtID, (o["artworkId"] as? String) == sid {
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
    } else if let id = o["artworkId"] as? String, (id != artworkID || artwork == nil), let img = artCache[id] {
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

  private(set) var failedBrowsers: Set<MediaBrowser> = []
  private(set) var limitedBrowsers: Set<MediaBrowser> = []
  @ObservationIgnored private var displayedID: String?
  @ObservationIgnored private var scanning: Set<MediaBrowser> = []
  @ObservationIgnored private var nextScan: [MediaBrowser:Date] = [:]
  @ObservationIgnored private var lastBrowserStatus: [MediaBrowser:String] = [:]
  @ObservationIgnored private var adapters: [MediaBrowser:BrowserPlayer] = [:]

  private func browserCommand(_ cmd: String) {
    guard let id = sources.selected, Prefs.shared.browserTabs,
          let browser = MediaBrowser.owner(of: id), let adapter = adapters[browser] else { return }
    let request = playbackRequest
    let video = players[id]?["videoID"] as? String
    let restricted = players[id]?["restricted"] as? Bool == true
    adapter.queue.async {
      _ = adapter.run(id: id, command: cmd, expectedVideo: video, restricted: restricted)
      if cmd == "pause" || cmd == "play" {
        Thread.sleep(forTimeInterval: 0.2)
        let check = adapter.run(id: id)
        DispatchQueue.main.async {
          guard request == self.playbackRequest, self.pendingTabID == id, self.sources.selected == id,
                let frame = check?[id], frame["restricted"] as? Bool != true || frame["axControl"] as? Bool == true,
                frame["playing"] as? Bool == (cmd == "play") else { return }
          self.players[id] = frame
          self.displaySelection()
          guard self.playing == (cmd == "play") else { return }
          self.pendingTabID = nil
          komoriLog("Browser playback: confirmed by button")
        }
      }
      DispatchQueue.main.async {
        self.nextScan[browser] = .distantPast
        guard cmd == "focus", self.sources.selected == id else { return }
        // Request fresh Now Playing data without toggling the previous video.
        for delay in [0.0, 0.45, 1.2] {
          DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            guard self.sources.selected == id else { return }
            try? self.stdin?.write(contentsOf: Data("refresh\n".utf8))
          }
        }
      }
    }
  }

  private var lastControlSeen: [String: Date] = [:]
  private func updateTabs(_ frames: [String: Frame], in browser: MediaBrowser, immediate: Bool = false) {
    let old = players.keys.filter { MediaBrowser.owner(of: $0) == browser }
    let missing = Set(old).subtracting(frames.keys)
    let removed = immediate ? missing : missing.intersection(missingTabs)
    for id in removed { players[id] = nil; pausedSince[id] = nil; lastControlSeen[id] = nil }
    missingTabs.subtract(old)
    missingTabs.formUnion(missing.subtracting(removed))
    tabArtwork.retain(Set(players.keys).union(frames.keys))
    for (id, var frame) in frames {
      if frame["axControl"] as? Bool == true {
        lastControlSeen[id] = Date()
      } else if frame["focused"] as? Bool == true, let previous = players[id],
                previous["focused"] as? Bool == true,
                previous["videoID"] as? String == frame["videoID"] as? String,
                previous["title"] as? String == frame["title"] as? String,
                Date().timeIntervalSince(lastControlSeen[id] ?? .distantPast) < 5 {
        // Keep a transiently hidden player stable. An action still re-checks
        // focus and the live button, never pressing a cached control blindly.
        frame["axControl"] = previous["axControl"]
        frame["playing"] = previous["playing"]
      } else { lastControlSeen[id] = nil }
      players[id] = frame
      if let video = frame["videoID"] as? String, artOrder.count < 12 || sources.selected == id || frames.count <= 6 {
        loadPreview(video)
      }
    }
    if !old.isEmpty || !frames.isEmpty {
      refreshSources(changed: browser.id)
    }
  }

  private func pollBrowsers() {
    let enabled = Prefs.shared.browserTabs
    if !enabled && adapters.isEmpty { return }
    let running = enabled ? Set(NSWorkspace.shared.runningApplications.compactMap {
      $0.bundleIdentifier.flatMap(MediaBrowser.init(rawValue:))
    }).intersection(MediaBrowser.installed) : []
    for browser in Set(adapters.keys).subtracting(running) {
      adapters[browser] = nil
      lastBrowserStatus[browser] = nil
      nextScan[browser] = nil
      scanning.remove(browser)
      failedBrowsers.remove(browser)
      limitedBrowsers.remove(browser)
      updateTabs([:], in: browser, immediate: true)
    }
    if !retryPreview.isEmpty { retryPreview = retryPreview.filter { $0.value > Date() } }
    for browser in running where !scanning.contains(browser) && Date() >= (nextScan[browser] ?? .distantPast) {
      let adapter = adapters[browser] ?? BrowserPlayer(browser)
      adapters[browser] = adapter
      scanning.insert(browser)
      adapter.queue.async {
        // Existing installs must not trigger a series of Automation prompts.
        let allowed = Permissions.automation(browser.id, prompt: false) == .granted
        let frames = allowed ? adapter.run() : [:]
        DispatchQueue.main.async {
          guard self.adapters[browser] === adapter else { return }
          self.scanning.remove(browser)
          guard Prefs.shared.browserTabs else { return }
          let failed = frames == nil
          let limited = frames?.values.contains { $0["restricted"] as? Bool == true } == true
          if failed != self.failedBrowsers.contains(browser) {
            if failed { self.failedBrowsers.insert(browser) } else { self.failedBrowsers.remove(browser) }
          }
          if limited != self.limitedBrowsers.contains(browser) {
            if limited { self.limitedBrowsers.insert(browser) } else { self.limitedBrowsers.remove(browser) }
          }
          let status = "allowed=\(allowed) tabs=\(frames?.count ?? -1) limited=\(limited)"
          if self.lastBrowserStatus[browser] != status {
            self.lastBrowserStatus[browser] = status
            komoriLog("browser \(browser.id): \(status)")
          }
          self.updateTabs(frames ?? [:], in: browser, immediate: !allowed)
          self.nextScan[browser] = Date().addingTimeInterval(!allowed || failed ? 3 : frames?.isEmpty == true ? 2 : 1)
        }
      }
    }
  }

  func tick() {
    if let deadline = waitingForControlsUntil, Date() >= deadline { waitingForControlsUntil = nil }
    pollBrowsers()
    let expired = pausedSince.filter { Date().timeIntervalSince($0.value) >= 300 && $0.key != systemFrame["bundle"] as? String }
    for id in expired.keys {
      players[id] = nil
      pausedSince[id] = nil
      refreshSources(changed: id)
    }
    let since = Date().timeIntervalSince(lastPlayingAt)
    if !playing && hasSession && since > Self.pauseLinger && since < Self.pauseLinger + 3 {
      onChange?()
    }
  }
}
