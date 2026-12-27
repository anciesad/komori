import Foundation
import Observation
import SwiftUI

/// Synced lyrics (idea seen in Boring Notch, own implementation): look up the open LRCLIB database
/// by title, artist and duration. Lines with [mm:ss.xx] stamps: show the current one under the track title.
/// Only the title, artist, album and duration are sent; can be turned off in settings.
@Observable
final class Lyrics {
  static let shared = Lyrics()
  struct Line: Equatable { let t: Double; let text: String }

  private(set) var lines: [Line] = []
  private(set) var key = ""
  @ObservationIgnored private var cache: [String: [Line]] = [:]
  @ObservationIgnored private var task: URLSessionDataTask?

  func sync(_ np: NowPlaying) {
    let k = np.title + "\u{1}" + np.artist
    guard Prefs.shared.lyrics, !np.isBrowserTab, !NowPlaying.isBrowser(np.bundleID), !np.title.isEmpty, !np.isLive else {
      if task != nil { task?.cancel(); task = nil }
      if !lines.isEmpty { lines = [] }
      if !key.isEmpty { key = "" }
      return
    }
    guard k != key else { return }
    // The length arrives a moment after the title, and without it nothing can be matched.
    guard np.duration > 0 else { if !lines.isEmpty { lines = [] }; return }
    task?.cancel()
    task = nil
    key = k
    lines = cache[k] ?? []
    guard cache[k] == nil else { return }
    let dur = np.duration
    func url(_ path: String, _ items: [(String, String)]) -> URLRequest? {
      var c = URLComponents(string: "https://lrclib.net/api/" + path)!
      c.queryItems = items.map { URLQueryItem(name: $0.0, value: $0.1) }
      guard let u = c.url else { return nil }
      var r = URLRequest(url: u, timeoutInterval: 8)
      r.setValue("Komori (macOS)", forHTTPHeaderField: "User-Agent")
      return r
    }
    let base = [("track_name", np.title), ("artist_name", np.artist)]
    guard let exact = url("get", base + [("album_name", np.album), ("duration", String(Int(dur.rounded())))]),
          let search = url("search", base) else { return }
    // Exact match first; if it has no synced lyrics, search and take the closest duration (±6 s).
    task = URLSession.shared.dataTask(with: exact) { [weak self] data, _, error in
      if let error { self?.failed(k, error); return }
      let hit = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        .flatMap { $0["syncedLyrics"] as? String }
      if let hit { self?.finish(k, Self.parse(hit)); return }
      let next = URLSession.shared.dataTask(with: search) { data, _, error in
        if let error { self?.failed(k, error); return }
        let list = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [[String: Any]] } ?? []
        let best = list
          .filter { ($0["syncedLyrics"] as? String)?.isEmpty == false && abs(($0["duration"] as? Double ?? 0) - dur) <= 6 }
          .min { abs(($0["duration"] as? Double ?? 0) - dur) < abs(($1["duration"] as? Double ?? 0) - dur) }
        self?.finish(k, (best?["syncedLyrics"] as? String).map(Self.parse) ?? [])
      }
      DispatchQueue.main.async {
        // Another track started meanwhile.
        guard let self, self.key == k else { next.cancel(); return }
        self.task = next
        next.resume()
      }
    }
    task?.resume()
  }

  /// No network is not "no lyrics": nothing is remembered, and the same track asks again in half a minute.
  private func failed(_ k: String, _ error: Error) {
    guard (error as? URLError)?.code != .cancelled else { return }
    DispatchQueue.main.asyncAfter(deadline: .now() + 30) {
      guard self.key == k, self.cache[k] == nil else { return }
      self.key = ""
      self.sync(NowPlaying.shared)
    }
  }

  private func finish(_ k: String, _ found: [Line]) {
    DispatchQueue.main.async {
      guard self.key == k else { return }
      self.task = nil
      if self.cache.count >= 64, let victim = self.cache.keys.first { self.cache[victim] = nil }
      self.cache[k] = found
      self.lines = found
      komoriLog("lyrics: \(found.isEmpty ? "none" : "\(found.count) lines")")
    }
  }

  /// Debug: lines for the next 20 s of the current track.
  func fake() {
    let p = NowPlaying.shared.position()
    // After 25 s, back to the track's real lyrics (test lines used to stay until the song changed).
    DispatchQueue.main.asyncAfter(deadline: .now() + 25) { [weak self] in
      guard let self else { return }
      self.key = ""
      self.sync(NowPlaying.shared)
    }
    lines = (0..<10).map { Line(t: p + Double($0) * 2, text: ["I'd rather lose somebody than use somebody, maybe you're not my type at all", "Every word in time", "Under the notch it glows and it keeps on glowing all night long"][$0 % 3]) }
  }

  /// The current line with its timing: its start and the next line's start (for splitting a long line into parts).
  func current(at pos: Double) -> (text: String, start: Double, end: Double)? {
    guard let i = lines.lastIndex(where: { $0.t <= pos + 0.15 }) else { return nil }
    let s = lines[i].text.trimmingCharacters(in: .whitespaces)
    guard !s.isEmpty else { return nil }
    let end = i + 1 < lines.count ? lines[i + 1].t : lines[i].t + 5
    // The last line doesn't hang until the end of the track: after 5 s the artist is back.
    if i + 1 == lines.count && pos > end { return nil }
    return (s, lines[i].t, end)
  }

  /// The current line; empty pause lines aren't shown (returns nil → the artist shows under the title again).
  func line(at pos: Double) -> String? {
    guard let i = lines.lastIndex(where: { $0.t <= pos + 0.15 }) else { return nil }
    let s = lines[i].text.trimmingCharacters(in: .whitespaces)
    return s.isEmpty ? nil : s
  }

  static func parse(_ lrc: String) -> [Line] {
    var out: [Line] = []
    // "\r\n" is one character in Swift, so splitting by "\n" left such lyrics as a single line.
    for raw in lrc.split(whereSeparator: \.isNewline) {
      var s = Substring(raw)
      var stamps: [Double] = []
      while s.hasPrefix("["), let close = s.firstIndex(of: "]") {
        let tag = s[s.index(after: s.startIndex)..<close]
        let p = tag.split(separator: ":")
        if p.count == 2, let m = Double(p[0]), let sec = Double(p[1]) { stamps.append(m * 60 + sec) }
        s = s[s.index(after: close)...]
      }
      for t in stamps { out.append(Line(t: t, text: String(s))) }
    }
    return out.sorted { $0.t < $1.t }
  }
}

