import AppKit
import Sparkle

/// In-app updates through Sparkle. The feed is `SUFeedURL` in Info.plist (appcast.xml attached to the latest
/// GitHub release); every update is checked against `SUPublicEDKey`, which release.sh fills in.
/// Builds without a public key (./run.sh) don't start the updater, so local builds never offer an update.
///
/// No Sparkle window, ever (Figma flow 19, variant C, Alex, Dec 22): `IslandUserDriver` turns every step into the island.
/// Checks: at launch if the last one was over an hour ago, then every 4 hours (`SUScheduledCheckInterval`).
final class Updater: NSObject, SPUUpdaterDelegate {
  static let shared = Updater()
  private var updater: SPUUpdater?
  private let driver = IslandUserDriver()

  private override init() {
    super.init()
    let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String ?? ""
    guard !key.isEmpty else {
      komoriLog("updates: off (no SUPublicEDKey, a local build)")
      return
    }
    let u = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: driver, delegate: self)
    do {
      try u.start()
      updater = u
      komoriLog("updates: on, version \(Updater.version), last check \(u.lastUpdateCheckDate.map { "\($0)" } ?? "never")")
      // Sparkle itself only checks on its timer; a launch after a long pause checks right away, once the island has settled.
      DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in self?.launchCheck() }
    } catch {
      komoriLog("updates: failed to start, \(error.localizedDescription)")
    }
  }

  private func launchCheck() {
    guard let u = updater, u.automaticallyChecksForUpdates, u.canCheckForUpdates else { return }
    if Date().timeIntervalSince(u.lastUpdateCheckDate ?? .distantPast) > 3600 {
      komoriLog("updates: launch check")
      u.checkForUpdatesInBackground()
    }
  }

  static var version: String {
    let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
    return "\(v) (\(b))"
  }
  static var shortVersion: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?" }

  var available: Bool { updater != nil }
  var automatic: Bool {
    get { updater?.automaticallyChecksForUpdates ?? false }
    set { updater?.automaticallyChecksForUpdates = newValue }
  }

  /// "Check now" in Settings and the debug command: the answer comes to the island (or to the Settings row if there is nothing new).
  func check() {
    guard let u = updater else { return }
    if MainActor.assumeIsolated({ UpdateCenter.shared.pending }) { MainActor.assumeIsolated { UpdateCenter.shared.showAgain() }; return }
    u.checkForUpdates()
  }

  // MARK: SPUUpdaterDelegate

  /// The update was downloaded in the background (automatic downloads): the same card, and Update installs it right away.
  func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem, immediateInstallationBlock immediateInstallHandler: @escaping () -> Void) -> Bool {
    MainActor.assumeIsolated { UpdateCenter.shared.offerDownloaded(item, install: immediateInstallHandler) }
    return true
  }
}

/// Sparkle's steps, shown in the island instead of Sparkle's windows. Sparkle calls these on the main thread.
final class IslandUserDriver: NSObject, SPUUserDriver {
  private func center(_ f: @MainActor (UpdateCenter) -> Void) { MainActor.assumeIsolated { f(UpdateCenter.shared) } }

  func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
    // Automatic checks are on by default (Info.plist); this is only reached if a setting was reset.
    reply(SUUpdatePermissionResponse(automaticUpdateChecks: true, sendSystemProfile: false))
  }

  func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {
    center { $0.checking = true; $0.checkNote = nil }
  }

  func showUpdateFound(with appcastItem: SUAppcastItem, state: SPUUserUpdateState, reply: @escaping (SPUUserUpdateChoice) -> Void) {
    center { $0.offer(appcastItem, userInitiated: state.userInitiated, reply: reply) }
  }

  func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {}
  func showUpdateReleaseNotesFailedToDownloadWithError(_ error: Error) {}

  func showUpdateNotFoundWithError(_ error: Error, acknowledgement: @escaping () -> Void) {
    center { $0.upToDate() }
    acknowledgement()
  }

  func showUpdaterError(_ error: Error, acknowledgement: @escaping () -> Void) {
    komoriLog("updates: error, \(error.localizedDescription)")
    center { $0.failed(error) }
    acknowledgement()
  }

  func showDownloadInitiated(cancellation: @escaping () -> Void) {
    center { $0.downloadStarted(cancel: cancellation) }
  }

  func showDownloadDidReceiveExpectedContentLength(_ expectedContentLength: UInt64) {
    center { $0.expected = expectedContentLength; $0.received = 0 }
  }

  func showDownloadDidReceiveData(ofLength length: UInt64) {
    center { $0.received += length }
  }

  func showDownloadDidStartExtractingUpdate() {
    center { $0.set(.installing) }
  }

  func showExtractionReceivedProgress(_ progress: Double) {}

  func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
    center { $0.readyToRelaunch(reply) }
  }

  func showInstallingUpdate(withApplicationTerminated applicationTerminated: Bool, retryTerminatingApplication: @escaping () -> Void) {
    center { $0.set(.restarting) }
  }

  func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) {
    acknowledgement()
  }

  func showUpdateInFocus() {
    center { $0.showAgain() }
  }

  func dismissUpdateInstallation() {
    center { $0.dismissed() }
  }
}

