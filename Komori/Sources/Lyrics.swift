import Foundation
import Observation
import SwiftUI

/// Синхронный текст песни (подсмотрено у Boring Notch, реализация своя): ищем в открытой базе LRCLIB
/// по названию, исполнителю и длительности. Строки с метками [мм:сс.xx] — показываем текущую под названием трека.
/// Отправляется только название, исполнитель, альбом и длительность; выключается в настройках.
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
    guard Prefs.shared.lyrics, !np.title.isEmpty, !np.isLive else { if !lines.isEmpty { lines = [] }; key = ""; return }
    guard k != key else { return }
    key = k
    lines = cache[k] ?? []
    guard cache[k] == nil else { return }
    task?.cancel()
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
    // Сначала точное совпадение; если у него нет синхронного текста — поиск, ближайшая длительность (±6 с).
    task = URLSession.shared.dataTask(with: exact) { [weak self] data, _, _ in
      let hit = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        .flatMap { $0["syncedLyrics"] as? String }
      if let hit { self?.finish(k, Self.parse(hit)); return }
      self?.task = URLSession.shared.dataTask(with: search) { data, _, _ in
        let list = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [[String: Any]] } ?? []
        let best = list
          .filter { ($0["syncedLyrics"] as? String)?.isEmpty == false && abs(($0["duration"] as? Double ?? 0) - dur) <= 6 }
          .min { abs(($0["duration"] as? Double ?? 0) - dur) < abs(($1["duration"] as? Double ?? 0) - dur) }
        self?.finish(k, (best?["syncedLyrics"] as? String).map(Self.parse) ?? [])
      }
      self?.task?.resume()
    }
    task?.resume()
  }

  private func finish(_ k: String, _ found: [Line]) {
    DispatchQueue.main.async {
      guard self.key == k else { return }
      self.cache[k] = found
      self.lines = found
      komoriLog("текст песни: \(found.isEmpty ? "нет" : "\(found.count) строк")")
    }
  }

  /// Отладка: строки на ближайшие 20 с текущего трека.
  func fake() {
    let p = NowPlaying.shared.position()
    // Через 25 с — снова настоящий текст трека (раньше тестовые строки оставались до смены песни).
    DispatchQueue.main.asyncAfter(deadline: .now() + 25) { [weak self] in
      guard let self else { return }
      self.key = ""
      self.sync(NowPlaying.shared)
    }
    lines = (0..<10).map { Line(t: p + Double($0) * 2, text: ["I'd rather lose somebody than use somebody, maybe you're not my type at all", "Every word in time", "Under the notch it glows and it keeps on glowing all night long"][$0 % 3]) }
  }

  /// Текущая строка с её временем: начало и начало следующей (для деления длинной строки на части).
  func current(at pos: Double) -> (text: String, start: Double, end: Double)? {
    guard let i = lines.lastIndex(where: { $0.t <= pos + 0.15 }) else { return nil }
    let s = lines[i].text.trimmingCharacters(in: .whitespaces)
    guard !s.isEmpty else { return nil }
    let end = i + 1 < lines.count ? lines[i + 1].t : lines[i].t + 5
    // Последняя строка не висит до конца трека: через 5 с снова исполнитель.
    if i + 1 == lines.count && pos > end { return nil }
    return (s, lines[i].t, end)
  }

  /// Текущая строка; пустые строки-паузы не показываем (вернётся nil → под названием снова исполнитель).
  func line(at pos: Double) -> String? {
    guard let i = lines.lastIndex(where: { $0.t <= pos + 0.15 }) else { return nil }
    let s = lines[i].text.trimmingCharacters(in: .whitespaces)
    return s.isEmpty ? nil : s
  }

  static func parse(_ lrc: String) -> [Line] {
    var out: [Line] = []
    for raw in lrc.split(separator: "\n") {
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

/// Вторая строка плеера: текущая строка песни вместо исполнителя. Смена строки — мягкий сдвиг вверх с затуханием.
struct LyricOrArtist: View {
  let artist: String
  private var np: NowPlaying { NowPlaying.shared }
  private static let font = NSFont.systemFont(ofSize: 14, weight: .medium)

  var body: some View {
    GeometryReader { geo in
      TimelineView(.periodic(from: .now, by: 0.25)) { ctx in
        let text = shown(at: np.position(at: ctx.date), width: geo.size.width)
        let isLyric = text != artist
        ZStack(alignment: .leading) {
          Text(text)
            .font(.system(size: 14, weight: .medium))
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

  /// Всегда одна строка, заголовок не двигается (Alex, 18.12). Длинную строку песни делим по словам на части,
  /// которые влезают по ширине, и показываем по очереди за время этой строки — как субтитры.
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
