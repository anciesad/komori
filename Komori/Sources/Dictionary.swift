import AppKit
import CoreServices
import NaturalLanguage
import SwiftUI
import Translation

/// Language detection for translation: the recogniser confuses short words ("dog") with rare languages.
/// Limit the choice to languages the system translator supports, and hint English and the system language.
enum LangDetect {
  static func detect(_ text: String, supported: [Locale.Language]) -> Locale.Language? {
    let r = NLLanguageRecognizer()
    let sys = Locale.current.language.languageCode?.identifier ?? "en"
    let codes = Set(supported.compactMap { $0.languageCode?.identifier })
    if !codes.isEmpty { r.languageConstraints = codes.map { NLLanguage($0) } }
    r.languageHints = [NLLanguage("en"): 0.4, NLLanguage(sys): 0.4]
    r.processString(text)
    let best = r.languageHypotheses(withMaximum: 1).first
    // Uncertain (one or two words): decide by script: Cyrillic = the system's Cyrillic language or Russian, Latin = English.
    if best == nil || best!.value < 0.5 {
      let cyr = text.unicodeScalars.contains { (0x0400...0x04FF).contains($0.value) }
      let latin = text.unicodeScalars.contains { ("a"..."z").contains(Character($0).lowercased().first!) }
      if cyr { return Locale.Language(identifier: ["ru", "uk", "be", "bg", "sr", "kk"].contains(sys) ? sys : "ru") }
      if latin { return Locale.Language(identifier: "en") }
    }
    return best.map { Locale.Language(identifier: $0.key.rawValue) }
  }
}

/// More meanings of a word from macOS dictionaries (Dictionary, bilingual Oxford): public DCSCopyTextDefinition, offline.
/// Works when a bilingual dictionary is enabled for the word's language; otherwise empty and only the translation remains.
enum WordSenses {
  private static var cache: [String: [String]] = [:]

  static func lookup(_ word: String, target: Locale.Language, main: String) -> [String] {
    let w = word.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !w.isEmpty, !w.contains(where: \.isWhitespace), w.count <= 32 else { return [] }
    let key = w.lowercased() + "|" + (target.languageCode?.identifier ?? "")
    let all = cache[key] ?? {
      let r = DCSCopyTextDefinition(nil, w as CFString, CFRange(location: 0, length: (w as NSString).length))
      let cyr = ["ru", "uk", "be", "bg", "sr", "kk"].contains(target.languageCode?.identifier ?? "")
      // EN → Cyrillic: English–Russian Oxford. RU → EN: the same dictionary in reverse; it works
      // if in Dictionary "Russian–English" is placed above the monolingual "Russian".
      let text = r.map { $0.takeRetainedValue() as String } ?? ""
      let srcCyr = w.unicodeScalars.contains { (0x0400...0x04FF).contains($0.value) }
      let dst = target.languageCode?.identifier ?? ""
      let src = srcCyr ? "ru" : (LangDetect.detect(w, supported: []).flatMap { $0.languageCode?.identifier } ?? "en")
      // EN ↔ RU: tested parsers; other pairs use generic parsing by script and language.
      let v = cyr && src == "en" ? parse(text, word: w)
        : (src == "ru" && dst == "en" ? ruParse(text) : genericParse(text, word: w, src: src, dst: dst))
      if !v.isEmpty { cache[key] = v } // don't cache empty results: dictionaries may have been reordered
      return v
    }()
    let m = main.lowercased().trimmingCharacters(in: .punctuationCharacters)
    let out = Array(all.filter { $0.lowercased() != m }.prefix(6))
    // Fewer than two clean options: don't show chips.
    return out.count >= 2 ? out : []
  }

  static func def(_ w: String) -> String? {
    let r = DCSCopyTextDefinition(nil, w as CFString, CFRange(location: 0, length: (w as NSString).length))
    return r.map { $0.takeRetainedValue() as String }
  }

