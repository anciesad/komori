import AppKit
import KomoriCore
import SwiftUI
import Translation

/// Hints after ⌘C (Figma flow 18, variant D «Вид с картинками», Alex, Dec 21).
/// Copy something Komori recognises and the compact view shows "what you copied | what it becomes" for 3 s:
/// a click on the island or the same ⌘C again puts the result on the clipboard. Nothing recognised: the usual "copied" compact.
/// Everything is worked out on the Mac; the only network use is the currency rate the rates widget already fetches.
/// Nothing copied is stored or logged.
struct CopyHint: Equatable {
  enum Kind: String, CaseIterable { case color, money, time, link, units, math, translate, date }

  var kind: Kind
  /// The copied text, to recognise the same ⌘C again.
  var source: String
  /// What goes on the clipboard when accepted; nil = nothing to copy (a date only tells the weekday).
  var output: String?
  var left: [Piece]
  var right: [Piece]
  var gapLeft: CGFloat = 6
  var gapRight: CGFloat = 6
  /// Copied on iPhone: the iPhone icon comes first on the left.
  var remote = false
  /// Hover (Figma flow 18, v. Dec 21 17:45): the hint opens into a 380 page with these rows; the selected one is `output`.
  var rows: [Row] = []
  /// Time: "Add to calendar" at this moment.
  var event: Date?

  struct Row: Equatable {
    var icon: Piece?
    var text: String
    var output: String
    var selected = false
  }

  var title: String {
    switch kind {
    case .color: L("Цвет")
    case .money: L("Деньги")
    case .time: L("Время")
    case .link: L("Ссылка")
    case .units: L("Единицы")
    case .math: L("Пример")
    case .translate: L("Перевод")
    case .date: L("Дата")
    }
  }

  /// Page height: header 32, list padding 8/12/12, rows of 36 with a gap of 2, the calendar button as one more row.
  var pageHeight: CGFloat {
    let n = CGFloat(rows.count + (event != nil ? 1 : 0))
    return 32 + 8 + n * 36 + max(0, n - 1) * 2 + 12
  }

  /// One element of an ear. Widths are computed here so the island knows its size before drawing.
  enum Piece: Equatable {
    case was(String), now(String), sub(String), bold(String)
    case badge(String)
    case swatch(String, NSColor)
    case flag(String)
    case clock(Int, Int, Bool)
    case icon(String, CGFloat, NSColor)
    case expr(String)

    var width: CGFloat {
      switch self {
      case .was(let s), .now(let s), .sub(let s): CopyHint.w(s, 12, .semibold)
      case .bold(let s): CopyHint.w(s, 13, .bold)
      case .badge(let s): max(20, CopyHint.w(s, 9, .bold) + 8)
      case .swatch(let s, _): CopyHint.w(s, 12, .semibold) + 16
      case .flag, .clock: 18
      case .icon(_, let size, _): size
      case .expr(let s): CopyHint.w(s, 11, .medium) + 14
      }
    }
  }

  static func w(_ s: String, _ size: CGFloat, _ weight: NSFont.Weight) -> CGFloat {
    ceil((s as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: weight)]).width)
  }

  var leftPieces: [Piece] { remote ? [.icon("smartphone-linear", 16, NSColor(white: 1, alpha: 0.55))] + left : left }
  private func width(_ p: [Piece], _ gap: CGFloat) -> CGFloat { p.map(\.width).reduce(0, +) + gap * CGFloat(max(0, p.count - 1)) }
  /// E: the wider ear; both ears get it (W = 10 + 2E + 197).
  var ear: CGFloat { max(width(leftPieces, remote ? 5 : gapLeft), width(right, gapRight)) }
}

/// The hint as it lives in the island: shown → accepted ("copied" for 1 s) or, for links cleaned at once, "Undo".
struct CopyHintEvent: Equatable {
  enum Stage: Equatable { case offer, accepted, added, cleaned }
  var id = UUID()
  var hint: CopyHint
  var stage: Stage = .offer
  var start = Date()
  /// Opened into the page by hover.
  var open = false
  /// The row under the pointer: ⌘C again copies it (the first row until the pointer is on another).
  var sel = 0

  /// The compact view for this stage.
  var shown: CopyHint {
    switch stage {
    case .offer: return hint
    case .accepted, .added:
      return CopyHint(kind: hint.kind, source: hint.source, output: nil,
                      left: [.icon("check-circle-bold", 18, NSColor(srgbRed: 0x30 / 255.0, green: 0xD1 / 255.0, blue: 0x58 / 255.0, alpha: 1))], right: [.now(stage == .added ? L("В календаре") : L("Скопировано"))])
    case .cleaned:
      let n = CopyHints.trackerCount(hint)
      return CopyHint(kind: .link, source: hint.source, output: nil,
                      left: [.icon("broom-linear", 16, NSColor(white: 1, alpha: 0.55)), .was(CopyHints.trackersNoun(n, minus: false))],
                      right: [.icon("undo-left-linear", 14, .white), .now(L("Вернуть"))])
    }
  }
  var life: TimeInterval {
    switch stage {
    case .offer: Double(Prefs.shared.hintSeconds)
    case .accepted: 1
    case .added: 1.4
    case .cleaned: max(4, Double(Prefs.shared.hintSeconds))
    }
  }
}

// MARK: - Recognition

enum CopyHints {
  /// Apps whose copies are never looked at, besides the concealed/transient pasteboard types.
  static let passwordApps = ["com.1password.1password", "com.agilebits.onepassword7", "com.bitwarden.desktop", "com.apple.keychainaccess", "com.apple.Passwords"]

  /// The last text looked at: copying it again later doesn't bring the hint back.
  @MainActor static var last: (source: String, at: Date)?
  /// Debug (komorictl hintopen): the page stays open without the pointer.
  nonisolated(unsafe) static var pinOpen = false

  static func enabled(_ k: CopyHint.Kind) -> Bool { !Prefs.shared.hintsOff.contains(k.rawValue) }

  /// Recognise a copied text. Async only for money (the rate may still be arriving) and translation.
  @MainActor static func detect(_ raw: String) async -> CopyHint? {
    guard Prefs.shared.afterCopy != "Ничего" else { return nil }
    let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
      .replacingOccurrences(of: "\u{00A0}", with: " ").replacingOccurrences(of: "\u{202F}", with: " ")
    guard !s.isEmpty, s.count <= 500 else { return nil }
    if let app = NSWorkspace.shared.frontmostApplication?.bundleIdentifier, passwordApps.contains(app) { return nil }
    last = (s, Date())

    var h: CopyHint?
    if enabled(.color) { h = color(s) }
    if h == nil, enabled(.link) { h = link(s) }
    if h == nil, enabled(.time) { h = time(s) }
    if h == nil, enabled(.units) { h = units(s) }
    if h == nil, enabled(.date) { h = date(s) }
    if h == nil, enabled(.math) { h = math(s) }
    if h == nil, enabled(.money) { h = await money(s) }
    if h == nil, enabled(.translate) { h = await translate(s) }
    guard var hh = h else { return nil }
    hh.source = raw
    if hh.rows.isEmpty, let out = hh.output {
      let icon = hh.right.first { if case .now = $0 { return false }; if case .sub = $0 { return false }; if case .bold = $0 { return false }; return true }
      hh.rows = [.init(icon: icon, text: out, output: out, selected: true)]
    }
    return hh
  }

