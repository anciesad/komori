import AppKit
import Darwin
import EventKit
import Observation
import KomoriCore
import MapKit
import SwiftUI

/// Widget data sources. Requests go straight from the Mac:
/// • crypto: Coinbase Exchange (public WebSocket and REST), fallback Binance data-api.binance.vision;
/// • dram rate: Central Bank of Armenia through Frankfurter (once a day, shown "as of" the date);
/// • city search: Apple Maps with Open-Meteo fallback. Forecast and air: Open-Meteo (CC BY 4.0, the "Open-Meteo" credit is required);
/// • Shortcuts: the system /usr/bin/shortcuts;
/// • load: Mach and getifaddrs; PRs: GitHub (through gh if installed, otherwise the public API).
enum WNet {
  static let session: URLSession = {
    let c = URLSessionConfiguration.ephemeral
    c.timeoutIntervalForRequest = 12
    c.httpAdditionalHeaders = ["User-Agent": "Komori-widgets"]
    return URLSession(configuration: c)
  }()

  static func json(_ s: String) async -> Any? {
    guard let u = URL(string: s) else { return nil }
    do {
      let (d, r) = try await session.data(from: u)
      WNetState.shared.reached(true)
      guard (r as? HTTPURLResponse)?.statusCode == 200 else { return nil }
      return try JSONSerialization.jsonObject(with: d)
    } catch {
      // Any server answered = online; a transport error (no network, host unreachable, timeout) = offline.
      if let e = error as? URLError, e.code != .cancelled { WNetState.shared.reached(false) }
      return nil
    }
  }

  static func num(_ a: Any?) -> Double? {
    if let d = a as? Double { return d }
    if let n = a as? NSNumber { return n.doubleValue }
    if let s = a as? String { return Double(s) }
    return nil
  }
}

/// Whether widget requests reach the network: tiles say "offline" instead of an endless "loading".
@Observable
final class WNetState {
  static let shared = WNetState()
  private(set) var offline = false
  /// Debug: `w offline` forces the offline look without turning the Wi-Fi off.
  @ObservationIgnored var forced = false
  func reached(_ ok: Bool) {
    DispatchQueue.main.async { if !self.forced, self.offline != !ok { self.offline = !ok } }
  }
  func toggleForced() { forced.toggle(); offline = forced }
  static func message(failed: Bool) -> String? {
    if shared.offline { return L("Нет сети") }
    return failed ? L("Нет данных") : nil
  }
}

// MARK: - Crypto

@Observable
final class CryptoFeed {
  static let shared = CryptoFeed()
  private(set) var failedKeys: Set<String> = []

  struct Quote: Equatable {
    var price: Double
    /// The price a day ago: the "24h" change and the dashed line on the chart come from it.
    var open: Double
    var low: Double
    var high: Double
    /// A day in 15-minute steps, oldest to newest.
    var series: [Double]
    var source: String
    var at: Date
    var change: Double { open > 0 ? (price - open) / open * 100 : 0 }
    var up: Bool { price >= open }
  }

  private(set) var quotes: [String: Quote] = [:]
  /// "BTC-USD|week" → closing prices.
  private(set) var history: [String: [Double]] = [:]

  @ObservationIgnored private var wanted: Set<String> = []
  @ObservationIgnored private var live = false
  @ObservationIgnored private var ws: URLSessionWebSocketTask?
  @ObservationIgnored private var wsKeys: Set<String> = []
  @ObservationIgnored private var wsAlive = Date.distantPast
  @ObservationIgnored private var wsTried = Date.distantPast
  @ObservationIgnored private var restAt: [String: Date] = [:]
  @ObservationIgnored private var pushAt: [String: Date] = [:]
  @ObservationIgnored private var pointAt: [String: Date] = [:]
  @ObservationIgnored private var loading: Set<String> = []

  static func key(_ c: WidgetConfig) -> String { "\(c["coin"].isEmpty ? "BTC" : c["coin"])-\(c["cur"].isEmpty ? "USD" : c["cur"])" }

  func want(_ keys: Set<String>, live: Bool) {
    wanted = keys
    self.live = live && !keys.isEmpty
    let now = Date()
    for k in keys {
      // Freshness: with a live stream once every 10 minutes is enough (chart); without it every 15 s while widgets are on screen.
      let age = now.timeIntervalSince(restAt[k] ?? .distantPast)
      let wsOK = now.timeIntervalSince(wsAlive) < 20
      // No price yet: again in 15 s, not on every call (offline, or an exchange that doesn't know the pair).
      if age > (quotes[k] == nil ? 15 : wsOK ? 600 : (live ? 15 : 300)) { rest(k) }
    }
    if self.live {
      if wsKeys != keys || now.timeIntervalSince(wsAlive) > 25 {
        if now.timeIntervalSince(wsTried) > 8 { connect() }
      }
    } else if ws != nil {
      ws?.cancel(with: .goingAway, reason: nil)
      ws = nil
      wsKeys = []
    }
  }

  // MARK: REST

  private func rest(_ k: String) {
    guard !loading.contains(k) else { return }
    loading.insert(k)
    restAt[k] = Date()
    Task { @MainActor in
      var q = await Self.coinbase(k)
      if q == nil { q = await Self.binance(k) }
      self.loading.remove(k)
      guard let q else { self.failedKeys.insert(k); komoriLog("widgets: crypto \(k), no answer from either Coinbase or Binance"); return }
      self.failedKeys.remove(k)
      self.pointAt[k] = Date()
      withAnimation(T.spring(T.contentIn)) { self.quotes[k] = q }
    }
  }

