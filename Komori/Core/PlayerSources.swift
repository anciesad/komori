public struct PlayerSources {
  public private(set) var ids: [String] = []
  public private(set) var selected: String?
  private var pinned: String?
  private var lastBrowserFocus: String?
  public init() {}

  public mutating func update(system: String?, others: [String], browserTabs: Set<String> = [], focus: String? = nil) {
    // A swipe stays selected until the browser actually changes tabs.
    // Leave explicitly selected native apps alone.
    let changedFocus = focus != nil && focus != lastBrowserFocus
    // A missing Accessibility sample is not a tab change.
    if let focus { lastBrowserFocus = focus }
    else if let lastBrowserFocus, !browserTabs.contains(lastBrowserFocus) { self.lastBrowserFocus = nil }
    if changedFocus, let pinned, browserTabs.contains(pinned) { self.pinned = nil }
    let available = [system].compactMap { $0 } + others
    ids.removeAll { !available.contains($0) }
    for id in available where !ids.contains(id) { ids.append(id) }
    if let pinned, !ids.contains(pinned) || ids.count < 2 { self.pinned = nil }
    let preferTab = system.map(browserTabs.contains) ?? true
    if let focus, ids.contains(focus), browserTabs.contains(focus),
       preferTab || (changedFocus && selected.map(browserTabs.contains) == true) {
      if pinned == nil && !preferTab { pinned = focus }
      selected = pinned ?? focus
    } else {
      selected = pinned ?? system ?? ids.first
    }
  }

  public mutating func select(_ id: String) {
    guard ids.contains(id) else { return }
    selected = id
    pinned = id
  }

  public func neighbor(_ step: Int) -> String? {
    guard ids.count > 1, let selected, let index = ids.firstIndex(of: selected) else { return nil }
    return ids[(index + step % ids.count + ids.count) % ids.count]
  }

  public static func slots(width: Double) -> Int {
    // 24 pt targets, 2 pt gaps. Reserve a gap beside the camera.
    max(0, min(3, Int((width - 2) / 26)))
  }
}

import Foundation

public enum BrowserMedia {
  static func key(_ text: String) -> String {
      text.lowercased()
        .replacingOccurrences(of: #"[\u200B-\u200F\uFEFF]"#, with: "", options: .regularExpression)
        .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        .replacingOccurrences(of: #"^(?:\(\d+\) )+| [-–—] (?:youtube(?: music)?|twitch)$"#, with: "", options: .regularExpression)
    }
  public static func match(title: String, tabs: [String: String]) -> String? {
    let wanted = key(title)
    guard !wanted.isEmpty else { return nil }
    let matches = tabs.filter { key($0.value) == wanted }
    return matches.count == 1 ? matches.first?.key : nil
  }
}

/// A Now Playing frame can carry the previous video's artwork during a tab change.
public struct TabArtwork {
  private var owners: [String: String] = [:]
  private var recent: [String] = []
  private var covers: [String: (title: String, art: String)] = [:]
  public init() {}

  public mutating func record(tab: String?, title: String, art: String) -> Bool {
    let title = BrowserMedia.key(title)
    guard !title.isEmpty, !art.isEmpty, owners[art] == nil || owners[art] == title else { return false }
    owners[art] = title
    recent.removeAll { $0 == art }
    recent.append(art)
    if recent.count > 48 { owners[recent.removeFirst()] = nil }
    if let tab { covers[tab] = (title, art) }
    return true
  }

  public func cover(tab: String, title: String) -> String? {
    let title = BrowserMedia.key(title)
    guard let item = covers[tab], item.title == title, owners[item.art] == title else { return nil }
    return item.art
  }
  public mutating func retain(_ tabs: Set<String>) { covers = covers.filter { tabs.contains($0.key) } }
}

public enum VideoPreview {
  public static func matchesCover(_ key: String?, videoID: String?) -> Bool {
    guard let videoID, !videoID.isEmpty else { return false }
    return key == "yt:" + videoID
  }

  public static func fields(_ line: Substring) -> [Substring]? {
    let parts = line.split(separator: "\t", maxSplits: 5, omittingEmptySubsequences: false)
    guard parts.count == 6, !parts[0].isEmpty, ["youtube","twitch"].contains(parts[1]) else { return nil }
    return parts
  }

  public static func youtubeID(_ address: String) -> String? {
    guard let url = URLComponents(string: address), url.scheme == "https",
          ["youtube.com","www.youtube.com","music.youtube.com"].contains(url.host ?? "") else { return nil }
    let path = url.path.split(separator: "/")
    let candidate: String?
    if url.path == "/watch" { candidate = url.queryItems?.first { $0.name == "v" }?.value }
    else if path.count == 2 && ["live","shorts"].contains(path[0]) { candidate = String(path[1]) }
    else { return nil }
    guard let id = candidate, id.range(of: #"^[a-zA-Z0-9_-]{11}$"#, options: .regularExpression) != nil else { return nil }
    return id
  }
}

public enum TabPlayback {
  // MediaRemote identifies the browser, not the individual video.
  public static func usesVideoButton(selected: String, focused: String?, videoID: String?, tabCount: Int) -> Bool {
    selected == focused && videoID?.isEmpty == false && tabCount > 1
  }

  public static func requiresFocus(selected: String, focused: String?, system: String?, hasButton: Bool) -> Bool {
    guard selected == focused else { return true }
    return selected != system && !hasButton
  }
}

public enum PlaybackLabel {
  public static func isPlaying(_ label: String, youtubeButton: Bool) -> Bool? {
    var action = label.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
    if youtubeButton {
      for prefix in ["для активации кнопки ", "to activate the ", "to activate button "] where action.hasPrefix(prefix) {
        let suffix = action.dropFirst(prefix.count)
        guard let quote = suffix.first, let close = ["\"":"\"", "«":"»", "“":"”", "‘":"’", "'":"'"][String(quote)],
              let end = suffix.dropFirst().firstIndex(of: Character(close)) else { return nil }
        action = String(suffix[suffix.index(after: suffix.startIndex)..<end])
        break
      }
    }
    switch action.components(separatedBy: " (").first {
    case "pause", "пауза", "приостановить": return true
    case "play", "воспроизвести", "смотреть", "воспроизведение", "начать воспроизведение": return false
    default: return nil
    }
  }
}
