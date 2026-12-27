import Testing
import KomoriCore

@Test func sourceOrderAndSelection() {
  var s = PlayerSources()
  s.update(system: "browser", others: ["spotify","music","music"])
  #expect(s.ids == ["browser","spotify","music"])
  #expect(s.neighbor(-1) == "music")
  s.select("spotify")
  s.update(system: "music", others: ["spotify","browser"])
  #expect(s.selected == "spotify")
  #expect(s.neighbor(1) == "music")
  s.update(system: "browser", others: [])
  #expect(s.selected == "browser")
  #expect(s.neighbor(1) == nil)
  s.update(system: nil, others: [])
  #expect(s.selected == nil)
}
@Test func cameraClearance() {
  #expect(PlayerSources.slots(width: 85.5) == 3)
  #expect(PlayerSources.slots(width: 68) == 2)
  #expect(PlayerSources.slots(width: 42) == 1)
  #expect(PlayerSources.slots(width: 20) == 0)
}

@Test func diaHandoff() {
  var tabs = ["one":"(2) First – YouTube", "two":"Second  video - YouTube"]
  #expect(BrowserMedia.match(title: "First", tabs: tabs) == "one")
  #expect(BrowserMedia.match(title: "Second video", tabs: tabs) == "two")
  #expect(BrowserMedia.match(title: "Other", tabs: tabs) == nil)
  tabs["three"] = "First"
  #expect(BrowserMedia.match(title: "First", tabs: tabs) == nil)
}

@Test func browserFocusOverridesStaleMediaWithoutBreakingSwipes() {
  var s = PlayerSources()
  let tabs: Set<String> = ["a","b"]
  func poll(_ focus: String?) {
    s.update(system: "a", others: ["b","spotify"], browserTabs: tabs, focus: focus)
  }
  poll("b")
  #expect(s.selected == "b")
  s.select("a")
  poll("b")
  #expect(s.selected == "a")
  poll("a")
  poll("b")
  #expect(s.selected == "b")
  s.select("spotify")
  poll("a")
  #expect(s.selected == "spotify")
  s.update(system: "a", others: [], browserTabs: ["a"], focus: nil)
  #expect(s.selected == "a")
}

@Test func changingTabsRejectsLateArtwork() {
  var art = TabArtwork()
  let accepted0 = art.record(tab: "a", title: "First", art: "1")
  #expect(accepted0)
  let accepted1 = art.record(tab: "b", title: "Second", art: "1")
  #expect(!accepted1)
  #expect(art.cover(tab: "b", title: "Second") == nil)
  let accepted2 = art.record(tab: "b", title: "Second", art: "2")
  #expect(accepted2)
  let accepted3 = art.record(tab: "a", title: "First", art: "2")
  #expect(!accepted3)
  #expect(art.cover(tab: "a", title: "First") == "1")
  #expect(art.cover(tab: "a", title: "Next") == nil)
  art.retain(["a"])
  #expect(art.cover(tab: "b", title: "Second") == nil)
}

@Test func tabSlotsStayStableWhileSwitching() {
  var s = PlayerSources()
  s.update(system: "a", others: ["b","spotify"])
  for active in ["b","a","b","spotify","a"] {
    s.update(system: active, others: ["spotify","b","a"].filter { $0 != active })
    #expect(s.ids == ["a","b","spotify"])
  }
}

@Test func youtubePreviewIgnoresTrackingAndOtherHosts() {
  #expect(VideoPreview.youtubeID("https://www.youtube.com/watch?t=4&v=abcdef123_-&list=other") == "abcdef123_-")
  #expect(VideoPreview.youtubeID("https://youtube.com/live/abcdef123_-") == "abcdef123_-")
  #expect(VideoPreview.youtubeID("https://example.org/watch?v=abcdef123_-") == nil)
  #expect(VideoPreview.youtubeID("https://youtube.com/watch?v=../../../") == nil)
}