  // MARK: Colour

  static func color(_ s: String) -> CopyHint? {
    if let hex = ShelfStore.normalizeHex(s), let c = NSColor(hex: hex)?.usingColorSpace(.sRGB) {
      let r = Int((c.redComponent * 255).rounded()), g = Int((c.greenComponent * 255).rounded()), b = Int((c.blueComponent * 255).rounded())
      var h = CopyHint(kind: .color, source: s, output: "rgb(\(r) \(g) \(b))",
                       left: [.swatch(hex, c)], right: [.badge("RGB"), .now("\(r) \(g) \(b)")])
      h.rows = colorRows(c, selected: "RGB")
      return h
    }
    // rgb(255 106 0) / rgb(255, 106, 0) / hsl(25 100% 50%) → HEX.
    let low = s.lowercased()
    var rgb: (Double, Double, Double)?
    if let m = match(low, #"^rgba?\(\s*(\d{1,3})[\s,]+(\d{1,3})[\s,]+(\d{1,3})(?:[\s,/]+[\d.]+%?)?\s*\)$"#) {
      rgb = (Double(m[1])!, Double(m[2])!, Double(m[3])!)
    } else if let m = match(low, #"^hsla?\(\s*([\d.]+)(?:deg)?[\s,]+([\d.]+)%[\s,]+([\d.]+)%(?:[\s,/]+[\d.]+%?)?\s*\)$"#) {
      rgb = hslToRGB(Double(m[1])!, Double(m[2])! / 100, Double(m[3])! / 100)
    }
    guard let (r, g, b) = rgb, r <= 255, g <= 255, b <= 255 else { return nil }
    let hex = String(format: "#%02X%02X%02X", Int(r.rounded()), Int(g.rounded()), Int(b.rounded()))
    let c = NSColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: 1)
    let label = low.hasPrefix("hsl") ? "HSL" : "RGB"
    var h = CopyHint(kind: .color, source: s, output: hex, left: [.swatch(label, c)], right: [.badge("HEX"), .now(hex)])
    h.rows = colorRows(c, selected: "HEX").filter { $0.icon != .badge(label) }
    return h
  }

  /// HEX, RGB, HSL, OKLCH and SwiftUI rows; the selected format comes first.
  static func colorRows(_ c: NSColor, selected: String) -> [CopyHint.Row] {
    let s = c.usingColorSpace(.sRGB) ?? c
    let r = s.redComponent, g = s.greenComponent, b = s.blueComponent
    let R = Int((r * 255).rounded()), G = Int((g * 255).rounded()), B = Int((b * 255).rounded())
    func n(_ v: Double, _ d: Int = 2) -> String {
      var t = String(format: "%.\(d)f", v)
      while t.contains(".") && (t.hasSuffix("0") || t.hasSuffix(".")) { t.removeLast() }
      return t
    }
    // HSL.
    let mx = max(r, g, b), mn = min(r, g, b), l = (mx + mn) / 2, d = mx - mn
    var hue = 0.0, sat = 0.0
    if d > 0 {
      sat = d / (1 - abs(2 * l - 1))
      hue = mx == r ? 60 * ((g - b) / d).truncatingRemainder(dividingBy: 6) : mx == g ? 60 * ((b - r) / d + 2) : 60 * ((r - g) / d + 4)
      if hue < 0 { hue += 360 }
    }
    // OKLCH (Björn Ottosson's OKLab).
    func lin(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
    let lr = lin(r), lg = lin(g), lb = lin(b)
    let L1 = cbrt(0.4122214708 * lr + 0.5363325363 * lg + 0.0514459929 * lb)
    let M1 = cbrt(0.2119034982 * lr + 0.6806995451 * lg + 0.1073969566 * lb)
    let S1 = cbrt(0.0883024619 * lr + 0.2817188376 * lg + 0.6299787005 * lb)
    let ol = 0.2104542553 * L1 + 0.7936177850 * M1 - 0.0040720468 * S1
    let oa = 1.9779984951 * L1 - 2.4285922050 * M1 + 0.4505937099 * S1
    let ob = 0.0259040371 * L1 + 0.7827717662 * M1 - 0.8086757660 * S1
    let oc = sqrt(oa * oa + ob * ob)
    var oh = atan2(ob, oa) * 180 / .pi
    if oh < 0 { oh += 360 }
    let hex = String(format: "#%02X%02X%02X", R, G, B)
    let all: [(String, String)] = [
      ("HEX", hex), ("RGB", "rgb(\(R) \(G) \(B))"), ("HSL", "hsl(\(Int(hue.rounded())) \(Int((sat * 100).rounded()))% \(Int((l * 100).rounded()))%)"),
      ("OKLCH", "oklch(\(n(ol)) \(n(oc)) \(Int(oh.rounded())))"), ("SWIFT", "Color(red: \(n(r)), green: \(n(g)), blue: \(n(b)))"),
    ]
    let first = all.filter { $0.0 == selected }, rest = all.filter { $0.0 != selected && !($0.0 == "HEX" && selected == "RGB") }
    return (first + rest).map { CopyHint.Row(icon: .badge($0.0), text: $0.1, output: $0.1, selected: $0.0 == selected) }
  }

  static func hslToRGB(_ h: Double, _ s: Double, _ l: Double) -> (Double, Double, Double) {
    let c = (1 - abs(2 * l - 1)) * s
    let hp = (h.truncatingRemainder(dividingBy: 360)) / 60
    let x = c * (1 - abs(hp.truncatingRemainder(dividingBy: 2) - 1))
    let (r1, g1, b1): (Double, Double, Double) =
      hp < 1 ? (c, x, 0) : hp < 2 ? (x, c, 0) : hp < 3 ? (0, c, x) : hp < 4 ? (0, x, c) : hp < 5 ? (x, 0, c) : (c, 0, x)
    let m = l - c / 2
    return ((r1 + m) * 255, (g1 + m) * 255, (b1 + m) * 255)
  }

  // MARK: Links

  static let trackers: Set<String> = ["fbclid", "gclid", "gbraid", "wbraid", "dclid", "msclkid", "yclid", "ysclid", "mc_cid", "mc_eid",
                                       "_hsenc", "_hsmi", "mkt_tok", "igsh", "igshid", "ref_src", "ref_url", "spm", "vero_id", "oly_anon_id",
                                       "oly_enc_id", "rb_clickid", "_openstat", "wickedid", "twclid", "ttclid", "srsltid", "trk"]
  /// Parameters that are trackers only on some sites.
  static let siteTrackers: [String: Set<String>] = [
    "youtube.com": ["si", "pp", "feature"], "youtu.be": ["si", "feature"], "spotify.com": ["si", "context"],
    "x.com": ["s", "t"], "twitter.com": ["s", "t"], "instagram.com": ["utm_source"], "threads.net": ["xmt", "slof"],
    "tiktok.com": ["_r", "_t", "is_from_webapp", "sender_device"], "linkedin.com": ["trackingId", "lipi"],
  ]

  static func cleaned(_ s: String) -> (url: String, host: String, removed: Int)? {
    guard !s.contains(where: \.isWhitespace), var c = URLComponents(string: s), ["http", "https"].contains(c.scheme?.lowercased() ?? ""),
          let host = c.host?.lowercased(), let items = c.percentEncodedQueryItems, !items.isEmpty else { return nil }
    let site = siteTrackers.first { host == $0.key || host.hasSuffix("." + $0.key) }?.value ?? []
    let keep = items.filter { q in
      let n = q.name.lowercased()
      return !(n.hasPrefix("utm_") || trackers.contains(n) || site.contains(q.name))
    }
    let removed = items.count - keep.count
    guard removed > 0 else { return nil }
    c.percentEncodedQueryItems = keep.isEmpty ? nil : keep
    guard let out = c.string else { return nil }
    var short = host
    for p in ["www.", "m."] where short.hasPrefix(p) { short = String(short.dropFirst(p.count)) }
    return (out, short, removed)
  }

  static func link(_ s: String) -> CopyHint? {
    guard let c = cleaned(s) else { return plainLink(s) }
    var rows: [CopyHint.Row] = [.init(icon: .icon("shield-check-linear", 16, NSColor(srgbRed: 0x30 / 255.0, green: 0xD1 / 255.0, blue: 0x58 / 255.0, alpha: 1)),
                                      text: c.url, output: c.url, selected: true)]
    if var bare = URLComponents(string: s) {
      bare.query = nil
      if let b = bare.string, b != c.url { rows.append(.init(icon: .icon("link-linear", 16, NSColor(white: 1, alpha: 0.55)), text: b, output: b)) }
    }
    var h = CopyHint(kind: .link, source: s, output: c.url,
                    left: [.icon("link-linear", 16, NSColor(white: 1, alpha: 0.55)), .was(c.host)],
                    right: [.icon("shield-check-linear", 16, NSColor(srgbRed: 0x30 / 255.0, green: 0xD1 / 255.0, blue: 0x58 / 255.0, alpha: 1)),
                            .now(trackersNoun(c.removed, minus: true))])
    h.rows = rows
    return h
  }

  /// A link without trackers (Alex, Dec 21: links came out as plain "copied"): the site on the left, "no trackers" on the right;
  /// the page offers the link, the link without parameters, the site and a Markdown link.
  static func plainLink(_ s: String) -> CopyHint? {
    guard !s.contains(where: \.isWhitespace), let c = URLComponents(string: s), ["http", "https"].contains(c.scheme?.lowercased() ?? ""),
          let host = c.host?.lowercased(), host.contains(".") else { return nil }
    var short = host
    for p in ["www.", "m."] where short.hasPrefix(p) { short = String(short.dropFirst(p.count)) }
    let linkIcon = CopyHint.Piece.icon("link-linear", 16, NSColor(white: 1, alpha: 0.55))
    var rows: [CopyHint.Row] = [.init(icon: linkIcon, text: s, output: s, selected: true)]
    var bare = c
    bare.query = nil
    bare.fragment = nil
    if let b = bare.string, b != s { rows.append(.init(icon: linkIcon, text: b, output: b)) }
    let site = (c.scheme?.lowercased() ?? "https") + "://" + host
    if site != s && site + "/" != s { rows.append(.init(icon: .icon("global-linear", 16, NSColor(white: 1, alpha: 0.55)), text: site, output: site)) }
    let md = "[\(short)](\(s))"
    rows.append(.init(icon: .badge("MD"), text: md, output: md))
    var h = CopyHint(kind: .link, source: s, output: nil,
                     left: [linkIcon, .was(short)],
                     right: [.icon("shield-check-linear", 16, NSColor(white: 1, alpha: 0.4)), .sub(L("без трекеров"))])
    h.rows = rows
    return h
  }

  static func trackerCount(_ h: CopyHint) -> Int { cleaned(h.source)?.removed ?? 0 }

  /// «−3 трекера», "−1 tracker".
  static func trackersNoun(_ n: Int, minus: Bool) -> String {
    let sign = minus ? "−" : ""
    if !Lang.ru { return "\(sign)\(n) tracker" + (n == 1 ? "" : "s") }
    return "\(sign)\(n) " + plural(n, "трекер", "трекера", "трекеров")
  }

  static func plural(_ n: Int, _ one: String, _ few: String, _ many: String) -> String {
    let m10 = n % 10, m100 = n % 100
    return m10 == 1 && m100 != 11 ? one : (2...4).contains(m10) && !(12...14).contains(m100) ? few : many
  }

  // MARK: Time with a zone

  static let zones: [String: String] = [
    "PST": "America/Los_Angeles", "PDT": "America/Los_Angeles", "PT": "America/Los_Angeles",
    "MST": "America/Denver", "MDT": "America/Denver", "MT": "America/Denver",
    "CST": "America/Chicago", "CDT": "America/Chicago", "CT": "America/Chicago",
    "EST": "America/New_York", "EDT": "America/New_York", "ET": "America/New_York",
    "UTC": "UTC", "GMT": "GMT", "BST": "Europe/London", "WET": "Europe/Lisbon",
    "CET": "Europe/Berlin", "CEST": "Europe/Berlin", "EET": "Europe/Helsinki", "EEST": "Europe/Helsinki",
    "MSK": "Europe/Moscow", "МСК": "Europe/Moscow", "IST": "Asia/Kolkata", "JST": "Asia/Tokyo", "KST": "Asia/Seoul",
    "SGT": "Asia/Singapore", "HKT": "Asia/Hong_Kong", "AEST": "Australia/Sydney", "AEDT": "Australia/Sydney",
    "GST": "Asia/Dubai", "AMT": "Asia/Yerevan", "NZST": "Pacific/Auckland", "NZDT": "Pacific/Auckland",
  ]

  static func time(_ s: String) -> CopyHint? {
    guard let m = match(s, #"^(\d{1,2})(?:[:.](\d{2}))?\s*([aApP]\.?[mM]\.?)?\s*([A-Za-zА-Яа-я]{2,5}|(?:UTC|GMT)\s?[+−-]\s?\d{1,2}(?::?\d{2})?)$"#) else { return nil }
    guard var hour = Int(m[1]) else { return nil }
    let minute = Int(m[2]) ?? 0
    let ampm = m[3].lowercased().replacingOccurrences(of: ".", with: "")
    // "3 ET" without minutes or am/pm is too vague.
    guard !m[2].isEmpty || !ampm.isEmpty, minute < 60 else { return nil }
    if !ampm.isEmpty {
      guard (1...12).contains(hour) else { return nil }
      hour = hour % 12 + (ampm == "pm" ? 12 : 0)
    }
    guard hour < 24 else { return nil }
    let zoneText = m[4]
    var tz: TimeZone?
    if let off = match(zoneText.uppercased(), #"^(?:UTC|GMT)\s?([+−-])\s?(\d{1,2})(?::?(\d{2}))?$"#) {
      let sec = ((Int(off[2]) ?? 0) * 3600 + (Int(off[3]) ?? 0) * 60) * (off[1] == "+" ? 1 : -1)
      tz = TimeZone(secondsFromGMT: sec)
    } else if let id = zones[zoneText.uppercased()] {
      tz = TimeZone(identifier: id)
    }
    guard let tz else { return nil }
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = tz
    var comps = cal.dateComponents([.year, .month, .day], from: Date())
    comps.hour = hour; comps.minute = minute
    guard let when = cal.date(from: comps) else { return nil }
    let here = TimeZone.current
    guard tz.secondsFromGMT(for: when) != here.secondsFromGMT(for: when) else { return nil }
    var local = Calendar(identifier: .gregorian)
    local.timeZone = here
    let lh = local.component(.hour, from: when), lm = local.component(.minute, from: when)
    // Day word: against the day the time was written in (their today).
    let theirDay = cal.dateComponents([.year, .month, .day], from: when)
    let myDay = local.dateComponents([.year, .month, .day], from: when)
    let a = local.date(from: theirDay) ?? when, b = local.date(from: myDay) ?? when
    let diff = local.dateComponents([.day], from: a, to: b).day ?? 0
    let word = diff > 0 ? L("завтра") : diff < 0 ? L("вчера") : ""
    let mine = clock(lh, lm)
    let theirs = clock(hour, minute)
    var right: [CopyHint.Piece] = [.now(mine)]
    if !word.isEmpty { right.append(.sub(word)) }
    right.append(.clock(lh, lm, (6..<18).contains(lh)))
    let out = word.isEmpty ? mine : mine + ", " + word
    var h = CopyHint(kind: .time, source: s, output: out,
                     left: [.clock(hour, minute, (6..<18).contains(hour)), .was(theirs), .sub(zoneText.uppercased())],
                     right: right, gapLeft: 5, gapRight: 5)
    let mineText = Lang.ru ? mine + " у тебя" + (word.isEmpty ? "" : ", " + word) : mine + " your time" + (word.isEmpty ? "" : ", " + word)
    h.rows = [.init(icon: .clock(lh, lm, (6..<18).contains(lh)), text: mineText, output: out, selected: true)]
    let mins = Int(when.timeIntervalSinceNow / 60)
    let left = untilText(mins)
    let nowH = local.component(.hour, from: Date()), nowM = local.component(.minute, from: Date())
    h.rows.append(.init(icon: .clock(nowH, nowM, (6..<18).contains(nowH)), text: left, output: left))
    if when > Date() { h.event = when }
    return h
  }

  /// "15:00" or "3:00 PM", as the Mac shows time.
  static func clock(_ h: Int, _ m: Int) -> String {
    let f = DateFormatter()
    f.locale = Lang.locale
    f.dateFormat = Lang.hm
    let d = Calendar.current.date(bySettingHour: h, minute: m, second: 0, of: Date()) ?? Date()
    return f.string(from: d)
  }

  /// «через 9 часов», «через 40 минут», «2 часа назад».
  static func untilText(_ mins: Int) -> String {
    let a = abs(mins)
    let body: String
    if a < 60 { body = Lang.ru ? "\(a) " + plural(a, "минуту", "минуты", "минут") : "\(a) min" }
    else {
      let h = Int((Double(a) / 60).rounded())
      body = Lang.ru ? "\(h) " + plural(h, "час", "часа", "часов") : "\(h) " + (h == 1 ? "hour" : "hours")
    }
    if mins >= 0 { return Lang.ru ? "через " + body : "in " + body }
    return Lang.ru ? body + " назад" : body + " ago"
  }

  // MARK: Units

  static var metric: Bool {
    let p = Prefs.shared.hintUnits
    return p == "Метрические" || (p.isEmpty && Locale.current.measurementSystem != .us)
  }

  static func units(_ s: String) -> CopyHint? {
    let t = s.replacingOccurrences(of: ",", with: ".")
    let num = #"(-?\d+(?:\.\d+)?)"#
    func fmt(_ v: Double, _ digits: Int = 1) -> String {
      let f = NumberFormatter()
      f.locale = Lang.locale
      f.numberStyle = .decimal
      f.maximumFractionDigits = abs(v) >= 100 ? 0 : digits
      return f.string(from: NSNumber(value: v)) ?? "\(v)"
    }
    func u(_ ru: String, _ en: String) -> String { Lang.ru ? ru : en }
    let dim = NSColor(white: 1, alpha: 1)
    func hint(_ was: String, _ now: String, _ icon: String, _ color: NSColor, _ out: String) -> CopyHint {
      CopyHint(kind: .units, source: s, output: out, left: [.was(was)], right: [.icon(icon, 16, color), .now(now)], gapRight: 4)
    }
    // Temperature.
    if let m = match(t, "^" + num + #"\s?°\s?([FfCc])$"#) ?? match(t, "^" + num + #"\s?([FfCc])$"#), let v = Double(m[1]) {
      let isF = m[2].uppercased() == "F"
      guard isF == metric else { return nil }
      let r = isF ? (v - 32) * 5 / 9 : v * 9 / 5 + 32
      let c = isF ? r : v
      let col: NSColor = c < 10 ? NSColor(srgbRed: 0.39, green: 0.71, blue: 1, alpha: 1) : c > 30 ? NSColor(srgbRed: 1, green: 0.41, blue: 0.38, alpha: 1)
        : NSColor(srgbRed: 1, green: 0.70, blue: 0.25, alpha: 1)
      let now = fmt(r.rounded(), 0) + (isF ? " °C" : " °F")
      return hint(fmt(v) + (isF ? " °F" : " °C"), now, "temperature-linear", col, now)
    }
    // Feet and inches: 5 ft 11 in, 5'11".
    if metric, let m = match(t, #"^(\d+)\s?(?:ft|feet|foot|')\s?(?:(\d+(?:\.\d+)?)\s?(?:in|inch|inches|"|″))?$"#), let ft = Double(m[1]) {
      let cm = (ft * 12 + (Double(m[2]) ?? 0)) * 2.54
      let now = fmt(cm.rounded(), 0) + " " + u("см", "cm")
      return hint(s, now, "ruler-linear", dim, now)
    }
    struct Conv { let pattern: String; let factor: Double; let to: (String, String); let icon: String }
    let toMetric: [Conv] = [
      .init(pattern: #"in|inch|inches|""#, factor: 2.54, to: ("см", "cm"), icon: "ruler-linear"),
      .init(pattern: "mi|mile|miles", factor: 1.609344, to: ("км", "km"), icon: "ruler-linear"),
      .init(pattern: "yd|yard|yards", factor: 0.9144, to: ("м", "m"), icon: "ruler-linear"),
      .init(pattern: "lb|lbs|pound|pounds", factor: 0.45359237, to: ("кг", "kg"), icon: "scale-linear"),
      .init(pattern: "oz|ounce|ounces", factor: 28.349523, to: ("г", "g"), icon: "scale-linear"),
      .init(pattern: "fl oz", factor: 29.57353, to: ("мл", "ml"), icon: "cup-hot-linear"),
      .init(pattern: "gal|gallon|gallons", factor: 3.785412, to: ("л", "L"), icon: "cup-hot-linear"),
      .init(pattern: "mph", factor: 1.609344, to: ("км/ч", "km/h"), icon: "speedometer-middle-linear"),
    ]
    let toUS: [Conv] = [
      .init(pattern: "cm|см", factor: 1 / 2.54, to: ("дюйм.", "in"), icon: "ruler-linear"),
      .init(pattern: "km|км", factor: 1 / 1.609344, to: ("миль", "mi"), icon: "ruler-linear"),
      .init(pattern: "kg|кг", factor: 1 / 0.45359237, to: ("фунт.", "lb"), icon: "scale-linear"),
      .init(pattern: "g|г", factor: 1 / 28.349523, to: ("унц.", "oz"), icon: "scale-linear"),
      .init(pattern: "l|л", factor: 1 / 3.785412, to: ("галл.", "gal"), icon: "cup-hot-linear"),
      .init(pattern: "km/h|км/ч", factor: 1 / 1.609344, to: ("миль/ч", "mph"), icon: "speedometer-middle-linear"),
    ]
    // Longest unit names first, so "fl oz" wins over "oz".
    for c in (metric ? toMetric : toUS).sorted(by: { $0.pattern.count > $1.pattern.count }) {
      if let m = match(t, "^" + num + #"\s?(?i:"# + c.pattern + ")$"), let v = Double(m[1]) {
        let r = v * c.factor
        let now = fmt(r) + " " + u(c.to.0, c.to.1)
        return hint(s, now, c.icon, dim, now)
      }
    }
    return nil
  }

  // MARK: Dates

  static let ruMonths = ["янв", "фев", "мар", "апр", "мая", "июн", "июл", "авг", "сен", "окт", "ноя", "дек"]
  static let ruMonthsAlt = ["январ", "феврал", "март", "апрел", "ма", "июн", "июл", "август", "сентябр", "октябр", "ноябр", "декабр"]
  static let enMonths = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]

  static func monthIndex(_ w: String) -> Int? {
    let l = w.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
    guard l.count >= 3 else { return nil }
    if let i = enMonths.firstIndex(where: { l.hasPrefix($0) }) { return i + 1 }
    if let i = ruMonths.firstIndex(where: { l.hasPrefix($0) }) { return i + 1 }
    if let i = ruMonthsAlt.firstIndex(where: { l.hasPrefix($0) && l.count >= 3 }) { return i + 1 }
    return nil
  }

  static func date(_ s: String) -> CopyHint? {
    var d: Int?, mo: Int?, y: Int?
    if let m = match(s, #"^(\d{4})-(\d{2})-(\d{2})$"#) { y = Int(m[1]); mo = Int(m[2]); d = Int(m[3]) }
    else if let m = match(s, #"^(\d{1,2})\.(\d{1,2})(?:\.(\d{2}|\d{4}))?$"#) { d = Int(m[1]); mo = Int(m[2]); y = Int(m[3]) }
    else if let m = match(s, #"^(\d{1,2})/(\d{1,2})(?:/(\d{2}|\d{4}))?$"#) {
      // Slashes: month first in the US, day first elsewhere.
      let us = Locale.current.region?.identifier == "US"
      d = Int(us ? m[2] : m[1]); mo = Int(us ? m[1] : m[2]); y = Int(m[3])
    }
    else if let m = match(s, #"^(\d{1,2})\s+([A-Za-zА-Яа-яё]{3,9})\.?,?(?:\s+(\d{4}))?(?:\s*г\.?)?$"#), let i = monthIndex(m[2]) { d = Int(m[1]); mo = i; y = Int(m[3]) }
    else if let m = match(s, #"^([A-Za-z]{3,9})\.?\s+(\d{1,2})(?:st|nd|rd|th)?,?(?:\s+(\d{4}))?$"#), let i = monthIndex(m[1]) { d = Int(m[2]); mo = i; y = Int(m[3]) }
    guard let day = d, let month = mo, (1...12).contains(month), (1...31).contains(day) else { return nil }
    let cal = Calendar.current
    let today = cal.startOfDay(for: Date())
    var year = y ?? cal.component(.year, from: today)
    if year < 100 { year += 2000 }
    guard var when = cal.date(from: DateComponents(year: year, month: month, day: day)),
          cal.component(.day, from: when) == day else { return nil }
    // Without a year: the nearest such date (Dec 24 copied in January is last month's).
    if y == nil {
      if let n = cal.date(byAdding: .year, value: 1, to: when), abs(n.timeIntervalSince(today)) < abs(when.timeIntervalSince(today)) { when = n }
      if let p = cal.date(byAdding: .year, value: -1, to: when), abs(p.timeIntervalSince(today)) < abs(when.timeIntervalSince(today)) { when = p }
    }
    let diff = cal.dateComponents([.day], from: today, to: when).day ?? 0
    guard abs(diff) <= 400 else { return nil }
    let rel: String
    switch diff {
    case 0: rel = L("сегодня")
    case 1: rel = L("завтра")
    case -1: rel = L("вчера")
    case 2...: rel = Lang.ru ? "через \(diff) " + plural(diff, "день", "дня", "дней") : "in \(diff) days"
    default: rel = Lang.ru ? "\(-diff) " + plural(-diff, "день", "дня", "дней") + " назад" : "\(-diff) days ago"
    }
    let f = DateFormatter()
    f.locale = Lang.locale
    f.dateFormat = y != nil && year != cal.component(.year, from: today) ? "d MMM yyyy" : (Lang.ru ? "d MMM" : "MMM d")
    let shown = f.string(from: when).replacingOccurrences(of: ".", with: "")
    let wd = DateFormatter()
    wd.locale = Lang.locale
    wd.dateFormat = "EEEEEE"
    let badge = wd.string(from: when).uppercased()
    var h = CopyHint(kind: .date, source: s, output: nil, left: [.was(shown)], right: [.badge(badge), .now(rel)])
    let full = DateFormatter()
    full.locale = Lang.locale
    full.dateFormat = Lang.ru ? "EEEE, d MMMM yyyy" : "EEEE, MMMM d, yyyy"
    let long = full.string(from: when)
    h.rows = [.init(icon: .badge(badge), text: long, output: long), .init(icon: nil, text: rel, output: rel)]
    return h
  }

  // MARK: Arithmetic

  static func math(_ s: String) -> CopyHint? {
    guard s.count <= 60, s.range(of: #"^[\d\s.,+\-*/×÷x^()%−]+$"#, options: .regularExpression) != nil else { return nil }
    let t = s.replacingOccurrences(of: "×", with: "*").replacingOccurrences(of: "x", with: "*").replacingOccurrences(of: "÷", with: "/")
      .replacingOccurrences(of: "−", with: "-")
    // Phone numbers, dates and ranges look like sums: "+7 999 123-45-67", "12/24", "10-20".
    if t.hasPrefix("+") { return nil }
    let ops = t.filter { "+-*/^%".contains($0) }
    guard !ops.isEmpty, t.contains(where: \.isNumber) else { return nil }
    if ops.allSatisfy({ "-/".contains($0) }) && !t.contains(" ") { return nil }
    if t.range(of: #"\d{2,}-\d{2}-\d{2}"#, options: .regularExpression) != nil { return nil }
    var p = MathParser(Array(t.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: ",", with: ".")))
    guard let v = p.parse(), v.isFinite, abs(v) < 1e15 else { return nil }
    let f = NumberFormatter()
    f.locale = Lang.locale
    f.numberStyle = .decimal
    f.maximumFractionDigits = 6
    let shown = f.string(from: NSNumber(value: v)) ?? "\(v)"
    let plain = NumberFormatter()
    plain.locale = Locale(identifier: "en_US_POSIX")
    plain.maximumFractionDigits = 6
    plain.minimumIntegerDigits = 1
    let expr = s.replacingOccurrences(of: "*", with: "×").replacingOccurrences(of: " ", with: "")
    return CopyHint(kind: .math, source: s, output: plain.string(from: NSNumber(value: v)) ?? shown,
                    left: [.expr(expr.count > 24 ? String(expr.prefix(23)) + "…" : expr)], right: [.sub("="), .bold(shown)], gapRight: 4)
  }

  // MARK: Money

  static let symbols: [String: String] = ["$": "USD", "US$": "USD", "€": "EUR", "£": "GBP", "¥": "JPY", "₽": "RUB", "₸": "KZT", "₾": "GEL",
                                          "₺": "TRY", "₹": "INR", "₴": "UAH", "֏": "AMD", "zł": "PLN", "руб": "RUB", "руб.": "RUB", "р.": "RUB",
                                          "драм": "AMD", "dram": "AMD", "евро": "EUR", "долл.": "USD", "доллар": "USD", "долларов": "USD", "доллара": "USD"]

  /// "1 500", "1,500.25", "12,50", "1.500,25".
  static func number(_ raw: String) -> Double? {
    var s = raw.replacingOccurrences(of: " ", with: "")
    guard !s.isEmpty, s.range(of: #"^\d[\d.,]*$"#, options: .regularExpression) != nil else { return nil }
    let lastDot = s.lastIndex(of: "."), lastComma = s.lastIndex(of: ",")
    if let d = lastDot, let c = lastComma {
      let dec = max(d, c)
      let decChar = s[dec]
      s = s.replacingOccurrences(of: decChar == "." ? "," : ".", with: "")
      s = s.replacingOccurrences(of: String(decChar), with: ".")
    } else if let sep = lastDot ?? lastComma {
      let after = s.distance(from: sep, to: s.endIndex) - 1
      let ch = s[sep]
      if after == 3 && s.filter({ $0 == ch }).count >= 1 && s.first != "0" { s = s.replacingOccurrences(of: String(ch), with: "") }
      else { s = s.replacingOccurrences(of: String(ch), with: ".") }
    }
    return Double(s)
  }

  @MainActor static var mainCurrency: String {
    if !Prefs.shared.hintCurrency.isEmpty { return Prefs.shared.hintCurrency }
    return Locale.current.currency?.identifier ?? "USD"
  }

  /// At launch: the usual currencies into the main one, so the first copied price doesn't wait for the network.
  @MainActor static func warmRates() {
    guard Prefs.shared.afterCopy != "Ничего", !Prefs.shared.hintsOff.contains(CopyHint.Kind.money.rawValue) else { return }
    let to = mainCurrency
    RatesFeed.shared.want(Set(["USD", "EUR", "GBP", "RUB", "CNY"].filter { $0 != to }.map { WRate.pair($0, to) }))
  }

  @MainActor static func money(_ s: String) async -> CopyHint? {
    let n = #"(\d[\d\s.,]*)"#
    let sym = #"(US\$|[$€£¥₽₸₾₺₹₴֏]|zł|руб\.?|р\.|драм|dram|евро|долл\.?|доллар(?:ов|а)?|[A-Z]{3})"#
    var code: String?, value: Double?
    if let m = match(s, "^" + sym + #"\s?"# + n + "$") { code = symbols[m[1].lowercased()] ?? symbols[m[1]] ?? m[1]; value = number(m[2]) }
    else if let m = match(s, "^" + n + #"\s?"# + sym + "$") { code = symbols[m[2].lowercased()] ?? symbols[m[2]] ?? m[2]; value = number(m[1]) }
    guard let from = code, let v = value, v > 0, Locale.commonISOCurrencyCodes.contains(from) else { return nil }
    let to = mainCurrency
    guard from != to else { return nil }
    let pair = WRate.pair(from, to)
    var rate = RatesFeed.shared.rates[pair]?.value
    if rate == nil {
      RatesFeed.shared.want([pair])
      for _ in 0..<15 where rate == nil {
        try? await Task.sleep(for: .milliseconds(100))
        rate = RatesFeed.shared.rates[pair]?.value
      }
    }
    guard let rate else { komoriLog("hints: no rate for \(pair)"); return nil }
    let r = v * rate
    func fmt(_ x: Double) -> String {
      let f = NumberFormatter()
      f.locale = Lang.locale
      f.numberStyle = .decimal
      f.maximumFractionDigits = x >= 100 ? 0 : 2
      f.minimumFractionDigits = x >= 100 || x == x.rounded() ? 0 : 2
      return f.string(from: NSNumber(value: x)) ?? "\(x)"
    }
    let out = fmt(r) + " " + WCurrencies.unit(to)
    var h = CopyHint(kind: .money, source: s, output: out, left: [.flag(from), .was(fmt(v))], right: [.now(fmt(r)), .flag(to)])
    h.rows = [.init(icon: .flag(to), text: out, output: out, selected: true)]
    // Other currencies from the rates widget (or the common ones), each with its own flag.
    var others: [String] = []
    for c in WidgetStore.shared.items where c.kind == .rate { others += WRate.curs(c, max: 3) + [WRate.to(c)] }
    others += ["EUR", "USD", "RUB"]
    var seen = Set([from, to])
    others = others.filter { seen.insert($0).inserted }.prefix(2).map { $0 }
    let pairs = others.map { WRate.pair(from, $0) }
    RatesFeed.shared.want(Set(pairs))
    for _ in 0..<6 where pairs.contains(where: { RatesFeed.shared.rates[$0] == nil }) { try? await Task.sleep(for: .milliseconds(100)) }
    for (c, p) in zip(others, pairs) {
      guard let k = RatesFeed.shared.rates[p]?.value else { continue }
      let t = fmt(v * k) + " " + WCurrencies.unit(c)
      h.rows.append(.init(icon: .flag(c), text: t, output: t))
    }
    return h
  }

  // MARK: Translation

  @MainActor static func translate(_ s: String) async -> CopyHint? {
    guard #available(macOS 26.0, *) else { return nil }
    guard s.count <= 200, s.split(whereSeparator: \.isNewline).count <= 2, s.contains(where: \.isLetter) else { return nil }
    // Code, paths, links and addresses aren't prose.
    if s.range(of: #"[{}<>;=_/\\@#|`]|https?:|\.\w{2,4}$"#, options: .regularExpression) != nil { return nil }
    if s.filter(\.isLetter).count < 3 { return nil }
    let tr = Translator.shared
    guard let src = LangDetect.detect(s, supported: tr.targets) else { return nil }
    // Foreign text goes into the Mac's main language, whichever way the translator's pair points.
    let supported = tr.targets.map(\.minimalIdentifier)
    let target = Locale.preferredLanguages.lazy.compactMap { TranslationPair.known($0, in: supported) }.first.map { Locale.Language(identifier: $0) } ?? tr.to
    guard src.languageCode != target.languageCode else { return nil }
    guard await LanguageAvailability().status(from: src, to: target) == .installed else { return nil }
    do {
      let session = TranslationSession(installedSource: src, target: target)
      let res = try await session.translate(s).targetText
      guard !res.isEmpty, res.lowercased() != s.lowercased() else { return nil }
      func cut(_ x: String) -> String { x.count > 18 ? String(x.prefix(17)).trimmingCharacters(in: .whitespaces) + "…" : x }
      return CopyHint(kind: .translate, source: s, output: res,
                      left: [.badge(Translator.code(src).uppercased()), .was(cut(s))], right: [.now(cut(res)), .badge(Translator.code(target).uppercased())])
    } catch {
      return nil
    }
  }

  // MARK: Helpers

  /// Whole-string regex match: [whole, group1, …]; a missing group is "".
  static func match(_ s: String, _ pattern: String) -> [String]? {
    guard let re = try? NSRegularExpression(pattern: pattern),
          let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
    return (0..<m.numberOfRanges).map { i in Range(m.range(at: i), in: s).map { String(s[$0]) } ?? "" }
  }
}

/// + − × ÷ ^ % and brackets, without NSExpression (it throws Objective-C exceptions on bad input).
struct MathParser {
  var c: [Character]
  var i = 0
  init(_ c: [Character]) { self.c = c }

  mutating func parse() -> Double? {
    guard let v = expr(), i == c.count else { return nil }
    return v
  }
  private mutating func expr() -> Double? {
    guard var v = term() else { return nil }
    while i < c.count, c[i] == "+" || c[i] == "-" {
      let op = c[i]; i += 1
      guard let r = term() else { return nil }
      v = op == "+" ? v + r : v - r
    }
    return v
  }
  private mutating func term() -> Double? {
    guard var v = power() else { return nil }
    while i < c.count, c[i] == "*" || c[i] == "/" {
      let op = c[i]; i += 1
      guard let r = power() else { return nil }
      if op == "/" && r == 0 { return nil }
      v = op == "*" ? v * r : v / r
    }
    return v
  }
  private mutating func power() -> Double? {
    guard let b = unary() else { return nil }
    if i < c.count, c[i] == "^" {
      i += 1
      guard let e = power() else { return nil }
      return pow(b, e)
    }
    return b
  }
  private mutating func unary() -> Double? {
    if i < c.count, c[i] == "-" { i += 1; return unary().map { -$0 } }
    guard var v = atom() else { return nil }
    if i < c.count, c[i] == "%" { i += 1; v /= 100 }
    return v
  }
  private mutating func atom() -> Double? {
    guard i < c.count else { return nil }
    if c[i] == "(" {
      i += 1
      guard let v = expr(), i < c.count, c[i] == ")" else { return nil }
      i += 1
      return v
    }
    let start = i
    while i < c.count, c[i].isNumber || c[i] == "." { i += 1 }
    guard i > start else { return nil }
    return Double(String(c[start..<i]))
  }
}

// MARK: - View

/// The hint compact view: "was" in the left ear, "now" in the right one, nothing under the camera.
struct CopyHintView: View {
  let hint: CopyHint
  let width: CGFloat

  var body: some View {
    HStack(spacing: 0) {
      HStack(spacing: hint.remote ? 5 : hint.gapLeft) { ForEach(Array(hint.leftPieces.enumerated()), id: \.offset) { piece($0.element) } }
      Spacer(minLength: 0)
      HStack(spacing: hint.gapRight) { ForEach(Array(hint.right.enumerated()), id: \.offset) { piece($0.element) } }
    }
    .padding(.horizontal, T.compactInset)
    .frame(width: width, height: T.notch.height)
  }

  @ViewBuilder func piece(_ p: CopyHint.Piece) -> some View {
    switch p {
    case .was(let s): Text(s).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.55)).fixedSize()
    case .now(let s): Text(s).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.95)).fixedSize()
    case .sub(let s): Text(s).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.4)).fixedSize()
    case .bold(let s): Text(s).font(.system(size: 13, weight: .bold)).foregroundStyle(.white).fixedSize()
    case .badge(let s):
      Text(s).font(.system(size: 9, weight: .bold)).foregroundStyle(.black.opacity(0.85)).fixedSize()
        .padding(.horizontal, 4).frame(minWidth: 20, minHeight: 16, maxHeight: 16)
        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(.white.opacity(0.9)))
    case .swatch(let s, let c):
      Text(s).font(.system(size: 12, weight: .semibold)).foregroundStyle(Self.dark(c) ? Color.white : Color.black.opacity(0.85)).fixedSize()
        .padding(.horizontal, 8).frame(height: 22)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color(nsColor: c)))
    case .flag(let code):
      WLogo(name: WCurrencies.flag(code), size: 18)
        .overlay(Circle().strokeBorder(.white.opacity(0.14), lineWidth: 0.5))
    case .clock(let h, let m, let day): HintClock(hour: h, minute: m, day: day)
    case .icon(let name, let size, let c): Solar(name, size: size, color: Color(nsColor: c))
    case .expr(let s):
      Text(s).font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.7)).fixedSize()
        .padding(.horizontal, 7).frame(height: 22)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(.white.opacity(0.08)))
    }
  }

  /// White text on dark colours (relative luminance below 0.45).
  static func dark(_ c: NSColor) -> Bool {
    guard let s = c.usingColorSpace(.sRGB) else { return false }
    return 0.2126 * s.redComponent + 0.7152 * s.greenComponent + 0.0722 * s.blueComponent < 0.45
  }
}

