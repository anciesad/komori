import KomoriCore
import AppKit

extension MediaBrowser {
  static let installed = allCases.filter { browser in
    guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: browser.id),
          Bundle(url: url)?.object(forInfoDictionaryKey: "OSAScriptingDefinition") != nil else { return false }
    // Ignore Chromium runtimes embedded in IDEs and automated test tools.
    return !url.pathComponents.contains { $0.hasPrefix(".") } && !url.path.contains("/Library/Caches/")
  }
  static let preferred: Self? = {
    let url = NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https://www.youtube.com")!)
    guard let url, let bundle = Bundle(url: url)?.bundleIdentifier else { return nil }
    return installed.first { $0.id == bundle }
  }()

  var displayName: String {
    guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return id }
    return url.deletingPathExtension().lastPathComponent
  }
}

/// One serial queue and one accessibility cache per browser process.
final class BrowserPlayer {
  // Accessed only on the browser queue. Revalidate the document and
  // button before every use, including immediately before an AX press.
  private var retryAccessibility = Date.distantPast
  private var rendererPID: pid_t?
  private var lastButton: (page: AXUIElement, button: AXUIElement)?
  let browser: MediaBrowser
  let queue: DispatchQueue
  private var bundle: String { browser.id }
  init(_ browser: MediaBrowser) {
    self.browser = browser
    queue = DispatchQueue(label: "komori.tabs." + browser.id, qos: .userInitiated)
  }

  static func name(_ id: String?) -> String? {
    guard let id, MediaBrowser.owner(of: id) != nil else { return nil }
    return id.contains(":youtube:") ? "YouTube" : "Twitch"
  }

  static func label(_ id: String) -> String? {
    guard let browser = MediaBrowser.owner(of: id), let site = Self.name(id) else { return nil }
    return site + " · " + browser.displayName
  }

  static func icon(_ id: String?) -> NSImage? {
    guard let site = Self.name(id) else { return nil }
    return NSImage(size: NSSize(width: 24, height: 24), flipped: false) { _ in
      let yt = site == "YouTube"
      (yt ? NSColor.red : NSColor.systemPurple).setFill()
      NSBezierPath(roundedRect: NSRect(x: 0, y: yt ? 3 : 0, width: 24, height: yt ? 18 : 24), xRadius: 5, yRadius: 5).fill()
      NSColor.white.setFill()
      let path = NSBezierPath()
      path.move(to: CGPoint(x: 9, y: 7))
      if yt {
        path.line(to: CGPoint(x: 17, y: 12))
        path.line(to: CGPoint(x: 9, y: 17))
      } else {
        for (x,y) in [(5,7),(5,19),(19,19),(19,10),(16,7),(12,7),(9,4)] {
          path.line(to: CGPoint(x: x, y: y))
        }
      }
      path.fill()
      if !yt {
        NSColor.systemPurple.setFill()
        for x in [10,14] { NSRect(x: x, y: 11, width: 2, height: 5).fill() }
      }
      return true
    }
  }

