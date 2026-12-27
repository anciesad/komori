import AppKit
import SwiftUI
import Carbon.HIToolbox

/// Keyboard shortcut: Carbon key code + Carbon modifiers. Empty (key < 0) = disabled.
struct Combo: Codable, Equatable {
  var key: Int
  var mods: Int
  static let none = Combo(key: -1, mods: 0)
  var isNone: Bool { key < 0 }

  init(key: Int, mods: Int) { self.key = key; self.mods = mods }
  init?(event e: NSEvent) {
    var m = 0
    let f = e.modifierFlags
    if f.contains(.command) { m |= cmdKey }
    if f.contains(.control) { m |= controlKey }
    if f.contains(.option) { m |= optionKey }
    if f.contains(.shift) { m |= shiftKey }
    let fn = (0x60...0x7A).contains(Int(e.keyCode)) // F-keys are allowed without modifiers
    guard m & (cmdKey | controlKey | optionKey) != 0 || fn else { return nil }
    self.init(key: Int(e.keyCode), mods: m)
  }

  var label: String {
    guard !isNone else { return "" }
    var s = ""
    if mods & controlKey != 0 { s += "⌃" }
    if mods & optionKey != 0 { s += "⌥" }
    if mods & shiftKey != 0 { s += "⇧" }
    if mods & cmdKey != 0 { s += "⌘" }
    return s + Self.keyName(key)
  }

  static func keyName(_ k: Int) -> String {
    let special: [Int: String] = [kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
      kVK_Escape: "Esc", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
      kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
      kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8",
      kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12", kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15",
      kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18", kVK_F19: "F19", kVK_F20: "F20"]
    if let n = special[k] { return n }
    // The letter in the current ASCII-compatible layout (ABC/US), so ⌘I doesn't turn into ⌘Ш.
    guard let src = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
          let ptr = TISGetInputSourceProperty(src, kTISPropertyUnicodeKeyLayoutData) else { return "?" }
    let data = Unmanaged<CFData>.fromOpaque(ptr).takeUnretainedValue() as Data
    var dead: UInt32 = 0
    var chars = [UniChar](repeating: 0, count: 4)
    var len = 0
    let st = data.withUnsafeBytes { raw -> OSStatus in
      let layout = raw.bindMemory(to: UCKeyboardLayout.self).baseAddress!
      return UCKeyTranslate(layout, UInt16(k), UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                            OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, 4, &len, &chars)
    }
    guard st == noErr, len > 0 else { return "?" }
    return String(utf16CodeUnits: chars, count: len).uppercased()
  }
}

/// Global shortcuts through Carbon RegisterEventHotKey: they work without Accessibility
/// and don't see other key presses (unlike a global key monitor).
/// Each one has a name and a default; a custom shortcut is stored in UserDefaults and changed in settings.
@Observable final class HotKeys {
  static let shared = HotKeys()

  enum Name: String, CaseIterable, Identifiable {
    case toggle, translate, mute
    var id: String { rawValue }
    var title: String {
      switch self {
      case .toggle: L("Открыть или закрыть остров")
      case .translate: L("Перевести выделенное")
      case .mute: L("Выключить микрофон везде")
      }
    }
    var defaultCombo: Combo {
      switch self {
      case .toggle: Combo(key: kVK_ANSI_I, mods: cmdKey | shiftKey)
      case .translate: Combo(key: kVK_ANSI_T, mods: controlKey | optionKey)
      case .mute: Combo(key: kVK_ANSI_M, mods: controlKey | optionKey)
      }
    }
  }

  private(set) var combos: [Name: Combo] = [:]
  @ObservationIgnored private var refs: [Name: EventHotKeyRef] = [:]
  @ObservationIgnored private var actions: [Name: () -> Void] = [:]
  @ObservationIgnored private var handler: EventHandlerRef?
  @ObservationIgnored private var suspended = false

  init() {
    for n in Name.allCases {
      if let d = UserDefaults.standard.data(forKey: "hotkey." + n.rawValue), let c = try? JSONDecoder().decode(Combo.self, from: d) {
        combos[n] = c
      } else {
        combos[n] = n.defaultCombo
      }
    }
  }

  func combo(_ n: Name) -> Combo { combos[n] ?? n.defaultCombo }

  func register(_ n: Name, _ action: @escaping () -> Void) {
    installHandler()
    actions[n] = action
    apply(n)
  }

  /// New shortcut from settings. nil restores the default. Returns the name that already uses this shortcut.
  @discardableResult
  func set(_ n: Name, _ c: Combo?) -> Name? {
    let new = c ?? n.defaultCombo
    if !new.isNone, let other = Name.allCases.first(where: { $0 != n && combo($0) == new }) { return other }
    combos[n] = new
    if c == nil { UserDefaults.standard.removeObject(forKey: "hotkey." + n.rawValue) }
    else if let d = try? JSONEncoder().encode(new) { UserDefaults.standard.set(d, forKey: "hotkey." + n.rawValue) }
    apply(n)
    komoriLog("hotkey \(n.rawValue): \(new.isNone ? "off" : new.label)")
    return nil
  }

  /// While a new shortcut is being recorded, our hotkeys are unregistered, otherwise Carbon eats the key press before recording.
  func suspend(_ on: Bool) {
    suspended = on
    for n in Name.allCases { apply(n) }
  }

