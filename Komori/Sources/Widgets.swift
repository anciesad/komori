import AppKit
import Observation
import KomoriCore
import SwiftUI

// MARK: - Model

/// Widgets (Figma, flow 15): their own tab of tiles and a row of chips under the player.
/// All sources are free and keyless; the data comes straight to the Mac.
enum WidgetKind: String, Codable, CaseIterable {
  case crypto, rate, weather, load, custom, clocks, sun, countdown, pr, calendar

  /// Gallery order follows the mockup; the calendar was added later (Alex, Dec 20).
  static let gallery: [WidgetKind] = [.crypto, .rate, .weather, .load, .custom, .clocks, .sun, .countdown, .pr, .calendar]

  var title: String {
    switch self {
    case .crypto: L("Крипта")
    case .rate: L("Курс валют")
    case .weather: L("Погода")
    case .load: L("Нагрузка Mac")
    case .custom: L("Свой виджет")
    case .clocks: L("Мировые часы")
    case .sun: L("Восход и закат")
    case .countdown: L("Обратный отсчёт")
    case .pr: L("PR в GitHub")
    case .calendar: L("Календарь")
    }
  }

  /// Second line in the gallery: where the data comes from.
  var source: String {
    switch self {
    case .crypto: "Coinbase"
    case .rate: L("центробанки")
    case .weather: "Open-Meteo"
    case .load: L("этот Mac")
    case .custom: L("Быстрые команды")
    case .clocks: L("часовые пояса")
    case .sun: L("по городу")
    case .countdown: L("своя дата")
    case .pr: "GitHub"
    case .calendar: L("календари Mac")
    }
  }

  /// A short name for the island header: about 70 pt fit to the left of the camera.
  var short: String {
    switch self {
    case .crypto: L("Крипта")
    case .rate: L("Курс")
    case .weather: L("Погода")
    case .load: L("Нагрузка")
    case .custom: L("Свой виджет")
    case .clocks: L("Часы")
    case .sun: L("Солнце")
    case .countdown: L("Отсчёт")
    case .pr: "PR"
    case .calendar: L("Календарь")
    }
  }

  var icon: String {
    switch self {
    case .crypto: "dollar-minimalistic-bold"
    case .rate: "dollar-linear"
    case .weather: "cloud-sun-2-bold"
    case .load: "cpu-bold"
    case .custom: "layers-minimalistic-bold"
    case .clocks: "clock-circle-bold"
    case .sun: "sunset-bold"
    case .countdown: "hourglass-bold"
    case .pr: "github-bold"
    case .calendar: "calendar-bold"
    }
  }
}

enum WidgetSize: String, Codable { case half, full }

struct WidgetConfig: Codable, Identifiable, Equatable {
  var id = UUID()
  var kind: WidgetKind
  var size: WidgetSize = .half
  /// Show in the strip under the player (up to three).
  var strip = false
  /// Kind parameters: coin, city, shortcut…
  var p: [String: String] = [:]

  subscript(_ k: String) -> String { get { p[k] ?? "" } set { p[k] = newValue } }

  /// An image from a Shortcut only lives at full width.
  var effectiveSize: WidgetSize { kind == .custom && self["type"] == "image" ? .full : size }

  static func make(_ kind: WidgetKind) -> WidgetConfig {
    var c = WidgetConfig(kind: kind)
    switch kind {
    case .crypto: c.p = ["coin": "BTC", "cur": WRate.defaults()["to"] ?? "USD"]
    case .rate: c.p = WRate.defaults()
    case .weather, .sun:
      // An empty city means "home": from the Mac's time zone, the name in the interface language.
      c.p = [:]
      if kind == .weather { c.size = .full }
    case .load: c.size = .full
    case .custom: c.p = ["type": "number", "every": "15"]
    case .clocks:
      let mine = TimeZone.current.identifier
      let pick = ["America/New_York", "Europe/London", "Asia/Tokyo", "Europe/Berlin"].filter { $0 != mine }
      c.p = ["tz1": pick[0], "tz2": pick[1], "tz3": pick[2]]
    case .countdown:
      let f = WFmt.iso
      c.p = ["title": L("Новый год"), "from": f.string(from: Date()),
             "date": f.string(from: Calendar.current.date(from: DateComponents(year: Calendar.current.component(.year, from: Date()) + 1, month: 1, day: 1)) ?? Date())]
    case .pr: c.p = [:]
    case .calendar: c.size = .full
    }
    return c
  }
}

