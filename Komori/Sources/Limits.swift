import AppKit
import KomoriCore
import Observation
import SwiftUI

// MARK: - Data

/// A limit window as the service reports it: window length, remaining share and when it resets.
/// The label ("5 hours", "Week", "Month") is derived from the window length, not hard-coded per service (Alex's rule, Dec 18).
struct LimitWindow: Equatable {
  var minutes: Int
  /// Remaining 0…1.
  var remaining: Double
  var resetsAt: Date?
  /// When the value was taken, if the service didn't give a reset time (Claude app file).
  var asOf: Date? = nil

  var isShort: Bool { minutes <= 24 * 60 }
  var low: Bool { remaining <= 0.15 }

  /// "5 hours", "Day", "Week", "Month".
  var label: String {
    let days = Double(minutes) / 1440
    if minutes < 1440 {
      let h = max(1, Int((Double(minutes) / 60).rounded()))
      return Lang.ru ? "\(h) \(Self.ruPlural(h, "час", "часа", "часов"))" : (h == 1 ? "1 hour" : "\(h) hours")
    }
    if abs(days - 1) < 0.1 { return L("День") }
    if abs(days - 7) < 0.6 { return L("Неделя") }
    if days >= 27 && days <= 32 { return L("Месяц") }
    let d = Int(days.rounded())
    return Lang.ru ? "\(d) \(Self.ruPlural(d, "день", "дня", "дней"))" : "\(d) days"
  }

  /// For the reset banner: "5-hour window has reset", "Weekly limit has reset".
  var resetPhrase: String {
    let days = Double(minutes) / 1440
    if minutes < 1440 {
      let h = max(1, Int((Double(minutes) / 60).rounded()))
      return L("%d-часовое окно сбросилось", h)
    }
    if abs(days - 1) < 0.1 { return L("Дневной лимит сбросился") }
    if abs(days - 7) < 0.6 { return L("Недельный лимит сбросился") }
    if days >= 27 && days <= 32 { return L("Месячный лимит сбросился") }
    return L("Лимит «%@» сбросился", label)
  }

  static func ruPlural(_ n: Int, _ a: String, _ b: String, _ c: String) -> String {
    let m10 = n % 10, m100 = n % 100
    return m10 == 1 && m100 != 11 ? a : (2...4).contains(m10) && !(12...14).contains(m100) ? b : c
  }
}

struct LimitAgent: Identifiable, Equatable {
  let id: String
  var name: String
  /// Logo file in Resources/Limits.
  var logo: String
  var brand: NSColor
  var windows: [LimitWindow]
  var url: URL?

  var session: LimitWindow? { windows.filter(\.isShort).min { $0.minutes < $1.minutes } }
  var period: LimitWindow? { windows.filter { !$0.isShort }.min { $0.minutes < $1.minutes } }
  var lowest: Double { windows.map(\.remaining).min() ?? 1 }

  static func == (a: LimitAgent, b: LimitAgent) -> Bool { a.id == b.id && a.windows == b.windows && a.name == b.name }
}

/// AI limits: where the data actually comes from. Only files the tools themselves write on this Mac: no network, no tokens.
/// • ChatGPT / Codex: Codex session logs ($CODEX_HOME/sessions, default ~/.codex/sessions), written by the Codex CLI,
///   Codex in the ChatGPT Mac app (the Codex app merged into it in July 2026) and the IDE extension. They store rate_limits after every reply: window length, percentage, reset time.
/// • Claude: the Claude Code status line (live, with reset times) or the Claude app's plan-usage-history.json.
///   Claude tokens and claude.ai sign-in are not used: Anthropic's terms forbid third-party apps from using them.
/// • Antigravity: the official Antigravity CLI (agy) status line, which includes quota with reset times.
/// • Not shown (Dec 21 research, see README): the Antigravity desktop app and IDE, Gemini CLI and Cursor keep no limits
///   on disk and have no status line with them; their numbers are only behind the vendor's servers with the user's
///   sign-in token, which Komori doesn't touch.
@Observable
final class LimitsStore {
  static let shared = LimitsStore()

