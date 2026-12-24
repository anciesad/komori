import AppKit
import KomoriCore

/// Focus mode (Flow 14). Officially an app can only see "focus on/off", and only with an Apple entitlement,
/// so we listen to the donotdisturbd system log: "Inserted new assertion" (turned on) and "Assertion invalidated"
/// (turned off); the line contains modeIdentifier. No permissions needed, nothing is written.
final class FocusMonitor {
  static let shared = FocusMonitor()
  struct Mode: Equatable { let id: String; let name: String; let symbol: String; let tint: NSColor }

  var onChange: ((Mode, Bool) -> Void)?
  private var proc: Process?
  private var buffer = Data()
  private var current: Mode?
  private var offWork: DispatchWorkItem?

  private static let predicate =
    #"process == "donotdisturbd" AND (eventMessage CONTAINS "Inserted new assertion" OR eventMessage CONTAINS "Assertion invalidated")"#
  /// Open while Komori runs. When it closes (quit, crash or kill), the shell below stops the log stream:
  /// on its own the stream outlived Komori and stayed in memory until a restart of the Mac.
  private var lifeline: FileHandle?

  func start() {
    guard proc == nil else { return }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/sh")
    p.arguments = ["-c", #"/usr/bin/log stream --style compact --predicate "$1" & exec >/dev/null; read -r _; kill $!"#, "komori-focus", Self.predicate]
    let out = Pipe(), life = Pipe()
    p.standardOutput = out
    p.standardInput = life
    p.standardError = FileHandle.nullDevice
    out.fileHandleForReading.readabilityHandler = { [weak self] h in
      let d = h.availableData
      guard !d.isEmpty else {
        // The log stream closed (service restart): start it again.
        h.readabilityHandler = nil
        DispatchQueue.main.async { self?.closed(p) }
        return
      }
      DispatchQueue.main.async { self?.feed(d) }
    }
    do {
      try p.run()
      proc = p
      lifeline = life.fileHandleForWriting
      komoriLog("focus: listening to the log")
    } catch { komoriLog("focus: the log didn't open \(error.localizedDescription)") }
  }

  func stop() {
    proc = nil
    try? lifeline?.close()
    lifeline = nil
  }

  private func closed(_ p: Process) {
    guard p === proc else { return }
    stop()
    buffer = Data()
    DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in self?.start() }
  }

  /// Versions up to 0.1.3 left a log stream behind every time they were killed or crashed. Stops those: only streams
  /// with Komori's own predicate and no parent left.
  static func stopLeftovers() {
    DispatchQueue.global(qos: .utility).async {
      let p = Process()
      p.executableURL = URL(fileURLWithPath: "/bin/ps")
      p.arguments = ["-xww", "-o", "pid=,ppid=,command="]
      let out = Pipe()
      p.standardOutput = out
      p.standardError = FileHandle.nullDevice
      guard (try? p.run()) != nil else { return }
      let list = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
      p.waitUntilExit()
      let pids = OrphanRule.pids(ps: list, command: "/usr/bin/log stream --style compact --predicate " + predicate)
      pids.forEach { kill($0, SIGTERM) }
      if !pids.isEmpty { komoriLog("focus: stopped \(pids.count) leftover log streams") }
    }
  }

  private func feed(_ d: Data) {
    buffer.append(d)
    while let nl = buffer.firstIndex(of: 0x0A) {
      let line = String(decoding: buffer[buffer.startIndex..<nl], as: UTF8.self)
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