  func run(id: String? = nil, command: String = "", expectedVideo: String? = nil, restricted: Bool = false) -> [String: NowPlaying.Frame]? {
    guard let url = Res.url(browser == .dia ? "DiaPlayer.applescript" : "BrowserTabs.applescript"),
          !NSRunningApplication.runningApplications(withBundleIdentifier: bundle).isEmpty else { return [:] }
    if browser == .dia, restricted, let id, let expectedVideo, command == "pause" || command == "play" {
      // Read-only retries. Never repeat an activation after dispatch.
      let deadline = Date().addingTimeInterval(2.2)
      for attempt in 0..<3 {
        guard Date() < deadline else { break }
        if attempt > 0 { Thread.sleep(forTimeInterval: 0.12) }
        guard let frames = run(id: id), let frame = frames[id] else { continue }
        guard frame["focused"] as? Bool == true, frame["videoID"] as? String == expectedVideo else { return frames }
        guard frame["axControl"] as? Bool == true, let button = lastButton?.button else { continue }
        if frame["playing"] as? Bool != (command == "play") {
          guard Date() < deadline else { return nil }
          if !activateVideoButton(button, deadline: deadline) { continue }
        }
        return frames
      }
      return nil
    }
    // Only a validated YouTube token can enter the fixed JavaScript below.
    if let expectedVideo, VideoPreview.youtubeID("https://youtube.com/watch?v=" + expectedVideo) != expectedVideo { return nil }
    let action: String
    switch command {
    case "", "focus": action = ""
    case "toggle": action = "v.paused ? v.play() : v.pause()"
    case "play": action = "v.play()"
    case "pause": action = "v.pause()"
    default:
      guard command.hasPrefix("seek "), let t = Double(command.dropFirst(5)), t.isFinite else { return [:] }
      action = "v.currentTime = \(max(0,t))"
    }
    let site = Self.name(id)?.lowercased() ?? ""
    let js = """
    (() => {
      const h = location.hostname;
      const site = ['youtube.com','www.youtube.com','music.youtube.com'].includes(h) ? 'youtube'
        : ['twitch.tv','www.twitch.tv'].includes(h) ? 'twitch' : '';
      if (!site || ('\(site)' && site !== '\(site)')) return 'skip';
      const videoID = site === 'youtube' ? (new URL(location.href).searchParams.get("v") || location.pathname.split("/")[2]) : null;
      if (\(expectedVideo.map { "videoID !== '\($0)'" } ?? "false")) return "skip";
      const videos = Array.from(document.querySelectorAll('video')).filter(v => !v.ended && v.readyState >= 1);
      const v = videos.find(v => !v.paused) || videos[0];
      if (!v) return 'skip';
      \(action);
      const m = navigator.mediaSession?.metadata;
      const live = site === 'twitch' && !location.pathname.startsWith('/videos/') && !location.pathname.includes('/clip/');
      return JSON.stringify({site,videoID,focused:document.visibilityState === "visible",title:(m?.title || document.title || site).slice(0,300),
        artist:(m?.artist || (site === 'youtube' ? 'YouTube' : 'Twitch')).slice(0,200),
        playing:!v.paused,elapsed:v.currentTime,rate:v.paused ? 0 : v.playbackRate,
        duration:!live && Number.isFinite(v.duration) ? v.duration : 0});
    })()
    """
    let p = Process(), pipe = Pipe()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
    if let id, MediaBrowser.owner(of: id) != browser { return nil }
    let args = [String(id?.split(separator: ":", maxSplits: 2).last ?? ""), command == "focus" ? "focus" : js]
    if browser == .dia {
      p.arguments = [url.path] + args
    } else {
      guard let template = try? String(contentsOf: url, encoding: .utf8) else { return nil }
      p.arguments = ["-e", browser.script(template: template)] + args + [site]
    }
    p.standardOutput = pipe
    do { try p.run() } catch { return nil }
    let deadline = DispatchWorkItem { if p.isRunning { p.terminate() } }
    DispatchQueue.global().asyncAfter(deadline: .now() + 6, execute: deadline)
    defer { deadline.cancel() }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    guard p.terminationStatus == 0 else { return nil }
    var result: [String: NowPlaying.Frame] = [:]
    for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
      if let fields = VideoPreview.fields(line) {
        let title = String(fields[5].prefix(300))
          .replacingOccurrences(of: #"^(\(\d+\) )| ([-–] YouTube|[-–] Twitch)$"#, with: "", options: .regularExpression)
        result["\(browser.prefix):\(fields[1]):\(fields[0])"] = [
          "type":"state", "bundle":bundle, "title":title, "artist":fields[1] == "youtube" ? "YouTube" : "Twitch",
          "playing":false, "focused":fields[3] == "1", "restricted":true, "errorCode":Int(fields[2]) ?? 0
        ]
        if let video = VideoPreview.youtubeID(String(fields[4])) {
          result["\(browser.prefix):youtube:\(fields[0])"]?["videoID"] = video
        }
        continue
      }
      let parts = line.split(separator: "\t", maxSplits: browser == .dia ? 1 : 2)
      guard parts.count == (browser == .dia ? 2 : 3), var frame = try? JSONSerialization.jsonObject(with: Data(parts[parts.count - 1].utf8)) as? NowPlaying.Frame,
            let site = frame["site"] as? String, ["youtube","twitch"].contains(site) else { continue }
      if browser != .dia { frame["focused"] = parts[1] == "1" }
      if let token = frame["videoID"] as? String, VideoPreview.youtubeID("https://youtube.com/watch?v=" + token) != token {
        frame["videoID"] = nil
      }
      frame["type"] = "state"
      frame["bundle"] = bundle
      frame["timestamp"] = Date().timeIntervalSince1970
      result["\(browser.prefix):\(site):\(parts[0])"] = frame
    }
    let focused = result.keys.filter { result[$0]?["focused"] as? Bool == true }
    if focused.count == 1, let key = focused.first, result[key]?["restricted"] as? Bool == true, let title = result[key]?["title"] as? String,
       let (button, playing) = playbackButton(title: title, videoID: result[key]?["videoID"] as? String) {
      result[key]?["axControl"] = true
      result[key]?["playing"] = playing
      if result[key]?["restricted"] as? Bool == true, id == key && ((command == "pause" && playing) || (command == "play" && !playing)) {
        guard browser != .dia || result[key]?["videoID"] == nil else { return result }
        if let expectedVideo, result[key]?["videoID"] as? String != expectedVideo { return result }
        let status = AXUIElementPerformAction(button, kAXPressAction as CFString)
        komoriLog("\(browser.id) playback: AX press status=\(status.rawValue)")
      }
    }
    return result
  }
}