/// The player's second line: the current lyric line instead of the artist. A line change is a soft slide up with a fade.
struct LyricOrArtist: View {
  let artist: String
  private var np: NowPlaying { NowPlaying.shared }
  private static let font = NSFont.systemFont(ofSize: 14, weight: .medium)
  @Environment(\.still) private var still

  var body: some View {
    GeometryReader { geo in
      TimelineView(.animation(minimumInterval: 0.25, paused: still)) { ctx in
        let text = shown(at: np.position(at: ctx.date), width: geo.size.width)
        let isLyric = text != artist
        ZStack(alignment: .leading) {
          Text(text)
            .font(DS.Typo.row)
            .foregroundStyle(.white.opacity(isLyric ? 0.85 : 0.58))
            .lineLimit(1)
            .truncationMode(.tail)
            .id(text)
            .transition(.asymmetric(
              insertion: .offset(y: 8).combined(with: .opacity),
              removal: .offset(y: -8).combined(with: .opacity)
            ))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .clipped()
        .animation(T.spring(T.contentIn), value: text)
      }
    }
    .frame(height: 17)
  }

  /// Always one line, the title doesn't move (Alex, Dec 18). A long lyric line is split by words into parts
  /// that fit the width, shown one after another over that line's duration, like subtitles.
  private func shown(at pos: Double, width: CGFloat) -> String {
    guard let cur = Lyrics.shared.current(at: pos) else { return artist }
    let parts = Self.split(cur.text, width: width)
    guard parts.count > 1 else { return cur.text }
    let dur = max(0.5, cur.end - cur.start)
    let k = min(parts.count - 1, Int(max(0, pos - cur.start) / dur * Double(parts.count)))
    return parts[k]
  }

  private static func split(_ text: String, width: CGFloat) -> [String] {
    func w(_ s: String) -> CGFloat { ceil((s as NSString).size(withAttributes: [.font: font]).width) }
    guard width > 40, w(text) > width else { return [text] }
    var parts: [String] = []
    var cur = ""
    for word in text.split(separator: " ") {
      let next = cur.isEmpty ? String(word) : cur + " " + word
      if w(next) <= width || cur.isEmpty { cur = next } else { parts.append(cur); cur = String(word) }
    }
    if !cur.isEmpty { parts.append(cur) }
    return parts
  }
}
