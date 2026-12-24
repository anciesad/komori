import AppKit
import IOBluetooth
import IOKit.ps
import Observation

/// Mac battery: level, charging, time estimate. IOKit Power Sources sends a notification on every change.
@Observable
final class PowerMonitor {
  static let shared = PowerMonitor()

  var level: Double = 1
  var charging = false
  var onAC = false
  var hasBattery = false
  var minutesToFull: Int?
  var minutesToEmpty: Int?

  /// Charger connected / disconnected.
  @ObservationIgnored var onPlugChange: ((Bool) -> Void)?
  @ObservationIgnored private var source: CFRunLoopSource?

  func start() {
    read()
    let ctx = Unmanaged.passUnretained(self).toOpaque()
    source = IOPSNotificationCreateRunLoopSource({ ctx in
      guard let ctx else { return }
      let me = Unmanaged<PowerMonitor>.fromOpaque(ctx).takeUnretainedValue()
      DispatchQueue.main.async { me.read() }
    }, ctx)?.takeRetainedValue()
    if let source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode) }
  }

  func read() {
    guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
          let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return }
    let wasAC = onAC
    for ps in list {
      guard let d = IOPSGetPowerSourceDescription(info, ps)?.takeUnretainedValue() as? [String: Any],
            d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { continue }
      hasBattery = true
      let cur = d[kIOPSCurrentCapacityKey] as? Int ?? 100
      let max = d[kIOPSMaxCapacityKey] as? Int ?? 100
      level = Double(cur) / Double(Swift.max(1, max))
      charging = d[kIOPSIsChargingKey] as? Bool ?? false
      onAC = (d[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
      let full = d[kIOPSTimeToFullChargeKey] as? Int ?? -1
      let empty = d[kIOPSTimeToEmptyKey] as? Int ?? -1
      minutesToFull = full > 0 ? full : nil
      minutesToEmpty = empty > 0 ? empty : nil
    }
    if hasBattery && wasAC != onAC && started { onPlugChange?(onAC) }
    started = true
  }

  @ObservationIgnored private var started = false

  /// "About 45 min to 100%" / "enough for about 9 h".
  var estimate: String {
    if onAC {
      if level >= 0.995 { return L("Заряжено полностью") }
      // For the first minutes after connecting macOS doesn't know the time yet: write the fact, no "…". Once it knows, the text updates by itself.
      guard let m = minutesToFull else { return charging ? L("Заряжается от сети") : L("Подключено к сети") }
      return L("До 100% примерно ") + Self.fmt(m)
    }
    guard let m = minutesToEmpty else { return L("Работает от батареи") }
    return L("Хватит примерно на ") + Self.fmt(m)
  }

  static func fmt(_ m: Int) -> String {
    if m < 60 { return L("%d мин", m) }
    let h = Double(m) / 60
    return h < 10 ? String(format: L("%.1f ч"), h).replacingOccurrences(of: ".0", with: "").replacingOccurrences(of: ".", with: Lang.ru ? "," : ".") : L("%d ч", Int(h))
  }
}

/// AirPods: appearing among the audio outputs = connected. Battery comes from system_profiler (last known).
@Observable
final class AirPodsMonitor {
  static let shared = AirPodsMonitor()

  var connected = false
  /// The first list of outputs has arrived. AirPods already in it were connected before Komori started: no banner.
  @ObservationIgnored private var known = false
  var name = "AirPods"
  var address: String?
  var left: Double?
  var right: Double?
  var caseLevel: Double?
  /// Connected, and the sound switched to them.
  @ObservationIgnored var onConnect: ((Bool) -> Void)?

