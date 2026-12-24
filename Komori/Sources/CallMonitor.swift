import AppKit
import CoreAudio
import CoreMediaIO
import KomoriCore
import Observation

/// Who holds the microphone and camera, plus global mute (Figma, flow 13, Dec 18).
/// • Microphone: CoreAudio processes (kAudioHardwarePropertyProcessObjectList + IsRunningInput + BundleID), no audio access needed.
/// • Camera: kCMIODevicePropertyDeviceIsRunningSomewhere. There is no public way to know which app holds the camera:
///   we attribute it to the app that holds the microphone.
/// • Mute: kAudioDevicePropertyMute on the default input device; if unsupported, input volume 0 and restore later.
@Observable
final class CallMonitor {
  static let shared = CallMonitor()

  struct App: Identifiable, Equatable {
    var id: String { bundleID }
    let bundleID: String
    let name: String
    let icon: NSImage?
    static func == (a: App, b: App) -> Bool { a.bundleID == b.bundleID }

    /// Bring the app forward: the running one, or launch it (a helper process may hold the mic while the app is closed).
    func activate() {
      if let r = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first(where: { $0.activationPolicy == .regular }) {
        r.unhide()
        r.activate()
      } else if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
      }
      komoriLog("call: brought \(bundleID) forward")
    }
  }

  /// Apps currently listening to the microphone (excluding Komori and system services).
  private(set) var micApps: [App] = []
  private(set) var micBusy = false
  private(set) var camBusy = false
  private(set) var muted = false

  /// An app started listening to the microphone: for the "listening" banner.
  @ObservationIgnored var onMicStart: ((App) -> Void)?
  /// A call started or ended: for the compact view.
  @ObservationIgnored var onChange: (() -> Void)?

  @ObservationIgnored private var timer: Timer?
  @ObservationIgnored private var lastIDs: Set<String> = []
  /// Debug: fake app in a call (komorictl callfake).
  @ObservationIgnored var fake: App?

  /// A call exists only while a specific app holds the microphone (no app, no compact view).
  var inCall: Bool { !micApps.isEmpty || fake != nil }
  var leadApp: App? { fake ?? micApps.first }

  func start() {
    poll()
    timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.poll() }
    RunLoop.main.add(timer!, forMode: .common)
  }

  private static let ignored: Set<String> = [
    "com.apple.controlcenter", "com.apple.coreaudiod", "com.apple.siri", "com.apple.assistantd",
    "com.apple.corespeechd", "com.apple.CoreSpeech", "com.apple.voicetrigger", "com.apple.accessibility.heard", "com.apple.SpeechRecognitionCore.speechrecognitiond", "com.apple.dictation",
  ]

  private func poll() {
    let own = Bundle.main.bundleIdentifier ?? ""
    var apps: [App] = []
    var any = false
    let running = Self.processObjects().filter { Self.bool($0, kAudioProcessPropertyIsRunningInput) }
    // Listening to system audio (an equalizer, a screen recorder, another copy of Komori) counts as input too, with no microphone involved.
    let real = running.isEmpty ? [] : MicrophoneRule.listeners(inputDevices: running.map(Self.inputDeviceCount), anyInputDeviceRunning: Self.inputDeviceRunning)
    for (i, p) in running.enumerated() where real.contains(i) {
      guard let bid = Self.string(p, kAudioProcessPropertyBundleID), bid != own, !Self.ignored.contains(bid) else { continue }
      // System services without an app ("Hey Siri", dictation) are not calls.
      if NSRunningApplication(processIdentifier: Self.pid(p)) == nil && NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid) == nil { continue }
      any = true
      // Helper processes of browsers and messengers ("… Helper") are mapped to their main app.
      let main = Self.mainApp(for: bid, pid: Self.pid(p))
      if apps.contains(where: { $0.bundleID == main.bundleID }) { continue }
      apps.append(main)
    }
    let cam = Self.cameraRunning()
    let mute = Self.isMuted()
    let ids = Set(apps.map(\.bundleID))
    for a in apps where !lastIDs.contains(a.bundleID) { onMicStart?(a) }
    let changed = ids != lastIDs || any != micBusy || cam != camBusy || mute != muted
    lastIDs = ids
    if apps != micApps { micApps = apps }
    if any != micBusy { micBusy = any }
    if cam != camBusy { camBusy = cam }
    if mute != muted { muted = mute }
    if changed {
      komoriLog("microphone: \(apps.isEmpty ? "free" : apps.map(\.bundleID).joined(separator: ", "))\(cam ? ", camera in use" : "")")
      onChange?()
    }
  }

  private static func mainApp(for bid: String, pid: pid_t) -> App {
    var app = NSRunningApplication(processIdentifier: pid)
    if app?.bundleIdentifier != bid { app = NSRunningApplication.runningApplications(withBundleIdentifier: bid).first }
    // Helper → parent .app by bundle path.
    if let url = app?.bundleURL, url.path.contains(".app/Contents/") {
      let parentPath = url.path.components(separatedBy: ".app/Contents/")[0] + ".app"
      if let b = Bundle(path: parentPath), let pbid = b.bundleIdentifier {
        let icon = NSWorkspace.shared.icon(forFile: parentPath)
        let name = (b.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String) ?? (b.object(forInfoDictionaryKey: "CFBundleName") as? String) ?? pbid
        return App(bundleID: pbid, name: name, icon: icon)
      }
    }
    if let app {
      return App(bundleID: bid, name: app.localizedName ?? bid, icon: app.icon)
    }
    if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid) {
      return App(bundleID: bid, name: FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: ""), icon: NSWorkspace.shared.icon(forFile: url.path))
    }
    return App(bundleID: bid, name: bid, icon: nil)
  }

  // MARK: Mute

  /// Global microphone mute: everything listening to the default input device hears silence.
  /// False when there is no microphone at all.
  @discardableResult
  func toggleMute() -> Bool { setMuted(!muted) }

  @discardableResult
  func setMuted(_ on: Bool) -> Bool {
    let dev = Self.defaultInput()
    guard dev != 0 else { return false }
    if !Self.setMute(dev, on) {
      // The device can't mute: set input volume to 0 and remember the old value.
      let uid = Self.string(dev, kAudioDevicePropertyDeviceUID) ?? "?"
      if on {
        if let v = Self.inputVolume(dev), v > 0 { Self.silenced[uid] = v }
        Self.setInputVolume(dev, 0)
      } else {
        Self.setInputVolume(dev, Self.silenced[uid] ?? 1)
        Self.silenced[uid] = nil
      }
    }
    // What the device says, not what was asked: "muted" over a live microphone would be the worst mistake here.
    muted = Self.isMuted()
    komoriLog("call: microphone \(muted ? "muted" : "unmuted") everywhere\(muted == on ? "" : ", the device refused")")
    onChange?()
    return true
  }

  private static func isMuted() -> Bool {
    let dev = defaultInput()
    guard dev != 0 else { return false }
    var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute, mScope: kAudioDevicePropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
    if AudioObjectHasProperty(dev, &addr) {
      var v: UInt32 = 0, size = UInt32(MemoryLayout<UInt32>.size)
      if AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &v) == noErr { return v != 0 }
    }
    guard let uid = string(dev, kAudioDevicePropertyDeviceUID), silenced[uid] != nil else { return false }
    if let v = inputVolume(dev), v <= 0.001 { return true }
    // The level was raised somewhere else: the microphone is live again.
    silenced[uid] = nil
    return false
  }

  /// Input levels from before the mute, by device: kept on disk, so a restart while muted doesn't lose them.
  private static var silenced: [String: Float] {
    get { UserDefaults.standard.dictionary(forKey: "silencedInputs") as? [String: Float] ?? [:] }
    set { UserDefaults.standard.set(newValue, forKey: "silencedInputs") }
  }

  private static func setMute(_ dev: AudioObjectID, _ on: Bool) -> Bool {
    var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute, mScope: kAudioDevicePropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
    var settable: DarwinBoolean = false
    guard AudioObjectHasProperty(dev, &addr), AudioObjectIsPropertySettable(dev, &addr, &settable) == noErr, settable.boolValue else { return false }
    var v: UInt32 = on ? 1 : 0
    return AudioObjectSetPropertyData(dev, &addr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &v) == noErr
  }

  private static func inputVolume(_ dev: AudioObjectID) -> Float32? {
    var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyVolumeScalar, mScope: kAudioDevicePropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
    var v: Float32 = 0, size = UInt32(MemoryLayout<Float32>.size)
    return AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &v) == noErr ? v : nil
  }

  private static func setInputVolume(_ dev: AudioObjectID, _ v: Float32) {
    var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyVolumeScalar, mScope: kAudioDevicePropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
    var val = v
    AudioObjectSetPropertyData(dev, &addr, 0, nil, UInt32(MemoryLayout<Float32>.size), &val)
  }

  // MARK: CoreAudio

  private static func defaultInput() -> AudioObjectID {
    var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var dev = AudioObjectID(0), size = UInt32(MemoryLayout<AudioObjectID>.size)
    AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &dev)
    return dev
  }

  private static func processObjects() -> [AudioObjectID] {
    objects(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyProcessObjectList)
  }

  private static func objects(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> [AudioObjectID] {
    var addr = AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(obj, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
    var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
    guard AudioObjectGetPropertyData(obj, &addr, 0, nil, &size, &ids) == noErr else { return [] }
    return Array(ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
  }

  private static func bool(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector) -> Bool {
    var addr = AudioObjectPropertyAddress(mSelector: sel, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var v: UInt32 = 0, size = UInt32(MemoryLayout<UInt32>.size)
    return AudioObjectGetPropertyData(obj, &addr, 0, nil, &size, &v) == noErr && v != 0
  }

  /// How many devices the process records from. Zero for one that only taps system audio.
  private static func inputDeviceCount(_ process: AudioObjectID) -> Int {
    objects(process, kAudioProcessPropertyDevices, kAudioObjectPropertyScopeInput).count
  }

  /// Some device with a microphone or line in is recording for anyone.
  private static func inputDeviceRunning() -> Bool {
    objects(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDevices).contains {
      bool($0, kAudioDevicePropertyDeviceIsRunningSomewhere) && !objects($0, kAudioDevicePropertyStreams, kAudioObjectPropertyScopeInput).isEmpty
    }
  }

  private static func pid(_ obj: AudioObjectID) -> pid_t {
    var addr = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyPID, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var v: pid_t = 0, size = UInt32(MemoryLayout<pid_t>.size)
    AudioObjectGetPropertyData(obj, &addr, 0, nil, &size, &v)
    return v
  }

  private static func string(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector) -> String? {
    var addr = AudioObjectPropertyAddress(mSelector: sel, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var s: Unmanaged<CFString>?
    var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    guard AudioObjectGetPropertyData(obj, &addr, 0, nil, &size, &s) == noErr, let v = s?.takeRetainedValue() else { return nil }
    let str = v as String
    return str.isEmpty ? nil : str
  }

  // MARK: Camera

  private static func cameraRunning() -> Bool {
    var addr = CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
                                         mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                                         mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
    var size: UInt32 = 0
    let sys = CMIOObjectID(kCMIOObjectSystemObject)
    guard CMIOObjectGetPropertyDataSize(sys, &addr, 0, nil, &size) == noErr, size > 0 else { return false }
    var ids = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
    var used: UInt32 = 0
    guard CMIOObjectGetPropertyData(sys, &addr, 0, nil, size, &used, &ids) == noErr else { return false }
    var run = CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere),
                                        mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeWildcard),
                                        mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementWildcard))
    for id in ids {
      var v: UInt32 = 0, u: UInt32 = 0
      if CMIOObjectGetPropertyData(id, &run, 0, nil, UInt32(MemoryLayout<UInt32>.size), &u, &v) == noErr, v != 0 {
        // Our own preview camera (Call tab) doesn't count.
        if CallCamera.shared.running { continue }
        return true
      }
    }
    return false
  }
}
