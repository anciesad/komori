import AppKit
import CoreAudio

/// We intercept the volume and brightness keys ourselves: change the level and show only Komori's HUD.
/// The macOS system OSD then doesn't appear. Needs Accessibility access;
/// without it everything works as before, the system OSD just stays.
final class MediaKeys {
  static let shared = MediaKeys()
  private var tap: CFMachPort?
  private var retry: Timer?

  // NX_KEYTYPE_*
  private let soundUp: Int32 = 0, soundDown: Int32 = 1, brightUp: Int32 = 2, brightDown: Int32 = 3, mute: Int32 = 7
  /// Keyboard backlight: NX_KEYTYPE_ILLUMINATION_UP / DOWN / TOGGLE.
  private let lightUp: Int32 = 21, lightDown: Int32 = 22, lightToggle: Int32 = 23
  var onKeyboardLight: ((Double) -> Void)?
  private var lightBefore: Double = 0.5

  func start() {
    if install() { return }
    // No prompt here: Accessibility is asked from its onboarding step or from settings (Permissions.request),
    // never at launch. If access is granted later, pick it up without a restart.
    komoriLog("keys: no Accessibility access yet")
    retry = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] t in
      if self?.install() == true { t.invalidate() }
    }
  }

  private func install() -> Bool {
    guard tap == nil else { return true }
    guard AXIsProcessTrusted() else { return false }
    let mask = CGEventMask(1 << 14) // NSEventType.systemDefined
    let me = Unmanaged.passUnretained(self).toOpaque()
    guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                    eventsOfInterest: mask, callback: { _, type, event, ctx in
      guard let ctx else { return Unmanaged.passUnretained(event) }
      let keys = Unmanaged<MediaKeys>.fromOpaque(ctx).takeUnretainedValue()
      if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        if let t = keys.tap { CGEvent.tapEnable(tap: t, enable: true) }
        return Unmanaged.passUnretained(event)
      }
      return keys.handle(event) ? nil : Unmanaged.passUnretained(event)
    }, userInfo: me) else { return false }
    tap = t
    let src = CFMachPortCreateRunLoopSource(nil, t, 0)
    CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
    CGEvent.tapEnable(tap: t, enable: true)
    komoriLog("keys: volume and brightness intercepted")
    return true
  }

  private func handle(_ cg: CGEvent) -> Bool {
    guard let e = NSEvent(cgEvent: cg), e.subtype.rawValue == 8 else { return false }
    let code = Int32((e.data1 & 0xFFFF0000) >> 16)
    let down = ((e.data1 & 0xFF00) >> 8) == 0xA
    guard [soundUp, soundDown, brightUp, brightDown, mute, lightUp, lightDown, lightToggle].contains(code) else { return false }
    // No keyboard backlight (or no private API): hand the key to the system.
    if [lightUp, lightDown, lightToggle].contains(code) && KeyboardLight.level == nil { return false }
    // Its banner is off in Settings: hand the key to the system, so the macOS OSD shows instead of nothing.
    let pref: Prefs.Banner = [soundUp, soundDown, mute].contains(code) ? .volume : [brightUp, brightDown].contains(code) ? .brightness : .keyboard
    if !Prefs.shared.banner(pref) { return false }
    // An external display or an output without its own level (HDMI, some docks): the system knows what to do with the key.
    if pref == .brightness && Brightness.display == nil { return false }
    if pref == .volume && !AudioOutputs.shared.adjustable { return false }
    guard down else { return true }
    // ⌥⇧: fine step, as in macOS.
    let fine = e.modifierFlags.contains(.option) && e.modifierFlags.contains(.shift)
    let step = fine ? 1.0 / 64 : 1.0 / 16
    DispatchQueue.main.async { [self] in
      switch code {
      case soundUp, soundDown: changeVolume(code == soundUp ? step : -step)
      case mute: toggleMute()
      case lightUp, lightDown:
        if let v = KeyboardLight.change(code == lightUp ? step : -step) { onKeyboardLight?(v) }
      case lightToggle:
        if let cur = KeyboardLight.level {
          let v = cur > 0 ? 0 : max(lightBefore, step)
          if cur > 0 { lightBefore = cur }
          KeyboardLight.set(v)
          onKeyboardLight?(v)
        }
      default: Brightness.change(code == brightUp ? step : -step)
      }
    }
    return true
  }

  private func changeVolume(_ d: Double) {
    let a = AudioOutputs.shared
    let base = a.muted && d > 0 ? 0 : a.volume
    let v = max(0, min(1, (base / abs(d)).rounded() * abs(d) + d))
    a.setVolume(v)
    a.onVolumeChange?(v, a.muted)
  }

  private func toggleMute() {
    let a = AudioOutputs.shared
    a.setMuted(!a.muted)
    a.onVolumeChange?(a.volume, a.muted)
  }
}

enum Brightness {
  private typealias GetFn = @convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32
  private typealias SetFn = @convention(c) (UInt32, Float) -> Int32
  private static let lib = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW)
  private static let get: GetFn? = dlsym(lib, "DisplayServicesGetBrightness").map { unsafeBitCast($0, to: GetFn.self) }
  private static let set: SetFn? = dlsym(lib, "DisplayServicesSetBrightness").map { unsafeBitCast($0, to: SetFn.self) }

  /// The display whose brightness macOS can change: the main one or, when that is an external monitor, the built-in one.
  static var display: CGDirectDisplayID? { level?.display }

  static var level: (display: CGDirectDisplayID, value: Float)? {
    guard let get else { return nil }
    var v: Float = 0
    let main = CGMainDisplayID()
    if get(main, &v) == 0 { return (main, v) }
    var ids = [CGDirectDisplayID](repeating: 0, count: 8)
    var n: UInt32 = 0
    guard CGGetActiveDisplayList(8, &ids, &n) == .success,
          let own = ids.prefix(Int(n)).first(where: { CGDisplayIsBuiltin($0) != 0 }), own != main, get(own, &v) == 0 else { return nil }
    return (own, v)
  }

  static func change(_ d: Double) {
    guard let set, let (id, v) = level else { return }
    let n = max(0, min(1, (Double(v) / abs(d)).rounded() * abs(d) + d))
    _ = set(id, Float(n))
    BrightnessMonitor.shared.onChange?(n)
  }
}
