import AppKit
import Observation
import SwiftUI

// MARK: - Данные

/// Окно лимита так, как его отдаёт сервис: длина окна, остаток и когда сбросится.
/// Подпись («5 часов», «Неделя», «Месяц») выводим из длины окна — не хардкодим под сервис (правило Alex, 18.12).
struct LimitWindow: Equatable {
  var minutes: Int
  /// Остаток 0…1.
  var remaining: Double
  var resetsAt: Date?
  /// Когда снято значение, если время сброса сервис не дал (файл приложения Claude).
  var asOf: Date? = nil

  var isShort: Bool { minutes <= 24 * 60 }
  var low: Bool { remaining <= 0.15 }

  /// «5 часов», «День», «Неделя», «Месяц».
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

  /// Для баннера сброса: «5-часовое окно сбросилось», «Недельный лимит сбросился».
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
  /// Файл логотипа в Resources/Limits.
  var logo: String
  var brand: NSColor
  var windows: [LimitWindow]
  var url: URL?

  var session: LimitWindow? { windows.filter(\.isShort).min { $0.minutes < $1.minutes } }
  var period: LimitWindow? { windows.filter { !$0.isShort }.min { $0.minutes < $1.minutes } }
  var lowest: Double { windows.map(\.remaining).min() ?? 1 }

  static func == (a: LimitAgent, b: LimitAgent) -> Bool { a.id == b.id && a.windows == b.windows && a.name == b.name }
}

/// Лимиты нейросетей: откуда реально берём данные.
/// • ChatGPT / Codex — из журналов Codex CLI (~/.codex/sessions), там после каждого ответа лежат rate_limits:
///   окна с длиной в минутах, процентом и временем сброса. Без сети и без ключей; свежие, пока Codex используют.
/// • Claude — только локальный файл приложения Claude (plan-usage-history.json). Токены Claude и вход на claude.ai
///   из Komori не используем: условия Anthropic запрещают сторонним приложениям вход Claude.ai и токены подписки.
/// • Cursor, Antigravity — публичного способа узнать лимиты нет, пока не показываем.
@Observable
final class LimitsStore {
  static let shared = LimitsStore()

  var agents: [LimitAgent] = []
  var loading = false
  /// Сработало для compact «осталось мало» и баннера сброса.
  @ObservationIgnored var onLow: ((LimitAgent, LimitWindow) -> Void)?
  @ObservationIgnored var onReset: ((LimitAgent, LimitWindow) -> Void)?
  @ObservationIgnored private var warned: Set<String> = []
  @ObservationIgnored private var timer: Timer?
  /// Подставные данные для проверки вида (komorictl limitsdemo N).
  @ObservationIgnored var demo: [LimitAgent]?

  func start() {
    refresh()
    // Всё читаем с диска, без сети — можно раз в минуту.
    timer = Timer(timeInterval: 60, repeats: true) { [weak self] _ in self?.refresh() }
    RunLoop.main.add(timer!, forMode: .common)
    // Сброс окна ловим по времени, без опроса сервиса: раз в 20 с смотрим, не прошло ли resetsAt.
    let t = Timer(timeInterval: 20, repeats: true) { [weak self] _ in self?.checkResets() }
    RunLoop.main.add(t, forMode: .common)
  }

  func refresh() {
    if let demo { apply(demo); return }
    loading = true
    Task { @MainActor in
      let want = (claude: Prefs.shared.limitsClaude, chatgpt: Prefs.shared.limitsChatGPT)
      let statusURL = ClaudeStatusLine.shared.connected ? ClaudeStatusLine.shared.dataURL : nil
      let list = await Task.detached(priority: .utility) { () -> [LimitAgent] in
        // Вход на claude.ai из Komori отложен (Alex, 18.12: риск для аккаунта). Claude — из файла приложения Claude.
        [want.chatgpt ? Self.codex() : nil, want.claude ? Self.claudeBest(statusURL: statusURL) : nil].compactMap { $0 }
      }.value
      self.claudeConnected = true
      self.loading = false
      self.apply(list)
    }
  }

  /// Есть ли вход в claude.ai в Komori: нет — во вкладке кнопка «Войти в Claude».
  var claudeConnected = true