  /// Russian–English entry → short English translations.
  static func ruParse(_ raw: String, depth: Int = 0) -> [String] {
    var s = raw.replacingOccurrences(of: "\u{0301}", with: "")
    let posRx = "(?:(?:masculine|feminine|neuter|plural) noun|(?:imperfective|perfective) verb|adjective|adverb|pronoun|preposition|conjunction|particle|interjection|predicative|numeral)"
    // Only a Russian–English entry: it has a part-of-speech label in English.
    guard let posR = s.range(of: posRx, options: .regularExpression) else { return [] }
    // "imperfective verb of уменьшить" is a cross-reference entry: take the translations from the aspect pair.
    let tail = String(s[posR.upperBound...]).trimmingCharacters(in: .whitespaces)
    if depth == 0, tail.hasPrefix("of "), let ref = tail.dropFirst(3).split(separator: " ").first, let d = def(String(ref)) {
      return ruParse(d, depth: 1)
    }
    s = tail
    let chunks = s.components(separatedBy: "▸")
    var k = chunks[0]
    let marker = try! NSRegularExpression(pattern: "\\s\\d{1,2}\\s")
    for c in chunks.dropFirst() {
      let ns = c as NSString
      if let m = marker.firstMatch(in: c, range: NSRange(location: 0, length: ns.length)) { k += " ; " + ns.substring(from: m.range.location) }
    }
    k = k.replacingOccurrences(of: "\\([^()]*\\)", with: ";", options: .regularExpression)
    k = k.replacingOccurrences(of: posRx, with: ";", options: .regularExpression)
    k = k.replacingOccurrences(of: "(?:^|\\s)\\d{1,2}(?=\\s)", with: ";", options: .regularExpression)
    var out: [String] = []
    for part in k.components(separatedBy: CharacterSet(charactersIn: ",;:/")) {
      var t = part.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
      if t.hasPrefix("to ") { t = String(t.dropFirst(3)) }
      let words = t.split(separator: " ")
      guard t.count >= 2, t.count <= 24, (1...2).contains(words.count) else { continue }
      guard t.unicodeScalars.allSatisfy({ ($0.value < 128 && (CharacterSet.letters.contains($0) || $0 == " " || $0 == "-" || $0 == "'")) }) else { continue }
      if ["sth", "sb", "of", "the", "a", "pl"].contains(where: { words.contains(Substring($0)) }) { continue }
      if !out.contains(where: { $0.lowercased() == t.lowercased() }) { out.append(t) }
    }
    return out
  }

