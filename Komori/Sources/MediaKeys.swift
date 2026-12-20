import AppKit
import CoreAudio

/// Клавиши громкости и яркости перехватываем сами: меняем уровень и показываем только HUD Komori.
/// Системный OSD macOS тогда не появляется. Нужен доступ «Универсальный доступ» (Accessibility);
/// без него всё работает как раньше, просто системный OSD остаётся.
final class MediaKeys {
  static let shared = MediaKeys()
  private var tap: CFMachPort?
  private var retry: Timer?
  private var asked = false

  // NX_KEYTYPE_*
  private let soundUp: Int32 = 0, soundDown: Int32 = 1, brightUp: Int32 = 2, brightDown: Int32 = 3, mute: Int32 = 7
  /// Подсветка клавиатуры: NX_KEYTYPE_ILLUMINATION_UP / DOWN / TOGGLE.
  private let lightUp: Int32 = 21, lightDown: Int32 = 22, lightToggle: Int32 = 23
  var onKeyboardLight: ((Double) -> Void)?
  private var lightBefore: Double = 0.5

  func start() {
    if install() { return }
    if !asked {
      asked = true
      komoriLog("клавиши: нет доступа Accessibility, прошу")
      AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
    }
    // Доступ дадут позже — подхватываем без перезапуска.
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
    komoriLog("клавиши: громкость и яркость перехвачены")
    return true
  }

  private func handle(_ cg: CGEvent) -> Bool {
    guard let e = NSEvent(cgEvent: cg), e.subtype.rawValue == 8 else { return false }
    let code = Int32((e.data1 & 0xFFFF0000) >> 16)
    let down = ((e.data1 & 0xFF00) >> 8) == 0xA
    guard [soundUp, soundDown, brightUp, brightDown, mute, lightUp, lightDown, lightToggle].contains(code) else { return false }
    // Нет подсветки клавиатуры (или частного API) — клавишу отдаём системе.
    if [lightUp, lightDown, lightToggle].contains(code) && KeyboardLight.level == nil { return false }
    guard down else { return true }
    // ⌥⇧ — мелкий шаг, как в macOS.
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

  static func change(_ d: Double) {
    guard let get, let set else { return }
    var v: Float = 0
    guard get(CGMainDisplayID(), &v) == 0 else { return }
    let n = max(0, min(1, (Double(v) / abs(d)).rounded() * abs(d) + d))
    _ = set(CGMainDisplayID(), Float(n))
    BrightnessMonitor.shared.onChange?(n)
  }
}