  private func apply(_ list: [LimitAgent]) {
    // Порядок: сначала у кого меньше всего осталось.
    let sorted = list.sorted { $0.lowest < $1.lowest }
    if sorted != agents { withAnimation(T.spring(T.contentIn)) { agents = sorted } }
    for a in sorted {
      for w in a.windows where w.low {
        let key = "\(a.id)-\(w.minutes)-\(Int(w.resetsAt?.timeIntervalSince1970 ?? 0))"
        if !warned.contains(key) { warned.insert(key); onLow?(a, w) }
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
    let root = fm.homeDirectoryForCurrentUser.appendingPathComponent(".codex/sessions")
    // Самый свежий журнал: папки год/месяц/день, берём последние по имени.
    func newest(_ dir: URL, depth: Int) -> URL? {
      guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey]) else { return nil }
      if depth == 0 {
        return items.filter { $0.pathExtension == "jsonl" }.max {
          ((try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast)
            < ((try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast)
        }
      }
      for d in items.filter({ $0.hasDirectoryPath }).sorted(by: { $0.lastPathComponent > $1.lastPathComponent }) {
        if let f = newest(d, depth: depth - 1) { return f }
      }
      return nil
    }
    guard let file = newest(root, depth: 3), let h = try? FileHandle(forReadingFrom: file) else { return nil }
    defer { try? h.close() }
    let size = (try? h.seekToEnd()) ?? 0
    try? h.seek(toOffset: size > 400_000 ? size - 400_000 : 0)
    guard let data = try? h.readToEnd(), let text = String(data: data, encoding: .utf8) else { return nil }
    for line in text.split(separator: "\n").reversed() where line.contains("\"rate_limits\"") {
      guard let j = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
      func find(_ o: Any) -> [String: Any]? {
        if let d = o as? [String: Any] {
          if let r = d["rate_limits"] as? [String: Any] { return r }
          for v in d.values { if let r = find(v) { return r } }
        }
        return nil
      }
      guard let rl = find(j) else { continue }
      var windows: [LimitWindow] = []
      for k in ["primary", "secondary"] {
        guard let w = rl[k] as? [String: Any], let used = (w["used_percent"] as? NSNumber)?.doubleValue,
              let mins = (w["window_minutes"] as? NSNumber)?.intValue else { continue }
        var reset = (w["resets_at"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
        var rem = max(0, min(1, 1 - used / 100))
        // Окно уже сбросилось, а Codex с тех пор не запускали — значит, снова полное.
        if let r = reset, r < Date() { rem = 1; reset = nil }
        windows.append(LimitWindow(minutes: mins, remaining: rem, resetsAt: reset))
      }
      guard !windows.isEmpty else { return nil }
      return LimitAgent(id: "chatgpt", name: "ChatGPT", logo: "openai-icon", brand: NSColor(hex: "#10A37F") ?? .systemGreen,
                        windows: windows, url: URL(string: "https://chatgpt.com/codex"))
    }
    return nil
  }

  // MARK: Claude

  /// Ответ usage (claude.ai или OAuth) → агент. Окна только те, что пришли.
  nonisolated static func claudeAgent(_ j: [String: Any]) -> LimitAgent? {
    let iso = ISO8601DateFormatter()
    iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    let iso2 = ISO8601DateFormatter()
    var windows: [LimitWindow] = []
    // Окна берём из ответа: five_hour → 5 часов, seven_day → неделя.
    for (k, mins) in [("five_hour", 300), ("seven_day", 10080)] {
      // Длина окна — из имени поля ответа: five_hour, seven_day.
      guard let w = j[k] as? [String: Any], let u = (w["utilization"] as? NSNumber)?.doubleValue else { continue }
      let r = (w["resets_at"] as? String).flatMap { iso.date(from: $0) ?? iso2.date(from: $0) }
      windows.append(LimitWindow(minutes: mins, remaining: max(0, min(1, 1 - u / 100)), resetsAt: r))
    }
    guard !windows.isEmpty else { return nil }
    return LimitAgent(id: "claude", name: "Claude", logo: "claude-icon", brand: NSColor(hex: "#D97757") ?? .orange,
                      windows: windows, url: URL(string: "https://claude.ai"))
  }

  // MARK: Подписи времени

  /// В таблице: сегодня «15:20», дальше «пн 9:00», для месяца «1 янв».
  static func shortReset(_ w: LimitWindow) -> String {
    if w.resetsAt == nil, let a = w.asOf { return clock(a) }
    guard let r = w.resetsAt else { return "—" }
    let f = DateFormatter()
    f.locale = Lang.locale
    if Calendar.current.isDateInToday(r) { f.dateFormat = "H:mm" }
    else if r.timeIntervalSinceNow < 6 * 86400 { f.dateFormat = Lang.ru ? "EEEEEE H:mm" : "EEE H:mm" }
    else { f.dateFormat = "d MMM" }
    return f.string(from: r).replacingOccurrences(of: ".", with: "").lowercased()
  }

  /// Под полосой: «обновится в 16:56, через 2 ч 14 мин», «обновится в пн 9:00, через 3 дня», «обновится 1 января, через 14 дней».
  static func longReset(_ w: LimitWindow) -> String {
    if w.resetsAt == nil, let a = w.asOf { return L("данные на %@", clock(a)) }
    guard let r = w.resetsAt else { return L("лимит полный") }
    let f = DateFormatter()
    f.locale = Lang.locale
    let s = r.timeIntervalSinceNow
    let days = Int((s / 86400).rounded(.down))
    let when: String
    if Calendar.current.isDateInToday(r) { f.dateFormat = "H:mm"; when = L("обновится в %@", f.string(from: r)) }
    else if s < 6 * 86400 { f.dateFormat = Lang.ru ? "EEEEEE H:mm" : "EEE H:mm"; when = L("обновится в %@", f.string(from: r).lowercased()) }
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

  /// «7:48» сегодня, «вт 7:48» на неделе, иначе «1 янв».
  static func clock(_ d: Date) -> String {
    let f = DateFormatter()
    f.locale = Lang.locale
    if Calendar.current.isDateInToday(d) { f.dateFormat = "H:mm" }
    else if -d.timeIntervalSinceNow < 6 * 86400 { f.dateFormat = Lang.ru ? "EEEEEE H:mm" : "EEE H:mm" }
    else { f.dateFormat = "d MMM" }
    return f.string(from: d).replacingOccurrences(of: ".", with: "")
  }

  /// Claude для тех, кто работает в приложении Claude для Mac (Alex, 18.12): приложение само
  /// пишет последние проценты использования в plan-usage-history.json. Читаем только этот файл, ничего не входим и не пишем.
  /// fh — 5-часовое окно, sd — 7-дневное (в процентах использованного). Времени сброса в файле нет.
  /// Claude: из строки состояния Claude Code (живые, со временем сброса), если она подключена и свежее файла приложения Claude.
  nonisolated static func claudeBest(statusURL: URL?) -> LimitAgent? {
    let desk = claudeDesktop()
    guard let statusURL, let (live, at) = ClaudeStatusLine.agent(dataURL: statusURL) else { return desk }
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
      // Окно гарантированно сбросилось, если с замера прошло больше его длины.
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

  static let red = Color(red: 1, green: 0x69 / 255, blue: 0x61 / 255)

  /// Подставные данные: 1, 2 или 4 агента, как в Figma.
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

// MARK: - Вид

struct LimitLogo: View {
  let agent: LimitAgent
  var size: CGFloat = 32
  var body: some View {
    // Белая плитка r = size/4, знак крупнее, чем в Figma: 74% плитки (Alex, 18.12: «совсем мелкие»).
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

/// Кольцо 28: линия 3, дорожка white 14%, остаток белый (≤15% — красный), число внутри.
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
        .font(.system(size: 10, weight: .bold).monospacedDigit())
        .foregroundStyle(c)
    }
    .frame(width: 28, height: 28)
    .animation(T.spring(T.contentIn), value: w.remaining)
  }
}

struct LimitCell: View {
  let w: LimitWindow?
  /// Сессия 94, период шире (дни недели длиннее), чтобы справа оставался отступ карточки.
  var width: CGFloat = 94
  var body: some View {
    // Кольцо всегда в левом краю колонки: ширина времени справа его не двигает (Alex, 18.12: кольца в столбце на одной вертикали).
    // Время — в 8 pt от кольца, значок ↻ в 4 pt от времени.
    ZStack(alignment: .leading) {
      if let w {
        LimitRing(w: w)
        HStack(spacing: 4) {
          // Значок сброса — у каждого времени; «—» (окно полное, времени нет) без значка.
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
      // 12 + логотип 36 + на каждое окно 14 + 47 + 14 снизу.
      return top + 12 + 36 + CGFloat(agents[0].windows.count) * (14 + 47) + 14 + extra + T.pad
    }
    // Шапка таблицы 27 + строки по 48 и линии по 1.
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
          .animation(store.loading ? .linear(duration: 0.8).repeatForever(autoreverses: false) : .default, value: store.loading)
      }
      .padding(.trailing, T.pad)
      .padding(.top, 4)
      .frame(height: 32, alignment: .top)
      .padding(.bottom, T.tabBarH + 8)

      VStack(spacing: 0) {
        if agents.isEmpty {
          VStack(spacing: 4) {
            Text(L("Нет данных о лимитах")).font(.system(size: 14, weight: .medium))
            Text(L("Лимиты появятся, когда поработаешь в Claude или Codex."))
              .font(.system(size: 12)).foregroundStyle(.white.opacity(0.5)).multilineTextAlignment(.center)
          }
          .padding(.horizontal, 16)
          .frame(maxWidth: .infinity, minHeight: 112, maxHeight: 112)
        } else if agents.count == 1 {
          single(agents[0])
        } else {
          table(agents)
        }

      }
      .background(shape.fill(Color.white.opacity(0.06)))
      .padding(.horizontal, T.pad)
      Spacer(minLength: 0)
    }
    .foregroundStyle(.white)
    .frame(width: T.expandedWidth, height: Self.height(agents), alignment: .top)
  }

  /// Ширина колонки по самой длинной подписи в ней (Alex, 18.12): кольцо 28 + 8 + ↻ 11 + 4 + время.
  /// Так у самой длинной даты справа ровно отступ карточки 12, на любом языке и при любых датах.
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
        // Везде показываем остаток, как большинство сервисов (Alex, 18.12); над агентами — «Осталось».
        Text(L("Осталось")).frame(maxWidth: .infinity, alignment: .leading)
        Text(L("Сессия")).frame(width: wS, alignment: .leading)
        Text(L("Период")).frame(width: wP, alignment: .leading).padding(.leading, 8)
      }
      .font(.system(size: 11, weight: .medium))
      .foregroundStyle(.white.opacity(0.5))
      .padding(EdgeInsets(top: 10, leading: 12, bottom: 4, trailing: 12))
      .frame(height: 27)
      ForEach(Array(agents.enumerated()), id: \.element.id) { i, a in
        if i > 0 { Rectangle().fill(Color.white.opacity(0.07)).frame(height: 1).padding(.leading, 52) }
        HStack(spacing: 8) {
          LimitLogo(agent: a, size: 32)
          Text(a.name).font(.system(size: 15, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.85).frame(maxWidth: .infinity, alignment: .leading)
          LimitCell(w: a.session, width: wS)
          // Между колонками 16: время сессии не липнет к кольцу периода.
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
            Text(w.label).font(.system(size: 13, weight: .semibold))
            Spacer()
            HStack(spacing: 4) {
              Text(L("осталось")).font(.system(size: 13)).foregroundStyle(.white.opacity(0.5))
              Text("\(Int((w.remaining * 100).rounded()))%").font(.system(size: 13, weight: .semibold).monospacedDigit()).foregroundStyle(c)
            }
          }
          GeometryReader { g in
            ZStack(alignment: .leading) {
              Capsule().fill(Color.white.opacity(0.1))
              Capsule().fill(c).frame(width: max(6, g.size.width * w.remaining))
            }
          }
          .frame(height: 6)
          HStack(spacing: 4) {
            Solar("restart-linear", size: 11).opacity(0.5)
            Text(LimitsStore.longReset(w)).font(.system(size: 11)).foregroundStyle(.white.opacity(0.5)).lineLimit(1)
          }
        }
        .frame(height: 47)
      }
    }
    .padding(EdgeInsets(top: 12, leading: 12, bottom: 14, trailing: 12))
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

/// Правый спутник: одна вкладка «Лимиты» (Figma, флоу 12): капсула 44×44, вкладка 36×36, stars-bold.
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
      .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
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

/// Compact «осталось мало»: логотип 22 и процент красным.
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

/// Баннер сброса B3: плашка за 0,4 с заливается цветом бренда слева направо, через 1,5 с цвет уходит.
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
      .font(.system(size: 12, weight: .semibold))
      .foregroundStyle(.white.opacity(0.55))
      .frame(height: 32)

      HStack(spacing: 8) {
        LimitLogo(agent: agent, size: 40)
        VStack(alignment: .leading, spacing: 1) {
          Text(L("Лимит снова 100%")).font(.system(size: 16, weight: .bold))
          Text(window.resetPhrase).font(.system(size: 12, weight: .medium)).opacity(0.6)
        }
        .foregroundStyle(darkText ? Color.black : Color.white)
        Spacer(minLength: 0)
        Button {
          if let u = agent.url { NSWorkspace.shared.open(u) }
        } label: {
          Text(L("Открыть")).font(.system(size: 12, weight: .semibold)).foregroundStyle(darkText ? .white : .black)
            .padding(.horizontal, 12).frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(darkText ? Color.black : Color.white))
        }
        .buttonStyle(PressStyle(scale: 0.92))
      }
      .padding(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 10))
      .frame(height: 56)
      .background {
        ZStack(alignment: .leading) {
          shape.fill(Color.white.opacity(0.06))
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
      withAnimation(.easeOut(duration: 0.4)) { fill = 1 }
      DispatchQueue.main.asyncAfter(deadline: .now() + 1.9) { withAnimation(.easeOut(duration: 0.35)) { branded = false } }
    }
  }

  /// Чёрный или белый фирменный цвет — заменяем светло-серым.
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