  var agents: [LimitAgent] = []
  var loading = false
  /// Triggered, for the "running low" compact view and the reset banner.
  @ObservationIgnored var onLow: ((LimitAgent, LimitWindow) -> Void)?
  @ObservationIgnored var onReset: ((LimitAgent, LimitWindow) -> Void)?
  @ObservationIgnored private var warned: Set<String> = []
  @ObservationIgnored private var timer: Timer?
  /// Fake data to check the look (komorictl limitsdemo N).
  @ObservationIgnored var demo: [LimitAgent]?

  func start() {
    refresh()
    // Everything is read from disk, no network, so once a minute is fine.
    timer = Timer(timeInterval: 60, repeats: true) { [weak self] _ in self?.refresh() }
    RunLoop.main.add(timer!, forMode: .common)
    // Window resets are caught by time, without polling the service: every 20 s check whether resetsAt has passed.
    let t = Timer(timeInterval: 20, repeats: true) { [weak self] _ in self?.checkResets() }
    RunLoop.main.add(t, forMode: .common)
  }

  func refresh() {
    if let demo { apply(demo); return }
    loading = true
    Task { @MainActor in
      let want = (claude: Prefs.shared.limitsClaude, chatgpt: Prefs.shared.limitsChatGPT)
      let statusURL = StatusLineHook.claude.connected ? StatusLineHook.claude.dataURL : nil
      let agyURL = StatusLineHook.antigravity.connected ? StatusLineHook.antigravity.dataURL : nil
      let list = await Task.detached(priority: .utility) { () -> [LimitAgent] in
        // Signing in to claude.ai from Komori is postponed (Alex, Dec 18: account risk). Claude data comes from the Claude app's file.
        [want.chatgpt ? Self.codex() : nil,
         want.claude ? Self.claudeBest(statusURL: statusURL) : nil,
         agyURL.flatMap { StatusLineHook.antigravityAgent(dataURL: $0) }].compactMap { $0 }
      }.value
      self.claudeConnected = true
      self.loading = false
      self.apply(list)
    }
  }

  /// Whether Komori is signed in to claude.ai: if not, the tab shows a "Sign in to Claude" button.
  var claudeConnected = true

  private func apply(_ list: [LimitAgent]) {
    // A window that has just run out comes back from disk already full: catch the reset before the old value is gone.
    checkResets()
    // Order: whoever has the least left comes first.
    let sorted = list.sorted { $0.lowest < $1.lowest }
    if sorted != agents { withAnimation(T.spring(T.contentIn)) { agents = sorted } }
    for a in sorted {
      for w in a.windows {
        let key = "\(a.id)-\(w.minutes)-\(Int(w.resetsAt?.timeIntervalSince1970 ?? 0))"
        if w.low {
          if warned.insert(key).inserted { onLow?(a, w) }
        } else if w.resetsAt == nil && w.remaining > 0.3 {
          // No reset time in the data (the Claude app's file), so the key never changes: a refilled window warns again next time.
          warned.remove(key)
        }
      }
    }
  }

  private func checkResets() {
    let now = Date()
    var changed = false
    var next = agents
    for i in next.indices {
      for j in next[i].windows.indices {
        let w = next[i].windows[j]
        guard let r = w.resetsAt, r <= now else { continue }
        let was = w.remaining
        next[i].windows[j].remaining = 1
        next[i].windows[j].resetsAt = nil
        changed = true
        if was < 0.9 { onReset?(next[i], w) }
      }
    }
    if changed { withAnimation(T.spring(T.contentIn)) { agents = next.sorted { $0.lowest < $1.lowest } } }
  }

  // MARK: ChatGPT / Codex

