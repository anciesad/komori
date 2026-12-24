import SwiftUI
import AppKit
import Observation
import KomoriCore

/// Live limits through an AI tool's own official status line (Alex, Dec 18; Antigravity added Dec 21).
/// The tool itself runs the statusLine command from its settings file and passes it JSON with the limits:
/// • Claude Code: ~/.claude/settings.json, rate_limits.five_hour / seven_day — https://code.claude.com/docs/en/statusline
/// • Antigravity CLI (agy): ~/.gemini/antigravity-cli/settings.json, quota.<bucket> — https://antigravity.google/docs/cli/statusline
/// On a button press in settings, Komori adds its small script there: it saves this JSON into the Komori folder
/// and, if the user already had a status line, runs it and prints its output. No tokens, no network.
@Observable
final class StatusLineHook {
  static let claude = StatusLineHook(id: "claude", tool: "Claude Code", settings: ".claude/settings.json", keepBuiltIn: false)
  /// agy has a built-in status line with quota; with no status line of the user's own, ours is stacked under it
  /// (stack_with_default), so the built-in one stays.
  static let antigravity = StatusLineHook(id: "antigravity", tool: "Antigravity CLI", settings: ".gemini/antigravity-cli/settings.json", keepBuiltIn: true)

  /// File prefix in the Komori folder. "claude" keeps the names Komori 0.1 used, so existing connections keep working.
  let id: String
  let tool: String
  private let settingsPath: String
  private let keepBuiltIn: Bool

  private let fm = FileManager.default
  private var home: URL { fm.homeDirectoryForCurrentUser }
  var settingsURL: URL { home.appendingPathComponent(settingsPath) }
  private var dir: URL { home.appendingPathComponent("Library/Application Support/Komori") }
  var scriptURL: URL { dir.appendingPathComponent("\(id)-statusline.sh") }
  /// What the script saved: the latest JSON from the tool.
  var dataURL: URL { dir.appendingPathComponent("\(id)-status.json") }
  /// The user's previous status line, to restore it on disconnect.
  private var prevURL: URL { dir.appendingPathComponent("\(id)-statusline-prev.json") }
  private var prevScriptURL: URL { dir.appendingPathComponent("\(id)-statusline-prev.sh") }

  /// Connected or not: our script is set in the settings file.
  private(set) var connected = false
  /// The tool's settings folder exists, so the tool is (or was) installed.
  var installed: Bool { fm.fileExists(atPath: settingsURL.deletingLastPathComponent().path) }

  private init(id: String, tool: String, settings: String, keepBuiltIn: Bool) {
    self.id = id
    self.tool = tool
    self.settingsPath = settings
    self.keepBuiltIn = keepBuiltIn
    connected = Self.readConnected(settingsURL, scriptURL)
  }

  private static func readConnected(_ settings: URL, _ script: URL) -> Bool {
    guard let d = try? Data(contentsOf: settings), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
          let sl = j["statusLine"] as? [String: Any], let cmd = sl["command"] as? String else { return false }
    return cmd.contains(script.lastPathComponent)
  }

  private func readSettings() -> [String: Any]? {
    // No file yet: start from an empty one. A file that is there but doesn't open is an error, not an empty file: it would be overwritten.
    guard fm.fileExists(atPath: settingsURL.path) else { return [:] }
    guard let d = try? Data(contentsOf: settingsURL) else { return nil }
    return try? JSONSerialization.jsonObject(with: d) as? [String: Any]
  }