  private static func coinbase(_ k: String) async -> Quote? {
    async let s = WNet.json("https://api.exchange.coinbase.com/products/\(k)/stats")
    async let c = WNet.json("https://api.exchange.coinbase.com/products/\(k)/candles?granularity=900")
    guard let st = await s as? [String: Any], let last = WNet.num(st["last"]), let open = WNet.num(st["open"]) else { return nil }
    // Candles: [time, low, high, open, close, volume], newest first.
    let rows = (await c as? [[Any]]) ?? []
    let series = rows.prefix(96).reversed().compactMap { $0.count > 4 ? WNet.num($0[4]) : nil }
    return Quote(price: last, open: open, low: WNet.num(st["low"]) ?? last, high: WNet.num(st["high"]) ?? last,
                 series: Array(series), source: "Coinbase", at: Date())
  }

  private static func binanceSymbol(_ k: String) -> String {
    let p = k.split(separator: "-").map(String.init)
    return (p.first ?? "BTC") + (p.last == "USD" ? "USDT" : (p.last ?? "USDT"))
  }

  private static func binance(_ k: String) async -> Quote? {
    let sym = binanceSymbol(k)
    async let t = WNet.json("https://data-api.binance.vision/api/v3/ticker/24hr?symbol=\(sym)")
    async let kl = WNet.json("https://data-api.binance.vision/api/v3/klines?symbol=\(sym)&interval=15m&limit=96")
    guard let tk = await t as? [String: Any], let last = WNet.num(tk["lastPrice"]), let open = WNet.num(tk["openPrice"]) else { return nil }
    let series = ((await kl as? [[Any]]) ?? []).compactMap { $0.count > 4 ? WNet.num($0[4]) : nil }
    return Quote(price: last, open: open, low: WNet.num(tk["lowPrice"]) ?? last, high: WNet.num(tk["highPrice"]) ?? last,
                 series: series, source: "Binance", at: Date())
  }

  /// Week, month, year: for the details page.
  func loadHistory(_ k: String, period: String) {
    let hk = k + "|" + period
    guard period != "day", history[hk] == nil, !loading.contains(hk) else { return }
    failedKeys.remove(hk)
    loading.insert(hk)
    Task { @MainActor in
      let (gran, interval, limit): (Int, String, Int) = period == "week" ? (3600, "1h", 168) : period == "month" ? (21600, "6h", 120) : (86400, "1d", 365)
      var out: [Double] = []
      if period == "year" {
        // Coinbase returns up to 300 candles per request, so a year is built from two.
        let now = Int(Date().timeIntervalSince1970)
        let mid = now - 200 * 86400
        async let a = WNet.json("https://api.exchange.coinbase.com/products/\(k)/candles?granularity=86400&start=\(now - 365 * 86400)&end=\(mid)")
        async let b = WNet.json("https://api.exchange.coinbase.com/products/\(k)/candles?granularity=86400&start=\(mid)&end=\(now)")
        let rows = (((await b) as? [[Any]]) ?? []) + (((await a) as? [[Any]]) ?? [])
        out = rows.reversed().compactMap { $0.count > 4 ? WNet.num($0[4]) : nil }
      } else if let rows = await WNet.json("https://api.exchange.coinbase.com/products/\(k)/candles?granularity=\(gran)") as? [[Any]] {
        out = rows.prefix(limit).reversed().compactMap { $0.count > 4 ? WNet.num($0[4]) : nil }
      }
      if out.count < 10, let rows = await WNet.json("https://data-api.binance.vision/api/v3/klines?symbol=\(Self.binanceSymbol(k))&interval=\(interval)&limit=\(limit)") as? [[Any]] {
        out = rows.compactMap { $0.count > 4 ? WNet.num($0[4]) : nil }
      }
      self.loading.remove(hk)
      guard out.count >= 10 else { self.failedKeys.insert(hk); return }
      withAnimation(T.spring(T.contentIn)) { self.history[hk] = out }
    }
  }

  // MARK: WebSocket Coinbase

  private func connect() {
    ws?.cancel(with: .goingAway, reason: nil)
    wsTried = Date()
    guard let u = URL(string: "wss://ws-feed.exchange.coinbase.com") else { return }
    let task = WNet.session.webSocketTask(with: u)
    ws = task
    wsKeys = wanted
    task.resume()
    let sub: [String: Any] = ["type": "subscribe", "product_ids": Array(wanted), "channels": ["ticker"]]
    if let d = try? JSONSerialization.data(withJSONObject: sub), let s = String(data: d, encoding: .utf8) {
      task.send(.string(s)) { e in if let e { komoriLog("widgets: Coinbase WebSocket rejected the subscription: \(e.localizedDescription)") } }
    }
    receive(task)
  }

  private func receive(_ task: URLSessionWebSocketTask) {
    task.receive { [weak self] r in
      guard let self else { return }
      switch r {
      case .failure(let e):
        DispatchQueue.main.async {
          if self.ws === task { self.ws = nil; self.wsKeys = []; komoriLog("widgets: Coinbase WebSocket closed: \(e.localizedDescription)") }
        }
      case .success(let m):
        if case .string(let s) = m, let d = s.data(using: .utf8), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
           j["type"] as? String == "ticker", let k = j["product_id"] as? String, let p = WNet.num(j["price"]) {
          let open = WNet.num(j["open_24h"]), lo = WNet.num(j["low_24h"]), hi = WNet.num(j["high_24h"])
          DispatchQueue.main.async { self.tick(k, price: p, open: open, low: lo, high: hi) }
        }
        self.receive(task)
      }
    }
  }