  /// Entry text → the main short translations of the main senses (1–2 words): no transcription, labels,
  /// examples, phrasal meanings and perfective forms. For now, for translations into Cyrillic (English–Russian Oxford).
  static func parse(_ raw: String, word: String) -> [String] {
    var s = raw.replacingOccurrences(of: "\u{0301}", with: "")
    guard let first = s.firstIndex(of: "|"), let second = s[s.index(after: first)...].firstIndex(of: "|") else { return [] }
    s = String(s[s.index(after: second)...])
    let pos = "noun|verb|adjective|adverb|pronoun|preposition|conjunction|interjection|exclamation|abbreviation"
    func rx(_ p: String) -> NSRegularExpression { try! NSRegularExpression(pattern: p) }
    // Examples: after ▸ up to the start of the next sense: a number, a part of speech or an attached label like «вес(lower)».
    let marker = rx("(\\s\\d{1,2}\\s|\\S\\((?=[a-z])|\\s(?:transitive |intransitive |plural )?(?:\(pos))\\s)")
    let chunks = s.components(separatedBy: "▸")
    var kept = chunks[0]
    for c in chunks.dropFirst() {
      let ns = c as NSString
      if let m = marker.firstMatch(in: c, range: NSRange(location: 0, length: ns.length)) {
        let start = ns.substring(with: m.range).first.map { !$0.isWhitespace && $0 != "(" } == true ? m.range.location + 1 : m.range.location
        kept += " ; " + ns.substring(from: start)
      }
    }
    var k = kept
    func rep(_ p: String, _ w: String) { k = k.replacingOccurrences(of: p, with: w, options: .regularExpression) }
    // Senses that are only examples ("4 (informal): lucky dog …") are skipped.
    rep("\\)\\s*:.*?(?=\\s\\d{1,2}\\s\\(|\\s;\\s|$)", ";")
    // Verbs: «(уменьшать (impf))/ (уменьшить (pf))»: take only the imperfective.
    rep("/\\s*\\([^()]*\\(pf\\)[^()]*\\)", "")
    rep("\\((?:impf|pf|indet|det|m|f|nt|n|attr|m pl|f pl|pl|informal|figurative|colloquial)\\)", "")
    // Brackets with a translation inside are unwrapped; Latin-script labels and grammar («до чего») are removed.
    rep("\\(([А-Яа-яЁё][А-Яа-яЁё\\s-]*?)\\s*\\)(?=\\s*(?:;|,|$|\\s\\d|\\s\\())", "$1")
    rep("\\([^()]*\\)", ";")
    rep("(?:^|\\s)\\d{1,2}(?=\\s)", ";")
    rep("\\b(?:transitive |intransitive |plural )?(?:\(pos))\\b", ";")
    let stop: Set<String> = ["до", "в", "во", "на", "с", "со", "по", "к", "ко", "за", "о", "об", "от", "для", "из", "у", "кого", "чего", "что", "кому", "чему", "чем", "кем", "не", "и"]
    var out: [String] = []
    for part in k.components(separatedBy: CharacterSet(charactersIn: ",;:/")) {
      let t = part.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters)).replacingOccurrences(of: "  ", with: " ")
      let words = t.split(separator: " ")
      guard t.count >= 2, t.count <= 24, (1...2).contains(words.count) else { continue }
      guard t.unicodeScalars.allSatisfy({ (0x0400...0x04FF).contains($0.value) || $0 == " " || $0 == "-" }) else { continue }
      if stop.contains(String(words[0]).lowercased()) || (words.count == 2 && stop.contains(String(words[1]).lowercased())) { continue }
      if !out.contains(where: { $0.lowercased() == t.lowercased() }) { out.append(t) }
    }
    return out
  }
}

/// Sense chips (Figma "Translate · single word"): white 8%, r8, pad 5/9, 12 Medium white 85%, wrapping, gap 6. Click copies.
struct SenseChips: View {
  let senses: [String]
  let copied: (String) -> Void
  var body: some View {
    FlowRows(spacing: 6) {
      ForEach(senses, id: \.self) { s in SenseChip(text: s) { copied(s) } }
    }
  }
}

private struct SenseChip: View {
  let text: String
  let action: () -> Void
  @State private var hover = false
  var body: some View {
    Button(action: action) {
      Text(text).font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.85))
        .lineLimit(1)
        .padding(.vertical, 5).padding(.horizontal, 9)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(hover ? 0.12 : 0.08)))
        .contentShape(Rectangle())
    }
    .buttonStyle(PressStyle(scale: 0.94))
    .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
    .islandTip(L("Скопировать"))
  }
}

/// A simple wrapping row layout.
struct FlowRows: Layout {
  var spacing: CGFloat = 6
  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let w = proposal.width ?? .infinity
    var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, maxX: CGFloat = 0
    for v in subviews {
      let s = v.sizeThatFits(.unspecified)
      if x > 0 && x + s.width > w { y += row + spacing; x = 0; row = 0 }
      x += s.width + spacing
      row = max(row, s.height)
      maxX = max(maxX, x - spacing)
    }
    return CGSize(width: min(maxX, w), height: y + row)
  }
  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
    for v in subviews {
      let s = v.sizeThatFits(.unspecified)
      if x > bounds.minX && x + s.width > bounds.maxX { y += row + spacing; x = bounds.minX; row = 0 }
      v.place(at: CGPoint(x: x, y: y), proposal: .init(s))
      x += s.width + spacing
      row = max(row, s.height)
    }
  }
}