/// A searchable list on the tab: city, Shortcut, time zone.
struct WidgetPicker: Equatable {
  /// currency: the rate currency in a settings slot ("cur", "cur2", "cur3", "to"); coin: a coin.
  enum Kind: Equatable { case city, shortcut, zone(String), currency(String), coin }
  struct Row: Equatable, Identifiable {
    var id: String
    var title: String
    var sub: String
    var on = false
    var values: [String: String] = [:]
    /// A flag or logo instead of the list's generic icon.
    var logo = ""
    /// A section header ("Popular", "All currencies"): not selectable.
    var header = false
  }
  var kind: Kind
  var query = ""
  var rows: [Row] = []
  var loading = false

  var title: String {
    switch kind {
    case .city: L("Город")
    case .shortcut: L("Команда")
    case .zone: L("Город")
    case .currency: L("Валюта")
    case .coin: L("Монета")
    }
  }
  var prompt: String {
    switch kind {
    case .shortcut: L("Поиск команд")
    case .currency: L("Поиск валюты")
    case .coin: L("Поиск монеты")
    default: L("Поиск города")
    }
  }
}

// MARK: - Store

@Observable
final class WidgetStore {
  static let shared = WidgetStore()

  enum Mode: String { case view, edit, gallery, settings, picker, detail }
  struct Removed: Equatable { var cfg: WidgetConfig; var index: Int; var until: Date }
  struct Drag: Equatable { var id: UUID; var at: CGPoint; var grab: CGSize }

  private(set) var items: [WidgetConfig] = []
  private(set) var mode: Mode = .view
  /// A draft on the settings page: saved only on Save / Add.
  var draft: WidgetConfig?
  private(set) var draftNew = false
  private var settingsFrom: Mode = .edit
  private var galleryFrom: Mode = .edit
  var picker: WidgetPicker?
  private(set) var detail: UUID?
  /// Chart period on the crypto details page.
  var period = "day"
  var loadSort: LoadProcess.Metric = .memory
  var loadGroupID: String?
  var loadGroup: SystemLoad.Proc? {
    guard let loadGroupID else { return nil }
    return SystemLoad.shared.procs.first { $0.id == loadGroupID }
  }
  @ObservationIgnored private(set) var detailFromPlayer = false
  private(set) var removed: Removed?
  /// A tile that was just saved: outlined for a second.
  private(set) var flash: UUID?
  var drag: Drag?
  /// The player chip whose details sheet is open.
  private(set) var stripOpen: UUID?
  /// Ticks once a second while widgets are on screen: clocks, countdown, "5 min ago".
  private(set) var now = Date()
  /// Only for debug snapshots (`w hover`): show the hover states without a mouse.
  var debugHover = false
  /// The digit change spring: the same as for volume and brightness.
  static let roll = DS.Motion.roll

  @ObservationIgnored var onLayout: (() -> Void)?
  @ObservationIgnored private var timer: Timer?
  @ObservationIgnored private var shows: Set<String> = []
  @ObservationIgnored private var hiddenAt = Date.distantPast
  @ObservationIgnored private var lastMove: CFTimeInterval = 0
  @ObservationIgnored private var pickerTask: Task<Void, Never>?

  private var file: URL { ShelfStore.shared.dir.deletingLastPathComponent().appendingPathComponent("widgets.json") }

  var visible: Bool { !shows.isEmpty }

  /// The title in the island header: depends on what's open on the tab.
  var title: String {
    switch mode {
    case .view: L("Виджеты")
    case .edit: L("Правка")
    case .gallery: L("Добавить")
    case .settings: draft?.kind.short ?? L("Виджеты")
    case .picker: picker?.title ?? L("Виджеты")
    case .detail:
      if let c = detailItem, c.kind == .crypto { WCoins.name(c["coin"]) } else { detailItem?.kind.short ?? L("Виджеты") }
    }
  }
  var strip: [WidgetConfig] { Array(items.filter(\.strip).prefix(3)) }
  var stripFull: Bool { items.filter(\.strip).count >= 3 }
  var canGoBack: Bool { mode == .gallery || mode == .settings || mode == .picker || mode == .detail }

  /// The small set a new user starts with (Alex, 20.12): weather and Mac load, both also in the player strip,
  /// and a pair of half tiles with Bitcoin and exchange rates. Anything can be removed.
  static var starter: [WidgetConfig] {
    func make(_ k: WidgetKind, _ s: WidgetSize, strip: Bool = false) -> WidgetConfig {
      var c = WidgetConfig.make(k); c.size = s; c.strip = strip
      return c
    }
    return [make(.weather, .full, strip: true), make(.crypto, .half), make(.rate, .half), make(.load, .full, strip: true)]
  }