  private func tick(_ k: String, price: Double, open: Double?, low: Double?, high: Double?) {
    let now = Date()
    if now.timeIntervalSince(wsAlive) > 60 { komoriLog("widgets: Coinbase WebSocket alive, \(k) \(price)") }
    wsAlive = now
    // The ticker fires dozens of times a second: update the screen at most once a second.
    guard now.timeIntervalSince(pushAt[k] ?? .distantPast) >= 1, var q = quotes[k] else { return }
    pushAt[k] = now
    q.price = price
    if let open { q.open = open }
    if let low { q.low = low }
    if let high { q.high = high }
    q.at = now
    q.source = "Coinbase"
    if !q.series.isEmpty {
      if now.timeIntervalSince(pointAt[k] ?? now) >= 900 {
        pointAt[k] = now
        q.series.append(price)
        if q.series.count > 96 { q.series.removeFirst() }
      } else {
        q.series[q.series.count - 1] = price
      }
    }
    withAnimation(WidgetStore.roll) { quotes[k] = q }
  }
}

// MARK: - Dram rate

@Observable
final class RatesFeed {
  static let shared = RatesFeed()
  private(set) var failedKeys: Set<String> = []
  struct Rate: Equatable { var value: Double; var prev: Double?; var date: Date }
  private(set) var rates: [String: Rate] = [:]
  @ObservationIgnored private var at: [String: Date] = [:]

  /// Pairs like "USD/AMD". With the dram: the official Central Bank of Armenia rate; the rest: the Frankfurter blended rate.
  func want(_ pairs: Set<String>) {
    let now = Date()
    for c in pairs where now.timeIntervalSince(at[c] ?? .distantPast) > (rates[c] == nil ? 30 : 3 * 3600) {
      let parts = c.split(separator: "/").map(String.init)
      guard parts.count == 2 else { continue }
      at[c] = now
      // A currency against itself is one; nothing to ask.
      if parts[0] == parts[1] { rates[c] = Rate(value: 1, prev: 1, date: now); continue }
      Task { @MainActor in
        defer {
          if self.rates[c] == nil { self.failedKeys.insert(c) } else { self.failedKeys.remove(c) }
        }
        let from = WFmt.iso.string(from: now.addingTimeInterval(-12 * 86400))
        let url = "https://api.frankfurter.dev/v2/rates?base=\(parts[0])&quotes=\(parts[1])&from=\(from)"
        // Dram pairs come from the Central Bank of Armenia if it quotes the other currency; if it doesn't answer, the blended rate.
        var rows = WRate.cba(parts[0], parts[1]) ? await WNet.json(url + "&providers=CBA") as? [[String: Any]] : nil
        if rows?.isEmpty ?? true { rows = await WNet.json(url) as? [[String: Any]] }
        guard let rows else { komoriLog("widgets: rate \(c) didn't arrive"); return }
        let list = rows.compactMap { r -> (Date, Double)? in
          guard let ds = r["date"] as? String, let d = WFmt.iso.date(from: ds), let v = WNet.num(r["rate"]) else { return nil }
          return (d, v)
        }.sorted { $0.0 < $1.0 }
        guard let last = list.last else { return }
        // On weekends the blended rate repeats Friday's: the date is the day the rate was set, "per day" is against the previous one.
        var i = list.count - 1
        while i > 0, list[i - 1].1 == last.1 { i -= 1 }
        withAnimation(T.spring(T.contentIn)) {
          self.rates[c] = Rate(value: last.1, prev: i > 0 ? list[i - 1].1 : nil, date: list[i].0)
        }
      }
    }
  }
}

// MARK: - Calendar

/// Upcoming events for the widget. The events themselves are read by CalendarStore (the same access as the calendar page).
@Observable
final class CalendarFeed {
  static let shared = CalendarFeed()
  struct Event: Equatable, Identifiable {
    var id: String
    var title: String
    var start: Date
    var end: Date
    var allDay: Bool
    var color: Color
  }
  private(set) var events: [Event] = []
  @ObservationIgnored private var at = Date.distantPast
  @ObservationIgnored private var obs: NSObjectProtocol?

  /// Re-read if a minute has passed; edits in Calendar come in right away through the system notification.
  func want() {
    if obs == nil {
      obs = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: nil, queue: .main) { [weak self] _ in self?.load() }
    }
    if Date().timeIntervalSince(at) > 60 { load() }
  }

  func load() {
    at = Date()
    let list = CalendarStore.shared.upcoming().prefix(12).map { e in
      Event(id: (e.eventIdentifier ?? e.title ?? "") + "\(e.startDate.timeIntervalSince1970)", title: e.title?.isEmpty == false ? e.title! : L("Без названия"),
            start: e.startDate, end: e.endDate, allDay: e.isAllDay, color: Color(nsColor: e.calendar.color ?? .white))
    }
    if Array(list) != events { withAnimation(T.spring(T.contentIn)) { events = Array(list) } }
  }

  /// Debug: three events without writing to the calendar.
  func fake() {
    let now = Date(), c = Calendar.current
    let day = c.startOfDay(for: now)
    func on(_ d: Int, _ h: Int, _ m: Int) -> Date { c.date(byAdding: .minute, value: d * 1440 + h * 60 + m, to: day) ?? now }
    at = .distantFuture
    withAnimation(T.spring(T.contentIn)) {
      events = [
        Event(id: "a", title: L("Созвон с дизайнерами"), start: now.addingTimeInterval(47 * 60), end: now.addingTimeInterval(107 * 60), allDay: false, color: .blue),
        Event(id: "b", title: L("Стоматолог"), start: on(1, 10, 30), end: on(1, 11, 30), allDay: false, color: .green),
        Event(id: "c", title: L("Рейс в Тбилиси"), start: on(3, 0, 0), end: on(4, 0, 0), allDay: true, color: .orange),
      ]
    }
  }
}