/// Apple's bilingual dictionaries for "language ↔ English" pairs (macOS dictionary MobileAsset catalogue, Dec 18)
/// and the "Turn on more word meanings" hint when the needed dictionary is off or not first in order.
enum DictSetup {
  static let ids: [String: String] = ["ar": "com.apple.dictionary.ar-en.oup", "bn": "com.apple.dictionary.bn-en.oup", "ca": "com.apple.dictionary.ca-en.oup", "cs": "com.apple.dictionary.cs-en.oup", "da": "com.apple.dictionary.da-en.oup", "de": "com.apple.dictionary.OxfordGerman", "el": "com.apple.dictionary.el-en.oup", "es": "com.apple.dictionary.OxfordSpanish", "fi": "com.apple.dictionary.fi-en.oup", "fr": "com.apple.dictionary.OxfordFrench", "he": "com.apple.dictionary.he-en.oup", "hi": "com.apple.dictionary.hi-en.oup", "hr": "com.apple.dictionary.hr-en.oup", "hu": "com.apple.dictionary.hu-en.oup", "id": "com.apple.dictionary.id-en.oup", "it": "com.apple.dictionary.OxfordItalian", "ja": "com.apple.dictionary.ja-en.WISDOM", "kk": "com.apple.dictionary.kk-en.oup", "ko": "com.apple.dictionary.ko-en.NewAce", "ms": "com.apple.dictionary.ms-en.oup", "nl": "com.apple.dictionary.nl-en.oup", "no": "com.apple.dictionary.no-en.oup", "pl": "com.apple.dictionary.pl-en.oup", "pt": "com.apple.dictionary.pt-en.oup", "ru": "com.apple.dictionary.OxfordRussian", "sk": "com.apple.dictionary.sk-en.oup", "sv": "com.apple.dictionary.sv-en.oup", "th": "com.apple.dictionary.th-en.oup", "tr": "com.apple.dictionary.tr-en.oup", "uk": "com.apple.dictionary.uk-en.oup", "vi": "com.apple.dictionary.vi-en.oup", "zh": "com.apple.dictionary.zh_CN-en.OCD"]
  /// Where Komori can already parse entries: EN → Cyrillic and RU → EN.
  private static func parsable(src: String, dst: String) -> Bool {
    (src == "en" && ids[dst] != nil) || (dst == "en" && ids[src] != nil)
  }

  struct Hint: Equatable { let name: String; let enabled: Bool }

  static var hidden: Bool {
    get { UserDefaults.standard.bool(forKey: "dict.hintHidden") }
    set { UserDefaults.standard.set(newValue, forKey: "dict.hintHidden") }
  }

  /// Order of enabled dictionaries in the Dictionary app (its own settings; read only).
  private static var active: [String] {
    CFPreferencesAppSynchronize("com.apple.DictionaryServices" as CFString)
    return CFPreferencesCopyAppValue("DCSActiveDictionaries" as CFString, "com.apple.DictionaryServices" as CFString) as? [String] ?? []
  }

  static func id(src: Locale.Language, dst: Locale.Language) -> String? {
    let s = src.languageCode?.identifier ?? "", d = dst.languageCode?.identifier ?? ""
    guard parsable(src: s, dst: d) else { return nil }
    return ids[s == "en" ? d : s]
  }

  /// State for a pair: nil means there is no dictionary or everything is set up.
  static func hint(src: Locale.Language, dst: Locale.Language) -> Hint? {
    guard let id = id(src: src, dst: dst) else { return nil }
    let s = src.languageCode?.identifier ?? "", d = dst.languageCode?.identifier ?? ""
    let other = s == "en" ? d : s
    let name = (Lang.locale.localizedString(forLanguageCode: other)?.capitalized ?? other) + " — " +
      (Lang.locale.localizedString(forLanguageCode: "en") ?? "English")
    // Wikipedia and Apple's dictionary don't get in the way: they have almost no ordinary words.
    let list = active.filter { !$0.contains("wikipedia") && $0 != "com.apple.dictionary.AppleDictionary" }
    guard let i = list.firstIndex(of: id) else { return Hint(name: name, enabled: false) }
    return i == 0 ? nil : Hint(name: name, enabled: true)
  }

  /// For settings: whether ru ↔ en (the main pair) is enabled.
  static var settingsStatus: Hint? {
    hint(src: Locale.Language(identifier: "en"), dst: Locale.Language(identifier: Locale.current.language.languageCode?.identifier ?? "ru"))
  }

