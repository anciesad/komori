import SwiftUI
import AppKit
import Observation

/// Живые лимиты Claude через официальную строку состояния Claude Code (Alex, 18.12).
/// Claude Code сам запускает команду statusLine из ~/.claude/settings.json и передаёт ей JSON, где есть
/// rate_limits.five_hour / seven_day (used_percentage, resets_at) — https://code.claude.com/docs/en/statusline
/// Komori по кнопке в настройках дописывает туда свой маленький скрипт: он сохраняет этот JSON в папку Komori
/// и, если у человека уже была своя строка состояния, запускает её и выводит её текст. Токены и сеть не трогаем.
@Observable
final class ClaudeStatusLine {
  static let shared = ClaudeStatusLine()

  private let fm = FileManager.default
  private var home: URL { fm.homeDirectoryForCurrentUser }
  var settingsURL: URL { home.appendingPathComponent(".claude/settings.json") }
  private var dir: URL { home.appendingPathComponent("Library/Application Support/Komori") }
  var scriptURL: URL { dir.appendingPathComponent("claude-statusline.sh") }
  /// Что сохранил скрипт: последний JSON от Claude Code.
  var dataURL: URL { dir.appendingPathComponent("claude-status.json") }
  /// Прежняя строка состояния человека, чтобы вернуть её при отключении.
  private var prevURL: URL { dir.appendingPathComponent("claude-statusline-prev.json") }

  /// Подключена ли: в settings.json стоит наш скрипт.
  private(set) var connected = false

  init() { connected = Self.readConnected(settingsURL, scriptURL) }

  private static func readConnected(_ settings: URL, _ script: URL) -> Bool {
    guard let d = try? Data(contentsOf: settings), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
          let sl = j["statusLine"] as? [String: Any], let cmd = sl["command"] as? String else { return false }
    return cmd.contains(script.lastPathComponent)
  }

  private func readSettings() -> [String: Any]? {
    guard let d = try? Data(contentsOf: settingsURL) else { return [:] }  // файла нет — начнём с пустого
    return try? JSONSerialization.jsonObject(with: d) as? [String: Any]
  }

  private func writeSettings(_ j: [String: Any]) throws {
    try fm.createDirectory(at: settingsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    let d = try JSONSerialization.data(withJSONObject: j, options: [.prettyPrinted, .withoutEscapingSlashes])
    try d.write(to: settingsURL, options: .atomic)
  }

  /// Подключить: копия settings.json рядом, свой скрипт, statusLine → скрипт. Прежнюю строку сохраняем и вызываем из скрипта.
  func connect() -> String? {
    guard var j = readSettings() else { return L("Не получилось прочитать настройки Claude Code") }
    do {
      try fm.createDirectory(at: dir, withIntermediateDirectories: true)
      if fm.fileExists(atPath: settingsURL.path) {
        let backup = settingsURL.deletingLastPathComponent().appendingPathComponent("settings.json.komori-backup")
        try? fm.removeItem(at: backup)
        try fm.copyItem(at: settingsURL, to: backup)
      }
      let prev = j["statusLine"] as? [String: Any]
      let prevCmd = (prev?["type"] as? String ?? "command") == "command" ? prev?["command"] as? String : nil
      if let prev {
        try JSONSerialization.data(withJSONObject: prev).write(to: prevURL, options: .atomic)
      } else {
        try? fm.removeItem(at: prevURL)
      }
      let prevFile = dir.appendingPathComponent("claude-statusline-prev.sh")
      if let prevCmd, !prevCmd.contains(scriptURL.lastPathComponent) {
        try prevCmd.write(to: prevFile, atomically: true, encoding: .utf8)
      } else {
        try? fm.removeItem(at: prevFile)
      }
      let script = """
      #!/bin/sh
      # Komori: сохраняет данные строки состояния Claude Code (в том числе лимиты) для вкладки «Лимиты».
      # Отключить: Komori → Настройки → Лимиты → Отключить. Прежняя строка состояния, если была, работает как раньше.
      D="$HOME/Library/Application Support/Komori"
      IN=$(cat)
      umask 077
      printf '%s' "$IN" > "$D/claude-status.json.tmp" && mv "$D/claude-status.json.tmp" "$D/claude-status.json"
      if [ -f "$D/claude-statusline-prev.sh" ]; then
        printf '%s' "$IN" | /bin/sh "$D/claude-statusline-prev.sh"
      fi
      """
      try script.write(to: scriptURL, atomically: true, encoding: .utf8)
      try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)
      var sl: [String: Any] = ["type": "command", "command": "\"\(scriptURL.path)\""]
      if let p = prev?["padding"] { sl["padding"] = p }
      j["statusLine"] = sl
      try writeSettings(j)
      connected = true
      komoriLog("лимиты: строка состояния Claude Code подключена")
      return nil
    } catch {
      return error.localizedDescription
    }
  }

