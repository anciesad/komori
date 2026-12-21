import Foundation
import Testing
@testable import KomoriCore

private let now = Date(timeIntervalSince1970: 1_800_000_000)

@Suite("Codex limits")
struct CodexLimitsTests {
  private func line(_ rateLimits: String) -> String {
    #"{"timestamp":"2027-01-15T08:00:00Z","type":"event_msg","payload":{"type":"token_count","info":null,"rate_limits":"# + rateLimits + "}}"
  }

  @Test func readsPrimaryAndSecondary() throws {
    let l = line(#"{"limit_id":"codex","primary":{"used_percent":25.0,"window_minutes":300,"resets_at":1800003600},"secondary":{"used_percent":60,"window_minutes":10080,"resets_at":1800300000},"plan_type":"plus"}"#)
    let w = try #require(CodexLimits.parse(line: l, now: now))
    #expect(w == [ParsedLimit(minutes: 300, remaining: 0.75, resetsAt: Date(timeIntervalSince1970: 1_800_003_600)),
                  ParsedLimit(minutes: 10080, remaining: 0.4, resetsAt: Date(timeIntervalSince1970: 1_800_300_000))])
  }

  @Test func oldLogsWithoutLimitIDStillWork() throws {
    let l = line(#"{"primary":{"used_percent":10,"window_minutes":300,"resets_at":1800003600},"secondary":null}"#)
    let w = try #require(CodexLimits.parse(line: l, now: now))
    #expect(w.count == 1 && w[0].minutes == 300)
  }

  @Test func ignoresOtherBuckets() {
    let l = line(#"{"limit_id":"codex-other","primary":{"used_percent":90,"window_minutes":300,"resets_at":1800003600}}"#)
    #expect(CodexLimits.parse(line: l, now: now) == nil)
  }

  @Test func newestMainBucketWinsOverLaterOtherBucket() throws {
    let main = line(#"{"limit_id":"codex","primary":{"used_percent":40,"window_minutes":300,"resets_at":1800003600}}"#)
    let other = line(#"{"limit_id":"codex-other","primary":{"used_percent":95,"window_minutes":300,"resets_at":1800003600}}"#)
    let w = try #require(CodexLimits.newest(in: main + "\n" + other + "\n", now: now))
    #expect(w[0].remaining == 0.6)
  }

  @Test func overHundredPercentClampsToZero() throws {
    let l = line(#"{"primary":{"used_percent":130,"window_minutes":300,"resets_at":1800003600}}"#)
    #expect(try #require(CodexLimits.parse(line: l, now: now))[0].remaining == 0)
  }

  @Test func passedResetMeansFull() throws {
    let l = line(#"{"primary":{"used_percent":80,"window_minutes":300,"resets_at":1799990000}}"#)
    let w = try #require(CodexLimits.parse(line: l, now: now))
    #expect(w[0].remaining == 1 && w[0].resetsAt == nil)
  }

  @Test func missingWindowLengthFallsBackToPlanDefaults() throws {
    let l = line(#"{"primary":{"used_percent":0},"secondary":{"used_percent":50}}"#)
    let w = try #require(CodexLimits.parse(line: l, now: now))
    #expect(w.map(\.minutes) == [300, 10080])
  }

  @Test func linesWithoutRateLimitsAreSkipped() {
    #expect(CodexLimits.parse(line: #"{"type":"response_item","payload":{}}"#, now: now) == nil)
    #expect(CodexLimits.parse(line: line("null"), now: now) == nil)
  }
}

@Suite("Antigravity quota")
struct AntigravityQuotaTests {
  private func payload(_ quota: String) throws -> [String: Any] {
    let s = #"{"version":"1.5.32","product":"antigravity-cli","quota":"# + quota + "}"
    return try #require(try JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: Any])
  }

  @Test func bucketNamesGiveWindowLengths() {
    #expect(AntigravityQuota.minutes(bucket: "gemini-5h") == 300)
    #expect(AntigravityQuota.minutes(bucket: "3p-5h") == 300)
    #expect(AntigravityQuota.minutes(bucket: "gemini-weekly") == 10080)
    #expect(AntigravityQuota.minutes(bucket: "3p-weekly") == 10080)
    #expect(AntigravityQuota.minutes(bucket: "gemini-daily") == 1440)
    #expect(AntigravityQuota.minutes(bucket: "something-else") == nil)
  }

  @Test func docsExample() throws {
    let p = try payload(#"{"gemini-weekly":{"remaining_fraction":0.9378,"reset_time":"2027-01-15T07:50:32Z","reset_in_seconds":560580}}"#)
    let w = AntigravityQuota.parse(p, savedAt: now, now: now)
    #expect(w.count == 1)
    #expect(w[0].minutes == 10080)
    #expect(abs(w[0].remaining - 0.9378) < 1e-9)
    #expect(w[0].resetsAt == AntigravityQuota.isoDate("2027-01-15T07:50:32Z"))
  }

  @Test func lowestBucketPerLengthWins() throws {
    let p = try payload(#"""
    {"gemini-5h":{"remaining_fraction":0.8,"reset_time":"2027-01-15T07:00:00Z"},
     "3p-5h":{"remaining_fraction":0.3,"reset_time":"2027-01-15T06:00:00.000Z"},
     "gemini-weekly":{"remaining_fraction":0.9,"reset_in_seconds":3600},
     "3p-weekly":{"remaining_fraction":0.95,"reset_in_seconds":7200}}
    """#)
    let w = AntigravityQuota.parse(p, savedAt: now, now: now)
    #expect(w.map(\.minutes) == [300, 10080])
    #expect(w[0].remaining == 0.3)
    #expect(w[1].remaining == 0.9)
    #expect(w[1].resetsAt == now.addingTimeInterval(3600))
  }

  @Test func disabledAndAmountOnlyBucketsAreSkipped() throws {
    let p = try payload(#"""
    {"3p-5h":{"remaining_fraction":0.1,"disabled":true},
     "gemini-5h":{"remaining_amount":12,"reset_in_seconds":60},
     "gemini-weekly":{"remaining_fraction":0.5,"reset_in_seconds":60}}
    """#)
    let w = AntigravityQuota.parse(p, savedAt: now, now: now)
    #expect(w.map(\.minutes) == [10080])
  }

  @Test func passedResetMeansFull() throws {
    let p = try payload(#"{"gemini-5h":{"remaining_fraction":0.2,"reset_in_seconds":60}}"#)
    let w = AntigravityQuota.parse(p, savedAt: now, now: now.addingTimeInterval(120))
    #expect(w[0].remaining == 1 && w[0].resetsAt == nil)
  }

  @Test func noQuotaNoWindows() throws {
    #expect(AntigravityQuota.parse(try payload("null"), savedAt: now, now: now).isEmpty)
  }
}