  func start() {
    // "Never had widgets" and "removed them all" both look like an empty list, so remember that a set existed:
    // an empty file after that is the user's choice and stays empty. No file at all (first launch, lost data)
    // or an unreadable one gets the starter set.
    let seededKey = "widgetsSeeded"
    let defaults = UserDefaults.standard
    let data = try? Data(contentsOf: file)
    let list = data.flatMap { try? JSONDecoder().decode([WidgetConfig].self, from: $0) }
    if let list, !list.isEmpty || defaults.bool(forKey: seededKey) {
      items = list
    } else {
      // Keep an unreadable file next to the new one instead of overwriting the user's set.
      if let data, list == nil, !data.isEmpty { try? data.write(to: file.deletingPathExtension().appendingPathExtension("unreadable.json")) }
      items = Self.starter
      save()
      komoriLog("widgets: starter set installed")
    }
    defaults.set(true, forKey: seededKey)
    let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
    RunLoop.main.add(t, forMode: .common)
    timer = t
    feed()
  }

  private func save() {
    if let d = try? JSONEncoder().encode(items) { try? d.write(to: file, options: .atomic) }
  }

  private func changed(_ anim: Animation? = T.spring(T.page), _ body: () -> Void) {
    withAnimation(anim, body)
    onLayout?()
    feed()
  }

  // MARK: Screen

  /// The tab or the player strip appeared on screen / went away: this decides whether to pull live data.
  func show(_ who: String, _ on: Bool) {
    let was = visible
    if on { shows.insert(who) } else { shows.remove(who) }
    if on {
      // The island was closed in the middle of setup and reopened later: start from the tiles.
      if !was, Date().timeIntervalSince(hiddenAt) > 90, mode != .view { reset() }
      now = Date()
    } else if shows.isEmpty {
      hiddenAt = Date()
      drag = nil
    }
    feed()
  }

  func reset() {
    loadGroupID = nil
    mode = .view; draft = nil; picker = nil; detail = nil; drag = nil
    onLayout?()
  }

  private func tick() {
    let d = Date()
    if let r = removed, d >= r.until { changed { removed = nil } }
    if visible { withAnimation(Self.roll) { now = d } }
    SystemLoad.shared.tick(live: visible && uses(.load))
    ShortcutFeed.shared.tick(items)
    if visible, Int(d.timeIntervalSince1970) % 5 == 0 { feed() }
  }

  private func uses(_ k: WidgetKind) -> Bool { items.contains { $0.kind == k } || draft?.kind == k }

  /// Tell the sources what's needed right now.
  func feed() {
    var all = items
    if let draft { all.append(draft) }
    var coins = Set<String>(), curs = Set<String>(), places = Set<String>(), prs = Set<String>()
    for c in all {
      switch c.kind {
      case .crypto: coins.insert(CryptoFeed.key(c))
      case .rate:
          // The player chip shows all three currencies even for a small tile.
        for p in WRate.pairs(c, max: c.strip ? 3 : WRate.count(c)) { curs.insert(p) }
      case .weather, .sun:
        // No home city yet: Komori started offline, or the Mac moved to another time zone.
        if let k = WeatherFeed.key(c) { places.insert(k) } else if visible { Geo.warm() }
      case .pr: if let k = GitHubFeed.key(c) { prs.insert(k) }
      case .calendar: if visible { CalendarFeed.shared.want() }
      default: break
      }
    }
    CryptoFeed.shared.want(coins, live: visible)
    if visible {
      RatesFeed.shared.want(curs.filter { !$0.isEmpty })
      WeatherFeed.shared.want(places)
      GitHubFeed.shared.want(prs)
    }
  }

  // MARK: Modes

  func startEdit() { changed { mode = .edit; detail = nil } }
  func done() { changed { mode = .view; drag = nil } }

  func openGallery() {
    changed { galleryFrom = mode == .edit ? .edit : .view; mode = .gallery }
  }

  func pick(_ kind: WidgetKind) {
    changed { draft = .make(kind); draftNew = true; mode = .settings }
    if kind == .custom { ShortcutFeed.shared.loadNames() }
  }

  func configure(_ id: UUID) {
    guard let c = items.first(where: { $0.id == id }) else { return }
    changed { settingsFrom = mode == .edit ? .edit : .view; draft = c; draftNew = false; detail = nil; mode = .settings }
    if c.kind == .custom { ShortcutFeed.shared.loadNames() }
  }

  /// The widget page shows changes right away: the draft changes and the tile above redraws.
  func edit(_ body: (inout WidgetConfig) -> Void) {
    guard var d = draft else { return }
    body(&d)
    guard d != draft else { return }
    changed { draft = d }
  }