// MARK: - City

enum Geo {
  typealias Place = WeatherCity

  /// The default city comes from the Mac's time zone (Asia/Yerevan → Yerevan), without asking for location.
  /// Coordinates are fetched once through city search and remembered.
  static var home: Place {
    let d = UserDefaults.standard
    let tz = TimeZone.current.identifier
    if d.string(forKey: "w.home.tz") == tz, let la = d.string(forKey: "w.home.lat"), let lo = d.string(forKey: "w.home.lon") {
      return Place(name: WFmt.city(tz), lat: la, lon: lo)
    }
    return Place(name: WFmt.city(tz), lat: "", lon: "")
  }

  nonisolated(unsafe) private static var warmedAt = Date.distantPast

  /// Asked again while there is no answer, at most every 30 s.
  static func warm() {
    let tz = TimeZone.current.identifier
    guard home.lat.isEmpty, Date().timeIntervalSince(warmedAt) > 30 else { return }
    warmedAt = Date()
    Task { @MainActor in
      let en = tz.split(separator: "/").last.map { $0.replacingOccurrences(of: "_", with: " ") } ?? tz
      let found = await search(en, zone: tz)
      WeatherFeed.shared.homeLookupFailed = found.isEmpty
      guard let p = found.first else { return }
      let d = UserDefaults.standard
      d.set(tz, forKey: "w.home.tz"); d.set(p.name, forKey: "w.home.name"); d.set(p.lat, forKey: "w.home.lat"); d.set(p.lon, forKey: "w.home.lon")
      WidgetStore.shared.feed()
    }
  }

  static func search(_ q: String, zone: String? = nil) async -> [Place] {
    let request = MKLocalSearch.Request()
    request.naturalLanguageQuery = q
    request.resultTypes = .address
    request.addressFilter = MKAddressFilter(including: .locality)
    if let response = try? await MKLocalSearch(request: request).start() {
      var seen = Set<String>()
      let cities = response.mapItems.compactMap { item -> Place? in
        if let zone, !ZoneRule.same(item.timeZone?.identifier ?? "", zone) { return nil }
        let name: String?
        let point: CLLocationCoordinate2D
        if #available(macOS 26, *) {
          name = item.addressRepresentations?.cityName
          point = item.location.coordinate
        } else {
          name = item.placemark.locality
          point = item.placemark.coordinate
        }
        guard let name, !name.isEmpty, CLLocationCoordinate2DIsValid(point) else { return nil }
        let city = Place(name: name, lat: String(format: "%.3f", point.latitude), lon: String(format: "%.3f", point.longitude))
        return seen.insert(city.lat + "," + city.lon).inserted ? city : nil
      }
      if !cities.isEmpty { return Array(cities.prefix(8)) }
    }
    guard !Task.isCancelled, let enc = q.addingPercentEncoding(withAllowedCharacters: .alphanumerics),
          let j = await WNet.json("https://geocoding-api.open-meteo.com/v1/search?name=\(enc)&count=8&language=\(Lang.ru ? "ru" : "en")") as? [String: Any],
          let rows = j["results"] as? [[String: Any]] else { return [] }
    return Place.results(rows, zone: zone)
  }
}

// MARK: - Weather, air, sun

@Observable
final class WeatherFeed {
  static let shared = WeatherFeed()
  fileprivate(set) var homeLookupFailed = false
  private(set) var failedKeys: Set<String> = []

  struct Hour: Equatable { var date: Date; var temp: Double; var code: Int; var day: Bool }
  struct Weather: Equatable {
    var temp: Double
    var code: Int
    var isDay: Bool
    var hi: Double
    var lo: Double
    /// The next hours, starting with the current one.
    var hours: [Hour]
    /// Sunrises and sunsets: today and tomorrow.
    var sunrise: [Date]
    var sunset: [Date]
    var zone: TimeZone
    var aqi: Int?
    var pm25: Double?
    var at: Date
  }

  private(set) var data: [String: Weather] = [:]
  @ObservationIgnored private var asked: [String: Date] = [:]

  /// Place key: "latitude,longitude". A tile without coordinates (default city not found yet) uses the home coordinates.
  static func key(_ c: WidgetConfig) -> String? {
    if !c["city"].isEmpty, !c["lat"].isEmpty, !c["lon"].isEmpty { return c["lat"] + "," + c["lon"] }
    let h = Geo.home
    return h.lat.isEmpty ? nil : h.lat + "," + h.lon
  }

  func want(_ keys: Set<String>) {
    let now = Date()
    for k in keys where now.timeIntervalSince(asked[k] ?? .distantPast) > (data[k] == nil ? 20 : 900) {
      asked[k] = now
      Task { @MainActor in
        guard var w = await Self.load(k) else { self.failedKeys.insert(k); komoriLog("widgets: weather \(k) didn't arrive"); return }
        self.failedKeys.remove(k)
        if w.aqi == nil {
          // Air quality didn't answer: keep the previous value and ask again in a minute, not in a quarter of an hour.
          w.aqi = self.data[k]?.aqi; w.pm25 = self.data[k]?.pm25
          self.asked[k] = Date().addingTimeInterval(-840)
        }
        withAnimation(T.spring(T.contentIn)) { self.data[k] = w }
      }
    }
  }

