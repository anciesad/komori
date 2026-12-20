import Foundation

/// Widget reference data: all Frankfurter currencies and all Coinbase coins.
/// A snapshot lives in Resources/Widgets/catalog.json; the coin list is refreshed from the exchange once a day.
enum WCatalog {
  struct Coin { var code: String; var name: String; var quotes: [String] }

  /// Currency code → circle-flags flag file.
  private(set) static var flags: [String: String] = [:]
  /// Currencies quoted by the Central Bank of Armenia: their dram pairs come from it.
  private(set) static var cba: Set<String> = []
  private(set) static var coins: [String: Coin] = [:]
  private static var coinsAt = Date.distantPast
  private static var loading = false

  private static let cache: URL = {
    let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Komori")
    return dir.appendingPathComponent("widget-coins.json")
  }()

  static func warm() {
    guard flags.isEmpty, let url = Res.url("Widgets/catalog.json"), let data = try? Data(contentsOf: url),
          let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
    flags = j["fiat"] as? [String: String] ?? [:]
    cba = Set(j["cba"] as? [String] ?? [])
    coins = parse(j["coins"])
    // A fresh list from the exchange, if it has been downloaded already.
    if let data = try? Data(contentsOf: cache), let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
       let at = j["at"] as? Double {
      let fresh = parse(j["coins"])
      if fresh.count > 50 { coins = fresh; coinsAt = Date(timeIntervalSince1970: at) }
    }
  }

  private static func parse(_ any: Any?) -> [String: Coin] {
    var out: [String: Coin] = [:]
    for r in any as? [[String: Any]] ?? [] {
      guard let c = r["c"] as? String, let q = r["q"] as? [String], !q.isEmpty else { continue }
      out[c] = Coin(code: c, name: r["n"] as? String ?? c, quotes: q)
    }
    return out
  }

  /// Coinbase coin list: everything traded against the dollar, euro or pound. At most once a day.
  static func refreshCoins(done: @escaping () -> Void = {}) {
    guard !loading, Date().timeIntervalSince(coinsAt) > 86400 else { return }
    loading = true
    Task { @MainActor in
      defer { loading = false }
      async let p = WNet.json("https://api.exchange.coinbase.com/products")
      async let c = WNet.json("https://api.exchange.coinbase.com/currencies")
      guard let products = await p as? [[String: Any]] else { komoriLog("widgets: the coin list didn't arrive"); return }
      var names: [String: String] = [:]
      for r in await c as? [[String: Any]] ?? [] { if let id = r["id"] as? String, let n = r["name"] as? String { names[id] = n } }
      var quotes: [String: Set<String>] = [:]
      for r in products {
        guard r["status"] as? String == "online", r["trading_disabled"] as? Bool != true,
              let b = r["base_currency"] as? String, let q = r["quote_currency"] as? String, WCoins.fiat.contains(q) else { continue }
        quotes[b, default: []].insert(q)
      }
      guard quotes.count > 50 else { return }
      var out: [String: Coin] = [:]
      for (b, q) in quotes { out[b] = Coin(code: b, name: names[b] ?? coins[b]?.name ?? b, quotes: WCoins.fiat.filter { q.contains($0) }) }
      let changed = Set(out.keys) != Set(coins.keys)
      coins = out
      coinsAt = Date()
      let rows = out.values.map { ["c": $0.code, "n": $0.name, "q": $0.quotes] as [String: Any] }
      if let data = try? JSONSerialization.data(withJSONObject: ["at": coinsAt.timeIntervalSince1970, "coins": rows]) { try? data.write(to: cache) }
      komoriLog("widgets: \(out.count) coins on Coinbase")
      if changed { done() }
    }
  }
}

enum WCoins {
  /// Currencies Coinbase trades coins in that we show.
  static let fiat = ["USD", "EUR", "GBP"]
  /// The best-known ones at the top of the list.
  static let popular = ["BTC", "ETH", "SOL", "XRP", "BNB", "DOGE", "ADA", "TON", "AVAX", "LINK", "LTC", "DOT"]
  private static let names = ["ETH": "Ethereum", "TON": "Toncoin"]

  static func name(_ code: String) -> String { names[code] ?? WCatalog.coins[code]?.name ?? code }
  /// Not every coin has a colour logo: without one WLogo draws a circle with letters.
  static func logo(_ code: String) -> String { code == "BTC" || code.isEmpty ? "logos-bitcoin" : "cryptocurrency-color-" + code.lowercased() }
  static func quotes(_ code: String) -> [String] { WCatalog.coins[code]?.quotes ?? ["USD", "EUR"] }