/// An 18 pt clock face: white with black hands by day, #2C2C34 with white hands at night.
struct HintClock: View {
  let hour: Int
  let minute: Int
  let day: Bool

  var body: some View {
    Canvas { ctx, size in
      let c = CGPoint(x: size.width / 2, y: size.height / 2), r = size.width / 2
      let face = day ? Color.white : Color(red: 0x2C / 255, green: 0x2C / 255, blue: 0x34 / 255)
      let hand = day ? Color.black : Color.white
      ctx.fill(Path(ellipseIn: CGRect(origin: .zero, size: size).insetBy(dx: 0.25, dy: 0.25)), with: .color(face))
      ctx.stroke(Path(ellipseIn: CGRect(origin: .zero, size: size).insetBy(dx: 0.25, dy: 0.25)), with: .color(.white.opacity(0.14)), lineWidth: 0.5)
      func pt(_ deg: Double, _ len: CGFloat) -> CGPoint {
        let a = (deg - 90) * .pi / 180
        return CGPoint(x: c.x + cos(a) * len, y: c.y + sin(a) * len)
      }
      for d in [0.0, 90, 180, 270] {
        var p = Path(); p.move(to: pt(d, r - 1.5)); p.addLine(to: pt(d, r - 3))
        ctx.stroke(p, with: .color(hand.opacity(0.35)), style: StrokeStyle(lineWidth: 1, lineCap: .round))
      }
      var h = Path(); h.move(to: c); h.addLine(to: pt((Double(hour % 12) + Double(minute) / 60) * 30, r * 0.48))
      ctx.stroke(h, with: .color(hand), style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
      var m = Path(); m.move(to: c); m.addLine(to: pt(Double(minute) * 6, r * 0.72))
      ctx.stroke(m, with: .color(hand), style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
      ctx.fill(Path(ellipseIn: CGRect(x: c.x - 1.2, y: c.y - 1.2, width: 2.4, height: 2.4)), with: .color(Color(red: 1, green: 0.624, blue: 0.039)))
    }
    .frame(width: 18, height: 18)
  }
}

/// The hint opened by hover (Figma flow 18, «Наведение», v. Dec 21 17:45): the type on the left of the notch, what was copied
/// on the right, the variants as a list below. A row click copies it; ⌘C again copies the selected one.
struct CopyHintPage: View {
  let event: CopyHintEvent
  let model: IslandModel

  var body: some View {
    let h = event.hint
    let ear = CopyHintView(hint: h, width: 0)
    VStack(spacing: 0) {
      HStack(spacing: 0) {
        Text(h.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
        Spacer(minLength: 0)
        HStack(spacing: h.remote ? 5 : h.gapLeft) { ForEach(Array(h.leftPieces.enumerated()), id: \.offset) { ear.piece($0.element) } }
          .frame(maxWidth: 85, alignment: .trailing)
      }
      .padding(.horizontal, T.pad)
      .frame(height: 32)
      VStack(spacing: 2) {
        ForEach(Array(h.rows.enumerated()), id: \.offset) { i, r in
          row(r, on: i == event.sel, last: i == h.rows.count - 1 && h.event == nil, ear: ear)
            .onHover { if $0 { model.selectHintRow(i) } }
        }
        if h.event != nil {
          Button { model.addHintEvent() } label: {
            HStack(spacing: 8) {
              Solar("calendar-linear", size: 16, color: .white.opacity(0.85))
              Text(L("Добавить в календарь")).font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.85))
            }
            .frame(maxWidth: .infinity).frame(height: 36)
            .background(shape(last: true).fill(.white.opacity(0.06)))
            .contentShape(shape(last: true))
          }
          .buttonStyle(PressStyle(scale: 0.97))
        }
      }
      .padding(EdgeInsets(top: 8, leading: 12, bottom: 12, trailing: 12))
    }
    .frame(width: T.expandedWidth, height: h.pageHeight, alignment: .top)
  }

  private func shape(last: Bool) -> UnevenRoundedRectangle {
    UnevenRoundedRectangle(cornerRadii: .init(topLeading: 12, bottomLeading: last ? 20 : 12, bottomTrailing: last ? 20 : 12, topTrailing: 12), style: .continuous)
  }

  private func row(_ r: CopyHint.Row, on: Bool, last: Bool, ear: CopyHintView) -> some View {
    Button { model.copyHintRow(r.output) } label: {
      HStack(spacing: 8) {
        if let i = r.icon { ear.piece(i) }
        Text(r.text).font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(on ? 1 : 0.85))
          .lineLimit(1).truncationMode(.middle)
        Spacer(minLength: 0)
        if on {
          Text("⌘C").font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.4))
        } else {
          Solar("copy-linear", size: 14, color: .white.opacity(0.4))
        }
      }
      .padding(.horizontal, 12)
      .frame(height: 36)
      .background(shape(last: last).fill(.white.opacity(on ? 0.12 : 0.06)))
      .contentShape(shape(last: last))
    }
    .buttonStyle(PressStyle(scale: 0.97))
  }
}
