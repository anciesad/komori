import Foundation

/// Compares time zones that can go by different names.
public enum ZoneRule {
  /// The same clock all year: Europe/Kyiv and Europe/Kiev, Asia/Kolkata and Asia/Calcutta.
  /// Services and macOS don't always use the same one of the two.
  public static func same(_ a: String, _ b: String, now: Date = Date()) -> Bool {
    if a == b { return true }
    guard let x = TimeZone(identifier: a), let y = TimeZone(identifier: b) else { return false }
    return (0..<4).allSatisfy {
      let d = now.addingTimeInterval(Double($0) * 91 * 86400)
      return x.secondsFromGMT(for: d) == y.secondsFromGMT(for: d)
    }
  }
}
