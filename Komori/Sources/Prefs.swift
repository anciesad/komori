import AppKit
import AVFoundation
import CoreBluetooth
import EventKit
import ServiceManagement
import SwiftUI

/// Settings (Figma, section 10). Stored in UserDefaults, read where the behaviour lives.
@Observable
final class Prefs {
  static let shared = Prefs()
  private let d = UserDefaults.standard

  private func b(_ k: String, _ def: Bool) -> Bool { d.object(forKey: k) as? Bool ?? def }

  // General
  var hoverOpen: Bool { didSet { d.set(hoverOpen, forKey: "p.hoverOpen") } }
  var hoverDelay: Int { didSet { d.set(hoverDelay, forKey: "p.hoverDelay"); T.hoverOpen = Double(hoverDelay) } }
  /// "As in system" / "Always" / "Never".
  var reduceMotion: String { didSet { d.set(reduceMotion, forKey: "p.reduceMotion"); applyMotion() } }
  /// Screen without a notch: "Draw notch 185×32" / "Don't show".
  var noNotchScreens: String { didSet { d.set(noNotchScreens, forKey: "p.noNotch"); onScreensChange?() } }
  var openTab: String { didSet { d.set(openTab, forKey: "p.openTab") } }
  /// Hide the island from screenshots and screen recordings (off by default, like other notch utilities).
  var hideFromCapture: Bool { didSet { d.set(hideFromCapture, forKey: "p.hideCapture"); onWindowsChange?() } }
  /// The island above the lock screen.
  var lockScreen: Bool { didSet { d.set(lockScreen, forKey: "p.lockScreen"); onWindowsChange?() } }
  /// Island height: on a notched screen 0 means "same as the notch"; on a screen without a notch 24 to 40, default 32.
  var heightNotch: Int { didSet { d.set(heightNotch, forKey: "p.heightNotch"); onScreensChange?() } }
  var heightPlain: Int { didSet { d.set(heightPlain, forKey: "p.heightPlain"); onScreensChange?() } }
  @ObservationIgnored var onWindowsChange: (() -> Void)?

  /// Interface language: "en" (default) or "ru".
  var language: String { didSet { d.set(language, forKey: "p.language"); onLanguageChange?() } }
  @ObservationIgnored var onLanguageChange: (() -> Void)?

  // Shelf
  var catchFigma: Bool { didSet { d.set(catchFigma, forKey: "p.catchFigma") } }
  /// Whether to read each agent's limits (Alex, Dec 18): everything is on by default.
  var limitsClaude: Bool { didSet { d.set(limitsClaude, forKey: "p.limits.claude"); LimitsStore.shared.refresh() } }
  var limitsChatGPT: Bool { didSet { d.set(limitsChatGPT, forKey: "p.limits.chatgpt"); LimitsStore.shared.refresh() } }
  var catchDownloads: Bool { didSet { d.set(catchDownloads, forKey: "p.catchDownloads") } }
  var catchScreens: Bool { didSet { d.set(catchScreens, forKey: "p.catchScreens") } }
  var catchClipboard: Bool { didSet { d.set(catchClipboard, forKey: "p.catchClipboard") } }
  /// Copies from iPhone (Universal Clipboard) go to the shelf with a label and a compact view. On by default (Alex, Dec 18).
  var iphoneClipboard: Bool { didSet { d.set(iphoneClipboard, forKey: "p.iphoneClipboard") } }
  /// Retention hours: 1, 24, 168.
  var keepHours: Int { didSet { d.set(keepHours, forKey: "p.keepHours") } }
  /// "Files only" / "Always" / "Never".
  /// Files (screenshots, Figma, Downloads, dropped): full banner or compact only.
  var arrivalBanner: String { didSet { d.set(arrivalBanner, forKey: "p.banner") } }
  /// Copying to the clipboard and the eyedropper (Alex, Dec 17): compact only by default.
  var copyBanner: String { didSet { d.set(copyBanner, forKey: "p.copyBanner") } }
  var aiNames: Bool { didSet { d.set(aiNames, forKey: "p.aiNames") } }

  // Music
  var liveEq: Bool { didSet { d.set(liveEq, forKey: "p.liveEq") } }
  /// Lyrics under the title (LRCLIB).
  var lyrics: Bool { didSet { d.set(lyrics, forKey: "p.lyrics"); Lyrics.shared.sync(NowPlaying.shared) } }

