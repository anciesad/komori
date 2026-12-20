import Foundation

/// Справочник виджетов: все валюты Frankfurter и все монеты Coinbase.
/// Снимок лежит в Resources/Widgets/catalog.json; список монет раз в сутки обновляется с биржи.
enum WCatalog {
  struct Coin { var code: String; var name: String; var quotes: [String] }

  /// Код валюты → файл флага circle-flags.
  private(set) static var flags: [String: String] = [:]
  /// Валюты, которые котирует ЦБ Армении: пары с драмом для них берём у него.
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
    // Свежий список с биржи, если он уже скачивался.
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

  /// Список монет Coinbase: всё, что торгуется к доллару, евро или фунту. Не чаще раза в сутки.
  static func refreshCoins(done: @escaping () -> Void = {}) {
    guard !loading, Date().timeIntervalSince(coinsAt) > 86400 else { return }
    loading = true
    Task { @MainActor in
      defer { loading = false }
      async let p = WNet.json("https://api.exchange.coinbase.com/products")
      async let c = WNet.json("https://api.exchange.coinbase.com/currencies")
      guard let products = await p as? [[String: Any]] else { komoriLog("виджеты: список монет не пришёл"); return }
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
      komoriLog("виджеты: монет на Coinbase \(out.count)")
      if changed { done() }
    }
  }
}

enum WCoins {
  /// Валюты, в которых Coinbase торгует монетами и которые мы показываем.
  static let fiat = ["USD", "EUR", "GBP"]
  /// Наверху списка — самые известные.
  static let popular = ["BTC", "ETH", "SOL", "XRP", "BNB", "DOGE", "ADA", "TON", "AVAX", "LINK", "LTC", "DOT"]
  private static let names = ["ETH": "Ethereum", "TON": "Toncoin"]

  static func name(_ code: String) -> String { names[code] ?? WCatalog.coins[code]?.name ?? code }
  /// Цветной логотип есть не у всех монет: без него WLogo рисует кружок с буквами.
  static func logo(_ code: String) -> String { code == "BTC" || code.isEmpty ? "logos-bitcoin" : "cryptocurrency-color-" + code.lowercased() }
  static func quotes(_ code: String) -> [String] { WCatalog.coins[code]?.quotes ?? ["USD", "EUR"] }

  /// Строки списка: без запроса — популярные и все по алфавиту, с запросом — совпадения по коду и названию.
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
    // Сначала точный код и коды с этого начала, потом названия.
    let top = Set(popular)
    let byCode = all.filter { $0.lowercased().hasPrefix(s) }
      .sorted { ($0.lowercased() == s ? 0 : 1, top.contains($0) ? 0 : 1, $0.count) < ($1.lowercased() == s ? 0 : 1, top.contains($1) ? 0 : 1, $1.count) }
    let byName = all.filter { !$0.lowercased().hasPrefix(s) && name($0).lowercased().contains(s) }
    return (byCode + byName).map { row($0) }
  }
}

enum WCurrencies {
  /// Самые ходовые: короткое имя для плитки и знак после числа («0,93 €»). Они же — наверху списка.
  static let popular: [(code: String, ru: String, en: String, sign: String)] = [
    ("USD", "Доллар", "Dollar", "$"), ("EUR", "Евро", "Euro", "€"), ("AMD", "Драм", "Dram", ""), ("RUB", "Рубль", "Ruble", "₽"),
    ("GBP", "Фунт", "Pound", "£"), ("GEL", "Лари", "Lari", "₾"), ("CHF", "Франк", "Franc", "CHF"), ("CNY", "Юань", "Yuan", "¥"),
    ("AED", "Дирхам", "Dirham", "AED"), ("KZT", "Тенге", "Tenge", "₸"), ("TRY", "Лира", "Lira", "₺"), ("JPY", "Иена", "Yen", "¥"),
    ("UAH", "Гривна", "Hryvnia", "₴"), ("BYN", "Бел. рубль", "Bel. ruble", "BYN"), ("PLN", "Злотый", "Zloty", "zł"),
    ("CAD", "Кан. доллар", "Can. dollar", "C$"), ("INR", "Рупия", "Rupee", "₹"),
  ]
  private static let ru = Locale(identifier: "ru_RU"), en = Locale(identifier: "en_US")
  private static var fullCache: [String: String] = [:]

  /// Полное название на языке интерфейса: «Казахский тенге», «Kazakhstani Tenge».
  static func full(_ code: String, _ locale: Locale = Lang.locale) -> String {
    let k = locale.identifier + code
    if let n = fullCache[k] { return n }
    var n = locale.localizedString(forCurrencyCode: code) ?? code
    if let f = n.first { n = f.uppercased() + n.dropFirst() }
    fullCache[k] = n
    return n
  }

  /// Имя в плитке и настройках: короткое у ходовых, полное у остальных.
  static func name(_ code: String) -> String { popular.first { $0.code == code }.map { Lang.ru ? $0.ru : $0.en } ?? full(code) }
  static func flag(_ code: String) -> String { "circle-flags-" + (WCatalog.flags[code] ?? String(code.prefix(2)).lowercased()) }
  /// Единица после числа: у драма словом («358,55 драм»), у ходовых знаком, у остальных кодом.
  static func unit(_ code: String) -> String {
    if code == "AMD" { return L("драм") }
    return popular.first { $0.code == code }?.sign ?? code
  }

  /// Строки списка: без запроса — ходовые и все по алфавиту; ищем по коду и по названию на обоих языках.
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
    // Ходовые валюты — первыми и среди найденного.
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
