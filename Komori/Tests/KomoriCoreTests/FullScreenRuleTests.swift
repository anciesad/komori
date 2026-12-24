import Testing
@testable import KomoriCore

@Suite struct FullScreenRuleTests {
  @Test func fullScreenSpaceCountsEvenWithMenuBarListed() {
    #expect(FullScreenRule.isFullScreen(spaceType: 4, menuBar: true, covering: true))
    #expect(FullScreenRule.isFullScreen(spaceType: 4, menuBar: false, covering: true))
  }

  @Test func maximizedWindowOnDesktopDoesNotCount() {
    #expect(!FullScreenRule.isFullScreen(spaceType: 0, menuBar: true, covering: true))
    #expect(!FullScreenRule.isFullScreen(spaceType: nil, menuBar: true, covering: true))
  }

  @Test func coveringWindowWithoutMenuBarCounts() {
    #expect(FullScreenRule.isFullScreen(spaceType: 0, menuBar: false, covering: true))
    #expect(FullScreenRule.isFullScreen(spaceType: nil, menuBar: false, covering: true))
  }

  @Test func splitViewDoesNotCount() {
    #expect(!FullScreenRule.isFullScreen(spaceType: 4, menuBar: false, covering: false))
  }

  @Test func readsTheRightDisplay() {
    let a: [String: Any] = ["Display Identifier": "A", "Current Space": ["type": 0]]
    let b: [String: Any] = ["Display Identifier": "B", "Current Space": ["type": 4]]
    let main: [String: Any] = ["Display Identifier": "Main", "Current Space": ["type": 4]]
    #expect(FullScreenRule.spaceType(in: [a, b], display: "A") == 0)
    #expect(FullScreenRule.spaceType(in: [a, b], display: "B") == 4)
    #expect(FullScreenRule.spaceType(in: [main], display: "A") == 4)
    #expect(FullScreenRule.spaceType(in: [a], display: nil) == nil)
    #expect(FullScreenRule.spaceType(in: [], display: "A") == nil)
  }
}