  private static func load(_ k: String) async -> Weather? {
    let p = k.split(separator: ",").map(String.init)
    guard p.count == 2 else { return nil }
    let q = "latitude=\(p[0])&longitude=\(p[1])"
    async let f = WNet.json("https://api.open-meteo.com/v1/forecast?\(q)&current=temperature_2m,weather_code,is_day&hourly=temperature_2m,weather_code,is_day&daily=temperature_2m_max,temperature_2m_min,sunrise,sunset&timezone=auto&forecast_days=2&timeformat=unixtime")
    async let a = WNet.json("https://air-quality-api.open-meteo.com/v1/air-quality?\(q)&current=us_aqi,pm2_5")
    guard let j = await f as? [String: Any], let cur = j["current"] as? [String: Any], let t = WNet.num(cur["temperature_2m"]) else { return nil }
    let zone = TimeZone(secondsFromGMT: Int(WNet.num(j["utc_offset_seconds"]) ?? 0)) ?? .current
    let daily = j["daily"] as? [String: Any] ?? [:]
    func dates(_ key: String) -> [Date] { ((daily[key] as? [Any]) ?? []).compactMap { WNet.num($0) }.map { Date(timeIntervalSince1970: $0) } }
    let hi = ((daily["temperature_2m_max"] as? [Any]) ?? []).compactMap { WNet.num($0) }.first ?? t
    let lo = ((daily["temperature_2m_min"] as? [Any]) ?? []).compactMap { WNet.num($0) }.first ?? t
    var hours: [Hour] = []
    if let h = j["hourly"] as? [String: Any], let times = h["time"] as? [Any], let temps = h["temperature_2m"] as? [Any],
       let codes = h["weather_code"] as? [Any], let days = h["is_day"] as? [Any] {
      let now = Date()
      for i in 0..<min(times.count, temps.count, codes.count, days.count) {
        guard let ts = WNet.num(times[i]), let tt = WNet.num(temps[i]) else { continue }
        let d = Date(timeIntervalSince1970: ts)
        if d.addingTimeInterval(3600) <= now { continue }
        hours.append(Hour(date: d, temp: tt, code: Int(WNet.num(codes[i]) ?? 0), day: (WNet.num(days[i]) ?? 1) > 0))
        if hours.count >= 8 { break }
      }
    }
    var w = Weather(temp: t, code: Int(WNet.num(cur["weather_code"]) ?? 0), isDay: (WNet.num(cur["is_day"]) ?? 1) > 0, hi: hi, lo: lo,
                    hours: hours, sunrise: dates("sunrise"), sunset: dates("sunset"), zone: zone, aqi: nil, pm25: nil, at: Date())
    if let aj = await a as? [String: Any], let ac = aj["current"] as? [String: Any] {
      w.aqi = WNet.num(ac["us_aqi"]).map { Int($0.rounded()) }
      w.pm25 = WNet.num(ac["pm2_5"])
    }
    return w
  }

  /// Solar icon for a WMO weather code.
  static func icon(_ code: Int, day: Bool) -> String {
    switch code {
    case 0: return day ? "sun-bold" : "moon-linear"
    case 1, 2: return day ? "cloud-sun-2-bold" : "cloudy-moon-bold"
    case 3: return "cloud-bold"
    case 45, 48: return "fog-bold"
    case 51...67, 80...82: return "cloud-rain-bold"
    case 71...77, 85, 86: return "cloud-snowfall-bold"
    case 95...99: return "cloud-storm-bold"
    default: return "cloud-bold"
    }
  }

  static func text(_ code: Int) -> String {
    switch code {
    case 0: return L("ясно")
    case 1: return L("малооблачно")
    case 2: return L("облачно")
    case 3: return L("пасмурно")
    case 45, 48: return L("туман")
    case 51...57: return L("морось")
    case 61...67: return L("дождь")
    case 71...77: return L("снег")
    case 80...82: return L("ливень")
    case 85, 86: return L("снегопад")
    case 95...99: return L("гроза")
    default: return L("облачно")
    }
  }

  /// Air quality index (US AQI scale): a word and a colour.
  static func air(_ aqi: Int) -> (String, Color) {
    switch aqi {
    case ..<51: return (L("хорошо"), WFmt.green)
    case ..<101: return (L("средне"), WFmt.yellow)
    case ..<151: return (L("плохо"), WFmt.orange)
    default: return (L("очень плохо"), WFmt.red)
    }
  }
}

// MARK: - Mac load

@Observable
final class SystemLoad {
  static let shared = SystemLoad()

  private(set) var cpu: Double = 0
  private(set) var memUsed: Double = 0
  let memTotal = Double(ProcessInfo.processInfo.physicalMemory)
  private(set) var down: Double = 0
  private(set) var up: Double = 0
  /// What's loading the Mac: apps together with their helper processes. Memory as in Activity Monitor,
  /// CPU as a share of all cores, like the tile.
  typealias Proc = LoadProcess
  private(set) var procs: [Proc] = []
  private(set) var processReadFailed = false
  @ObservationIgnored private var topBusy = false

  var mem: Double { memTotal > 0 ? memUsed / memTotal : 0 }
  /// Network bar: share of the peak over the last minute (at least 1 MB/s), so movement is visible.
  var netBar: Double { min(1, down / max(1_000_000, peak)) }