  func saveDraft() {
    guard var d = draft else { return }
    if d.strip, !(items.first { $0.id == d.id }?.strip ?? false), stripFull { d.strip = false }
    let id = d.id
    changed {
      if let i = items.firstIndex(where: { $0.id == id }) { items[i] = d } else { items.append(d) }
      mode = draftNew ? .edit : settingsFrom
      draft = nil
      flash = id
    }
    save()
    if d.kind == .custom { ShortcutFeed.shared.run(d) }
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) { [weak self] in
      guard let self, self.flash == id else { return }
      withAnimation(DS.Motion.flash) { self.flash = nil }
    }
  }

  func back() {
    switch mode {
    case .picker: changed { mode = .settings; picker = nil }
    case .settings: changed { mode = draftNew ? .gallery : settingsFrom; draft = nil }
    case .gallery: changed { mode = galleryFrom }
    case .detail:
      if detailItem?.kind == .load, loadGroup != nil {
        withAnimation(DS.Motion.state) { loadGroupID = nil }
      } else {
        changed { mode = .view; detail = nil; loadGroupID = nil }
      }
    case .edit: done()
    case .view: break
    }
  }

  /// fromPlayer: came from a player chip, so "back" returns to the player, not to the tiles.
  func openDetail(_ id: UUID, fromPlayer: Bool = false) {
    guard let c = items.first(where: { $0.id == id }), [.crypto, .weather, .load].contains(c.kind) else { return }
    loadGroupID = nil
    detailFromPlayer = fromPlayer
    changed { period = "day"; detail = id; draft = nil; picker = nil; mode = .detail }
    if c.kind == .load { SystemLoad.shared.refreshTop() }
  }

  /// A widget chip without a details page: show the tab with tiles and highlight its tile.
  func focus(_ id: UUID) {
    changed { mode = .view; draft = nil; picker = nil; detail = nil; flash = id }
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak self] in
      guard let self, self.flash == id else { return }
      withAnimation(DS.Motion.flash) { self.flash = nil }
    }
  }

  var detailItem: WidgetConfig? { detail.flatMap { id in items.first { $0.id == id } } }

  // MARK: Changes

  func remove(_ id: UUID) {
    guard let i = items.firstIndex(where: { $0.id == id }) else { return }
    let c = items[i]
    changed {
      items.remove(at: i)
      removed = Removed(cfg: c, index: i, until: Date().addingTimeInterval(5))
      if stripOpen == id { stripOpen = nil }
      if mode == .settings || mode == .picker { mode = draftNew ? .edit : settingsFrom; draft = nil; picker = nil }
      if mode == .detail { mode = .view; detail = nil }
    }
    save()
  }

  func undoRemove() {
    guard let r = removed else { return }
    var cfg = r.cfg
    // Another widget may have taken its place in the player strip meanwhile.
    if cfg.strip && stripFull { cfg.strip = false }
    changed {
      items.insert(cfg, at: min(r.index, items.count))
      removed = nil
    }
    save()
  }

  func setSize(_ id: UUID, _ s: WidgetSize) {
    guard let i = items.firstIndex(where: { $0.id == id }), items[i].size != s else { return }
    changed { items[i].size = s }
    save()
  }

  func toggleStrip(_ id: UUID) {
    guard let i = items.firstIndex(where: { $0.id == id }) else { return }
    if !items[i].strip && stripFull { return }
    changed {
      items[i].strip.toggle()
      if !items[i].strip, stripOpen == id { stripOpen = nil }
    }
    save()
  }

  func toggleSheet(_ id: UUID?) {
    changed(T.spring(T.page)) { stripOpen = stripOpen == id ? nil : id }
  }

  func closeSheet() {
    guard stripOpen != nil else { return }
    changed(T.spring(T.page)) { stripOpen = nil }
  }

  /// A tile is being dragged: over another tile it takes that tile's place and the rest make room.
  func dragMoved(_ id: UUID, at p: CGPoint, grab: CGSize, cells: [WidgetLayout.Cell]) {
    drag = Drag(id: id, at: p, grab: grab)
    let t = CACurrentMediaTime()
    guard t - lastMove > 0.22, let from = items.firstIndex(where: { $0.id == id }),
          let hit = cells.first(where: { $0.id != id && $0.rect.contains(p) }),
          let to = items.firstIndex(where: { $0.id == hit.id }) else { return }
    lastMove = t
    changed {
      let c = items.remove(at: from)
      items.insert(c, at: to)
    }
  }

  func dragEnded() {
    guard drag != nil else { return }
    withAnimation(T.spring(T.page)) { drag = nil }
    save()
  }

  // MARK: Searchable lists

  func openPicker(_ kind: WidgetPicker.Kind) {
    changed { picker = WidgetPicker(kind: kind); mode = .picker }
    search("")
  }

  func search(_ q: String) {
    guard var p = picker else { return }
    p.query = q
    pickerTask?.cancel()
    let d = draft
    switch p.kind {
    case .shortcut:
      let all = ShortcutFeed.shared.names
      let cur = d?["cmd"] ?? ""
      p.rows = all.filter { q.isEmpty || $0.localizedCaseInsensitiveContains(q) }.map { n in
        let last = ShortcutFeed.shared.last[n]
        return .init(id: n, title: n, sub: last.map { L("последний раз: %@", $0) } ?? L("ещё не запускалась"), on: n == cur, values: ["cmd": n])
      }
      p.loading = all.isEmpty && ShortcutFeed.shared.loadingNames
      picker = p
    case .zone(let slot):
      let cur = d?[slot] ?? ""
      let ql = q.lowercased()
      let list = WFmt.zones.filter { ql.isEmpty || $0.city.lowercased().contains(ql) || $0.id.lowercased().contains(ql) }
      p.rows = list.prefix(60).map { z in
        .init(id: z.id, title: z.city, sub: WFmt.offsetLabel(z.id, now: Date()), on: z.id == cur, values: [slot: z.id])
      }
      picker = p
    case .currency(let slot):
      p.rows = WCurrencies.rows(q, selected: slot == "to" ? (d.map { WRate.to($0) } ?? "") : d?[slot] ?? "", slot: slot)
      picker = p
    case .coin:
      p.rows = WCoins.rows(q, selected: d?["coin"] ?? "", cur: d?["cur"] ?? "USD")
      picker = p
      // The coin list is checked against the exchange once a day; if a different one arrives, redraw.
      WCatalog.refreshCoins { [weak self] in
        guard let self, let p = self.picker, p.kind == .coin else { return }
        self.search(p.query)
      }
    case .city:
      if q.trimmingCharacters(in: .whitespaces).count < 2 {
        let h = Geo.home
        p.rows = [.init(id: "home", title: h.name, sub: L("по часовому поясу Mac"), on: d?["city"].isEmpty ?? true, values: ["city": "", "lat": "", "lon": ""])]
        p.loading = false
        picker = p
        return
      }
      p.loading = true
      picker = p
      pickerTask = Task { @MainActor in
        try? await Task.sleep(for: .milliseconds(280))
        if Task.isCancelled { return }
        let found = await Geo.search(q)
        if Task.isCancelled { return }
        guard var p = self.picker, p.kind == .city, p.query == q else { return }
        p.loading = false
        p.rows = found.map { .init(id: "\($0.lat),\($0.lon)", title: $0.name, sub: "", on: false, values: ["city": $0.name, "lat": $0.lat, "lon": $0.lon]) }
        withAnimation(T.spring(T.page)) { self.picker = p }
        self.onLayout?()
      }
    }
    onLayout?()
  }

  func choose(_ row: WidgetPicker.Row) {
    guard !row.header, var d = draft else { return }
    for (k, v) in row.values { d[k] = v }
    if picker?.kind == .shortcut, d["label"].isEmpty { d["label"] = row.title }
    changed { draft = d; picker = nil; mode = .settings }
    if d.kind == .custom { ShortcutFeed.shared.run(d) }
  }

  // MARK: Debug

  /// Debug: a set of the named kinds at one size, "w mix full crypto rate weather". For checking text.
  func mix(_ size: WidgetSize, _ kinds: [String]) {
    let list = kinds.compactMap { WidgetKind(rawValue: $0) }.map { k -> WidgetConfig in
      var c = WidgetConfig.make(k); c.size = size
      if k == .pr { c["repo"] = "cli/cli"; c["num"] = "15386" }
      return c
    }
    changed { items = list; mode = .view; draft = nil; detail = nil; picker = nil; removed = nil; stripOpen = nil }
    save()
  }

  /// A set like in the mockup: for screenshots and first-run.
  func demo(_ n: Int) {
    var list: [WidgetConfig] = []
    func add(_ k: WidgetKind, _ s: WidgetSize, strip: Bool = false, _ p: [String: String] = [:]) {
      var c = WidgetConfig.make(k); c.size = s; c.strip = strip
      for (a, b) in p { c[a] = b }
      list.append(c)
    }
    switch n {
    case 0: break
    case 2:
      add(.load, .full); add(.crypto, .half, strip: true); add(.crypto, .half, ["coin": "ETH"]); add(.weather, .half, strip: true); add(.clocks, .half)
      add(.countdown, .half); add(.sun, .half); add(.rate, .full); add(.sun, .full); add(.clocks, .full); add(.countdown, .full); add(.crypto, .full)
    case 3:
      add(.weather, .half); add(.load, .half); add(.crypto, .full, strip: true)
    case 4:
      add(.clocks, .full); add(.sun, .full); add(.countdown, .full)
    case 5:
      add(.rate, .full); add(.pr, .full, ["repo": "cli/cli", "num": "15386"]); add(.clocks, .half); add(.sun, .half)
      add(.countdown, .half); add(.pr, .half, ["repo": "cli/cli", "num": "15386"])
    case 6:
      add(.weather, .full, strip: true, ["hours": "1"]); add(.crypto, .half, strip: true, ["coin": "ETH"]); add(.weather, .half)
    case 7:
      add(.calendar, .full, strip: true); add(.calendar, .half); add(.load, .half)
    default:
      add(.crypto, .half, strip: true); add(.rate, .half); add(.weather, .full, strip: true); add(.load, .full, strip: true)
    }
    changed { items = list; mode = .view; draft = nil; detail = nil; picker = nil; removed = nil; stripOpen = nil }
    save()
  }
}