  /// Отключить: вернуть прежнюю строку состояния (или убрать нашу) и удалить сохранённые данные.
  func disconnect() -> String? {
    guard var j = readSettings() else { return L("Не получилось прочитать настройки Claude Code") }
    if let d = try? Data(contentsOf: prevURL), let prev = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
      j["statusLine"] = prev
    } else {
      j.removeValue(forKey: "statusLine")
    }
    do { try writeSettings(j) } catch { return error.localizedDescription }
    for u in [scriptURL, dataURL, prevURL, dir.appendingPathComponent("claude-statusline-prev.sh")] { try? fm.removeItem(at: u) }
    connected = false
    komoriLog("лимиты: строка состояния Claude Code отключена")
    return nil
  }

  /// Лимиты из сохранённого JSON: окна и время сброса — как их отдал Claude Code.
  nonisolated static func agent(dataURL: URL) -> (LimitAgent, Date)? {
    guard let d = try? Data(contentsOf: dataURL), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
          let rl = j["rate_limits"] as? [String: Any],
          let at = (try? dataURL.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate else { return nil }
    let iso = ISO8601DateFormatter()
    var windows: [LimitWindow] = []
    for (k, mins) in [("five_hour", 300), ("seven_day", 10080)] {
      guard let w = rl[k] as? [String: Any], let used = (w["used_percentage"] as? NSNumber)?.doubleValue else { continue }
      var reset: Date?
      if let n = w["resets_at"] as? NSNumber { reset = Date(timeIntervalSince1970: n.doubleValue > 1e12 ? n.doubleValue / 1000 : n.doubleValue) }
      else if let s = w["resets_at"] as? String { reset = iso.date(from: s) }
      // Окно уже сбросилось, а Claude Code с тех пор не работал — значит, снова полное.
      if let r = reset, r < Date() { windows.append(LimitWindow(minutes: mins, remaining: 1, resetsAt: nil)); continue }
      windows.append(LimitWindow(minutes: mins, remaining: max(0, min(1, 1 - used / 100)), resetsAt: reset))
    }
    guard !windows.isEmpty else { return nil }
    return (LimitAgent(id: "claude", name: "Claude", logo: "claude-icon", brand: NSColor(hex: "#D97757") ?? .orange,
                       windows: windows, url: URL(string: "https://claude.ai/settings/usage")), at)
  }
}

/// Строка в настройках «Лимиты»: подключить / отключить строку состояния Claude Code с явным согласием.
struct ClaudeCodeConnectRow: View {
  var line = ClaudeStatusLine.shared
  var body: some View {
    LabeledContent {
      Button(line.connected ? L("Отключить") : L("Подключить")) { line.connected ? disconnect() : connect() }
    } label: {
      Text(L("Живые лимиты из Claude Code"))
      Text(line.connected
           ? L("подключено: цифры и время сброса обновляются, пока работаешь в Claude Code")
           : L("официальная строка состояния Claude Code, с временем сброса; Pro, Max и Ultra"))
    }
  }

  private func connect() {
    let a = NSAlert()
    a.messageText = L("Подключить Claude Code к Komori?")
    a.informativeText = L("Komori добавит в ~/.claude/settings.json строку состояния: маленький скрипт, который сохраняет лимиты, присланные Claude Code, в папку Komori. Если у тебя уже есть своя строка состояния, она продолжит работать. Перед изменением Komori сохранит копию settings.json.komori-backup. Отключить можно здесь же.")
    a.addButton(withTitle: L("Подключить"))
    a.addButton(withTitle: L("Отмена"))
    guard a.runModal() == .alertFirstButtonReturn else { return }
    if let err = line.connect() { fail(err) } else { LimitsStore.shared.refresh() }
  }

  private func disconnect() {
    if let err = line.disconnect() { fail(err) } else { LimitsStore.shared.refresh() }
  }

  private func fail(_ s: String) {
    let a = NSAlert(); a.messageText = L("Не получилось"); a.informativeText = s; a.runModal()
  }
}
