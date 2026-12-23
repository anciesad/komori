import Testing
@testable import KomoriCore

@Suite struct TranslationPairTests {
  let supported = ["en", "en-GB", "de", "es", "pt", "pt-PT", "ru", "zh", "zh-TW"]
  /// Alex's Mac: Russian, Armenian, English; the system can't translate Armenian.
  let mac = ["ru-AM", "hy-AM", "en-AM"]

  func target(_ src: String, to: String, from: String? = nil, recent: [String] = [], mac: [String]? = nil, supported: [String]? = nil) -> String {
    TranslationPair.target(source: src, to: to, from: from, recent: recent, mac: mac ?? self.mac, supported: supported ?? self.supported)
  }

  @Test func followsThePairBothWays() {
    #expect(target("ru", to: "en", from: "ru") == "en")
    #expect(target("en", to: "en", from: "ru") == "ru")
    #expect(target("de", to: "en", from: "ru") == "en")
  }

  @Test func skipsLanguagesTheSystemCannotTranslate() {
    #expect(target("ru", to: "ru") == "en")
    #expect(target("ru", to: "ru-AM", recent: ["hy"]) == "en")
  }

  @Test func recentLanguageComesBeforeTheMacsOnes() {
    #expect(target("en", to: "en", recent: ["en", "de", "ru"]) == "de")
  }

  @Test func regionIsDroppedOnlyWhenUnknown() {
    #expect(target("en", to: "ru-AM") == "ru")
    #expect(target("en", to: "pt-PT") == "pt-PT")
  }

  @Test func englishOnlyMacGetsSpanish() {
    #expect(target("en", to: "en", mac: ["en-US"]) == "es")
  }

  @Test func targetTheSystemDoesNotHaveIsReplaced() {
    #expect(TranslationPair.listed("hy", mac: ["hy", "ru-AM", "en-AM"], supported: supported) == "ru")
    #expect(TranslationPair.listed("hy", mac: ["hy"], supported: supported) == "en")
    #expect(TranslationPair.listed("ru-AM", mac: mac, supported: supported) == "ru")
    #expect(TranslationPair.listed("zh-TW", mac: ["zh-TW"], supported: supported) == "zh-TW")
    #expect(target("en", to: "en", mac: ["en", "zh-TW"]) == "zh-TW")
  }

  @Test func worksBeforeTheListLoads() {
    #expect(target("ru", to: "en", supported: []) == "en")
  }
}