  nonisolated static func codex() -> LimitAgent? {
    let fm = FileManager.default
    let root = codexHome().appendingPathComponent("sessions")
    // Newest logs first: year/month/day folders by name, then files by date. A fresh session has no
    // rate_limits until its first reply, so look through a few of the newest files.
    func newest(_ dir: URL, depth: Int, into out: inout [URL]) {
      guard out.count < 6, let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
      if depth == 0 {
        func date(_ u: URL) -> Date { (try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast }
        out += items.filter { $0.pathExtension == "jsonl" }.sorted { date($0) > date($1) }.prefix(6 - out.count)
        return
      }
      for d in items.filter({ $0.hasDirectoryPath }).sorted(by: { $0.lastPathComponent > $1.lastPathComponent }) {
        newest(d, depth: depth - 1, into: &out)
        if out.count >= 6 { return }
      }
    }
    var files: [URL] = []
    newest(root, depth: 3, into: &files)
    for file in files {
      guard let h = try? FileHandle(forReadingFrom: file) else { continue }
      defer { try? h.close() }
      let size = (try? h.seekToEnd()) ?? 0
      try? h.seek(toOffset: size > 400_000 ? size - 400_000 : 0)
      guard let data = try? h.readToEnd(),
            // Lossy on purpose: the cut can land inside a multi-byte character, and strict decoding then threw the whole file away.
            let parsed = CodexLimits.newest(in: String(decoding: data, as: UTF8.self)) else { continue }
      return LimitAgent(id: "chatgpt", name: "ChatGPT", logo: "openai-icon", brand: NSColor(hex: "#10A37F") ?? .systemGreen,
                        windows: parsed.map { LimitWindow(minutes: $0.minutes, remaining: $0.remaining, resetsAt: $0.resetsAt) },
                        url: URL(string: "https://chatgpt.com/codex/settings/usage"))
    }
    return nil
  }

  /// $CODEX_HOME if Komori was started with it (or it is set for GUI apps with launchctl setenv), otherwise ~/.codex.
  nonisolated static func codexHome() -> URL {
    if let v = ProcessInfo.processInfo.environment["CODEX_HOME"], !v.isEmpty {
      return URL(fileURLWithPath: (v as NSString).expandingTildeInPath, isDirectory: true)
    }
    return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
  }

  // MARK: Claude

  /// Usage response (claude.ai or OAuth) → agent. Only the windows that came back.
  nonisolated static func claudeAgent(_ j: [String: Any]) -> LimitAgent? {
    let iso = ISO8601DateFormatter()
    iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    let iso2 = ISO8601DateFormatter()
    var windows: [LimitWindow] = []
    // Windows come from the response: five_hour → 5 hours, seven_day → week.
    for (k, mins) in [("five_hour", 300), ("seven_day", 10080)] {
      // Window length comes from the response field name: five_hour, seven_day.
      guard let w = j[k] as? [String: Any], let u = (w["utilization"] as? NSNumber)?.doubleValue else { continue }
      let r = (w["resets_at"] as? String).flatMap { iso.date(from: $0) ?? iso2.date(from: $0) }
      windows.append(LimitWindow(minutes: mins, remaining: max(0, min(1, 1 - u / 100)), resetsAt: r))
    }
    guard !windows.isEmpty else { return nil }
    return LimitAgent(id: "claude", name: "Claude", logo: "claude-icon", brand: NSColor(hex: "#D97757") ?? .orange,
                      windows: windows, url: URL(string: "https://claude.ai"))
  }

  // MARK: Time labels

  /// In the table: today "15:20", later "Mon 9:00", for a month "Jan 1".
  static func shortReset(_ w: LimitWindow) -> String {
    if w.resetsAt == nil, let a = w.asOf { return clock(a) }
    guard let r = w.resetsAt else { return "—" }
    let f = DateFormatter()
    f.locale = Lang.locale
    if Calendar.current.isDateInToday(r) { f.dateFormat = Lang.hmShort }
    else if r.timeIntervalSinceNow < 6 * 86400 { f.dateFormat = (Lang.ru ? "EEEEEE " : "EEE ") + Lang.hmShort }
    else { f.dateFormat = "d MMM" }
    return f.string(from: r).replacingOccurrences(of: ".", with: "").lowercased()
  }

  /// Under the bar: "resets at 16:56, in 2 h 14 min", "resets Mon 9:00, in 3 days", "resets January 1, in 14 days".
  static func longReset(_ w: LimitWindow) -> String {
    if w.resetsAt == nil, let a = w.asOf { return L("данные на %@", clock(a)) }
    guard let r = w.resetsAt else { return L("лимит полный") }
    let f = DateFormatter()
    f.locale = Lang.locale
    let s = r.timeIntervalSinceNow
    let days = Int((s / 86400).rounded(.down))
    let when: String
    if Calendar.current.isDateInToday(r) { f.dateFormat = Lang.hmShort; when = L("обновится в %@", f.string(from: r)) }
    else if s < 6 * 86400 { f.dateFormat = (Lang.ru ? "EEEEEE " : "EEE ") + Lang.hmShort; when = L("обновится в %@", f.string(from: r).lowercased()) }
    else { f.dateFormat = Lang.ru ? "d MMMM" : "MMMM d"; when = L("обновится %@", f.string(from: r)) }
    let left: String
    if days >= 1 {
      left = Lang.ru ? "\(days) \(LimitWindow.ruPlural(days, "день", "дня", "дней"))" : "\(days) day\(days == 1 ? "" : "s")"
    } else {
      let h = Int(s / 3600), m = Int(s.truncatingRemainder(dividingBy: 3600) / 60)
      left = h > 0 ? L("%d ч %d мин", h, m) : L("%d мин", max(1, m))
    }
    return when + L(", через %@", left)
  }

  /// "7:48" today, "Tue 7:48" this week, otherwise "Jan 1".
  static func clock(_ d: Date) -> String {
    let f = DateFormatter()
    f.locale = Lang.locale
    if Calendar.current.isDateInToday(d) { f.dateFormat = Lang.hmShort }
    else if -d.timeIntervalSinceNow < 6 * 86400 { f.dateFormat = (Lang.ru ? "EEEEEE " : "EEE ") + Lang.hmShort }
    else { f.dateFormat = "d MMM" }
    return f.string(from: d).replacingOccurrences(of: ".", with: "")
  }

  /// Claude for people working in the Claude Mac app (Alex, Dec 18): the app itself
  /// writes the latest usage percentages to plan-usage-history.json. We only read that file; we never sign in or write anything.
  /// fh is the 5-hour window, sd the 7-day one (as percent used). The file has no reset times.
  /// Claude: from the Claude Code status line (live, with reset times) if it is connected and newer than the Claude app file.
  nonisolated static func claudeBest(statusURL: URL?) -> LimitAgent? {
    let desk = claudeDesktop()
    guard let statusURL, let (live, at) = StatusLineHook.claudeAgent(dataURL: statusURL) else { return desk }
    let deskURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Claude/plan-usage-history.json")
    let deskAt = (try? deskURL.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
    return at >= deskAt || desk == nil ? live : desk
  }

  nonisolated static func claudeDesktop() -> LimitAgent? {
    let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Claude/plan-usage-history.json")
    guard let d = try? Data(contentsOf: url), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
          let samples = j["samples"] as? [[String: Any]],
          let last = samples.max(by: { (($0["t"] as? NSNumber)?.doubleValue ?? 0) < (($1["t"] as? NSNumber)?.doubleValue ?? 0) }),
          let t = (last["t"] as? NSNumber)?.doubleValue, let u = last["u"] as? [String: Any] else { return nil }
    let at = Date(timeIntervalSince1970: t / 1000)
    var windows: [LimitWindow] = []
    for (k, mins) in [("fh", 300), ("sd", 10080)] {
      guard let used = (u[k] as? NSNumber)?.doubleValue else { continue }
      // The window has definitely reset if more than its length has passed since the sample.
      let stale = Date().timeIntervalSince(at) > Double(mins) * 60
      windows.append(LimitWindow(minutes: mins, remaining: stale ? 1 : max(0, min(1, 1 - used / 100)), resetsAt: nil, asOf: stale ? nil : at))
    }
    guard !windows.isEmpty else { return nil }
    return LimitAgent(id: "claude", name: "Claude", logo: "claude-icon", brand: NSColor(hex: "#D97757") ?? .orange,
                      windows: windows, url: URL(string: "https://claude.ai/settings/usage"))
  }

  static func logo(_ name: String) -> NSImage? {
    Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "Limits").flatMap(NSImage.init(contentsOf:))
  }

  static let red = DS.Palette.red

  /// Fake data: 1, 2 or 4 agents, as in Figma.
  static func demoAgents(_ n: Int) -> [LimitAgent] {
    let now = Date()
    let all = [
      LimitAgent(id: "antigravity", name: "Antigravity", logo: "antigravity", brand: NSColor(hex: "#5B8DEF")!,
                 windows: [LimitWindow(minutes: 300, remaining: 0.12, resetsAt: now + 2 * 3600 + 14 * 60),
                           LimitWindow(minutes: 10080, remaining: 0.58, resetsAt: now + 3 * 86400)], url: nil),
      LimitAgent(id: "claude", name: "Claude", logo: "claude-icon", brand: NSColor(hex: "#D97757")!,
                 windows: [LimitWindow(minutes: 300, remaining: 0.64, resetsAt: now + 3600 * 1.5),
                           LimitWindow(minutes: 10080, remaining: 0.41, resetsAt: now + 4 * 86400)], url: URL(string: "https://claude.ai")),
      LimitAgent(id: "cursor", name: "Cursor", logo: "cursor-icon", brand: NSColor(hex: "#E6E6E6")!,
                 windows: [LimitWindow(minutes: 43200, remaining: 0.72, resetsAt: now + 14 * 86400)], url: nil),
      LimitAgent(id: "chatgpt", name: "ChatGPT", logo: "openai-icon", brand: NSColor(hex: "#10A37F")!,
                 windows: [LimitWindow(minutes: 300, remaining: 0.9, resetsAt: now + 4 * 3600),
                           LimitWindow(minutes: 10080, remaining: 0.76, resetsAt: now + 5 * 86400)], url: nil),
    ]
    switch n {
    case 1: return [all[1]]
    case 2: return [all[1], all[3]]
    case 3: return [all[2]]
    default: return all
    }
  }
}

// MARK: - View

struct LimitLogo: View {
  let agent: LimitAgent
  var size: CGFloat = 32
  var body: some View {
    // White tile r = size/4, the mark larger than in Figma: 74% of the tile (Alex, Dec 18: "way too small").
    RoundedRectangle(cornerRadius: size / 4, style: .continuous)
      .fill(Color.white)
      .overlay {
        if let img = LimitsStore.logo(agent.logo) {
          Image(nsImage: img).resizable().interpolation(.high).aspectRatio(contentMode: .fit).frame(width: size * 0.74, height: size * 0.74)
        }
      }
      .frame(width: size, height: size)
  }
}

/// Ring 28: line 3, track white 14%, remaining in white (≤15% red), number inside.
struct LimitRing: View {
  let w: LimitWindow
  var body: some View {
    let c = w.low ? LimitsStore.red : Color.white
    ZStack {
      Circle().stroke(Color.white.opacity(0.14), lineWidth: 3)
      Circle().trim(from: 0, to: max(0.001, w.remaining))
        .stroke(c, style: StrokeStyle(lineWidth: 3, lineCap: .round))
        .rotationEffect(.degrees(-90))
      Text("\(Int((w.remaining * 100).rounded()))")
        .font(DS.Typo.captionNumber)
        .foregroundStyle(c)
    }
    .frame(width: 28, height: 28)
    .animation(T.spring(T.contentIn), value: w.remaining)
  }
}

struct LimitCell: View {
  let w: LimitWindow?
  /// Session 94, period wider (weekday names are longer), so the card's right padding stays.
  var width: CGFloat = 94
  var body: some View {
    // The ring always sits at the column's left edge: the time width on the right doesn't move it (Alex, Dec 18: rings in a column line up vertically).
    // Time is 8 pt from the ring, the ↻ icon 4 pt from the time.
    ZStack(alignment: .leading) {
      if let w {
        LimitRing(w: w)
        HStack(spacing: 4) {
          // Every time has a reset icon; "—" (window full, no time) has none.
          if w.resetsAt != nil || w.asOf != nil { Solar("restart-linear", size: 11).opacity(w.low ? 0.75 : 0.55) }
          Text(LimitsStore.shortReset(w))
            .font(.system(size: 11))
            .foregroundStyle(.white.opacity(w.low ? 0.75 : 0.55))
            .lineLimit(1)
            .fixedSize()
        }
        .padding(.leading, 28 + 8)
      } else {
        Text("—").font(.system(size: 13)).foregroundStyle(.white.opacity(0.25))
          .frame(width: 28, height: 28)
      }
    }
    .frame(width: width, alignment: .leading)
  }
}

struct LimitsPage: View {
  @Bindable var model: IslandModel
  var store = LimitsStore.shared