/// What the island shows about an update. One update at a time.
@MainActor @Observable
final class UpdateCenter {
  static let shared = UpdateCenter()

  enum Stage: String, Equatable { case none, offer, downloading, installing, restarting, afterTimer, failed, done }
  private(set) var stage: Stage = .none
  /// The new version, "0.1.2".
  private(set) var version = ""
  /// Two lines from the release notes for the card.
  private(set) var notes: [String] = []
  var expected: UInt64 = 0
  var received: UInt64 = 0 { didSet { onChange?() } }
  var progress: Double { expected > 0 ? min(1, Double(received) / Double(expected)) : 0 }
  /// Settings: a manual check is running / what it found.
  var checking = false
  var checkNote: String?

  /// The island listens: shows the card when it's free, the compact steps after Update.
  @ObservationIgnored var onChange: (() -> Void)?

  /// "Retry" was pressed in the island: a second failure is shown there too.
  @ObservationIgnored private var retrying = false
  @ObservationIgnored private var reply: ((SPUUserUpdateChoice) -> Void)?
  @ObservationIgnored private var installNow: (() -> Void)?
  @ObservationIgnored private var cancelDownload: (() -> Void)?
  @ObservationIgnored private var relaunchReply: ((SPUUserUpdateChoice) -> Void)?
  /// The card was asked for by the user (Settings → Check now): it skips the "once a day" rules.
  @ObservationIgnored private(set) var forced = false
  /// Shown once per session.
  @ObservationIgnored var shownThisSession = false

  private let d = UserDefaults.standard

  /// An update is waiting for the user's answer.
  var pending: Bool { stage == .offer && (reply != nil || installNow != nil) }

  // MARK: From Sparkle

  func offer(_ item: SUAppcastItem, userInitiated: Bool, reply: @escaping (SPUUserUpdateChoice) -> Void) {
    checking = false
    retrying = false
    take(item)
    self.reply = reply
    installNow = nil
    forced = userInitiated
    komoriLog("updates: \(version) found\(userInitiated ? " (asked)" : "")")
    // Not now (Later within a day, or ignored three times this week): answer Sparkle right away, it asks again on the next check.
    if !userInitiated && snoozed {
      komoriLog("updates: \(version) snoozed until \(snoozeUntil)")
      self.reply = nil
      reply(.dismiss)
      return
    }
    set(.offer)
  }

  func offerDownloaded(_ item: SUAppcastItem, install: @escaping () -> Void) {
    take(item)
    installNow = install
    reply = nil
    forced = false
    komoriLog("updates: \(version) downloaded in the background")
    if snoozed { return }
    set(.offer)
  }

  func downloadStarted(cancel: @escaping () -> Void) {
    cancelDownload = cancel
    expected = 0
    received = 0
    set(.downloading)
  }

  func readyToRelaunch(_ reply: @escaping (SPUUserUpdateChoice) -> Void) {
    relaunchReply = reply
    // A timer is running: the update waits for it, then restarts by itself.
    if TimerStore.shared.active || SleepTimer.shared.active { set(.afterTimer); return }
    relaunch()
  }

  func failed(_ error: Error) {
    let asked = checking, again = retrying
    checking = false
    retrying = false
    // Whatever was started didn't happen: no "Updated to" after an ordinary restart.
    d.removeObject(forKey: Keys.updatingTo)
    if again || [.downloading, .installing, .restarting, .afterTimer].contains(stage) {
      set(.failed)
    } else if asked {
      checkNote = L("Не удалось проверить")
    }
  }

  func upToDate() {
    checking = false
    retrying = false
    checkNote = L("Это последняя версия")
  }

  func dismissed() {
    reply = nil
    relaunchReply = nil
    cancelDownload = nil
    if stage == .offer && installNow != nil { return }
    if stage != .failed && stage != .done { set(.none) }
  }

  // MARK: From the island