  /// List rows: without a query, the popular ones and then everything alphabetically; with a query, matches by code and name.
  static func rows(_ q: String, selected: String, cur: String) -> [WidgetPicker.Row] {
    func row(_ code: String, _ prefix: String = "") -> WidgetPicker.Row {
      let qs = quotes(code)
      var v = ["coin": code]
      if !qs.contains(cur) { v["cur"] = qs.first ?? "USD" }
      return .init(id: prefix + code, title: name(code), sub: code, on: code == selected, values: v, logo: logo(code))
    }
    let all = WCatalog.coins.keys.sorted { name($0).localizedCaseInsensitiveCompare(name($1)) == .orderedAscending }
    let s = q.trimmingCharacters(in: .whitespaces).lowercased()
    if s.isEmpty {
      return [.init(id: "h:top", title: L("Популярные"), sub: "", header: true)] + popular.filter { WCatalog.coins[$0] != nil }.map { row($0, "top:") }
        + [.init(id: "h:all", title: L("Все монеты"), sub: "", header: true)] + all.map { row($0) }
    }
    // Exact code first, then codes starting with it, then names.
    let top = Set(popular)
    let byCode = all.filter { $0.lowercased().hasPrefix(s) }
      .sorted { ($0.lowercased() == s ? 0 : 1, top.contains($0) ? 0 : 1, $0.count) < ($1.lowercased() == s ? 0 : 1, top.contains($1) ? 0 : 1, $1.count) }
    let byName = all.filter { !$0.lowercased().hasPrefix(s) && name($0).lowercased().contains(s) }
    return (byCode + byName).map { row($0) }
  }
}

enum WCurrencies {
  /// The most common ones: a short name for the tile and a symbol after the number ("0.93 €"). They're also at the top of the list.
  static let popular: [(code: String, ru: String, en: String, sign: String)] = [
    // Ordered by how widely they're used in the world.
    ("USD", "Доллар", "Dollar", "$"), ("EUR", "Евро", "Euro", "€"), ("GBP", "Фунт", "Pound", "£"), ("JPY", "Иена", "Yen", "¥"),
    ("CNY", "Юань", "Yuan", "¥"), ("CHF", "Франк", "Franc", "CHF"), ("CAD", "Кан. доллар", "Can. dollar", "C$"),
    ("AUD", "Австр. доллар", "Aus. dollar", "A$"), ("INR", "Рупия", "Rupee", "₹"), ("AED", "Дирхам", "Dirham", "AED"),
    ("TRY", "Лира", "Lira", "₺"), ("PLN", "Злотый", "Zloty", "zł"), ("RUB", "Рубль", "Ruble", "₽"), ("UAH", "Гривна", "Hryvnia", "₴"),
    ("KZT", "Тенге", "Tenge", "₸"), ("GEL", "Лари", "Lari", "₾"), ("AMD", "Драм", "Dram", ""), ("BYN", "Бел. рубль", "Bel. ruble", "BYN"),
  ]
  private static let ru = Locale(identifier: "ru_RU"), en = Locale(identifier: "en_US")
  private static var fullCache: [String: String] = [:]

  /// The full name in the interface language: «Казахский тенге», "Kazakhstani Tenge".
  static func full(_ code: String, _ locale: Locale = Lang.locale) -> String {
    let k = locale.identifier + code
    if let n = fullCache[k] { return n }
    var n = locale.localizedString(forCurrencyCode: code) ?? code
    if let f = n.first { n = f.uppercased() + n.dropFirst() }
    fullCache[k] = n
    return n
  }

  /// Name in the tile and settings: short for the common ones, full for the rest.
  static func name(_ code: String) -> String { popular.first { $0.code == code }.map { Lang.ru ? $0.ru : $0.en } ?? full(code) }
  static func flag(_ code: String) -> String { "circle-flags-" + (WCatalog.flags[code] ?? String(code.prefix(2)).lowercased()) }
  /// Unit after the number: the dram as a word («358,55 драм»), common ones as a symbol, the rest as a code.
  static func unit(_ code: String) -> String {
    if code == "AMD" { return L("драм") }
    return popular.first { $0.code == code }?.sign ?? code
  }

  /// List rows: without a query, the common ones and then everything alphabetically; search by code and by name in both languages.
  static func rows(_ q: String, selected: String, slot: String) -> [WidgetPicker.Row] {
    func row(_ code: String, _ prefix: String = "") -> WidgetPicker.Row {
      .init(id: prefix + code, title: full(code), sub: code, on: code == selected, values: [slot: code], logo: flag(code))
    }
    let all = WCatalog.flags.keys.sorted { full($0).localizedCaseInsensitiveCompare(full($1)) == .orderedAscending }
    let s = q.trimmingCharacters(in: .whitespaces).lowercased()
    if s.isEmpty {
      return [.init(id: "h:top", title: L("Популярные"), sub: "", header: true)] + popular.map { row($0.code, "top:") }
        + [.init(id: "h:all", title: L("Все валюты"), sub: "", header: true)] + all.map { row($0) }
    }
    // Common currencies come first among the results too.
    let top = Set(popular.map(\.code))
    let ranked = all.filter { top.contains($0) } + all.filter { !top.contains($0) }
    let byCode = ranked.filter { $0.lowercased().hasPrefix(s) }
    let byName = ranked.filter { c in
      !c.lowercased().hasPrefix(s) && (full(c, ru).lowercased().contains(s) || full(c, en).lowercased().contains(s)
        || popular.contains { $0.code == c && ($0.ru.lowercased().contains(s) || $0.en.lowercased().contains(s)) })
    }
    return (byCode + byName).map { row($0) }
  }
}
