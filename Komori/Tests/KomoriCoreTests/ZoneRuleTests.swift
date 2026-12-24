import Testing
@testable import KomoriCore

@Suite struct ZoneRuleTests {
  @Test func oldAndNewNames() {
    #expect(ZoneRule.same("Europe/Kiev", "Europe/Kyiv"))
    #expect(ZoneRule.same("Asia/Calcutta", "Asia/Kolkata"))
    #expect(!ZoneRule.same("Europe/London", "Europe/Berlin"))
    // The same offset in winter only.
    #expect(!ZoneRule.same("Africa/Algiers", "Europe/Paris"))
    #expect(!ZoneRule.same("Nowhere/City", "Europe/Paris"))
  }
}