@Test func restrictedDiaFrame() throws {
  let frame = try #require(VideoPreview.fields("a\tyoutube\t-10006\t1\thttps://youtube.com/watch?v=abcdef123_-\tTitle"))
  #expect(frame[5] == "Title")
  #expect(VideoPreview.youtubeID(String(frame[4])) == "abcdef123_-")
  #expect(VideoPreview.fields("a\tyoutube\t-10006\t1\tTitle") == nil)
}

@Test func previewSurvivesSystemTitleChangeOnlyForSameVideo() {
  #expect(VideoPreview.matchesCover("yt:abcdefghijk", videoID: "abcdefghijk"))
  #expect(!VideoPreview.matchesCover("yt:abcdefghijk", videoID: "abcdefghijl"))
  #expect(!VideoPreview.matchesCover("browser", videoID: "abcdefghijk"))
  #expect(!VideoPreview.matchesCover(nil, videoID: nil))
}

@Test func inactiveSystemTabMustOpenBeforePlayback() {
  #expect(TabPlayback.requiresFocus(selected: "A", focused: "B", system: "A", hasButton: true))
  #expect(TabPlayback.requiresFocus(selected: "A", focused: nil, system: "A", hasButton: false))
  #expect(!TabPlayback.requiresFocus(selected: "A", focused: "A", system: "A", hasButton: false))
  #expect(!TabPlayback.requiresFocus(selected: "B", focused: "B", system: "A", hasButton: true))
  #expect(TabPlayback.requiresFocus(selected: "B", focused: "B", system: "A", hasButton: false))
}

@Test func twoVideosUseTheFocusedButtonEvenWhenSystemMatches() {
  #expect(TabPlayback.usesVideoButton(selected: "A", focused: "A", videoID: "abcdefghijk", tabCount: 2))
  #expect(!TabPlayback.usesVideoButton(selected: "A", focused: "B", videoID: "abcdefghijk", tabCount: 2))
  #expect(!TabPlayback.usesVideoButton(selected: "A", focused: "A", videoID: nil, tabCount: 2))
  #expect(!TabPlayback.usesVideoButton(selected: "A", focused: "A", videoID: "abcdefghijk", tabCount: 1))
}

@Test func youtubeAccessibilityInstructions() {
  let pause = #"Для активации кнопки "Пауза" нажмите K"#
  #expect(PlaybackLabel.isPlaying(pause, youtubeButton: true) == true)
  #expect(PlaybackLabel.isPlaying(pause, youtubeButton: false) == nil)
  #expect(PlaybackLabel.isPlaying("Для активации кнопки «Смотреть» нажмите K", youtubeButton: true) == false)
  #expect(PlaybackLabel.isPlaying("Пауза (k)", youtubeButton: false) == true)
  #expect(PlaybackLabel.isPlaying("Play (k)", youtubeButton: true) == false)
  #expect(PlaybackLabel.isPlaying("Для активации кнопки «Пауза рекламы»", youtubeButton: true) == nil)
}

@Test func missingFocusDoesNotUndoExplicitTabSelection() {
  var sources = PlayerSources()
  let tabs: Set<String> = ["youtube", "twitch"]
  sources.update(system: "youtube", others: ["spotify", "twitch"], browserTabs: tabs, focus: "youtube")
  sources.select("twitch")
  for focus in [nil, "youtube"] {
    sources.update(system: "youtube", others: ["twitch", "spotify"], browserTabs: tabs, focus: focus)
    #expect(sources.selected == "twitch")
    #expect(sources.ids == ["youtube", "spotify", "twitch"])
  }
  sources.update(system: "spotify", others: ["youtube"], browserTabs: ["youtube"], focus: "youtube")
  #expect(sources.selected == "spotify")
}

@Test func mixedSourcesRemainStableWhenOneOfFourCloses() {
  var sources = PlayerSources()
  sources.update(system: "spotify", others: ["first", "second", "live"])
  sources.select("live")
  sources.update(system: "second", others: ["live", "spotify"])
  #expect(sources.ids == ["spotify", "second", "live"])
  #expect(sources.selected == "live")
  #expect(sources.neighbor(1) == "spotify")
}