  @ObservationIgnored private var lastCPU: (used: Double, total: Double)?
  @ObservationIgnored private var lastNet: (i: UInt32, o: UInt32, t: CFTimeInterval)?
  @ObservationIgnored private var peaks: [Double] = []
  @ObservationIgnored private var peak: Double = 0
  @ObservationIgnored private var ticks = 0
  @ObservationIgnored private var wasLive = false

  /// Once a second from the store; measured every 2 s and only while the tile is on screen.
  func tick(live: Bool) {
    guard live else { wasLive = false; return }
    ticks += 1
    if wasLive && ticks % 2 != 0 { return }
    if !wasLive { lastNet = nil }
    wasLive = true
    sample()
  }

  private func sample() {
    // CPU: share of busy ticks between two samples.
    var info = host_cpu_load_info()
    var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
    let kr = withUnsafeMutablePointer(to: &info) {
      $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count) }
    }
    var newCPU = cpu
    if kr == KERN_SUCCESS {
      let user = Double(info.cpu_ticks.0), sys = Double(info.cpu_ticks.1), idle = Double(info.cpu_ticks.2), nice = Double(info.cpu_ticks.3)
      let used = user + sys + nice, total = used + idle
      if let l = lastCPU, total > l.total { newCPU = max(0, min(1, (used - l.used) / (total - l.total))) }
      lastCPU = (used, total)
    }
    // Memory: like "Memory Used" in Activity Monitor: app + wired + compressed.
    var vm = vm_statistics64()
    var vcount = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
    let vr = withUnsafeMutablePointer(to: &vm) {
      $0.withMemoryRebound(to: integer_t.self, capacity: Int(vcount)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &vcount) }
    }
    var newMem = memUsed
    if vr == KERN_SUCCESS {
      let page = Double(vm_kernel_page_size)
      let app = Double(vm.internal_page_count) - Double(vm.purgeable_count)
      newMem = max(0, (app + Double(vm.wire_count) + Double(vm.compressor_page_count)) * page)
    }
    // Network: bytes on en* interfaces (Wi-Fi, Ethernet); the counters are 32-bit, so subtract with overflow.
    var ib: UInt32 = 0, ob: UInt32 = 0
    var ifap: UnsafeMutablePointer<ifaddrs>?
    if getifaddrs(&ifap) == 0, let first = ifap {
      var p: UnsafeMutablePointer<ifaddrs>? = first
      while let a = p {
        if let sa = a.pointee.ifa_addr, sa.pointee.sa_family == UInt8(AF_LINK), let data = a.pointee.ifa_data,
           String(cString: a.pointee.ifa_name).hasPrefix("en") {
          let d = data.assumingMemoryBound(to: if_data.self).pointee
          ib &+= d.ifi_ibytes
          ob &+= d.ifi_obytes
        }
        p = a.pointee.ifa_next
      }
      freeifaddrs(first)
    }
    let t = CACurrentMediaTime()
    var nd = down, nu = up
    if let l = lastNet, t > l.t {
      nd = Double(ib &- l.i) / (t - l.t)
      nu = Double(ob &- l.o) / (t - l.t)
      // The interface was recreated and the counter jumped: skip that sample.
      if nd > 5e9 || nu > 5e9 { nd = 0; nu = 0 }
    }
    lastNet = (ib, ob, t)
    peaks.append(nd)
    if peaks.count > 30 { peaks.removeFirst() }
    peak = peaks.max() ?? 0
    withAnimation(WidgetStore.roll) {
      cpu = newCPU; memUsed = newMem; down = nd; up = nu
    }
    if WidgetStore.shared.detailItem?.kind == .load, ticks % 4 == 0 { refreshTop() }
  }

  /// A bounded, non-resolving snapshot with no connection addresses or packet contents.
  static func networkSample() async -> NetworkSample? {
    await Task.detached(priority: .utility) {
      let process = Process(), pipe = Pipe()
      process.executableURL = URL(fileURLWithPath: "/usr/bin/nettop")
      process.arguments = ["-P", "-n", "-L", "1", "-J", "bytes_in,bytes_out"]
      process.environment = ["LC_ALL": "C"]
      process.standardOutput = pipe
      process.standardError = FileHandle.nullDevice
      do { try process.run() } catch { return nil }
      let timeout = DispatchWorkItem { if process.isRunning { process.terminate() } }
      DispatchQueue.global().asyncAfter(deadline: .now() + 3, execute: timeout)
      defer { timeout.cancel() }
      let bytes = pipe.fileHandleForReading.readDataToEndOfFile()
      process.waitUntilExit()
      guard process.terminationStatus == 0 else { return nil }
      return NetworkSample(csv: String(decoding: bytes, as: UTF8.self),
                           time: ProcessInfo.processInfo.systemUptime, startTime: Self.startTime)
    }.value
  }

  static func startTime(_ pid: Int32) -> UInt64 {
    guard pid > 0 else { return 0 }
    var info = proc_bsdinfo()
    let size = Int32(MemoryLayout.size(ofValue: info))
    guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return 0 }
    return info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec
  }

  /// Process memory as in Activity Monitor (phys_footprint); other users' processes don't expose it, then nil.
  private static func footprint(_ pid: Int32) -> Double? {
    var info = rusage_info_v2()
    let ok = withUnsafeMutablePointer(to: &info) {
      $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V2, $0) }
    }
    return ok == 0 ? Double(info.ri_phys_footprint) : nil
  }

  func refreshTop() {
    guard !topBusy else { return }
    topBusy = true
    let apps = Set(NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.map(\.processIdentifier))
    DispatchQueue.global(qos: .utility).async {
      var result: [Proc] = []
      defer {
        let snapshot = result
        DispatchQueue.main.async {
          self.topBusy = false
          withAnimation(WidgetStore.roll) {
            self.processReadFailed = snapshot.isEmpty
            self.procs = snapshot
          }
        }
      }
      let p = Process()
      p.executableURL = URL(fileURLWithPath: "/bin/ps")
      p.arguments = ["-Aceo", "pid=,ppid=,pcpu=,rss=,comm="]
      p.environment = ["LC_ALL": "C"]
      let pipe = Pipe()
      p.standardOutput = pipe
      p.standardError = FileHandle.nullDevice
      guard (try? p.run()) != nil else { return }
      let d = pipe.fileHandleForReading.readDataToEndOfFile()
      p.waitUntilExit()
      guard p.terminationStatus == 0 else { return }
      // ps counts against one core; convert to a share of the whole CPU, like the tile.
      let cores = Double(ProcessInfo.processInfo.activeProcessorCount)
      var rows: [Int32: Proc] = [:]
      for line in String(decoding: d, as: UTF8.self).split(separator: "\n") {
        let f = line.split(separator: " ", maxSplits: 4, omittingEmptySubsequences: true)
        guard f.count == 5, let pid = Int32(f[0]), let ppid = Int32(f[1]), let cpu = Double(f[2]), let rss = Double(f[3]) else { continue }
        rows[pid] = Proc(pid: pid, parent: ppid, name: String(f[4]).trimmingCharacters(in: .whitespaces),
                         started: Self.startTime(pid), mem: Self.footprint(pid) ?? rss * 1024, cpu: cpu / cores)
      }
      result = Proc.groups(rows, apps: apps)
    }
  }
}