  var onboarded: Bool { didSet { d.set(onboarded, forKey: "p.onboarded") } }

  @ObservationIgnored var onScreensChange: (() -> Void)?

  var launchAtLogin: Bool {
    get { SMAppService.mainApp.status == .enabled }
    set {
      do { if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
      catch { komoriLog("login item: \(error.localizedDescription)") }
      loginTick += 1
    }
  }
  var loginTick = 0

  private init() {
    let d = UserDefaults.standard
    func b(_ k: String, _ def: Bool) -> Bool { d.object(forKey: k) as? Bool ?? def }
    hoverOpen = b("p.hoverOpen", true)
    hoverDelay = d.object(forKey: "p.hoverDelay") as? Int ?? 150
    language = d.string(forKey: "p.language") ?? "en"
    reduceMotion = d.string(forKey: "p.reduceMotion") ?? "Как в системе"
    noNotchScreens = d.string(forKey: "p.noNotch") ?? "Рисовать нотч 185×32"
    openTab = d.string(forKey: "p.openTab") ?? "Последнюю"
    hideFromCapture = b("p.hideCapture", false)
    lockScreen = b("p.lockScreen", false)
    heightNotch = d.object(forKey: "p.heightNotch") as? Int ?? 0
    heightPlain = d.object(forKey: "p.heightPlain") as? Int ?? 32
    catchFigma = b("p.catchFigma", true)
    limitsClaude = b("p.limits.claude", true)
    limitsChatGPT = b("p.limits.chatgpt", true)
    catchDownloads = b("p.catchDownloads", true)
    catchScreens = b("p.catchScreens", true)
    catchClipboard = b("p.catchClipboard", true)
    iphoneClipboard = b("p.iphoneClipboard", true)
    keepHours = d.object(forKey: "p.keepHours") as? Int ?? 24
    let oldBanner = d.string(forKey: "p.banner")
    // This used to reset to "Full banner" on every launch, losing the "Compact only" choice (Alex, Dec 17).
    arrivalBanner = ["Полный баннер", "Только компакт"].contains(oldBanner ?? "") ? oldBanner! : (oldBanner == "Никогда" ? "Только компакт" : "Полный баннер")
    copyBanner = d.string(forKey: "p.copyBanner") ?? "Только компакт"
    aiNames = b("p.aiNames", true)
    liveEq = b("p.liveEq", true)
    lyrics = b("p.lyrics", true)
    onboarded = b("p.onboarded", false)
    T.hoverOpen = Double(hoverDelay)
    applyMotion()
  }

  func applyMotion() {
    switch reduceMotion {
    case "Всегда": T.reducedMotion = true
    case "Никогда": T.reducedMotion = false
    default: T.reducedMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }
  }
}

/// The four permissions from first launch and settings: what's granted and where to go for the rest.
@Observable
final class Permissions: NSObject, CBCentralManagerDelegate {
  static let shared = Permissions()
  enum Kind: Int, CaseIterable, Identifiable {
    case accessibility, bluetooth, folders, screen, calendar
    static var count: Int { allCases.count }
    var id: Int { rawValue }
    var title: String {
      switch self {
      case .accessibility: L("Универсальный доступ")
      case .bluetooth: "Bluetooth"
      case .folders: L("Загрузки и Рабочий стол")
      case .screen: L("Запись экрана и звука")
      case .calendar: L("Календари и напоминания")
      }
    }
    var note: String {
      switch self {
      case .accessibility: L("громкость, яркость и подсветка клавиатуры")
      case .bluetooth: L("заряд AirPods, переключение звука")
      case .folders: L("экспорт и скриншоты на полку")
      case .screen: L("лупа пипетки и живой эквалайзер")
      case .calendar: L("события и напоминания дня в календаре")
      }
    }
    var short: String {
      switch self {
      case .accessibility: L("Клавиши")
      case .bluetooth: "AirPods"
      case .folders: L("Папки")
      case .screen: L("Экран")
      case .calendar: L("Календарь")
      }
    }
    var icon: String {
      switch self {
      case .accessibility: "accessibility-bold"
      case .bluetooth: "bluetooth-bold"
      case .folders: "folder-open-bold"
      case .screen: "record-circle-bold"
      case .calendar: "calendar-bold"
      }
    }
    var symbol: String {
      switch self {
      case .accessibility: "accessibility"
      case .bluetooth: "dot.radiowaves.left.and.right"
      case .folders: "folder.fill"
      case .screen: "record.circle"
      case .calendar: "calendar"
      }
    }
    var tint: Color {
      switch self {
      case .accessibility, .bluetooth: Color(red: 0.04, green: 0.52, blue: 1)
      case .folders: Color(red: 0.25, green: 0.6, blue: 1)
      case .screen: Color(red: 0.75, green: 0.35, blue: 0.95)
      case .calendar: Color(red: 1, green: 0.27, blue: 0.23)
      }
    }
    var settingsURL: URL {
      let pane: String
      switch self {
      case .accessibility: pane = "Privacy_Accessibility"
      case .bluetooth: pane = "Privacy_Bluetooth"
      case .folders: pane = "Privacy_FilesAndFolders"
      case .screen: pane = "Privacy_ScreenCapture"
      case .calendar: pane = EKEventStore.authorizationStatus(for: .event) == .fullAccess ? "Privacy_Reminders" : "Privacy_Calendars"
      }
      return URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!
    }
  }

