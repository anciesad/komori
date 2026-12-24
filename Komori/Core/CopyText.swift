import Foundation

/// Reads numbers, dates and colours out of copied text. Used by the hints after ⌘C.
public enum CopyText {
  // MARK: Numbers

  /// "1,240 miles" → "1240 miles": a comma followed by groups of exactly three digits separates thousands.
  /// "12,5" and "0,125" keep theirs: that is a decimal comma.
  public static func withoutThousands(_ s: String) -> String {
    replace(s, #"(?<![\d.,])([1-9]\d{0,2}(?:,\d{3})+)(?![\d,])"#) { $0.replacingOccurrences(of: ",", with: "") }
  }

  /// "1 500", "1,500.25", "12,50", "1.500,25".
  public static func number(_ raw: String) -> Double? {
    var s = raw.replacingOccurrences(of: " ", with: "")
    guard s.range(of: #"^[0-9][0-9.,]*$"#, options: .regularExpression) != nil else { return nil }
    let lastDot = s.lastIndex(of: "."), lastComma = s.lastIndex(of: ",")
    if let d = lastDot, let c = lastComma {
      let decimal = s[max(d, c)]
      s = s.replacingOccurrences(of: decimal == "." ? "," : ".", with: "")
      s = s.replacingOccurrences(of: String(decimal), with: ".")
    } else if let sep = lastDot ?? lastComma {
      let after = s.distance(from: sep, to: s.endIndex) - 1
      let thousands = after == 3 && s.first != "0"
      s = s.replacingOccurrences(of: String(s[sep]), with: thousands ? "" : ".")
    }
    return Double(s)
  }

  // MARK: Colours

  /// rgb(255 106 0), rgba(255, 106, 0, .5), hsl(25 100% 50%) → components 0…255.
  public static func rgb(_ s: String) -> (r: Double, g: Double, b: Double)? {
    let low = s.lowercased()
    if let m = match(low, #"^rgba?\(\s*(\d{1,3})[\s,]+(\d{1,3})[\s,]+(\d{1,3})(?:[\s,/]+[\d.]+%?)?\s*\)$"#),
       let r = Double(m[1]), let g = Double(m[2]), let b = Double(m[3]), max(r, g, b) <= 255 {
      return (r, g, b)
    }
    if let m = match(low, #"^hsla?\(\s*([\d.]+)(?:deg)?[\s,]+([\d.]+)%[\s,]+([\d.]+)%(?:[\s,/]+[\d.]+%?)?\s*\)$"#),
       let h = Double(m[1]), let s = Double(m[2]), let l = Double(m[3]), s <= 100, l <= 100 {
      return hslToRGB(h, s / 100, l / 100)
    }
    return nil
  }

  static func hslToRGB(_ h: Double, _ s: Double, _ l: Double) -> (r: Double, g: Double, b: Double) {
    let c = (1 - abs(2 * l - 1)) * s
    let hp = h.truncatingRemainder(dividingBy: 360) / 60
    let x = c * (1 - abs(hp.truncatingRemainder(dividingBy: 2) - 1))
    let (r, g, b): (Double, Double, Double) =
      hp < 1 ? (c, x, 0) : hp < 2 ? (x, c, 0) : hp < 3 ? (0, c, x) : hp < 4 ? (0, x, c) : hp < 5 ? (x, 0, c) : (c, 0, x)
    let m = l - c / 2
    return ((r + m) * 255, (g + m) * 255, (b + m) * 255)
  }

  // MARK: Dates

  private static let months: [[String]] = [
    ["january", "jan", "январь", "января", "янв"],
    ["february", "feb", "февраль", "февраля", "февр", "фев"],
    ["march", "mar", "март", "марта", "мар"],
    ["april", "apr", "апрель", "апреля", "апр"],
    ["may", "май", "мая"],
    ["june", "jun", "июнь", "июня", "июн"],
    ["july", "jul", "июль", "июля", "июл"],
    ["august", "aug", "август", "августа", "авг"],
    ["september", "sept", "sep", "сентябрь", "сентября", "сент", "сен"],
    ["october", "oct", "октябрь", "октября", "окт"],
    ["november", "nov", "ноябрь", "ноября", "нояб", "ноя"],
    ["december", "dec", "декабрь", "декабря", "дек"],
  ]

  /// 1…12 for a month's name or its usual short form. Whole words only: "10 машин" isn't the 10th of May.
  public static func month(_ word: String) -> Int? {
    let w = word.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
    return months.firstIndex { $0.contains(w) }.map { $0 + 1 }
  }

  /// The day a text names; the year is nil when it isn't written.
  /// - Parameter monthFirst: how 5/12 reads (true in the US).
  public static func day(_ s: String, monthFirst: Bool) -> (year: Int?, month: Int, day: Int)? {
    var d: Int?, mo: Int?, y: Int?
    if let m = match(s, #"^(\d{4})-(\d{2})-(\d{2})$"#) { y = Int(m[1]); mo = Int(m[2]); d = Int(m[3]) }
    else if let m = match(s, #"^(\d{1,2})\.(\d{1,2})\.(\d{2}|\d{4})$"#) { d = Int(m[1]); mo = Int(m[2]); y = Int(m[3]) }
    // Without a year the month has two digits: "2.5" is a number.
    else if let m = match(s, #"^(\d{1,2})\.(\d{2})$"#) { d = Int(m[1]); mo = Int(m[2]) }
    else if let m = match(s, #"^(\d{1,2})/(\d{1,2})(?:/(\d{2}|\d{4}))?$"#) {
      // "1/2" is a fraction.
      guard !(m[3].isEmpty && m[1].count == 1 && m[2].count == 1) else { return nil }
      d = Int(monthFirst ? m[2] : m[1]); mo = Int(monthFirst ? m[1] : m[2]); y = Int(m[3])
    }
    else if let m = match(s, #"^(\d{1,2})\s+([A-Za-zА-Яа-яё]{3,9})\.?,?(?:\s+(\d{4}))?(?:\s*г\.?)?$"#), let i = month(m[2]) { d = Int(m[1]); mo = i; y = Int(m[3]) }
    else if let m = match(s, #"^([A-Za-z]{3,9})\.?\s+(\d{1,2})(?:st|nd|rd|th)?,?(?:\s+(\d{4}))?$"#), let i = month(m[1]) { d = Int(m[2]); mo = i; y = Int(m[3]) }
    guard let d, let mo, (1...12).contains(mo), (1...31).contains(d) else { return nil }
    return (y.map { $0 < 100 ? $0 + 2000 : $0 }, mo, d)
  }

  /// A full date typed by hand, day first; nil without a year or when there is no such day.
  public static func date(_ s: String) -> Date? {
    guard let d = day(s.trimmingCharacters(in: .whitespaces), monthFirst: false), let y = d.year else { return nil }
    let cal = Calendar(identifier: .gregorian)
    guard let out = cal.date(from: DateComponents(year: y, month: d.month, day: d.day)),
          cal.component(.day, from: out) == d.day, cal.component(.month, from: out) == d.month else { return nil }
    return out
  }

  // MARK: Arithmetic

  /// The result of a copied sum; nil when it isn't one (a phone number, a date, a range, a picture size).
  public static func sum(_ s: String) -> Double? {
    guard s.count <= 60, s.range(of: #"^[0-9\s.,+\-*/×÷x^()%−]+$"#, options: .regularExpression) != nil else { return nil }
    // 1920x1080 is a size.
    if s.range(of: #"^\d{3,5}\s?[x×]\s?\d{3,5}$"#, options: .regularExpression) != nil { return nil }
    let t = s.replacingOccurrences(of: "×", with: "*").replacingOccurrences(of: "x", with: "*").replacingOccurrences(of: "÷", with: "/")
      .replacingOccurrences(of: "−", with: "-")
    if t.hasPrefix("+") { return nil }
    let ops = t.filter { "+-*/^%".contains($0) }
    guard !ops.isEmpty, t.contains(where: \.isNumber) else { return nil }
    // "10-20", "12/24", "555 123-4567": only dashes or slashes and none of them set apart by spaces.
    if ops.allSatisfy({ "-/".contains($0) }), t.range(of: #"\s[-/]|[-/]\s"#, options: .regularExpression) == nil { return nil }
    if t.range(of: #"\d{2,}-\d{2}-\d{2}"#, options: .regularExpression) != nil { return nil }
    var p = MathParser(withoutThousands(t).replacingOccurrences(of: ",", with: ".").filter { !$0.isWhitespace })
    guard let v = p.parse(), v.isFinite, abs(v) < 1e15 else { return nil }
    return v
  }

  // MARK: Helpers

  /// Whole-string regex match: [whole, group1, …]; a missing group is "".
  public static func match(_ s: String, _ pattern: String) -> [String]? {
    guard let re = try? NSRegularExpression(pattern: pattern),
          let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
    return (0..<m.numberOfRanges).map { i in Range(m.range(at: i), in: s).map { String(s[$0]) } ?? "" }
  }

  private static func replace(_ s: String, _ pattern: String, _ change: (String) -> String) -> String {
    guard let re = try? NSRegularExpression(pattern: pattern) else { return s }
    var out = s
    for m in re.matches(in: s, range: NSRange(s.startIndex..., in: s)).reversed() {
      if let r = Range(m.range, in: out) { out.replaceSubrange(r, with: change(String(out[r]))) }
    }
    return out
  }
}

/// + − × ÷ ^ % and brackets, without NSExpression (it throws Objective-C exceptions on bad input).
struct MathParser {
  private let c: [Character]
  private var i = 0
  init(_ s: String) { c = Array(s) }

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
    guard var v = signed() else { return nil }
    while i < c.count, c[i] == "*" || c[i] == "/" {
      let op = c[i]; i += 1
      guard let r = signed() else { return nil }
      if op == "/" && r == 0 { return nil }
      v = op == "*" ? v * r : v / r
    }
    return v
  }
  /// The minus is weaker than the power: −5² = −25.
  private mutating func signed() -> Double? {
    if i < c.count, c[i] == "-" { i += 1; return signed().map { -$0 } }
    return power()
  }
  private mutating func power() -> Double? {
    guard var b = atom() else { return nil }
    if i < c.count, c[i] == "%" { i += 1; b /= 100 }
    guard i < c.count, c[i] == "^" else { return b }
    i += 1
    return signed().map { pow(b, $0) }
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
    return i > start ? Double(String(c[start..<i])) : nil
  }
}