// MARK: - Shortcuts

@Observable
final class ShortcutFeed {
  static let shared = ShortcutFeed()

  struct Result { var text: String?; var image: NSImage?; var at: Date; var failed = false }
  private(set) var results: [UUID: Result] = [:]
  private(set) var names: [String] = []
  private(set) var loadingNames = false
  /// What the shortcut returned last time: the label in the picker list.
  private(set) var last: [String: String] = UserDefaults.standard.dictionary(forKey: "w.shortcut.last") as? [String: String] ?? [:]

  @ObservationIgnored private var ranAt: [UUID: Date] = [:]
  @ObservationIgnored private var running: Set<UUID> = []
  private static let tool = "/usr/bin/shortcuts"

  func loadNames() {
    guard !loadingNames else { return }
    loadingNames = true
    DispatchQueue.global(qos: .userInitiated).async {
      let out = Self.exec(["list"], timeout: 15)
      let list = (out.flatMap { String(data: $0, encoding: .utf8) } ?? "").split(separator: "\n").map { String($0) }.filter { !$0.isEmpty }
      DispatchQueue.main.async {
        self.names = list
        self.loadingNames = false
        if WidgetStore.shared.picker?.kind == .shortcut { WidgetStore.shared.search(WidgetStore.shared.picker?.query ?? "") }
      }
    }
  }

  /// On a timer: each custom widget has its own interval.
  func tick(_ items: [WidgetConfig]) {
    let now = Date()
    for c in items where c.kind == .custom && !c["cmd"].isEmpty {
      let every = max(1, Double(c["every"]) ?? 15) * 60
      if now.timeIntervalSince(ranAt[c.id] ?? .distantPast) >= every { run(c) }
    }
  }

  func run(_ c: WidgetConfig) {
    let name = c["cmd"]
    guard !name.isEmpty, !running.contains(c.id) else { return }
    running.insert(c.id)
    ranAt[c.id] = Date()
    let image = c["type"] == "image"
    let id = c.id
    DispatchQueue.global(qos: .utility).async {
      let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("komori-shortcut-\(id.uuidString).\(image ? "png" : "txt")")
      try? FileManager.default.removeItem(at: tmp)
      var args = ["run", name, "--output-path", tmp.path]
      if image { args += ["--output-type", "public.png"] }
      _ = Self.exec(args, timeout: 60)
      var res = Result(at: Date())
      if image {
        res.image = NSImage(contentsOf: tmp)
        res.failed = res.image == nil
      } else {
        let s = (try? String(contentsOf: tmp, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        res.text = s
        res.failed = s.isEmpty
      }
      try? FileManager.default.removeItem(at: tmp)
      DispatchQueue.main.async {
        self.running.remove(id)
        if res.failed { komoriLog("widgets: shortcut \"\(name)\" returned nothing") }
        // A failed run doesn't erase the previous result.
        if !res.failed || self.results[id] == nil { withAnimation(T.spring(T.contentIn)) { self.results[id] = res } }
        if !res.failed {
          self.last[name] = image ? L("картинка") : String((res.text ?? "").prefix(40))
          UserDefaults.standard.set(self.last, forKey: "w.shortcut.last")
        }
      }
    }
  }

  private static func exec(_ args: [String], timeout: Double) -> Data? {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: tool)
    p.arguments = args
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = FileHandle.nullDevice
    guard (try? p.run()) != nil else { return nil }
    let kill = DispatchWorkItem { if p.isRunning { p.terminate() } }
    DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: kill)
    let d = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    kill.cancel()
    return d
  }
}

// MARK: - GitHub PR

@Observable
final class GitHubFeed {
  static let shared = GitHubFeed()