  static func height(_ agents: [LimitAgent]) -> CGFloat {
    let top: CGFloat = 32 + T.tabBarH + 8
    let extra: CGFloat = 0
    if agents.isEmpty { return top + 112 + extra + T.pad }
    if agents.count == 1 {
      // 12 + logo 36 + per window 14 + 47 + 14 at the bottom.
      return top + 12 + 36 + CGFloat(agents[0].windows.count) * (14 + 47) + 14 + extra + T.pad
    }
    // Table header 27 + rows of 48 and 1 pt lines.
    let n = CGFloat(agents.count)
    return top + 27 + n * 48 + (n - 1) + extra + T.pad
  }

  var body: some View {
    let agents = store.agents
    let shape = UnevenRoundedRectangle(cornerRadii: .init(topLeading: 12, bottomLeading: T.rInner, bottomTrailing: T.rInner, topTrailing: 12), style: .continuous)
    VStack(spacing: 0) {
      HStack(spacing: 0) {
        Spacer()
        IconTileButton(icon: "refresh-linear", size: 14, help: L("Обновить")) { store.refresh() }
          .rotationEffect(.degrees(store.loading ? 360 : 0))
          .animation(store.loading ? DS.Motion.spin : .default, value: store.loading)
      }
      .padding(.trailing, T.pad)
      .padding(.top, 4)
      .frame(height: 32, alignment: .top)
      .padding(.bottom, T.tabBarH + 8)

      VStack(spacing: 0) {
        if agents.isEmpty && store.loading {
          ProgressView(L("Загрузка…")).controlSize(.small).frame(maxWidth: .infinity, minHeight: 112)
        } else if agents.isEmpty {
          VStack(spacing: 4) {
            Text(L("Нет данных о лимитах")).font(DS.Typo.row)
            Text(L("Лимиты появятся, когда поработаешь в Claude, Codex или Antigravity CLI."))
              .font(.system(size: 12)).foregroundStyle(DS.Ink.secondary).multilineTextAlignment(.center)
            Button(L("Показать настройки")) { SettingsWindow.shared.show(.limits) }.buttonStyle(.plain)
          }
          .padding(.horizontal, 16)
          .frame(maxWidth: .infinity, minHeight: 112, maxHeight: 112)
        } else if agents.count == 1 {
          single(agents[0])
        } else {
          table(agents)
        }

      }
      .background(shape.fill(DS.Fill.card))
      .padding(.horizontal, T.pad)
      Spacer(minLength: 0)
    }
    .foregroundStyle(.white)
    .frame(width: T.expandedWidth, height: Self.height(agents), alignment: .top)
  }