// MARK: - Tile layout

/// Half-row tiles go in pairs, full-width ones take a whole row. Heights come from the mockup,
/// so we compute the frames ourselves: dragging also uses them to know which tile the pointer is over.
struct WidgetLayout {
  struct Cell: Identifiable, Equatable {
    var id: UUID
    var rect: CGRect
    var bl: CGFloat = 12
    var br: CGFloat = 12
  }
  static let width: CGFloat = 356
  static let gap: CGFloat = 8
  static let halfW: CGFloat = 174

  var cells: [Cell] = []
  var height: CGFloat = 0

  init(_ items: [WidgetConfig], roundLast: Bool) {
    var y: CGFloat = 0
    var i = 0
    var rows: [[Int]] = []
    while i < items.count {
      if items[i].effectiveSize == .half, i + 1 < items.count, items[i + 1].effectiveSize == .half { rows.append([i, i + 1]); i += 2 }
      else { rows.append([i]); i += 1 }
    }
    for (r, row) in rows.enumerated() {
      let h = row.map { Self.tileHeight(items[$0]) }.max() ?? 0
      let last = roundLast && r == rows.count - 1
      for (k, idx) in row.enumerated() {
        let full = items[idx].effectiveSize == .full
        let rect = CGRect(x: k == 0 ? 0 : Self.halfW + Self.gap, y: y, width: full ? Self.width : Self.halfW, height: h)
        cells.append(Cell(id: items[idx].id, rect: rect,
                          bl: last && k == 0 ? T.rInner : 12,
                          br: last && (full || k == 1) ? T.rInner : 12))
      }
      y += h + (r == rows.count - 1 ? 0 : Self.gap)
    }
    height = y
  }