  func refreshBattery(_ done: (() -> Void)? = nil) {
    DispatchQueue.global(qos: .userInitiated).async {
      let p = Process()
      p.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
      p.arguments = ["SPBluetoothDataType", "-json"]
      let out = Pipe()
      p.standardOutput = out
      p.standardError = FileHandle.nullDevice
      // Waiting for a process that didn't start is an exception.
      guard (try? p.run()) != nil else { DispatchQueue.main.async { done?() }; return }
      let data = out.fileHandleForReading.readDataToEndOfFile()
      p.waitUntilExit()
      guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let arr = j["SPBluetoothDataType"] as? [[String: Any]], let root = arr.first else { DispatchQueue.main.async { done?() }; return }
      var found: (String, [String: Any], Bool)?
      for (key, isOn) in [("device_connected", true), ("device_not_connected", false)] {
        for entry in root[key] as? [[String: Any]] ?? [] {
          for (n, v) in entry {
            guard let info = v as? [String: Any], info["device_batteryLevelLeft"] != nil || n.lowercased().contains("airpods") else { continue }
            if found == nil || (isOn && found?.2 == false) { found = (n, info, isOn) }
          }
        }
      }
      func pct(_ s: Any?) -> Double? {
        guard let s = s as? String else { return nil }
        let digits = s.filter(\.isNumber)
        return Double(digits).map { $0 / 100 }
      }
      DispatchQueue.main.async {
        if let (n, info, _) = found {
          self.name = n
          self.address = info["device_address"] as? String
          self.left = pct(info["device_batteryLevelLeft"])
          self.right = pct(info["device_batteryLevelRight"])
          self.caseLevel = pct(info["device_batteryLevelCase"])
        }
        done?()
      }
    }
  }

  /// Called when the list of audio outputs changes.
  func audioDevicesChanged(_ devices: [AudioOutputs.Device], current: AudioDeviceID) {
    let pods = devices.first { $0.kind == .airpods }
    let now = pods != nil
    let first = !known
    known = true
    if now != connected {
      connected = now
      if now {
        if let pods { name = pods.name }
        refreshBattery { if !first { self.onConnect?(true) } }
      }
    }
  }

  /// "Connect AirPods": through IOBluetooth (the system asks for Bluetooth access), otherwise Bluetooth settings.
  /// While connecting, the button says "Connecting…".
  var connecting = false

  /// A Bluetooth connection blocks the thread for 10–30 s (and waits for the system Bluetooth permission),
  /// so it only runs in the background and the island doesn't freeze. If it fails within 12 s, open Bluetooth settings.
  func connect() {
    guard !connecting else { return }
    guard let a = address else { openSettings(); return }
    connecting = true
    var finished = false
    DispatchQueue.global(qos: .userInitiated).async {
      let ok = IOBluetoothDevice(addressString: a)?.openConnection() == kIOReturnSuccess
      DispatchQueue.main.async {
        guard !finished else { return }
        finished = true
        self.connecting = false
        if ok { self.refreshBattery() } else { self.openSettings() }
      }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 12) {
      guard !finished else { return }
      finished = true
      self.connecting = false
      self.openSettings()
    }
  }

  private func openSettings() {
    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings")!)
  }
}

/// Built-in display brightness (DisplayServices). Polled 10 times a second;
/// the HUD shows only for jumps from keys (≥ 3%); smooth auto-brightness is ignored.
final class BrightnessMonitor {
  static let shared = BrightnessMonitor()
  var onChange: ((Double) -> Void)?

  private var last: (display: CGDirectDisplayID, value: Float)?
  private var timer: Timer?

  func start() {
    timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in self?.poll() }
    RunLoop.main.add(timer!, forMode: .common)
  }

  private var lastShown: CFTimeInterval = 0

  private func poll() {
    guard let level = Brightness.level else { return }
    defer { last = level }
    // Another display became the main one: its level is not a change.
    guard let l = last, l.display == level.display else { return }
    let v = level.value, d = abs(v - l.value)
    let now = CACurrentMediaTime()
    // The brightness key changes the level in a jump (step 1/16), auto-brightness changes it slowly and in small steps.
    if d >= 0.012 || (now - lastShown < 1.6 && d > 0.0005) {
      lastShown = now
      onChange?(Double(v))
    }
  }
}

import Carbon

/// Input source change: the TIS distributed notification → language code and the input source's system icon.
final class InputSourceMonitor {
  static let shared = InputSourceMonitor()
  var onChange: ((String, NSImage?) -> Void)?
  private var obs: [NSObjectProtocol] = []
  /// The layout the user last saw a banner for (or had at launch).
  private var lastID: String?
  private var locked = false
  private var unlockedAt = Date.distantPast