  /// Column width from its longest label (Alex, Dec 18): ring 28 + 8 + ↻ 11 + 4 + time.
  /// This way the longest date has exactly the card's 12 padding on the right, in any language and for any dates.
  static func columnWidth(_ windows: [LimitWindow?], header: String) -> CGFloat {
    let f11 = NSFont.systemFont(ofSize: 11)
    let fh = NSFont.systemFont(ofSize: 11, weight: .medium)
    var widest: CGFloat = -1
    for case let w? in windows {
      let t = LimitsStore.shortReset(w) as NSString
      widest = max(widest, t.size(withAttributes: [.font: f11]).width)
    }
    let ring: CGFloat = 28
    let cell: CGFloat = widest < 0 ? ring : ring + 8 + 11 + 4 + ceil(widest)
    let head: CGFloat = ceil((header as NSString).size(withAttributes: [.font: fh]).width)
    return max(cell, head)
  }

  private func table(_ agents: [LimitAgent]) -> some View {
    let wS = Self.columnWidth(agents.map(\.session), header: L("Сессия"))
    let wP = Self.columnWidth(agents.map(\.period), header: L("Период"))
    return VStack(spacing: 0) {
      HStack(spacing: 8) {
        // We always show what's left, like most services (Alex, Dec 18); above the agents: "Left".
        Text(L("Осталось")).frame(maxWidth: .infinity, alignment: .leading)
        Text(L("Сессия")).frame(width: wS, alignment: .leading)
        Text(L("Период")).frame(width: wP, alignment: .leading).padding(.leading, 8)
      }
      .font(DS.Typo.meta)
      .foregroundStyle(DS.Ink.secondary)
      .padding(EdgeInsets(top: 10, leading: 12, bottom: 4, trailing: 12))
      .frame(height: 27)
      ForEach(Array(agents.enumerated()), id: \.element.id) { i, a in
        if i > 0 { Rectangle().fill(DS.Fill.plateHover).frame(height: 1).padding(.leading, 52) }
        HStack(spacing: 8) {
          LimitLogo(agent: a, size: 32)
          Text(a.name).font(.system(size: 15, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.85).frame(maxWidth: .infinity, alignment: .leading)
          LimitCell(w: a.session, width: wS)
          // 16 between columns: the session time doesn't stick to the period ring.
          LimitCell(w: a.period, width: wP).padding(.leading, 8)
        }
        .padding(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
        .frame(height: 48)
      }
    }
  }

  private func single(_ a: LimitAgent) -> some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack(spacing: 10) {
        LimitLogo(agent: a, size: 36)
        Text(a.name).font(.system(size: 17, weight: .semibold))
      }
      ForEach(a.windows.sorted { $0.minutes < $1.minutes }, id: \.minutes) { w in
        let c = w.low ? LimitsStore.red : Color.white
        VStack(alignment: .leading, spacing: 6) {
          HStack {
            Text(w.label).font(DS.Typo.bodyStrong)
            Spacer()
            HStack(spacing: 4) {
              Text(L("осталось")).font(.system(size: 13)).foregroundStyle(DS.Ink.secondary)
              Text("\(Int((w.remaining * 100).rounded()))%").font(.system(size: 13, weight: .semibold).monospacedDigit()).foregroundStyle(c)
            }
          }
          GeometryReader { g in
            ZStack(alignment: .leading) {
              Capsule().fill(DS.Fill.hover)
              Capsule().fill(c).frame(width: max(6, g.size.width * w.remaining))
            }
          }
          .frame(height: 6)
          HStack(spacing: 4) {
            Solar("restart-linear", size: 11).opacity(0.5)
            Text(LimitsStore.longReset(w)).font(.system(size: 11)).foregroundStyle(DS.Ink.secondary).lineLimit(1)
          }
        }
        .frame(height: 47)
      }
    }
    .padding(EdgeInsets(top: 12, leading: 12, bottom: 14, trailing: 12))
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

/// Right satellite: one Limits tab (Figma, flow 12): 44×44 capsule, 36×36 tab, stars-bold.
struct LimitsSatellite: View {
  @Bindable var model: IslandModel
  @State private var hover = false
  var body: some View {
    let on = model.page == .limits
    Button { model.setPage(.limits) } label: {
      ZStack {
        if on {
          Circle().fill(Color.white.opacity(0.14).shadow(.inner(color: .white.opacity(0.1), radius: 0, x: 0, y: 1)))
        }
        Solar(on ? "stars-bold" : "stars-linear", size: 18).opacity(on || hover ? 1 : 0.5)
      }
      .frame(width: 36, height: 36)
      .contentShape(Circle())
      .onHover { h in withAnimation(DS.Motion.hover) { hover = h } }
    }
    .buttonStyle(PressStyle(scale: 0.88))
    .islandTip(L("Лимиты"), keys: "5")
    .animation(T.spring(T.page), value: on)
    .padding(4)
    .background(Capsule(style: .continuous).fill(Color.black))
    .shadow(color: .black.opacity(0.45), radius: 25, y: 18)
    .shadow(color: .black.opacity(0.3), radius: 7, y: 4)
    .environment(\.colorScheme, .dark)
  }
}

/// "Running low" compact view: logo 22 and the percentage in red.
struct LimitLowCompact: View {
  let agent: LimitAgent
  let width: CGFloat
  var body: some View {
    HStack(spacing: 0) {
      LimitLogo(agent: agent, size: 22)
      Spacer(minLength: 0)
      Text("\(Int((agent.lowest * 100).rounded()))%")
        .font(.system(size: 13, weight: .semibold).monospacedDigit())
        .foregroundStyle(LimitsStore.red)
        .frame(minWidth: T.compactSlot, minHeight: T.compactSlot)
    }
    .padding(.horizontal, T.compactInset)
    .frame(width: width, height: T.notch.height)
  }
}

/// Reset banner B3: the plate fills with the brand colour left to right in 0.4 s, the colour leaves after 1.5 s.
struct LimitResetBanner: View {
  let agent: LimitAgent
  let window: LimitWindow
  @State private var fill: CGFloat = 0
  @State private var branded = true

  static let size = CGSize(width: 400, height: 100)

  var body: some View {
    let shape = UnevenRoundedRectangle(cornerRadii: .init(topLeading: 12, bottomLeading: 20, bottomTrailing: 20, topTrailing: 12), style: .continuous)
    let brand = Self.brandColor(agent.brand)
    let darkText = branded && Self.isLight(brand)
    VStack(spacing: 0) {
      HStack {
        Text(agent.name)
        Spacer()
        Text(L("только что"))
      }
      .font(DS.Typo.labelStrong)
      .foregroundStyle(.white.opacity(0.55))
      .frame(height: 32)

      HStack(spacing: 8) {
        LimitLogo(agent: agent, size: 40)
        VStack(alignment: .leading, spacing: 1) {
          Text(L("Лимит снова 100%")).font(DS.Typo.title)
          Text(window.resetPhrase).font(DS.Typo.label).opacity(0.6)
        }
        .foregroundStyle(darkText ? Color.black : Color.white)
        Spacer(minLength: 0)
        Button {
          if let u = agent.url { NSWorkspace.shared.open(u) }
        } label: {
          Text(L("Открыть")).font(DS.Typo.labelStrong).foregroundStyle(darkText ? .white : .black)
            .padding(.horizontal, 12).frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(darkText ? Color.black : Color.white))
        }
        .buttonStyle(PressStyle(scale: 0.92))
      }
      .padding(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 10))
      .frame(height: 56)
      .background {
        ZStack(alignment: .leading) {
          shape.fill(DS.Fill.card)
          GeometryReader { g in
            Rectangle().fill(brand).frame(width: g.size.width * fill).opacity(branded ? 1 : 0)
          }
          .clipShape(shape)
        }
      }
    }
    .padding(.horizontal, 12)
    .frame(width: Self.size.width, height: Self.size.height, alignment: .top)
    .onAppear {
      withAnimation(T.spring(T.contentIn)) { fill = 1 }
      DispatchQueue.main.asyncAfter(deadline: .now() + 1.9) { withAnimation(DS.Motion.flash) { branded = false } }
    }
  }

  /// A black or white brand colour is replaced with light grey.
  static func brandColor(_ c: NSColor) -> Color {
    guard let s = c.usingColorSpace(.sRGB) else { return Color(nsColor: c) }
    if s.saturationComponent < 0.08 && (s.brightnessComponent < 0.15 || s.brightnessComponent > 0.95) { return Color(red: 0.9, green: 0.9, blue: 0.9) }
    return Color(nsColor: s)
  }

  static func isLight(_ c: Color) -> Bool {
    guard let s = NSColor(c).usingColorSpace(.sRGB) else { return false }
    return 0.299 * s.redComponent + 0.587 * s.greenComponent + 0.114 * s.blueComponent > 0.6
  }
}
