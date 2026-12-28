import KomoriCore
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
  var compactPause: Bool { didSet { d.set(compactPause, forKey: "p.compactPause") } }
  var compactSource: Bool { didSet { d.set(compactSource, forKey: "p.compactSource") } }
  var compactVolume: Bool { didSet { d.set(compactVolume, forKey: "p.compactVolume") } }
  var compactSwipe: Bool { didSet { d.set(compactSwipe, forKey: "p.compactSwipe") } }
  private(set) var mirrored = false
  func updateMirroring() {
    var ids = [CGDirectDisplayID](repeating: 0, count: 32)
    var count: UInt32 = 0
    guard CGGetOnlineDisplayList(UInt32(ids.count), &ids, &count) == .success else { return }
    mirrored = ids.prefix(Int(count)).contains { CGDisplayIsInMirrorSet($0) != 0 }
  }
  var mirrorPrivacy: Bool { didSet { d.set(mirrorPrivacy, forKey: "p.mirrorPrivacy") } }
  var presentationMode: Bool { didSet { d.set(presentationMode, forKey: "p.presentationMode") } }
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
  /// Hide the island while an app is full screen (a film, a video), until the pointer comes to the notch.
  var hideInFullScreen: Bool { didSet { d.set(hideInFullScreen, forKey: "p.hideFullScreen") } }
  /// Island height: on a notched screen 0 means "same as the notch"; on a screen without a notch 24 to 40, default 32.
  var heightNotch: Int { didSet { d.set(heightNotch, forKey: "p.heightNotch"); onScreensChange?() } }
  var heightPlain: Int { didSet { d.set(heightPlain, forKey: "p.heightPlain"); onScreensChange?() } }
  @ObservationIgnored var onWindowsChange: (() -> Void)?

  /// Interface language: "en" (default) or "ru".
  var language: String {
    didSet {
      d.set(language, forKey: "p.language")
      Lang.current.withLock { [language] in $0 = language }
      onLanguageChange?()
    }
  }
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

  // After copying (hints, Figma flow 18)
  /// «Подсказку или «Скопировано»» / «Только подсказки» / «Ничего»: what the island shows after ⌘C.
  var afterCopy: String { didSet { d.set(afterCopy, forKey: "p.afterCopy") } }
  /// The same ⌘C again while the hint shows accepts it.
  var hintRepeat: Bool { didSet { d.set(hintRepeat, forKey: "p.hintRepeat") } }
  var hintSeconds: Int { didSet { d.set(hintSeconds, forKey: "p.hintSeconds") } }
  /// Hint kinds turned off (CopyHint.Kind raw values).
  var hintsOff: [String] { didSet { d.set(hintsOff, forKey: "p.hintsOff") } }
  /// Main currency for money hints; empty = the currency of the Mac's region.
  var hintCurrency: String { didSet { d.set(hintCurrency, forKey: "p.hintCurrency") } }
  /// «» = by region, «Метрические», «Американские».
  var hintUnits: String { didSet { d.set(hintUnits, forKey: "p.hintUnits") } }
  /// «Только предлагать» / «Чистить сразу».
  var hintLinks: String { didSet { d.set(hintLinks, forKey: "p.hintLinks") } }

  // Music
  var browserTabs: Bool { didSet { d.set(browserTabs, forKey: "p.diaTabs") } }
  var liveEq: Bool {
    didSet {
      d.set(liveEq, forKey: "p.liveEq")
      AudioLevels.shared.setActive(NowPlaying.shared.playing)
    }
  }
  /// Lyrics under the title (LRCLIB).
  var lyrics: Bool { didSet { d.set(lyrics, forKey: "p.lyrics"); Lyrics.shared.sync(NowPlaying.shared) } }

  var onboarded: Bool { didSet { d.set(onboarded, forKey: "p.onboarded") } }

  // Banners: each event in the notch can be turned off on its own (Alex, Dec 21).
  enum Banner: String, CaseIterable, Identifiable {
    case volume, brightness, keyboard, layout, caps, charging, airpods, airdrop, focus, microphone, limits
    var id: String { rawValue }
  }
  private(set) var bannersOff: Set<String> { didSet { d.set(Array(bannersOff).sorted(), forKey: "p.bannersOff") } }
  func banner(_ b: Banner) -> Bool { !bannersOff.contains(b.rawValue) }
  func setBanner(_ b: Banner, _ on: Bool) { if on { bannersOff.remove(b.rawValue) } else { bannersOff.insert(b.rawValue) } }

  // Calendar
  /// Event calendars not shown in the island (EKCalendar identifiers).
  var calendarsHidden: Set<String> { didSet { d.set(Array(calendarsHidden).sorted(), forKey: "p.calHidden"); CalendarStore.shared.refresh() } }
  var reminders: Bool { didSet { d.set(reminders, forKey: "p.reminders"); CalendarStore.shared.refreshReminders() } }
  /// First day of the week, Calendar.firstWeekday: 2 Monday, 1 Sunday, 0 as in the system.
  var weekStart: Int { didSet { d.set(weekStart, forKey: "p.weekStart"); CalendarStore.shared.refresh() } }

  // Timer
  /// Minutes the empty timer dial starts at.
  var timerMinutes: Int { didSet { d.set(timerMinutes, forKey: "p.timerMinutes"); if !TimerStore.shared.active { TimerStore.shared.dialMin = timerMinutes } } }
  /// System sound at the end, "" for none.
  var timerSound: String { didSet { d.set(timerSound, forKey: "p.timerSound") } }
  /// Sleep timer: also put the Mac to sleep after pausing the music.
  var sleepMac: Bool { didSet { d.set(sleepMac, forKey: "p.sleepMac") } }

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
    compactPause = b("p.compactPause", true)
    compactSource = b("p.compactSource", false)
    compactVolume = b("p.compactVolume", false)
    compactSwipe = b("p.compactSwipe", true)
    mirrorPrivacy = b("p.mirrorPrivacy", false)
    presentationMode = b("p.presentationMode", false)
    hoverOpen = b("p.hoverOpen", true)
    hoverDelay = d.object(forKey: "p.hoverDelay") as? Int ?? 150
    language = d.string(forKey: "p.language") ?? Lang.systemDefault
    reduceMotion = d.string(forKey: "p.reduceMotion") ?? "Как в системе"
    noNotchScreens = d.string(forKey: "p.noNotch") ?? "Рисовать нотч 185×32"
    openTab = d.string(forKey: "p.openTab") ?? "Последнюю"
    hideFromCapture = b("p.hideCapture", false)
    lockScreen = b("p.lockScreen", true)
    hideInFullScreen = b("p.hideFullScreen", true)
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
    // The old shelf "copying" picker had no "nothing"; every old choice maps to the default.
    afterCopy = d.string(forKey: "p.afterCopy") ?? "Подсказку или «Скопировано»"
    hintRepeat = b("p.hintRepeat", true)
    hintSeconds = d.object(forKey: "p.hintSeconds") as? Int ?? 3
    hintsOff = d.stringArray(forKey: "p.hintsOff") ?? []
    hintCurrency = d.string(forKey: "p.hintCurrency") ?? ""
    hintUnits = d.string(forKey: "p.hintUnits") ?? ""
    hintLinks = d.string(forKey: "p.hintLinks") ?? "Только предлагать"
    browserTabs = b("p.diaTabs", false)
    liveEq = b("p.liveEq", true)
    lyrics = b("p.lyrics", true)
    onboarded = b("p.onboarded", false)
    bannersOff = Set(d.stringArray(forKey: "p.bannersOff") ?? [])
    calendarsHidden = Set(d.stringArray(forKey: "p.calHidden") ?? [])
    reminders = b("p.reminders", true)
    weekStart = d.object(forKey: "p.weekStart") as? Int ?? 2
    timerMinutes = d.object(forKey: "p.timerMinutes") as? Int ?? 30
    timerSound = d.string(forKey: "p.timerSound") ?? "Glass"
    sleepMac = b("p.sleepMac", true)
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

