import NaturalLanguage

/// Which language a text is in. The first languages of the Mac only settle short, uncertain texts:
/// given to the recognizer as hints they win over everything, and "Guten Morgen" becomes English.
public enum LanguageDetector {
  static let cyrillic: Set<String> = ["ru", "uk", "be", "bg", "sr", "kk"]

  /// `supported` and `mac` are identifiers ("ru", "pt-PT"); an empty `supported` doesn't limit anything.
  public static func detect(_ text: String, supported: [String], mac: [String]) -> String? {
    let codes = Set(supported.map(TranslationPair.code))
    let r = NLLanguageRecognizer()
    if !codes.isEmpty { 
      // The recognizer knows Chinese only as two scripts: with a plain "zh" it answers Japanese.
      r.languageConstraints = codes.sorted().flatMap { $0 == "zh" ? [.simplifiedChinese, .traditionalChinese] : [NLLanguage($0)] }
    }
    r.processString(text)
    let guesses = r.languageHypotheses(withMaximum: 6).map { (id: $0.key.rawValue, p: $0.value) }.sorted { $0.p > $1.p }
    if let best = guesses.first, best.p >= 0.7 { return best.id }

    // One or two words: the user's own languages and English are likelier than the rest.
    let own = Set(mac.map(TranslationPair.code) + ["en"])
    let likely = guesses.map { (id: $0.id, p: $0.p * (own.contains(TranslationPair.code($0.id)) ? 4 : 1)) }.max { $0.p < $1.p }
    if let likely, likely.p >= 0.3 { return likely.id }

    // Still nothing: by script.
    if text.unicodeScalars.contains(where: { (0x0400...0x04FF).contains($0.value) }) {
      return mac.map(TranslationPair.code).first { cyrillic.contains($0) && (codes.isEmpty || codes.contains($0)) } ?? "ru"
    }
    if text.unicodeScalars.contains(where: { $0.isASCII && $0.properties.isAlphabetic }) { return "en" }
    return guesses.first?.id
  }
}
