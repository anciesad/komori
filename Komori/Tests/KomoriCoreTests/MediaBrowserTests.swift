import Foundation
import Testing
import KomoriCore

@Test func browserNamespacingAndLegacyDiaIDs() {
  var ids = Set<String>()
  for browser in MediaBrowser.allCases {
    for site in ["youtube", "twitch"] {
      let source = "\(browser.prefix):\(site):17"
      #expect(ids.insert(source).inserted)
      #expect(MediaBrowser.owner(of: source) == browser)
    }
  }
  #expect(MediaBrowser.owner(of: "dia:youtube:17") == .dia)
  #expect(MediaBrowser.owner(of: "com.spotify.client") == nil)
  #expect(MediaBrowser.owner(of: "unknown:youtube:17") == nil)
  #expect(MediaBrowser.owner(of: "com.apple.Safari:podcast:17") == nil)
}

@Test func sameVideoInDifferentBrowsersDoesNotStealArtwork() {
  let chrome = "com.google.Chrome:youtube:7"
  let safari = "com.apple.Safari:youtube:7"
  var tabs = [chrome: "Demo - YouTube", safari: "(4) Demo – YouTube"]
  #expect(MediaBrowser.match(bundle: MediaBrowser.chrome.id, title: "Demo", tabs: tabs) == chrome)
  #expect(MediaBrowser.match(bundle: MediaBrowser.safari.id, title: "Demo", tabs: tabs) == safari)
  #expect(MediaBrowser.match(bundle: MediaBrowser.arc.id, title: "Demo", tabs: tabs) == nil)
  tabs["com.google.Chrome:youtube:8"] = "Demo"
  #expect(MediaBrowser.match(bundle: MediaBrowser.chrome.id, title: "Demo", tabs: tabs) == nil)
}

@Test func activeTabsAreScopedToTheSelectedBrowser() {
  let chrome = "com.google.Chrome:youtube:1"
  let safari = "com.apple.Safari:twitch:1"
  let dia = "dia:youtube:1"
  let candidates = [chrome, safari, dia]
  #expect(MediaBrowser.focus(in: .safari, candidates: candidates) == safari)
  #expect(MediaBrowser.focus(in: .chrome, candidates: candidates) == chrome)
  #expect(MediaBrowser.focus(in: .dia, candidates: candidates) == dia)
  #expect(MediaBrowser.focus(in: .edge, candidates: candidates) == nil)
  #expect(MediaBrowser.focus(in: .dia, candidates: candidates + ["dia:twitch:2"]) == nil)
}

private func tabScript(_ browser: MediaBrowser) throws -> String {
  let resources = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources")
  let file = resources.appendingPathComponent("BrowserTabs.applescript")
  return browser.script(template: try String(contentsOf: file, encoding: .utf8))
}

@Test func nativeTabCommandsUseTheRightDictionary() throws {
  for browser in MediaBrowser.allCases where browser != .dia {
    let script = try tabScript(browser)
    #expect(!script.contains("__"))
    #expect(script.contains("tell application id \"\(browser.id)\""))
    if browser.isSafari {
      #expect(script.contains("set current tab of w to t"))
      #expect(script.contains("do JavaScript scriptText in t"))
      #expect(!script.contains("id of t"))
    } else if browser == .arc {
      #expect(script.contains("select t"))
    } else {
      #expect(script.contains("set active tab index of w to tabNumber"))
      #expect(script.contains("execute t javascript scriptText"))
    }
  }
}

@Test func safariIdentityIgnoresTrackingAndDistinguishesDuplicates() throws {
  // Only run the isolated string handler. No browser, permissions or network.
  let handler = try tabScript(.safari).components(separatedBy: "on run argv")[0]
  let source = handler + """
  set seen to {}
  set a to safariKey("42", "https://www.youtube.com/watch?t=2&v=AbCdEfGhiJ1&list=p", seen)
  set b to safariKey("42", "https://www.youtube.com/watch?v=AbCdEfGhiJ1", seen)
  set c to safariKey("42", "https://www.twitch.tv/example?ref=home", seen)
  return a & "|" & b & "|" & c
  """
  let process = Process(), pipe = Pipe()
  process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
  process.arguments = ["-e", source]
  process.standardOutput = pipe
  try process.run()
  let data = pipe.fileHandleForReading.readDataToEndOfFile()
  process.waitUntilExit()
  #expect(process.terminationStatus == 0)
  #expect(String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) == "42-v=AbCdEfGhiJ1-1|42-v=AbCdEfGhiJ1-2|42-example-1")
}
