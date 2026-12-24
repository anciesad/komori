import Foundation

/// One limit window as an AI tool reports it, before the app turns it into a row in the Limits tab.
/// Pure parsing, no files and no UI, so it can be tested with sample payloads: `swift test`.
public struct ParsedLimit: Equatable, Sendable {
  /// Window length in minutes (300 = 5 hours, 10080 = week).
  public var minutes: Int
  /// Remaining share, 0…1.
  public var remaining: Double
  /// When the window resets, if the tool said so.
  public var resetsAt: Date?

  public init(minutes: Int, remaining: Double, resetsAt: Date?) {
    self.minutes = minutes
    self.remaining = remaining
    self.resetsAt = resetsAt
  }
}

/// ChatGPT / Codex limits from Codex session logs (`$CODEX_HOME/sessions/YYYY/MM/DD/rollout-*.jsonl`).
/// The Codex CLI, Codex in the ChatGPT Mac app and the IDE extension all write there. After every reply Codex logs a
/// `token_count` event whose `rate_limits` is the snapshot the server sent (codex-rs/protocol, `RateLimitSnapshot`):
///   { limit_id, limit_name, primary: { used_percent, window_minutes, resets_at }, secondary: {…}, credits, plan_type }
/// `used_percent` can go over 100, `window_minutes` and `resets_at` (Unix seconds) can be missing.
public enum CodexLimits {
  /// The plan's main bucket. Newer Codex versions also log snapshots for other buckets (model-specific
  /// limits, such as "codex-other"); those must not replace the main numbers. Older logs have no limit_id.
  public static let mainLimitID = "codex"

  /// Windows from one JSONL line, or nil if the line has no usable main-bucket snapshot.
  public static func parse(line: String, now: Date = Date()) -> [ParsedLimit]? {
    guard line.contains("\"rate_limits\""),
          let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)),
          let rl = find(obj) else { return nil }
    if let id = rl["limit_id"] as? String, id != mainLimitID { return nil }
    var out: [ParsedLimit] = []
    // Codex shows primary as the short window and secondary as the long one; these are the plan defaults
    // when a snapshot leaves window_minutes out.
    for (key, fallback) in [("primary", 300), ("secondary", 10080)] {
      guard let w = rl[key] as? [String: Any], let used = number(w["used_percent"]) else { continue }
      // A year at most: a broken number would not fit into Int.
      let mins = number(w["window_minutes"]).map { $0 > 0 && $0 < 527_040 ? Int($0) : 0 } ?? fallback
      guard mins > 0 else { continue }
      var reset = number(w["resets_at"]).map { Date(timeIntervalSince1970: $0 > 1e12 ? $0 / 1000 : $0) }
      var rem = clamp(1 - used / 100)
      // The window has already reset and Codex hasn't run since, so it is full again.
      if let r = reset, r <= now { rem = 1; reset = nil }
      out.append(ParsedLimit(minutes: mins, remaining: rem, resetsAt: reset))
    }
    return out.isEmpty ? nil : out
  }

  /// Newest usable snapshot in a chunk of JSONL text (the tail of a log file).
  public static func newest(in text: String, now: Date = Date()) -> [ParsedLimit]? {
    for line in text.split(separator: "\n").reversed() {
      if let w = parse(line: String(line), now: now) { return w }
    }
    return nil
  }

  private static func find(_ o: Any) -> [String: Any]? {
    guard let d = o as? [String: Any] else { return nil }
    if let r = d["rate_limits"] as? [String: Any] { return r }
    for v in d.values { if let r = find(v) { return r } }
    return nil
  }
}

/// Antigravity limits from the official Antigravity CLI (`agy`) status line
/// (https://antigravity.google/docs/cli/statusline). agy pipes its session state to the statusLine command
/// as JSON; `quota` maps bucket IDs to
///   { remaining_fraction | remaining_amount, reset_time (ISO 8601), reset_in_seconds, disabled }
/// Known buckets: gemini-5h, gemini-weekly (Gemini models) and 3p-5h, 3p-weekly (Claude and GPT models).
/// The payload has no window lengths, so they come from the bucket name, as agy's own docs do.
public enum AntigravityQuota {
  /// Window length from a bucket ID: "…-5h" → 300, "…-weekly" → 10080. Unknown names → nil (not shown).
  public static func minutes(bucket id: String) -> Int? {
    let s = id.lowercased()
    if s.hasSuffix("weekly") || s.hasSuffix("-7d") { return 10080 }
    if s.hasSuffix("daily") || s.hasSuffix("-1d") || s.hasSuffix("-24h") { return 1440 }
    if s.hasSuffix("monthly") { return 43200 }
    if let r = s.range(of: #"(\d+)h$"#, options: .regularExpression),
       let h = Int(s[r].dropLast()), h > 0 { return h * 60 }
    return nil
  }

  /// One window per length. When two buckets share a length (Gemini and Claude/GPT both have a 5-hour one),
  /// the one with less left wins: that is the wall the user hits first.
  /// `savedAt` is when the payload was written, for `reset_in_seconds`.
  public static func parse(_ payload: [String: Any], savedAt: Date, now: Date = Date()) -> [ParsedLimit] {
    guard let quota = payload["quota"] as? [String: Any] else { return [] }
    var byLength: [Int: ParsedLimit] = [:]
    for (id, value) in quota {
      guard let b = value as? [String: Any], (b["disabled"] as? Bool) != true,
            let mins = minutes(bucket: id),
            let frac = number(b["remaining_fraction"]) else { continue }
      var reset: Date?
      if let s = b["reset_time"] as? String { reset = isoDate(s) }
      if reset == nil, let secs = number(b["reset_in_seconds"]) { reset = savedAt.addingTimeInterval(secs) }
      var w = ParsedLimit(minutes: mins, remaining: clamp(frac), resetsAt: reset)
      if let r = reset, r <= now { w.remaining = 1; w.resetsAt = nil }
      if let old = byLength[mins], old.remaining <= w.remaining { continue }
      byLength[mins] = w
    }
    return byLength.values.sorted { $0.minutes < $1.minutes }
  }

  static func isoDate(_ s: String) -> Date? {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let d = f.date(from: s) { return d }
    f.formatOptions = [.withInternetDateTime]
    return f.date(from: s)
  }
}

private func number(_ v: Any?) -> Double? {
  if let n = v as? NSNumber { return n.doubleValue }
  if let s = v as? String { return Double(s) }
  return nil
}

private func clamp(_ x: Double) -> Double { max(0, min(1, x)) }
