import Testing
@testable import KomoriCore

@Suite struct LanguageDetectorTests {
  let supported = ["ar-AE", "da", "de", "en", "en-GB", "es", "fi", "fr", "hi", "id", "it", "ja", "ko", "nb", "nl", "pl", "pt", "ru", "sv", "tr", "uk", "vi", "zh", "zh-TW"]

  /// 0.1.0–0.1.2 crashed here on every Mac in English: the same key twice in a dictionary literal.
  @Test(arguments: [["en"], ["en-GB"], ["ru-AM", "hy-AM", "en-AM"], ["de", "en-DE"], ["kk-KZ", "ru-KZ"], ["hy-AM"]])
  func worksWhateverTheMacsLanguages(mac: [String]) {
    let cases = [
      ("The weather is lovely today", "en"), ("Привет, как дела сегодня?", "ru"), ("Wie geht es dir heute?", "de"),
      ("Bonjour, comment ça va?", "fr"), ("Guten Morgen", "de"), ("Дякую, все добре", "uk"), ("hello", "en"), ("run", "en"), ("Привет", "ru"),
      ("今天天气很好", "zh-Hans"), ("今日はいい天気ですね", "ja"),
    ]
    for (text, want) in cases {
      #expect(LanguageDetector.detect(text, supported: supported, mac: mac) == want, "\(text), Mac: \(mac)")
    }
  }

  @Test func nothingToDetect() {
    #expect(LanguageDetector.detect("123", supported: supported, mac: ["en"]) == nil)
  }
}