  private func apply(_ n: Name) {
    if let r = refs[n] { UnregisterEventHotKey(r); refs[n] = nil }
    let c = combo(n)
    guard !suspended, !c.isNone, actions[n] != nil else { return }
    var ref: EventHotKeyRef?
    let id = UInt32(Name.allCases.firstIndex(of: n)! + 1)
    let st = RegisterEventHotKey(UInt32(c.key), UInt32(c.mods), EventHotKeyID(signature: OSType(0x5348_4D41), id: id), // 'SHMA'
                                 GetApplicationEventTarget(), 0, &ref)
    if st != noErr { komoriLog("hotkey \(n.rawValue): not registered (\(st))") }
    refs[n] = ref
  }

  /// For debugging (komorictl hotkey): press the shortcut programmatically.
  func fire(_ n: Name) { actions[n]?() }

  private func installHandler() {
    guard handler == nil else { return }
    var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    let me = Unmanaged.passUnretained(self).toOpaque()
    InstallEventHandler(GetApplicationEventTarget(), { _, event, ctx in
      guard let event, let ctx else { return noErr }
      var hk = EventHotKeyID()
      GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                        MemoryLayout<EventHotKeyID>.size, nil, &hk)
      let me = Unmanaged<HotKeys>.fromOpaque(ctx).takeUnretainedValue()
      let i = Int(hk.id) - 1
      guard Name.allCases.indices.contains(i) else { return noErr }
      let n = Name.allCases[i]
      DispatchQueue.main.async { me.actions[n]?() }
      return noErr
    }, 1, &spec, me, &handler)
  }
}

/// Shortcut recorder field, like in System Settings: click shows "Press shortcut", Esc cancels,
/// ⌫ disables it, the cross on the side restores the default.
struct HotKeyRecorder: View {
  let name: HotKeys.Name
  var keys = HotKeys.shared
  @State private var recording = false
  @State private var monitor: Any?
  @State private var clash: String?

  var body: some View {
    let c = keys.combo(name)
    HStack(spacing: 6) {
      if let clash { Text(clash).font(.caption).foregroundStyle(.red) }
      Button { recording ? stop() : start() } label: {
        Text(recording ? L("Нажмите сочетание") : c.isNone ? L("Не задано") : c.label)
          .foregroundStyle(recording ? Color.accentColor : c.isNone ? .secondary : .primary)
          .frame(minWidth: 110)
      }
      .buttonStyle(.bordered)
      Button { clash = keys.set(name, nil).map { L("уже у «%@»", $0.title) } } label: { Image(systemName: "arrow.counterclockwise") }
        .buttonStyle(.borderless)
        .help(L("По умолчанию: %@", name.defaultCombo.label))
        .opacity(c == name.defaultCombo ? 0 : 1)
        .disabled(c == name.defaultCombo)
    }
    .onDisappear { stop() }
  }

  private func start() {
    clash = nil
    recording = true
    keys.suspend(true)
    monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
      if e.keyCode == UInt16(kVK_Escape) { stop(); return nil }
      if e.keyCode == UInt16(kVK_Delete) && e.modifierFlags.intersection([.command, .control, .option]).isEmpty {
        keys.set(name, Combo.none); stop(); return nil
      }
      guard let combo = Combo(event: e) else { NSSound.beep(); return nil }
      if let other = keys.set(name, combo) { clash = L("уже у «%@»", other.title) }
      stop()
      return nil
    }
  }

  private func stop() {
    if let m = monitor { NSEvent.removeMonitor(m) }
    monitor = nil
    if recording { keys.suspend(false) }
    recording = false
  }
}

/// Keyboard backlight through the private CoreBrightness.KeyboardBrightnessClient (as other notch utilities do).
/// No class or no backlit keyboard: just do nothing.
enum KeyboardLight {
  private static let client: NSObject? = {
    _ = dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_NOW)
    guard let cls = NSClassFromString("KeyboardBrightnessClient") as? NSObject.Type else { return nil }
    return cls.init()
  }()

  private static var keyboardID: UInt64? {
    guard let c = client, c.responds(to: NSSelectorFromString("copyKeyboardBacklightIDs")),
          let ids = c.perform(NSSelectorFromString("copyKeyboardBacklightIDs"))?.takeRetainedValue() as? [NSNumber] else { return nil }
    return ids.first?.uint64Value
  }

  static var level: Double? {
    guard let c = client, let id = keyboardID else { return nil }
    typealias Get = @convention(c) (NSObject, Selector, UInt64) -> Float
    let sel = NSSelectorFromString("brightnessForKeyboard:")
    guard c.responds(to: sel) else { return nil }
    let f = unsafeBitCast(c.method(for: sel), to: Get.self)
    return Double(f(c, sel, id))
  }

  static func set(_ v: Double) {
    guard let c = client, let id = keyboardID else { return }
    typealias Set = @convention(c) (NSObject, Selector, Float, UInt64) -> Bool
    let sel = NSSelectorFromString("setBrightness:forKeyboard:")
    guard c.responds(to: sel) else { return }
    let f = unsafeBitCast(c.method(for: sel), to: Set.self)
    _ = f(c, sel, Float(max(0, min(1, v))), id)
  }

  /// One step with the backlight keys; returns the new level for the HUD.
  static func change(_ d: Double) -> Double? {
    guard let cur = level else { return nil }
    let n = max(0, min(1, (cur / abs(d)).rounded() * abs(d) + d))
    set(n)
    return n
  }
}