  var granted: [Kind: Bool] = [:]
  @ObservationIgnored private var bt: CBCentralManager?
  @ObservationIgnored private var timer: Timer?

  func refresh() {
    granted[.accessibility] = AXIsProcessTrusted()
    granted[.bluetooth] = CBManager.authorization == .allowedAlways
    let fm = FileManager.default
    let dl = fm.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
    let desk = fm.urls(for: .desktopDirectory, in: .userDomainMask)[0]
    granted[.folders] = (try? fm.contentsOfDirectory(atPath: dl.path)) != nil && (try? fm.contentsOfDirectory(atPath: desk.path)) != nil
    granted[.screen] = CGPreflightScreenCaptureAccess()
    granted[.calendar] = EKEventStore.authorizationStatus(for: .event) == .fullAccess && EKEventStore.authorizationStatus(for: .reminder) == .fullAccess
  }

  /// While first launch or settings are open, check once a second whether access was granted.
  func watch(_ on: Bool) {
    timer?.invalidate(); timer = nil
    refresh()
    guard on else { return }
    timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.refresh() }
  }

  /// Request: the system dialog where there is one, otherwise System Settings on the right page.
  func request(_ k: Kind) {
    switch k {
    case .accessibility:
      let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
      if !AXIsProcessTrustedWithOptions(opts) { NSWorkspace.shared.open(k.settingsURL) }
    case .bluetooth:
      if CBManager.authorization == .notDetermined { bt = CBCentralManager(delegate: self, queue: .main) }
      else { NSWorkspace.shared.open(k.settingsURL) }
    case .folders:
      // The first folder read triggers the macOS prompt by itself: twice, for Downloads and for Desktop.
      let fm = FileManager.default
      _ = try? fm.contentsOfDirectory(atPath: fm.urls(for: .downloadsDirectory, in: .userDomainMask)[0].path)
      _ = try? fm.contentsOfDirectory(atPath: fm.urls(for: .desktopDirectory, in: .userDomainMask)[0].path)
    case .screen:
      if !CGRequestScreenCaptureAccess() { NSWorkspace.shared.open(k.settingsURL) }
    case .calendar:
      // Two system prompts in a row: calendars, then reminders. If already denied, open System Settings.
      let denied: Set<EKAuthorizationStatus> = [.denied, .restricted]
      if denied.contains(EKEventStore.authorizationStatus(for: .event)) || denied.contains(EKEventStore.authorizationStatus(for: .reminder)) {
        NSWorkspace.shared.open(k.settingsURL)
      } else {
        let ek = EKEventStore()
        ek.requestFullAccessToEvents { _, _ in
          ek.requestFullAccessToReminders { _, _ in
            DispatchQueue.main.async { self.refresh(); CalendarStore.shared.refresh() }
          }
        }
      }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.refresh() }
  }

  func openSettings(_ k: Kind) { NSWorkspace.shared.open(k.settingsURL) }

  func centralManagerDidUpdateState(_ central: CBCentralManager) { refresh() }
}