  struct PR: Equatable {
    var title: String
    var state: String      // open, closed, merged
    var draft: Bool
    var checks: Int
    var passed: Int
    var failed: Int
    var approvals: Int
    var changes: Int
    var additions: Int
    var deletions: Int
    var updated: Date
    var url: URL?
  }

  private(set) var prs: [String: PR] = [:]
  /// Not found or no access: shown on the tile.
  private(set) var errors: [String: String] = [:]
  @ObservationIgnored private var asked: [String: Date] = [:]

  private static let gh: String? = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh"].first { FileManager.default.isExecutableFile(atPath: $0) }

  /// "owner/repo#42"; the repository can be pasted as a PR link.
  static func key(_ c: WidgetConfig) -> String? {
    let (repo, num) = parse(c["repo"], c["num"])
    guard let repo, let num else { return nil }
    return "\(repo)#\(num)"
  }

  static func parse(_ repo: String, _ num: String) -> (String?, Int?) {
    var r = repo.trimmingCharacters(in: .whitespaces)
    var n = Int(num.trimmingCharacters(in: CharacterSet(charactersIn: "# ")))
    if let range = r.range(of: "github.com/") {
      let parts = r[range.upperBound...].split(separator: "/").map(String.init)
      if parts.count >= 2 { r = parts[0] + "/" + parts[1] }
      if parts.count >= 4, parts[2] == "pull", let k = Int(parts[3]) { n = n ?? k }
    }
    let ok = r.split(separator: "/").count == 2 && !r.contains(" ")
    return (ok ? r : nil, n)
  }

  func want(_ keys: Set<String>) {
    let now = Date()
    // With gh the rate limit is high, so refresh every 2 minutes; without it the public API allows 60 requests an hour.
    let every: Double = Self.gh != nil ? 120 : 600
    for k in keys where now.timeIntervalSince(asked[k] ?? .distantPast) > (prs[k] == nil && errors[k] == nil ? 15 : every) {
      asked[k] = now
      DispatchQueue.global(qos: .utility).async {
        let (pr, err) = Self.load(k)
        DispatchQueue.main.async {
          withAnimation(T.spring(T.contentIn)) {
            if let pr { self.prs[k] = pr; self.errors[k] = nil } else if self.prs[k] == nil { self.errors[k] = err ?? L("Нет данных") }
          }
        }
      }
    }
  }

  private static func api(_ path: String) -> Any? {
    if let gh {
      let p = Process()
      p.executableURL = URL(fileURLWithPath: gh)
      p.arguments = ["api", path]
      let pipe = Pipe()
      p.standardOutput = pipe
      p.standardError = FileHandle.nullDevice
      if (try? p.run()) != nil {
        let d = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        if p.terminationStatus == 0, let j = try? JSONSerialization.jsonObject(with: d) { return j }
      }
    }
    // Without gh, or not signed in to it: the public API (public repositories only).
    guard let u = URL(string: "https://api.github.com/" + path) else { return nil }
    var req = URLRequest(url: u, timeoutInterval: 12)
    req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
    req.setValue("Komori-widgets", forHTTPHeaderField: "User-Agent")
    let sem = DispatchSemaphore(value: 0)
    var out: Any?
    URLSession.shared.dataTask(with: req) { d, r, _ in
      if let d, (r as? HTTPURLResponse)?.statusCode == 200 { out = try? JSONSerialization.jsonObject(with: d) }
      sem.signal()
    }.resume()
    sem.wait()
    return out
  }

  private static func load(_ k: String) -> (PR?, String?) {
    let p = k.split(separator: "#").map(String.init)
    guard p.count == 2 else { return (nil, nil) }
    guard let j = api("repos/\(p[0])/pulls/\(p[1])") as? [String: Any], let title = j["title"] as? String else {
      return (nil, L("PR не найден или нет доступа"))
    }
    let merged = j["merged"] as? Bool ?? false
    let iso = ISO8601DateFormatter()
    var pr = PR(title: title, state: merged ? "merged" : (j["state"] as? String ?? "open"), draft: j["draft"] as? Bool ?? false,
                checks: 0, passed: 0, failed: 0, approvals: 0, changes: 0,
                additions: j["additions"] as? Int ?? 0, deletions: j["deletions"] as? Int ?? 0,
                updated: (j["updated_at"] as? String).flatMap { iso.date(from: $0) } ?? Date(),
                url: (j["html_url"] as? String).flatMap(URL.init(string:)))
    if let sha = (j["head"] as? [String: Any])?["sha"] as? String,
       let c = api("repos/\(p[0])/commits/\(sha)/check-runs?per_page=100") as? [String: Any], let runs = c["check_runs"] as? [[String: Any]] {
      pr.checks = runs.count
      for r in runs {
        let concl = r["conclusion"] as? String
        if r["status"] as? String == "completed" {
          if ["success", "neutral", "skipped"].contains(concl ?? "") { pr.passed += 1 } else { pr.failed += 1 }
        }
      }
    }
    if let revs = api("repos/\(p[0])/pulls/\(p[1])/reviews?per_page=100") as? [[String: Any]] {
      // For each reviewer, the last word counts.
      var lastBy: [String: String] = [:]
      for r in revs {
        guard let u = (r["user"] as? [String: Any])?["login"] as? String, let s = r["state"] as? String, s != "COMMENTED", s != "PENDING" else { continue }
        lastBy[u] = s
      }
      pr.approvals = lastBy.values.filter { $0 == "APPROVED" }.count
      pr.changes = lastBy.values.filter { $0 == "CHANGES_REQUESTED" }.count
    }
    return (pr, nil)
  }
}