  private func writeSettings(_ j: [String: Any]) throws {
    try fm.createDirectory(at: settingsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    let d = try JSONSerialization.data(withJSONObject: j, options: [.prettyPrinted, .withoutEscapingSlashes])
    // Through a symlink (dotfiles kept in a repository): an atomic write would replace the link with a file.
    try d.write(to: settingsURL.resolvingSymlinksInPath(), options: .atomic)
  }

  private var readError: String { L("Не получилось прочитать настройки %@", tool) }

  /// Connect: back up the settings file next to it, install our script, statusLine → script. The previous status line is kept and called from the script.
  func connect() -> String? {
    guard var j = readSettings() else { return readError }
    do {
      try fm.createDirectory(at: dir, withIntermediateDirectories: true)
      if fm.fileExists(atPath: settingsURL.path) {
        let backup = settingsURL.deletingLastPathComponent().appendingPathComponent("settings.json.komori-backup")
        try? fm.removeItem(at: backup)
        try fm.copyItem(at: settingsURL, to: backup)
      }
      // Our own line is already there (the settings came from a backup or another Mac): what was saved before it stays.
      let current = j["statusLine"] as? [String: Any]
      let ours = Self.readConnected(settingsURL, scriptURL)
      let prev = ours ? (try? Data(contentsOf: prevURL)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } : current
      // A switched-off status line (agy: enabled false) is restored on disconnect but not run.
      let prevOn = (prev?["enabled"] as? Bool) ?? true
      let prevCmd = (prev?["type"] as? String ?? "command") == "command" && prevOn ? prev?["command"] as? String : nil
      if let prev {
        try JSONSerialization.data(withJSONObject: prev).write(to: prevURL, options: .atomic)
      } else {
        try? fm.removeItem(at: prevURL)
      }
      let ownCmd = prevCmd.map { !$0.contains(scriptURL.lastPathComponent) } ?? false
      if let prevCmd, ownCmd {
        try prevCmd.write(to: prevScriptURL, atomically: true, encoding: .utf8)
      } else {
        try? fm.removeItem(at: prevScriptURL)
      }
      let script = """
      #!/bin/sh
      # Komori: saves the \(tool) status line data (including limits) for the Limits tab.
      # To disconnect: Komori → Settings → Limits → Disconnect. Your previous status line, if any, keeps working as before.
      D="$HOME/Library/Application Support/Komori"
      IN=$(cat)
      umask 077
      printf '%s' "$IN" > "$D/\(id)-status.json.tmp" && mv "$D/\(id)-status.json.tmp" "$D/\(id)-status.json"
      if [ -f "$D/\(id)-statusline-prev.sh" ]; then
        printf '%s' "$IN" | /bin/sh "$D/\(id)-statusline-prev.sh"
      fi
      """
      try script.write(to: scriptURL, atomically: true, encoding: .utf8)
      try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)
      // Keep the user's other status line options (padding and the like).
      var sl = (prev ?? [:]).filter { !["type", "command", "enabled"].contains($0.key) }
      sl["type"] = "command"
      sl["command"] = "\"\(scriptURL.path)\""
      if keepBuiltIn && !ownCmd { sl["stack_with_default"] = true }
      j["statusLine"] = sl
      try writeSettings(j)
      connected = true
      komoriLog("limits: \(tool) status line connected")
      return nil
    } catch {
      return error.localizedDescription
    }
  }