  static func tileHeight(_ c: WidgetConfig) -> CGFloat {
    let full = c.effectiveSize == .full
    switch c.kind {
    case .crypto: return full ? 172 : 87
    case .rate: return full ? 105 : 87
    case .weather: return full ? (c["hours"] == "1" ? 161 : 70) : 87
    case .load: return full ? 95 : 132
    case .custom:
      switch c["type"] {
      case "image": return 146
      case "text": return full ? 87 : 97
      default: return full ? (Double(c["goal"]) ?? 0 > 0 ? 106 : 87) : 87
      }
    case .clocks: return full ? 104 : 87
    case .sun: return full ? 135 : 87
    case .countdown: return full ? 106 : 87
    case .pr: return full ? 85 : 81
    case .calendar: return full ? 110 : 87
    }
  }
}

// MARK: - Formatting

enum WFmt {
  static let green = DS.Palette.green
  static let red = DS.Palette.red
  static let yellow = DS.Palette.yellow
  static let orange = DS.Palette.orange
  static let purple = DS.Palette.purple

  static let iso: DateFormatter = {
    let f = DateFormatter()
    f.calendar = Calendar(identifier: .gregorian)
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "yyyy-MM-dd"
    return f
  }()

  /// "104 380", "3 912", "0.4821": no cents for large values, precise for small ones.
  static func num(_ v: Double, digits: Int? = nil) -> String {
    let f = NumberFormatter()
    f.numberStyle = .decimal
    f.locale = Lang.locale
    if Lang.ru { f.groupingSeparator = "\u{00A0}" }
    let a = abs(v)
    let d = digits ?? priceDigits(a)
    f.minimumFractionDigits = d
    f.maximumFractionDigits = d
    return f.string(from: NSNumber(value: v)) ?? "\(v)"
  }

  /// Decimal places for a price: 104 380 · 3.91 · 0.4821 · 0.004821 · 0.00001234.
  static func priceDigits(_ a: Double) -> Int { a >= 1000 ? 0 : a >= 1 ? 2 : a >= 0.01 ? 4 : a >= 0.0001 ? 6 : 8 }

  static func money(_ v: Double, _ cur: String, digits: Int? = nil) -> String {
    let sign = cur == "EUR" ? "€" : cur == "USD" ? "$" : cur == "GBP" ? "£" : ""
    let s = num(abs(v), digits: digits)
    return (v < 0 ? "−" : "") + sign + s + (sign.isEmpty ? " " + cur : "")
  }

  /// «+2,4%», «−0,8%».
  static func pct(_ v: Double) -> String { signed(v, digits: 1) + "%" }