extension BrowserPlayer {
  private func activateVideoButton(_ button: AXUIElement, deadline: Date) -> Bool {
    guard let pid = rendererPID,
          AXUIElementSetAttributeValue(button, kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success,
          let down = CGEvent(keyboardEventSource: nil, virtualKey: 49, keyDown: true),
          let up = CGEvent(keyboardEventSource: nil, virtualKey: 49, keyDown: false) else { return false }
    let root = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(root, 0.15)
    // Chromium can acknowledge AXFocused before the document receives focus.
    for delay in [0.0, 0.04, 0.08, 0.12, 0.16] {
      Thread.sleep(forTimeInterval: delay)
      guard Date() < deadline else { return false }
      var focusedElement: CFTypeRef?
      AXUIElementCopyAttributeValue(root, kAXFocusedUIElementAttribute as CFString, &focusedElement)
      guard let focusedElement, CFEqual(focusedElement, button) else { continue }
      down.flags = []
      up.flags = []
      down.postToPid(pid)
      up.postToPid(pid)
      komoriLog("\(browser.id) playback: activated focused video button")
      return true
    }
    komoriLog("\(browser.id) playback: button focus unavailable")
    return false
  }

  // Only inspect the visible video document, verify its video ID before activation.
  func playbackButton(title: String, videoID: String?) -> (AXUIElement, Bool)? {
    guard AXIsProcessTrusted(), let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first else { return nil }
    func value(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
      var result: CFTypeRef?
      AXUIElementCopyAttributeValue(element, key as CFString, &result)
      return result
    }
    let root = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(root, 0.25)
    // Chromium drops its web accessibility tree when no client stays attached.
    if !browser.isSafari && (rendererPID != app.processIdentifier || (lastButton == nil && Date() >= retryAccessibility)) {
      retryAccessibility = Date().addingTimeInterval(10)
      lastButton = nil
      rendererPID = app.processIdentifier
      let status = AXUIElementSetAttributeValue(root, "AXManualAccessibility" as CFString, kCFBooleanTrue)
      komoriLog("\(browser.id) playback: web accessibility status=\(status.rawValue)")
    }
    if browser.isSafari && rendererPID != app.processIdentifier {
      lastButton = nil
      rendererPID = app.processIdentifier
    }
    guard let window = value(root, "AXFocusedWindow") else { return nil }
    func matches(_ page: AXUIElement) -> Bool {
      guard let url = value(page, "AXURL") as? URL, let host = url.host,
            ["www.youtube.com","youtube.com","music.youtube.com","www.twitch.tv","twitch.tv"].contains(host) else { return false }
      if let videoID { return VideoPreview.youtubeID(url.absoluteString) == videoID }
      guard let name = value(page, "AXTitle") as? String else { return false }
      return BrowserMedia.match(title: title, tabs: ["page":name]) != nil
    }
    func state(_ button: AXUIElement) -> Bool? {
      let youtube = (value(button, "AXDOMClassList") as? [String])?.contains("ytp-play-button") == true
      for key in ["AXDescription","AXTitle","AXHelp"] {
        if let label = value(button, key) as? String,
           let playing = PlaybackLabel.isPlaying(label, youtubeButton: youtube) { return playing }
      }
      return nil
    }
    if let last = lastButton, matches(last.page), let playing = state(last.button) {
      return (last.button, playing)
    }
    lastButton = nil
    var stack: [(AXUIElement, AXUIElement?)] = [(window as! AXUIElement, nil)]
    // Start inside the selected document when the browser sidebar is large.
    var current = value(root, "AXFocusedUIElement")
    for _ in 0..<20 {
      guard let item = current, CFGetTypeID(item) == AXUIElementGetTypeID() else { break }
      let element = item as! AXUIElement
      if value(element, "AXRole") as? String == "AXWebArea", matches(element) {
        stack = [(element, nil)]
        break
      }
      current = value(element, "AXParent")
    }
    let deadline = Date().addingTimeInterval(1.2)
    while let (element, parent) = stack.popLast(), Date() < deadline {
      let role = value(element, "AXRole") as? String
      var page = parent
      if role == "AXWebArea" {
        guard matches(element) else { continue }
        page = element
      }
      if let page, role == "AXButton", let playing = state(element) {
        lastButton = (page, element)
        return (element,playing)
      }
      if let children = value(element, "AXChildren") as? [AXUIElement] {
        for child in children.reversed() { stack.append((child,page)) }
      }
    }
    return nil
  }
}
