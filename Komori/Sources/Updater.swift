import AppKit
import Sparkle

/// In-app updates through Sparkle. The feed is `SUFeedURL` in Info.plist (appcast.xml attached to the latest
/// GitHub release); every update is checked against `SUPublicEDKey`, which release.sh fills in.
/// Builds without a public key (./run.sh) don't start the updater, so local builds never offer an update.
final class Updater {
  static let shared = Updater()

  private let controller: SPUStandardUpdaterController?

  private init() {
    let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String ?? ""
    if key.isEmpty {
      controller = nil
      komoriLog("updates: off (no SUPublicEDKey, a local build)")
    } else {
      controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
      komoriLog("updates: on, version \(Updater.version)")
    }
  }

  static var version: String {
    let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
    return "\(v) (\(b))"
  }

  var available: Bool { controller != nil }

  var automatic: Bool {
    get { controller?.updater.automaticallyChecksForUpdates ?? false }
    set { controller?.updater.automaticallyChecksForUpdates = newValue }
  }

  func check() {
    NSApp.activate()
    controller?.checkForUpdates(nil)
  }
}