  func start() {
    lastID = Self.currentID()
    let dc = DistributedNotificationCenter.default()
    // The password field of the lock screen switches to a Latin layout and back after unlock:
    // that is the system's doing, not the user's, so no banner for it.
    obs.append(dc.addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in self?.locked = true })
    obs.append(dc.addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
      self?.locked = false; self?.unlockedAt = Date()
    })
    obs.append(dc.addObserver(
      forName: NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String), object: nil, queue: .main
    ) { [weak self] _ in
      // A short wait: the switch can come a moment before the "locked" notification.
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { self?.changed() }
    })
  }

  private func changed() {
    guard !locked, !Self.sessionLocked() else { komoriLog("layout: switched on the lock screen, no banner"); return }
    let id = Self.currentID()
    // Right after unlock the system puts the user's layout back: remember it quietly.
    guard Date().timeIntervalSince(unlockedAt) > 2 else { lastID = id; return }
    guard id != lastID, let (code, icon) = Self.current() else { return }
    lastID = id
    komoriLog("layout: banner \(code)")
    onChange?(code, icon)
  }

  private static func currentID() -> String? {
    guard let src = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
          let p = TISGetInputSourceProperty(src, kTISPropertyInputSourceID) else { return nil }
    return Unmanaged<CFString>.fromOpaque(p).takeUnretainedValue() as String
  }

  private static func sessionLocked() -> Bool {
    guard let d = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
    return (d["CGSSessionScreenIsLocked"] as? Bool) == true
  }

  static func current() -> (String, NSImage?)? {
    guard let src = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else { return nil }
    func prop(_ k: CFString) -> AnyObject? {
      guard let p = TISGetInputSourceProperty(src, k) else { return nil }
      return Unmanaged<AnyObject>.fromOpaque(p).takeUnretainedValue()
    }
    let langs = prop(kTISPropertyInputSourceLanguages) as? [String] ?? []
    let id = prop(kTISPropertyInputSourceID) as? String ?? ""
    let code = (langs.first.map { String($0.prefix(2)) } ?? String(id.split(separator: ".").last ?? "")).uppercased()
    var icon: NSImage?
    if let url = prop(kTISPropertyIconImageURL) as? URL {
      // System layouts have an @2x/.tiff next to them; NSImage picks it by itself.
      icon = NSImage(contentsOf: url)
    }
    if icon == nil, let ref = TISGetInputSourceProperty(src, kTISPropertyIconRef) {
      icon = NSImage(iconRef: OpaquePointer(ref))
    }
    // A custom monochrome layout icon (like Birman's layout): tint it white, as in the menu bar.
    // For standard Apple layouts TIS gives a colour 32×32 keyboard: it doesn't work as a white silhouette,
    // so there we use the system keyboard symbol.
    if let i = icon, isMonochrome(i) { i.isTemplate = true } else { icon = nil }
    return (code, icon)
  }

  /// A colourless icon: no noticeable pixel is saturated.
  static func isMonochrome(_ img: NSImage) -> Bool {
    var r = CGRect(x: 0, y: 0, width: 32, height: 32)
    guard let cg = img.cgImage(forProposedRect: &r, context: nil, hints: nil),
          let ctx = CGContext(data: nil, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 128,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
          let _ = Optional(ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 32, height: 32))),
          let d = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return false }
    var colored = 0, opaque = 0, gray = 0
    for i in stride(from: 0, to: 32 * 32 * 4, by: 4) {
      let a = Int(d[i + 3]); guard a > 60 else { continue }
      opaque += 1
      let mx = max(d[i], d[i + 1], d[i + 2]), mn = min(d[i], d[i + 1], d[i + 2])
      if Int(mx) - Int(mn) > 40 { colored += 1 }
      // A grey fill inside (like Apple's keyboard icon) is not a template either.
      if mx > 120 && mx - mn < 20 && a > 200 { gray += 1 }
    }
    // A custom layout glyph can be coloured (Birman's is a single-colour silhouette); tint it as a template.
    // Exclude only Apple's keyboard icon: it has a grey fill.
    _ = colored
    return opaque > 0 && gray * 4 < opaque
  }
}