/// Every macOS permission Komori uses: what's granted, what was never asked, what was refused, and how to ask.
/// The rule (Alex, 20.12): nothing is asked at launch. A system prompt appears only after its onboarding step
/// or after a press in the feature that needs it; once macOS stops showing the prompt, the same button opens
/// the right page of System Settings.
@Observable
final class Permissions: NSObject, CBCentralManagerDelegate {
  static let shared = Permissions()
  enum State { case granted, notAsked, denied }
  enum Kind: Int, CaseIterable, Identifiable {
    // Keep raw values stable for previously stored permission decisions.
    case accessibility, bluetooth, folders, screen, calendar, audio, camera, browser, spotify, music, sleep
    var target: String? {
      switch self {
      case .browser: MediaBrowser.preferred?.id
      case .spotify: "com.spotify.client"
      case .music: "com.apple.Music"
      case .sleep: "com.apple.systemevents"
      default: nil
      }
    }
    static let onboarding = allCases.filter { kind in
      if kind == .browser { return MediaBrowser.preferred != nil }
      guard let id = kind.target else { return true }
      return NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) != nil
    }
    static func step(_ index: Int) -> Kind? {
      onboarding.indices.contains(index) ? onboarding[index] : nil
    }
    static var count: Int { onboarding.count }
    var id: Int { rawValue }
    var title: String {
      switch self {
      case .accessibility: L("Универсальный доступ")
      case .bluetooth: "Bluetooth"
      case .folders: L("Загрузки и Рабочий стол")
      case .screen: L("Запись экрана")
      case .calendar: L("Календари и напоминания")
      case .audio: L("Звук системы")
      case .camera: L("Камера")
      case .browser: L("Браузер")
      case .spotify: "Spotify"
      case .music: "Apple Music"
      case .sleep: L("Таймер сна")
      }
    }
    var note: String {
      switch self {
      case .accessibility: L("клавиши Mac и управление видео в браузере")
      case .bluetooth: L("заряд AirPods, переключение звука")
      case .folders: L("экспорт и скриншоты на полку")
      case .screen: L("лупа пипетки")
      case .calendar: L("события и напоминания дня в календаре")
      case .audio: L("живой эквалайзер в такт музыке")
      case .camera: L("превью перед звонком")
      case .browser: L("вкладки YouTube и Twitch")
      case .spotify, .music: L("управление воспроизведением")
      case .sleep: L("переход Mac в режим сна")
      }
    }
    var short: String {
      switch self {
      case .accessibility: L("Клавиши")
      case .bluetooth: "AirPods"
      case .folders: L("Папки")
      case .screen: L("Экран")
      case .calendar: L("Календарь")
      case .audio: L("Звук")
      case .camera: L("Камера")
      case .browser, .spotify, .music: title
      case .sleep: L("Сон Mac")
      }
    }
    var icon: String {
      switch self {
      case .accessibility: "accessibility-bold"
      case .bluetooth: "bluetooth-bold"
      case .folders: "folder-open-bold"
      case .screen: "record-circle-bold"
      case .calendar: "calendar-bold"
      case .audio: "soundwave-linear"
      case .camera: "videocamera-linear"
      case .browser, .spotify, .music: "music-note-bold"
      case .sleep: "monitor-linear"
      }
    }
    var symbol: String {
      switch self {
      case .accessibility: "accessibility"
      case .bluetooth: "dot.radiowaves.left.and.right"
      case .folders: "folder.fill"
      case .screen: "record.circle"
      case .calendar: "calendar"
      case .audio: "waveform"
      case .camera: "video.fill"
      case .browser: "globe"
      case .spotify, .music: "music.note"
      case .sleep: "moon.fill"
      }
    }
    var tint: Color {
      switch self {
      case .accessibility, .bluetooth: DS.Palette.blue
      case .folders: DS.Palette.blue
      case .screen, .audio: DS.Palette.purple
      case .calendar: DS.Palette.red
      case .camera: DS.Palette.green
      case .browser, .sleep: DS.Palette.blue
      case .spotify: DS.Palette.green
      case .music: DS.Palette.red
      }
    }
    var pane: PrivacyPane {
      switch self {
      case .accessibility: .accessibility
      case .bluetooth: .bluetooth
      case .folders: .folders
      case .screen: .screen
      case .audio: .audio
      case .calendar: .calendar(eventsGranted: EKEventStore.authorizationStatus(for: .event) == .fullAccess)
      case .camera: .camera
      case .browser, .spotify, .music, .sleep: .automation
      }
    }
  }

  /// Called right before a macOS prompt appears. Prompts come up under the notch, so the island gets out of the way.
  @ObservationIgnored var willPrompt: (() -> Void)?
  private(set) var states: [Kind: State] = [:]
  /// Kept for the views that only need yes or no.
  var granted: [Kind: Bool] { states.mapValues { $0 == .granted } }
  @ObservationIgnored private var bt: CBCentralManager?
  /// Ignore a late reply after the system settings fallback has taken over.
  @ObservationIgnored private var screenRequest: UUID?
  @ObservationIgnored private var timer: Timer?
  @ObservationIgnored private let queue = DispatchQueue(label: "komori.permissions", qos: .userInitiated, attributes: .concurrent)
  @ObservationIgnored private var probes: [String: UUID] = [:]

  override init() {
    super.init()
    for k in Kind.allCases { states[k] = quick(k) }
  }

  /// People who went through the old first launch were already asked for everything at startup:
  /// without this, the shelf would stop watching folders and the equalizer would stop listening after the update.
  /// Runs once, before the first "was it asked" answer, whoever needs it first.
  private static let migrated: Void = {
    let d = UserDefaults.standard
    guard d.object(forKey: "perm.migrated") == nil else { return }
    d.set(true, forKey: "perm.migrated")
    if d.bool(forKey: "p.onboarded") { Kind.allCases.forEach { d.set(true, forKey: "perm.asked.\($0.rawValue)") } }
  }()

  // MARK: What macOS says

  private static func askedKey(_ k: Kind) -> String { "perm.asked.\(k.rawValue)" }
  /// We have shown the system prompt for this one (or sent the user to System Settings) at least once.
  static func asked(_ k: Kind) -> Bool { _ = migrated; return UserDefaults.standard.bool(forKey: askedKey(k)) }
  private static func markAsked(_ k: Kind) { UserDefaults.standard.set(true, forKey: askedKey(k)) }

  /// The private TCC check answers without showing a prompt: 0 granted, 1 denied, 2 never asked.
  /// System audio has no public way to ask "is it allowed"; screen recording's public call can stall inside SkyLight.
  private static let tcc: UnsafeMutableRawPointer? = dlopen("/System/Library/PrivateFrameworks/TCC.framework/Versions/A/TCC", RTLD_NOW)
  private static func preflight(_ service: String) -> State? {
    typealias Fn = @convention(c) (CFString, CFDictionary?) -> Int
    guard let tcc, let sym = dlsym(tcc, "TCCAccessPreflight") else { return nil }
    switch unsafeBitCast(sym, to: Fn.self)(service as CFString, nil) {
    case 0: return .granted
    case 1: return .denied
    default: return .notAsked
    }
  }

  /// May the equalizer open its audio tap without making a system prompt appear out of nowhere?
  static var audioSettled: Bool { asked(.audio) || (preflight("kTCCServiceAudioCapture") ?? .notAsked) != .notAsked }
  /// May the shelf read Downloads and the screenshot folder without making a prompt appear?
  static var foldersSettled: Bool { asked(.folders) }

  /// States that are cheap and safe to read on the main thread. Folders and screen recording are read in the background.
  private func quick(_ k: Kind) -> State {
    switch k {
    case .accessibility: return AXIsProcessTrusted() ? .granted : Self.asked(k) ? .denied : .notAsked
    case .bluetooth:
      switch CBManager.authorization {
      case .allowedAlways: return .granted
      case .notDetermined: return .notAsked
      default: return .denied
      }
    case .calendar:
      let a = EKEventStore.authorizationStatus(for: .event), b = EKEventStore.authorizationStatus(for: .reminder)
      if a == .fullAccess && b == .fullAccess { return .granted }
      return a == .notDetermined || (a == .fullAccess && b == .notDetermined) ? .notAsked : .denied
    case .camera:
      switch AVCaptureDevice.authorizationStatus(for: .video) {
      case .authorized: return .granted
      case .notDetermined: return .notAsked
      default: return .denied
      }
    case .audio:
      // macOS answers this one exactly, so no need for our own "was it asked" note.
      if let s = Self.preflight("kTCCServiceAudioCapture") { return s }
      return Self.asked(k) ? .granted : .notAsked
    case .folders, .screen, .browser, .spotify, .music, .sleep: return states[k] ?? .notAsked
    }
  }

  /// Folders: reading one is what makes macOS ask, so before the first request we don't touch them at all.
  private func slow(_ k: Kind) -> State {
    switch k {
    case .folders:
      guard Self.asked(k) else { return .notAsked }
      let fm = FileManager.default
      let ok = [FileManager.SearchPathDirectory.downloadsDirectory, .desktopDirectory].allSatisfy {
        (try? fm.contentsOfDirectory(atPath: fm.urls(for: $0, in: .userDomainMask)[0].path)) != nil
      }
      return ok ? .granted : .denied
    case .screen:
      if let s = Self.preflight("kTCCServiceScreenCapture"), s != .notAsked { return s }
      if CGPreflightScreenCaptureAccess() { return .granted }
      return Self.asked(k) ? .denied : .notAsked
    default: return quick(k)
    }
  }

  // Apple Events permissions are per target. Never launch an app during preflight.
  static func automation(_ id: String, prompt: Bool) -> State? {
    guard !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty else { return nil }
    let target = NSAppleEventDescriptor(bundleIdentifier: id)
    switch AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, prompt) {
    case noErr: return .granted
    case OSStatus(errAEEventNotPermitted): return .denied
    case OSStatus(errAEEventWouldRequireUserConsent): return .notAsked
    default: return nil
    }
  }

  private(set) var browserStates: [MediaBrowser: State] = [:]
  private var requesting: Set<String> = []

  func isRequesting(_ k: Kind, browser: MediaBrowser? = nil) -> Bool {
    guard let id = browser?.id ?? k.target else { return false }
    return requesting.contains(id)
  }

  func requestBrowser(_ browser: MediaBrowser) {
    if browserStates[browser] == .denied { openSettings(.browser); return }
    guard !requesting.contains(browser.id) else { openSettings(.browser); return }
    Self.markAsked(.browser)
    willPrompt?()
    requestAutomation(.browser, browser: browser)
  }

  private func requestAutomation(_ k: Kind, browser: MediaBrowser? = nil) {
    guard let id = browser?.id ?? k.target,
          let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id),
          requesting.insert(id).inserted else { openSettings(k); return }
    probes[id] = nil
    let target = MediaBrowser(rawValue: id)
    let config = NSWorkspace.OpenConfiguration()
    config.activates = false
    NSWorkspace.shared.openApplication(at: url, configuration: config) { app, _ in
      DispatchQueue.global(qos: .userInitiated).async {
        let answer = app == nil ? nil : Self.automation(id, prompt: true)
        DispatchQueue.main.async {
          self.requesting.remove(id)
          if let target { self.browserStates[target] = answer ?? .denied }
          if id == k.target { self.states[k] = answer ?? .denied }
          self.refresh()
        }
      }
    }
  }

  // Apple Events can block indefinitely for a single target. Publish each result
  // independently, with at most one outstanding poll per target. A user request
  // invalidates an earlier poll so it cannot overwrite the answer to the prompt.
  func probe(_ key: String, read: @escaping () -> State?, publish: @escaping (State) -> Void) {
    guard probes[key] == nil, !requesting.contains(key) else { return }
    let token = UUID()
    probes[key] = token
    queue.async {
      let result = read()
      DispatchQueue.main.async {
        guard self.probes[key] == token else { return }
        self.probes[key] = nil
        if let result { publish(result) }
      }
    }
  }

  func refresh() {
    for k in Kind.allCases where k != .folders && k != .screen {
      let s = quick(k)
      if states[k] != s { states[k] = s }
    }
    for k in [Kind.folders, .screen] {
      if k == .screen && screenRequest != nil { continue }
      probe(Self.askedKey(k), read: { self.slow(k) }) { state in
        if self.states[k] != state { self.states[k] = state }
      }
    }
    for browser in MediaBrowser.installed {
      probe(browser.id, read: { Self.automation(browser.id, prompt: false) }) { state in
        if self.browserStates[browser] != state { self.browserStates[browser] = state }
        if browser == MediaBrowser.preferred && self.states[.browser] != state { self.states[.browser] = state }
      }
    }
    for k in Kind.onboarding where k != .browser {
      guard let id = k.target else { continue }
      probe(id, read: { Self.automation(id, prompt: false) }) { state in
        if self.states[k] != state { self.states[k] = state }
      }
    }
  }

  func state(_ k: Kind) -> State { states[k] ?? .notAsked }

  func onboardState(_ k: Kind) -> State { state(k) }

  /// For the debug command `perms`: what we think and what macOS says, side by side.
  func dump() {
    queue.async { [self] in
      let line = Kind.allCases.map { "\($0) \(slow($0))\(Self.asked($0) ? " (asked)" : "")" }.joined(separator: ", ")
      let raw = "tcc screen \(String(describing: Self.preflight("kTCCServiceScreenCapture"))), CG screen \(CGPreflightScreenCaptureAccess()), tcc audio \(String(describing: Self.preflight("kTCCServiceAudioCapture"))), bluetooth \(CBManager.authorization.rawValue), events \(EKEventStore.authorizationStatus(for: .event).rawValue), reminders \(EKEventStore.authorizationStatus(for: .reminder).rawValue), camera \(AVCaptureDevice.authorizationStatus(for: .video).rawValue), ax \(AXIsProcessTrusted())"
      komoriLog("permissions: \(line)")
      komoriLog("permissions raw: \(raw)")
    }
  }

  /// While first launch or settings are open, check once a second whether access was granted.
  func watch(_ on: Bool) {
    timer?.invalidate(); timer = nil
    refresh()
    guard on else { return }
    timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.refresh() }
  }

  // MARK: Asking

  /// The one way to ask, from onboarding, settings and the features themselves:
  /// the system prompt while macOS still shows it, otherwise System Settings on the right page.
  func request(_ k: Kind) {
    var st = quick(k) == .granted ? State.granted : state(k)
    // An earlier prompt may have been answered while the first poll is still pending.
    if st == .notAsked && (k == .folders || k == .screen) && Self.asked(k) { st = .denied }
    komoriLog("permissions: \(k) is \(st), \(st == .notAsked ? "asking" : st == .denied ? "opening System Settings" : "nothing to do")")
    switch st {
    case .granted: break
    case .denied:
      openSettings(k)
    case .notAsked:
      probes[Self.askedKey(k)] = nil
      Self.markAsked(k)
      willPrompt?()
      switch k {
      case .accessibility:
        AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
      case .bluetooth:
        bt = CBCentralManager(delegate: self, queue: .main)
      case .folders:
        // The first read of each folder shows the macOS prompt and waits for the answer, so not on the main thread.
        queue.async {
          let fm = FileManager.default
          _ = try? fm.contentsOfDirectory(atPath: fm.urls(for: .downloadsDirectory, in: .userDomainMask)[0].path)
          _ = try? fm.contentsOfDirectory(atPath: fm.urls(for: .desktopDirectory, in: .userDomainMask)[0].path)
          DispatchQueue.main.async { ShelfStore.shared.startWatching(); self.refresh() }
        }
      case .screen:
        registerScreen()
      case .browser, .spotify, .music, .sleep:
        requestAutomation(k)
      case .audio:
        askAudio {}
      case .calendar:
        // Two system prompts in a row: calendars, then reminders.
        // Refused calendars: don't follow up with a second prompt.
        let ek = EKEventStore()
        let done = { DispatchQueue.main.async { self.refresh(); CalendarStore.shared.recheck(); CalendarStore.shared.refresh() } }
        ek.requestFullAccessToEvents { ok, _ in
          guard ok else { done(); return }
          ek.requestFullAccessToReminders { _, _ in done() }
        }
      case .camera:
        AVCaptureDevice.requestAccess(for: .video) { _ in DispatchQueue.main.async { self.refresh() } }
      }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.refresh() }
  }

  /// The system-audio prompt; `then` runs on the main thread once it's answered.
  private func askAudio(then: @escaping () -> Void) {
    typealias Fn = @convention(c) (CFString, CFDictionary?, @escaping @convention(block) (Bool) -> Void) -> Void
    let done: @convention(block) (Bool) -> Void = { ok in
      DispatchQueue.main.async {
        komoriLog("permissions: system audio answered \(ok)")
        self.refresh(); AudioLevels.shared.setActive(NowPlaying.shared.playing); then()
      }
    }
    if let tcc = Self.tcc, let sym = dlsym(tcc, "TCCAccessRequest") {
      unsafeBitCast(sym, to: Fn.self)("kTCCServiceAudioCapture" as CFString, nil, done)
    } else {
      // No private call: opening the tap makes macOS ask.
      AudioLevels.shared.setActive(NowPlaying.shared.playing)
      then()
    }
  }

  /// For the debug command `perm screen`.
  func debugRegisterScreen() { registerScreen() }

  /// Asking for screen recording puts Komori into the list in System Settings (and shows the macOS alert the first time).
  /// On its own thread: this call has been seen to wait on the system forever, and must not hold up anything else.
  private func registerScreen() {
    guard screenRequest == nil else { return }
    let token = UUID()
    screenRequest = token
    DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
      guard self.screenRequest == token else { return }
      self.screenRequest = nil
      self.refresh()
      if self.state(.screen) != .granted { Self.openPrivacy(.screen) }
    }
    Thread.detachNewThread {
      komoriLog("permissions: asking macOS for screen recording")
      let ok = CGRequestScreenCaptureAccess()
      komoriLog("permissions: screen recording request returned \(ok)")
      DispatchQueue.main.async {
        guard self.screenRequest == token else { return }
        self.screenRequest = nil
        self.states[.screen] = ok ? .granted : .denied
        self.refresh()
      }
    }
  }

  // Navigation must not wait for a permission probe or issue a second request.
  func openSettings(_ k: Kind) {
    if k == .screen { screenRequest = nil }
    willPrompt?()
    Self.openPrivacy(k.pane)
  }

  static func openPrivacy(_ pane: PrivacyPane, attempt: Int = 0) {
    let links = pane.links
    guard links.indices.contains(attempt) else {
      komoriLog("permissions: failed to open \(pane.rawValue)")
      let alert = NSAlert()
      alert.messageText = L("Не удалось открыть Системные настройки")
      alert.informativeText = L("Открой Системные настройки → Конфиденциальность и безопасность.")
      alert.runModal()
      return
    }
    let config = NSWorkspace.OpenConfiguration()
    config.activates = true
    NSWorkspace.shared.open(links[attempt], configuration: config) { app, error in
      DispatchQueue.main.async {
        guard let app, error == nil else {
          openPrivacy(pane, attempt: attempt + 1)
          return
        }
        app.activate(options: [])
        komoriLog("permissions: opened \(pane.rawValue) attempt=\(attempt)")
      }
    }
  }

  /// Komori in Finder, selected: for dragging it into a list in System Settings by hand (or adding it with "+").
  static func revealApp() { NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL]) }

  func centralManagerDidUpdateState(_ central: CBCentralManager) { refresh() }
}
