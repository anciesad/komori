import AppKit

/// "Report a Bug…" and "Copy Diagnostics": no server and no telemetry. The report opens a GitHub issue form
/// with the environment filled in; the diagnostics go to the clipboard only when the user asks, with private
/// details taken out, for them to read and paste.
enum BugReport {
  static let repo = "https://github.com/anciesad/komori"
  static let support = URL(string: "https://buymeacoffee.com/anciesad")!

  /// "Support Komori…": the maintainer's Buy Me a Coffee page.
  static func openSupport() { NSWorkspace.shared.open(support) }

  /// Version, macOS, Mac model, notch, permissions: one line each, nothing personal.
  static var environment: [(String, String)] {
    let os = ProcessInfo.processInfo.operatingSystemVersion
    let build = sysctl("kern.osversion")
    let screen = NSScreen.main.map { "\(Int($0.frame.width))×\(Int($0.frame.height)) pt @\(Int($0.backingScaleFactor))x" } ?? "?"
    return [
      ("Komori", Updater.version),
      ("macOS", "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion) (\(build))"),
      ("Mac", sysctl("hw.model") + ", " + sysctl("machdep.cpu.brand_string")),
      ("Notch", notch),
      ("Screen", screen),
      ("Language", Prefs.shared.language),
    ]
  }

  static var notch: String {
    if let n = IslandController.measuredNotch() { return "\(Int(n.width))×\(Int(n.height)) pt (measured)" }
    return "none (\(Int(T.notch.width))×\(Int(T.notch.height)) pt drawn)"
  }

  static var permissions: String {
    Permissions.Kind.allCases.map { k in
      let s: String
      switch Permissions.shared.state(k) {
      case .granted: s = "granted"
      case .denied: s = "denied"
      case .notAsked: s = "not asked"
      }
      return "\(k): \(s)"
    }.joined(separator: "\n")
  }

  /// Folder and screen permissions are checked in the background: refresh, then build the report a moment later.
  private static func withFreshPermissions(_ then: @escaping () -> Void) {
    Permissions.shared.refresh()
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: then)
  }

  /// Opens the bug report form on GitHub with the environment fields filled in.
  static func open() { withFreshPermissions(openNow) }

  private static func openNow() {
    let env = environment
    func value(_ key: String) -> String { env.first { $0.0 == key }?.1 ?? "" }
    var c = URLComponents(string: repo + "/issues/new")!
    c.queryItems = [
      .init(name: "template", value: "bug_report.yml"),
      .init(name: "version", value: value("Komori")),
      .init(name: "macos", value: value("macOS")),
      .init(name: "mac", value: value("Mac")),
      .init(name: "notch", value: value("Notch") + ", screen " + value("Screen")),
      .init(name: "permissions", value: permissions),
    ]
    if let url = c.url { NSWorkspace.shared.open(url) }
  }

  /// The environment, permissions and the last part of the log, cleaned, on the clipboard.
  static func copyDiagnostics() { withFreshPermissions(copyNow) }

  private static func copyNow() {
    var text = "Komori diagnostics\n\n"
    text += environment.map { "\($0.0): \($0.1)" }.joined(separator: "\n")
    text += "\n\nPermissions:\n" + permissions
    text += "\n\nLog (last 200 lines, quoted text and paths removed):\n" + recentLog(lines: 200)
    let pb = NSPasteboard.general
    pb.clearContents()
    pb.setString(text, forType: .string)
    ShelfStore.shared.ignoreOwnClipboardWrite()
    komoriLog("diagnostics copied")
  }

  static func recentLog(lines: Int) -> String {
    let url = ShelfStore.shared.dir.deletingLastPathComponent().appendingPathComponent("log.txt")
    guard let data = try? Data(contentsOf: url), let all = String(data: data, encoding: .utf8) else { return "(no log)" }
    return all.split(separator: "\n", omittingEmptySubsequences: true).suffix(lines).map { scrub(String($0)) }.joined(separator: "\n")
  }

  /// Takes out what may be personal: anything in quotes (track titles, file and event names, server replies),
  /// paths in the home folder, e-mail addresses and links.
  static func scrub(_ line: String) -> String {
    var s = line
    let home = NSHomeDirectory()
    s = s.replacingOccurrences(of: home, with: "~")
    let rules: [(String, String)] = [
      (#""[^"]*""#, "\"…\""),
      (#"«[^»]*»"#, "«…»"),
      (#"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#, "<email>"),
      (#"https?://\S+"#, "<link>"),
      (#"~/\S+"#, "~/…"),
    ]
    for (p, r) in rules {
      s = s.replacingOccurrences(of: p, with: r, options: .regularExpression)
    }
    return s
  }

  private static func sysctl(_ name: String) -> String {
    var size = 0
    guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return "?" }
    var buf = [CChar](repeating: 0, count: size)
    guard sysctlbyname(name, &buf, &size, nil, 0) == 0 else { return "?" }
    return String(cString: buf)
  }
}