  static func openDictionary() {
    if let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Dictionary") {
      NSWorkspace.shared.openApplication(at: u, configuration: .init())
    }
  }
}

/// "Turn on more word meanings" block (Figma 188:18956): white 5%, r8, pad 10, gap 8; two steps and "Open Dictionary".
struct DictHintView: View {
  let hint: DictSetup.Hint
  let close: () -> Void
  @State private var hover = false
  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Text(L("Включите другие значения слова")).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.9))
        Spacer()
        Button(action: close) {
          Solar("close-linear", size: 12).opacity(0.5).frame(width: 16, height: 16).contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.85))
        .islandTip(L("Больше не показывать"))
      }
      step(1, L("Откройте «Словарь», затем Настройки"))
      step(2, hint.enabled ? L("Перетащите «%@» в начало списка", hint.name) : L("Включите «%@» и перетащите его в начало списка", hint.name))
      Button { DictSetup.openDictionary() } label: {
        Text(L("Открыть Словарь")).font(.system(size: 12, weight: .semibold))
          .padding(.horizontal, 10)
          .frame(height: 26)
          .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(Color.white.opacity(hover ? 0.18 : 0.14).shadow(.inner(color: .white.opacity(0.1), radius: 0, x: 0, y: 1))))
          .contentShape(Rectangle())
      }
      .buttonStyle(PressStyle(scale: 0.95))
      .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
    }
    .padding(10)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.05)))
  }

  private func step(_ n: Int, _ text: String) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
      Text("\(n)").font(.system(size: 10, weight: .bold)).foregroundStyle(.white.opacity(0.9))
        .frame(width: 16, height: 16)
        .background(Circle().fill(Color.white.opacity(0.12)))
        .alignmentGuide(.firstTextBaseline) { $0[.firstTextBaseline] }
      Text(text).font(.system(size: 12)).foregroundStyle(.white.opacity(0.7)).fixedSize(horizontal: false, vertical: true)
    }
  }
}


// MARK: - Generic parsing of bilingual entries

enum Script { case latin, cyrillic, cjk, kana, hangul, other }
func script(of lang: String) -> Script {
  switch lang {
  case "ru", "uk", "be", "bg", "sr", "kk": return .cyrillic
  case "zh": return .cjk
  case "ja": return .kana
  case "ko": return .hangul
  case "ar", "he", "hi", "th", "el", "bn", "ta", "te", "ur": return .other
  default: return .latin
  }
}
func matches(_ t: String, _ s: Script) -> Bool {
  let sc = t.unicodeScalars.filter { !CharacterSet.whitespaces.contains($0) && $0 != "-" && $0 != "'" }
  guard !sc.isEmpty else { return false }
  func all(_ f: (Unicode.Scalar) -> Bool) -> Bool { sc.allSatisfy(f) }
  switch s {
  case .latin: return all { CharacterSet.letters.contains($0) && $0.value < 0x0250 }
  case .cyrillic: return all { (0x0400...0x04FF).contains($0.value) }
  case .cjk: return all { (0x4E00...0x9FFF).contains($0.value) }
  case .kana: return all { (0x3040...0x30FF).contains($0.value) || (0x4E00...0x9FFF).contains($0.value) }
  case .hangul: return all { (0xAC00...0xD7AF).contains($0.value) }
  case .other: return all { CharacterSet.letters.contains($0) && $0.value >= 0x0370 && !(0x0400...0x04FF).contains($0.value) }
  }
}