  static func signed(_ v: Double, digits: Int) -> String {
    let s = num(abs(v), digits: digits)
    return (v < 0 ? "−" : "+") + s
  }

  static func temp(_ t: Double) -> String {
    let r = Int(t.rounded())
    return r > 0 ? "+\(r)°" : r < 0 ? "−\(-r)°" : "0°"
  }

  static func clock(_ d: Date, zone: TimeZone = .current) -> String {
    let f = DateFormatter()
    f.locale = Lang.locale
    f.timeZone = zone
    f.dateFormat = Lang.hm
    return f.string(from: d)
  }

  /// «20 декабря» / "Dec 20".
  static func day(_ d: Date, zone: TimeZone = .current) -> String {
    let f = DateFormatter()
    f.locale = Lang.locale
    f.timeZone = zone
    f.setLocalizedDateFormatFromTemplate(Lang.ru ? "d MMMM" : "MMM d")
    return f.string(from: d)
  }

  /// "5 h 11 min", "59 min".
  static func span(_ s: TimeInterval) -> String {
    let m = max(0, Int(s / 60))
    let h = m / 60
    if h == 0 { return L("%d мин", m) }
    return m % 60 == 0 ? L("%d ч", h) : L("%d ч", h) + " " + L("%d мин", m % 60)
  }

  /// "5 min ago", "just now", "2 h ago", "3 days ago".
  static func ago(_ d: Date, now: Date) -> String {
    let s = now.timeIntervalSince(d)
    if s < 60 { return L("только что") }
    if s < 3600 { return L("%d мин назад", Int(s / 60)) }
    if s < 86400 { return L("%d ч назад", Int(s / 3600)) }
    return L("%d дн. назад", Int(s / 86400))
  }

  static func days(_ n: Int) -> String {
    if !Lang.ru { return n == 1 ? "day" : "days" }
    return LimitWindow.ruPlural(n, "день", "дня", "дней")
  }

  static func hours(_ n: Int) -> String {
    if !Lang.ru { return n == 1 ? "hour" : "hours" }
    return LimitWindow.ruPlural(n, "час", "часа", "часов")
  }

  /// Network speed: "4.2" + "MB/s" (small values in KB/s).
  static func speed(_ bytes: Double, like: Double? = nil) -> (String, String) {
    // like: show in the same units as the neighbouring value ("↓ 4.2 ↑ 0.3 MB/s").
    if let like, like < 100_000, bytes >= 999_500 {
      let (number, unit) = speed(bytes)
      return (number + " " + unit, unit)
    }
    if bytes > 0, bytes < 50_000, (like ?? bytes) >= 100_000 {
      return ("<" + num(0.1, digits: 1), L("МБ/с"))
    }
    if bytes > 0, bytes < 500 { return ("<1", L("КБ/с")) }
    if (like ?? bytes) >= 100_000 { return (num(bytes / 1_000_000, digits: bytes >= 9_950_000 ? 0 : 1), L("МБ/с")) }
    return (num(bytes / 1000, digits: 0), L("КБ/с"))
  }

  // Time zones for world clocks: the city from the identifier, in the interface language.
  struct Zone { var id: String; var city: String }
  static var zones: [Zone] {
    TimeZone.knownTimeZoneIdentifiers.filter { $0.contains("/") && !$0.hasPrefix("Etc/") }
      .map { Zone(id: $0, city: city($0)) }.sorted { $0.city < $1.city }
  }

  static func city(_ id: String) -> String {
    guard let tz = TimeZone(identifier: id) else { return id }
    // "New York", "London": the system name of the zone's exemplar city.
    let f = DateFormatter()
    f.locale = Lang.locale
    f.timeZone = tz
    f.dateFormat = "VVV"
    let s = f.string(from: Date())
    if !s.isEmpty, !s.hasPrefix("GMT") { return s }
    return id.split(separator: "/").last.map { $0.replacingOccurrences(of: "_", with: " ") } ?? id
  }

  /// "9 hours behind", "5 hours ahead", "same time".
  static func offsetLong(_ id: String, now: Date) -> String {
    let h = offsetHours(id, now: now)
    if h == 0 { return L("то же время") }
    let n = abs(h)
    let whole = n == n.rounded()
    let num = whole ? "\(Int(n))" : self.num(n, digits: 1)
    let word = hours(whole ? Int(n) : 5)
    return h < 0 ? L("на %@ %@ позади", num, word) : L("на %@ %@ впереди", num, word)
  }

  /// "−9 h, night".
  static func offsetShort(_ id: String, now: Date) -> String {
    let h = offsetHours(id, now: now)
    let whole = h == h.rounded()
    let n = whole ? "\(Int(abs(h)))" : num(abs(h), digits: 1)
    let off = h == 0 ? L("сейчас") : (h < 0 ? "−" : "+") + n + " " + L("ч")
    return off + ", " + dayPart(id, now: now)
  }