  /// Disconnect: restore the previous status line (or remove ours) and delete the saved data.
  func disconnect() -> String? {
    guard var j = readSettings() else { return readError }
    if !Self.readConnected(settingsURL, scriptURL) {
      // The user has set another status line since: it stays as it is.
    } else if let d = try? Data(contentsOf: prevURL), let prev = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
      j["statusLine"] = prev
    } else {
      j.removeValue(forKey: "statusLine")
    }
    if Self.readConnected(settingsURL, scriptURL) {
      do { try writeSettings(j) } catch { return error.localizedDescription }
    }
    for u in [scriptURL, dataURL, prevURL, prevScriptURL] { try? fm.removeItem(at: u) }
    connected = false
    komoriLog("limits: \(tool) status line disconnected")
    return nil
  }

  private static func savedAt(_ url: URL) -> Date? {
    (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
  }

  /// Claude limits from the saved JSON: windows and reset times exactly as Claude Code reported them.
  nonisolated static func claudeAgent(dataURL: URL) -> (LimitAgent, Date)? {
    guard let d = try? Data(contentsOf: dataURL), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
          let rl = j["rate_limits"] as? [String: Any], let at = savedAt(dataURL) else { return nil }
    let iso = ISO8601DateFormatter()
    var windows: [LimitWindow] = []
    for (k, mins) in [("five_hour", 300), ("seven_day", 10080)] {
      guard let w = rl[k] as? [String: Any], let used = (w["used_percentage"] as? NSNumber)?.doubleValue else { continue }
      var reset: Date?
      if let n = w["resets_at"] as? NSNumber { reset = Date(timeIntervalSince1970: n.doubleValue > 1e12 ? n.doubleValue / 1000 : n.doubleValue) }
      else if let s = w["resets_at"] as? String { reset = iso.date(from: s) }
      // The window has already reset and Claude Code hasn't run since, so it is full again.
      if let r = reset, r < Date() { windows.append(LimitWindow(minutes: mins, remaining: 1, resetsAt: nil)); continue }
      windows.append(LimitWindow(minutes: mins, remaining: max(0, min(1, 1 - used / 100)), resetsAt: reset))
    }
    guard !windows.isEmpty else { return nil }
    return (LimitAgent(id: "claude", name: "Claude", logo: "claude-icon", brand: NSColor(hex: "#D97757") ?? .orange,
                       windows: windows, url: URL(string: "https://claude.ai/settings/usage")), at)
  }

  /// Antigravity limits from the saved agy JSON. Gemini and Claude/GPT buckets are folded into one row:
  /// per window length, whichever has less left (KomoriCore.AntigravityQuota).
  nonisolated static func antigravityAgent(dataURL: URL) -> LimitAgent? {
    guard let d = try? Data(contentsOf: dataURL), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
          let at = savedAt(dataURL) else { return nil }
    let windows = AntigravityQuota.parse(j, savedAt: at).map { LimitWindow(minutes: $0.minutes, remaining: $0.remaining, resetsAt: $0.resetsAt) }
    guard !windows.isEmpty else { return nil }
    return LimitAgent(id: "antigravity", name: "Antigravity", logo: "antigravity", brand: NSColor(hex: "#5B8DEF") ?? .systemBlue,
                      windows: windows, url: URL(string: "https://antigravity.google"))
  }
}

/// Row in Limits settings: connect / disconnect a tool's status line with explicit consent.
struct StatusLineConnectRow: View {
  var hook: StatusLineHook
  var body: some View {
    let claude = hook.id == "claude"
    LabeledContent {
      Button(hook.connected ? L("Отключить") : L("Подключить")) { hook.connected ? disconnect() : connect() }
    } label: {
      Text(claude ? L("Живые лимиты из Claude Code") : L("Живые лимиты из Antigravity CLI"))
      Text(hook.connected
           ? (claude ? L("подключено: цифры и время сброса обновляются, пока работаешь в Claude Code")
                     : L("подключено: цифры и время сброса обновляются, пока работаешь в agy"))
           : (claude ? L("официальная строка состояния Claude Code, с временем сброса; Pro, Max и Ultra")
                     : L("официальная строка состояния agy: Gemini, Claude и GPT в Antigravity, с временем сброса")))
    }
  }

  private func connect() {
    let a = NSAlert()
    if hook.id == "claude" {
      a.messageText = L("Подключить Claude Code к Komori?")
      a.informativeText = L("Komori добавит в ~/.claude/settings.json строку состояния: маленький скрипт, который сохраняет лимиты, присланные Claude Code, в папку Komori. Если у тебя уже есть своя строка состояния, она продолжит работать. Перед изменением Komori сохранит копию settings.json.komori-backup. Отключить можно здесь же.")
    } else {
      a.messageText = L("Подключить Antigravity CLI к Komori?")
      a.informativeText = L("Komori добавит в ~/.gemini/antigravity-cli/settings.json строку состояния: маленький скрипт, который сохраняет лимиты, присланные agy, в папку Komori. Встроенная строка agy и твоя собственная, если она есть, продолжат работать. Перед изменением Komori сохранит копию settings.json.komori-backup. Отключить можно здесь же.")
    }
    a.addButton(withTitle: L("Подключить"))
    a.addButton(withTitle: L("Отмена"))
    guard a.runModal() == .alertFirstButtonReturn else { return }
    if let err = hook.connect() { fail(err) } else { LimitsStore.shared.refresh() }
  }

  private func disconnect() {
    if let err = hook.disconnect() { fail(err) } else { LimitsStore.shared.refresh() }
  }

  private func fail(_ s: String) {
    let a = NSAlert(); a.messageText = L("Не получилось"); a.informativeText = s; a.runModal()
  }
}
