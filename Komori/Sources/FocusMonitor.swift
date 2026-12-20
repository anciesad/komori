import AppKit

/// Focus mode (Flow 14). Officially an app can only see "focus on/off", and only with an Apple entitlement,
/// so we listen to the donotdisturbd system log: "Inserted new assertion" (turned on) and "Assertion invalidated"
/// (turned off); the line contains modeIdentifier. No permissions needed, nothing is written.
final class FocusMonitor {
  static let shared = FocusMonitor()
  struct Mode: Equatable { let id: String; let name: String; let symbol: String; let tint: NSColor }

  var onChange: ((Mode, Bool) -> Void)?
  private var proc: Process?
  private var buffer = ""
  private var current: Mode?
  private var offWork: DispatchWorkItem?

  func start() {
    guard proc == nil else { return }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/log")
    p.arguments = ["stream", "--style", "compact", "--predicate",
                   #"process == "donotdisturbd" AND (eventMessage CONTAINS "Inserted new assertion" OR eventMessage CONTAINS "Assertion invalidated")"#]
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = FileHandle.nullDevice
    pipe.fileHandleForReading.readabilityHandler = { [weak self] h in
      let d = h.availableData
      guard !d.isEmpty, let s = String(data: d, encoding: .utf8) else { return }
      DispatchQueue.main.async { self?.feed(s) }
    }
    // The log stream closed (service restart): start it again.
    p.terminationHandler = { [weak self] _ in
      DispatchQueue.main.asyncAfter(deadline: .now() + 5) { self?.proc = nil; self?.start() }
    }
    do { try p.run(); proc = p; komoriLog("focus: listening to the log") } catch { komoriLog("focus: the log didn't open \(error.localizedDescription)") }
  }

  func stop() { proc?.terminationHandler = nil; proc?.terminate(); proc = nil }

  private func feed(_ s: String) {
    buffer += s
    while let nl = buffer.firstIndex(of: "\n") {
      let line = String(buffer[..<nl])
      buffer.removeSubrange(...nl)
      handle(line)
    }
  }

  private func handle(_ line: String) {
    guard let r = line.range(of: "modeIdentifier: '"), let e = line[r.upperBound...].firstIndex(of: "'") else { return }
    let id = String(line[r.upperBound..<e])
    if line.contains("Inserted new assertion") {
      offWork?.cancel()
      let m = Self.mode(id)
      guard m != current else { return }
      current = m
      komoriLog("focus: on \(id)")
      onChange?(m, true)
    } else if line.contains("Assertion invalidated") {
      // Switching modes = the old one turning off and the new one on right away: wait a moment so "off" doesn't flash.
      offWork?.cancel()
      let w = DispatchWorkItem { [weak self] in
        guard let self, let m = self.current else { return }
        self.current = nil
        komoriLog("focus: off \(id)")
        self.onChange?(m, false)
      }
      offWork = w
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: w)
    }
  }

  /// System modes: name, symbol and colour as in Control Centre. Custom modes show as "Focus" with a moon.
  static func mode(_ id: String) -> Mode {
    let m = baseMode(id)
    // The symbol isn't available in this OS version: use the moon.
    return NSImage(systemSymbolName: m.symbol, accessibilityDescription: nil) == nil ? Mode(id: m.id, name: m.name, symbol: "moon.fill", tint: m.tint) : m
  }

  private static func baseMode(_ id: String) -> Mode {
    let indigo = NSColor.systemIndigo
    switch id {
    case "com.apple.donotdisturb.mode.default": return Mode(id: id, name: L("Не беспокоить"), symbol: "moon.fill", tint: indigo)
    case "com.apple.sleep.sleep-mode": return Mode(id: id, name: L("Сон"), symbol: "bed.double.fill", tint: .systemMint)
    case "com.apple.focus.work": return Mode(id: id, name: L("Работа"), symbol: "briefcase.fill", tint: .systemCyan)
    case "com.apple.focus.personal-time": return Mode(id: id, name: L("Личное"), symbol: "person.fill", tint: .systemPurple)
    case "com.apple.focus.reading": return Mode(id: id, name: L("Чтение"), symbol: "book.fill", tint: .systemOrange)
    case "com.apple.focus.gaming": return Mode(id: id, name: L("Игры"), symbol: "gamecontroller.fill", tint: .systemBlue)
    case "com.apple.focus.mindfulness": return Mode(id: id, name: L("Осознанность"), symbol: "brain.head.profile.fill", tint: .systemTeal)
    case "com.apple.focus.reduce-interruptions": return Mode(id: id, name: L("Меньше отвлечений"), symbol: "moon.fill", tint: indigo)
    case "com.apple.focus.driving": return Mode(id: id, name: L("Вождение"), symbol: "car.fill", tint: .systemBlue)
    case "com.apple.focus.fitness": return Mode(id: id, name: L("Фитнес"), symbol: "figure.run", tint: .systemGreen)
    default: return Mode(id: id, name: L("Фокус"), symbol: "moon.fill", tint: indigo)
    }
  }
}