  static func offsetLabel(_ id: String, now: Date) -> String {
    guard let tz = TimeZone(identifier: id) else { return "" }
    return clock(now, zone: tz) + " · " + offsetShort(id, now: now)
  }

  static func offsetHours(_ id: String, now: Date) -> Double {
    guard let tz = TimeZone(identifier: id) else { return 0 }
    return Double(tz.secondsFromGMT(for: now) - TimeZone.current.secondsFromGMT(for: now)) / 3600
  }

  static func dayPart(_ id: String, now: Date) -> String {
    guard let tz = TimeZone(identifier: id) else { return "" }
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = tz
    switch cal.component(.hour, from: now) {
    case 5..<12: return L("утро")
    case 12..<17: return L("день")
    case 17..<23: return L("вечер")
    default: return L("ночь")
    }
  }

  /// A date from the field: 25.01.2027, 25.01.27, 2027-01-25, 25/01/2027.
  static func parseDate(_ s: String) -> Date? { CopyText.date(s) }

  static func fieldDate(_ iso: String) -> String {
    guard let d = WFmt.iso.date(from: iso) else { return iso }
    let f = DateFormatter()
    f.calendar = Calendar(identifier: .gregorian)
    f.dateFormat = "dd.MM.yyyy"
    return f.string(from: d)
  }
}

// MARK: - Reference data

/// Rates: "currency → what we convert into" pairs. Old settings without "to" convert into drams.
enum WRate {
  static func to(_ c: WidgetConfig) -> String { c["to"].isEmpty ? "AMD" : c["to"] }
  /// The most traded currencies in the world: a new widget is priced in one of them.
  static let majors = ["USD", "EUR", "JPY", "GBP", "CNY", "AUD", "CAD", "CHF"]
  /// A new widget shows widely used currencies only (Alex, 20.12: a local currency like the dram is not a good default):
  /// priced in the currency of the Mac's region when that is a major one, otherwise in dollars.
  static func defaults(_ locale: Locale = .current) -> [String: String] {
    let home = locale.currency?.identifier ?? ""
    let to = majors.contains(home) ? home : "USD"
    let curs = ["USD", "EUR", "GBP", "JPY"].filter { $0 != to }
    return ["cur": curs[0], "cur2": curs[1], "cur3": curs[2], "to": to]
  }
  static func curs(_ c: WidgetConfig, max: Int) -> [String] {
    Array([c["cur"].isEmpty ? "USD" : c["cur"], c["cur2"], c["cur3"]].filter { !$0.isEmpty }.prefix(max))
  }
  /// How many currencies the widget shows: three at full width, one at half width.
  static func count(_ c: WidgetConfig) -> Int { c.size == .full ? 3 : 1 }
  static func pair(_ cur: String, _ to: String) -> String { cur + "/" + to }
  static func pairs(_ c: WidgetConfig, max: Int) -> [String] { curs(c, max: max).map { pair($0, to(c)) } }
  /// Decimal places: 358.55 · 0.934 · 0.0279 · 0.00279.
  static func digits(_ v: Double) -> Int { v >= 1 ? 2 : v >= 0.1 ? 3 : v >= 0.01 ? 4 : 5 }
  static func value(_ r: RatesFeed.Rate) -> String { WFmt.num(r.value, digits: digits(r.value)) }
  /// The daily change and its colour; nil if there's no rate for yesterday.
  static func delta(_ r: RatesFeed.Rate?) -> (String, Color)? {
    guard let r, let p = r.prev else { return nil }
    let d = r.value - p
    let dg = digits(r.value)
    if abs(d) < pow(10, -Double(dg)) / 2 { return (L("без изменений"), .white.opacity(0.5)) }
    return (WFmt.signed(d, digits: dg), d > 0 ? WFmt.green : WFmt.red)
  }
  /// «на 18 декабря» / "as of Dec 18". The shared key «на %@» is already used in English for time ("at 5 PM").
  static func asOf(_ d: Date) -> String { Lang.ru ? L("на %@", WFmt.day(d)) : "as of " + WFmt.day(d) }
  /// The pair comes from the Central Bank of Armenia: one side is the dram and it quotes the other.
  static func cba(_ a: String, _ b: String) -> Bool { (a == "AMD" && WCatalog.cba.contains(b)) || (b == "AMD" && WCatalog.cba.contains(a)) }
  /// Where the rate comes from: dram pairs from the Central Bank of Armenia, the rest from the Frankfurter blended rate.
  static func source(_ to: String, _ curs: [String]) -> String { curs.allSatisfy { cba($0, to) } ? L("ЦБ Армении") : "Frankfurter" }
}