/// Any bilingual entry (DCS text): examples after ▸ are dropped, bracketed labels removed,
/// short pieces in the target language are kept (by script and, when the script is the same, by language detection).
func genericParse(_ raw: String, word: String, src: String, dst: String) -> [String] {
  var s = raw.replacingOccurrences(of: "\u{0301}", with: "")
  let chunks = s.components(separatedBy: "▸")
  var k = chunks[0]
  // Japanese WISDOM: an example ends with a full stop ("a beautiful woman.pretty …"), then translations follow again.
  let jp = src == "ja" || dst == "ja"
  // Start of the next sense: a number, ①…⑳ (Chinese), an attached label like «вес(lower)», a full stop in Japanese.
  let marker = try! NSRegularExpression(pattern: jp ? "(\\s\\d{1,2}\\s|[\u{2460}-\u{2473}]|\\S\\((?=[a-z])|\\.(?=\\S))" : "(\\s\\d{1,2}\\s|[\u{2460}-\u{2473}]|\\S\\((?=[a-z]))")
  for c in chunks.dropFirst() {
    let ns = c as NSString
    if let m = marker.firstMatch(in: c, range: NSRange(location: 0, length: ns.length)) {
      let st = ns.substring(with: m.range).first.map { !$0.isWhitespace && $0 != "(" } == true ? m.range.location + 1 : m.range.location
      // WORD CHOICE in Japanese describes nuances, not translations: skip the whole piece.
      if jp && c.contains("WORD CHOICE") { continue }
      k += " ; " + ns.substring(from: st)
    }
  }
  s = k
  if jp, let r = s.range(of: "WORD CHOICE") { s = String(s[..<r.lowerBound]) + ";" + (s[r.upperBound...].components(separatedBy: ".").last ?? "") }
  if dst == "en" { s = s.folding(options: .diacriticInsensitive, locale: nil) } // góod-lòoking → good-looking
  // Parts of speech and labels act as separators (Chinese: «美丽 měilì adjective beautiful»).
  s = s.replacingOccurrences(of: "\\b(?:masculine |feminine |neuter |plural |transitive |intransitive |reflexive )?(?:noun|verb|adjective|adverb|pronoun|preposition|conjunction|interjection|exclamation|abbreviation|countable|uncountable|invariable|informal|formal|ironic|figurative|colloquial|dated|literary|pejorative|slang)\\b", with: ";", options: .regularExpression)
  for p in ["‹[^›]*›", "\\([^()]*\\)", "（[^（）]*）", "【[^】]*】", "〔[^〕]*〕", "\\[[^\\]]*\\]", "«[^»]*»", "《[^》]*》", "\\|[^|]*\\|"] {
    s = s.replacingOccurrences(of: p, with: ";", options: .regularExpression)
  }
  s = s.replacingOccurrences(of: "(?:^|\\s)\\d{1,2}(?=\\s)", with: ";", options: .regularExpression)
  let seps = CharacterSet(charactersIn: ",;:/；、，。・①②③④⑤⑥⑦⑧⑨⑩•◆▶◇■□●")
  let ds = script(of: dst), ss = script(of: src)
  let stop: Set<String> = ["sth", "sb", "of", "the", "a", "an", "pl", "noun", "verb", "adjective", "adverb", "masculine", "feminine", "neuter", "transitive", "intransitive", "plural", "etc", "and", "or", "to", "somebody", "something", "sth", "sb", "informal", "irregular", "mit", "sein", "haben"]
  var out: [String] = []
  for part in s.components(separatedBy: seps) {
    var t = part.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
    if dst == "en" { for a in ["to ", "a ", "an ", "the "] where t.lowercased().hasPrefix(a) { t = String(t.dropFirst(a.count)) } }
    let words = t.split(separator: " ")
    let cjk = ds == .cjk || ds == .kana
    guard t.count >= (cjk ? 1 : 2), t.count <= (cjk ? 8 : 24), (1...2).contains(words.count) else { continue }
    guard matches(t, ds), t.lowercased() != word.lowercased() else { continue }
    if words.contains(where: { stop.contains($0.lowercased()) }) { continue }
    if ds == ss {
      // Same script (e.g. German ↔ English): tell the languages apart with language detection.
      let r = NLLanguageRecognizer()
      r.languageConstraints = [NLLanguage(src), NLLanguage(dst)]
      r.processString(t)
      if r.dominantLanguage?.rawValue != dst { continue }
    }
    if !out.contains(where: { $0.lowercased() == t.lowercased() }) { out.append(t) }
  }
  return out
}