  /// "Update": from here on everything goes by itself, including the restart.
  func update() {
    snoozeCount = 0
    d.removeObject(forKey: Keys.snooze)
    markUpdating()
    if let i = installNow {
      installNow = nil
      set(.installing)
      // Already on disk: the same last step as after a download, so it waits for a running timer too.
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.readyToRelaunch { _ in i() } }
      return
    }
    guard let r = reply else { return }
    reply = nil
    expected = 0
    received = 0
    set(.downloading)
    r(.install)
  }

  /// "Later", or the card ran out: hidden for 24 hours; three times in a row and it comes once a week.
  func later() {
    snoozeCount += 1
    d.set(Date().addingTimeInterval(snoozeCount >= 3 ? 7 * 86400 : 86400), forKey: Keys.snooze)
    komoriLog("updates: later (\(snoozeCount)), next \(snoozeUntil)")
    if let r = reply { reply = nil; r(.dismiss) }
    // Downloaded in the background: it installs by itself when Komori quits.
    set(.none)
  }

  /// An update already on disk installs when Komori quits, so there is nothing to skip.
  var canSkip: Bool { reply != nil }

  func skip() {
    komoriLog("updates: skip \(version)")
    if let r = reply { reply = nil; r(.skip) } else { installNow = nil }
    set(.none)
  }

  func cancel() {
    cancelDownload?()
    cancelDownload = nil
    set(.none)
  }

  func retry() {
    retrying = true
    set(.none)
    Updater.shared.check()
  }

  /// Settings → "Update to 0.1.2", the menu bar item, or Check now while an update waits.
  func showAgain() {
    guard pending else { return }
    forced = true
    shownThisSession = false
    onChange?()
  }

  /// The timer ended: restart now.
  func timerEnded() {
    guard stage == .afterTimer, !(TimerStore.shared.active || SleepTimer.shared.active) else { return }
    relaunch()
  }

  // MARK: After the restart

  /// The previous run started an update to this version: "Updated to 0.1.2" for 4 s.
  func checkUpdated() {
    guard let to = d.string(forKey: Keys.updatingTo) else { return }
    d.removeObject(forKey: Keys.updatingTo)
    guard to == Updater.shortVersion else { return }
    version = to
    komoriLog("updates: now on \(to)")
    set(.done)
  }

  func finishFailed() { if stage == .failed { set(.none) } }
  func finishDone() { if stage == .done { set(.none) } }

  // MARK: Private

  private func relaunch() {
    guard let r = relaunchReply else { return }
    relaunchReply = nil
    set(.restarting)
    // "Restarting" for about a second, then Sparkle installs and starts the new Komori.
    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { r(.install) }
  }

  private func markUpdating() { d.set(version, forKey: Keys.updatingTo) }

  private func take(_ item: SUAppcastItem) {
    version = item.displayVersionString
    notes = Self.lines(item.itemDescription ?? "")
  }

  func set(_ s: Stage) {
    guard stage != s else { return }
    stage = s
    onChange?()
  }

  private enum Keys {
    static let snooze = "updates.snoozeUntil"
    static let count = "updates.snoozeCount"
    static let updatingTo = "updates.updatingTo"
  }
  private var snoozeCount: Int {
    get { d.integer(forKey: Keys.count) }
    set { d.set(newValue, forKey: Keys.count) }
  }
  private var snoozeUntil: Date { d.object(forKey: Keys.snooze) as? Date ?? .distantPast }
  private var snoozed: Bool { snoozeUntil > Date() }

  /// The first two points of the release notes, one line each: the bold lead if there is one, otherwise the text.
  /// Release notes are Markdown (docs/release-notes) or the HTML Sparkle made of them.
  static func lines(_ raw: String) -> [String] {
    var text = raw
    if text.contains("<li") {
      text = text.replacingOccurrences(of: "<li[^>]*>", with: "\n- ", options: .regularExpression)
      text = text.replacingOccurrences(of: "</?strong>", with: "**", options: .regularExpression)
      text = text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
    }
    var out: [String] = []
    for line in text.split(whereSeparator: \.isNewline) {
      let t = line.trimmingCharacters(in: .whitespaces)
      guard t.hasPrefix("- ") || t.hasPrefix("* ") else { continue }
      var s = String(t.dropFirst(2))
      if s.hasPrefix("**"), let end = s.range(of: "**", range: s.index(s.startIndex, offsetBy: 2)..<s.endIndex) {
        s = String(s[s.index(s.startIndex, offsetBy: 2)..<end.lowerBound])
      }
      s = s.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
      s = s.trimmingCharacters(in: CharacterSet(charactersIn: " .:"))
      if !s.isEmpty { out.append(s) }
      if out.count == 2 { break }
    }
    return out
  }

  /// Debug (komorictl update …): the card and the steps without a real update.
  func debug(_ what: String) {
    version = "0.1.9"
    notes = ["Hints after copying", "Full screen hides the island"]
    switch what {
    case "card":
      reply = { c in komoriLog("updates: debug choice \(c.rawValue)") }
      forced = true
      shownThisSession = false
      set(.none)
      set(.offer)
    case let p where p.hasPrefix("progress"):
      expected = 100
      received = UInt64(Int(p.split(separator: " ").last ?? "42") ?? 42)
      set(.downloading)
    case "installing": set(.installing)
    case "restarting": set(.restarting)
    case "timer": set(.afterTimer)
    case "failed": set(.failed)
    case "done": version = Updater.shortVersion; set(.done)
    default: set(.none)
    }
  }
}
