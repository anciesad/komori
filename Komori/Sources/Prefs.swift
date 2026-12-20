import AppKit
import AVFoundation
import CoreBluetooth
import EventKit
import ServiceManagement
import SwiftUI

/// Настройки (Figma, раздел 10). Хранятся в UserDefaults, читаются там, где поведение.
@Observable
final class Prefs {
  static let shared = Prefs()
  private let d = UserDefaults.standard

  private func b(_ k: String, _ def: Bool) -> Bool { d.object(forKey: k) as? Bool ?? def }

  // Основные
  var hoverOpen: Bool { didSet { d.set(hoverOpen, forKey: "p.hoverOpen") } }
  var hoverDelay: Int { didSet { d.set(hoverDelay, forKey: "p.hoverDelay"); T.hoverOpen = Double(hoverDelay) } }
  /// «Как в системе» / «Всегда» / «Никогда».
  var reduceMotion: String { didSet { d.set(reduceMotion, forKey: "p.reduceMotion"); applyMotion() } }
  /// Экран без выреза: «Рисовать нотч 185×32» / «Не показывать».
  var noNotchScreens: String { didSet { d.set(noNotchScreens, forKey: "p.noNotch"); onScreensChange?() } }
  var openTab: String { didSet { d.set(openTab, forKey: "p.openTab") } }
  /// Не показывать остров на скриншотах и записи экрана (по умолчанию выключено, как у других утилит нотча).
  var hideFromCapture: Bool { didSet { d.set(hideFromCapture, forKey: "p.hideCapture"); onWindowsChange?() } }
  /// Остров поверх экрана блокировки.
  var lockScreen: Bool { didSet { d.set(lockScreen, forKey: "p.lockScreen"); onWindowsChange?() } }
  /// Высота острова: на экране с вырезом 0 — «как вырез», на экране без выреза — от 24 до 40, по умолчанию 32.
  var heightNotch: Int { didSet { d.set(heightNotch, forKey: "p.heightNotch"); onScreensChange?() } }
  var heightPlain: Int { didSet { d.set(heightPlain, forKey: "p.heightPlain"); onScreensChange?() } }
  @ObservationIgnored var onWindowsChange: (() -> Void)?

  /// Язык интерфейса: "en" (по умолчанию) или "ru".
  var language: String { didSet { d.set(language, forKey: "p.language"); onLanguageChange?() } }
  @ObservationIgnored var onLanguageChange: (() -> Void)?

  // Полка
  var catchFigma: Bool { didSet { d.set(catchFigma, forKey: "p.catchFigma") } }
  /// Читать ли лимиты агента (Alex, 18.12): по умолчанию всё включено.
  var limitsClaude: Bool { didSet { d.set(limitsClaude, forKey: "p.limits.claude"); LimitsStore.shared.refresh() } }
  var limitsChatGPT: Bool { didSet { d.set(limitsChatGPT, forKey: "p.limits.chatgpt"); LimitsStore.shared.refresh() } }
  var catchDownloads: Bool { didSet { d.set(catchDownloads, forKey: "p.catchDownloads") } }
  var catchScreens: Bool { didSet { d.set(catchScreens, forKey: "p.catchScreens") } }
  var catchClipboard: Bool { didSet { d.set(catchClipboard, forKey: "p.catchClipboard") } }
  /// Копии с iPhone (общий буфер) — на полку с пометкой и компактом. По умолчанию включено (Alex, 18.12).
  var iphoneClipboard: Bool { didSet { d.set(iphoneClipboard, forKey: "p.iphoneClipboard") } }
  /// Часы хранения: 1, 24, 168.
  var keepHours: Int { didSet { d.set(keepHours, forKey: "p.keepHours") } }
  /// «Только для файлов» / «Всегда» / «Никогда».
  /// Файлы (скриншоты, Figma, Загрузки, перетащенное): полный баннер или только компакт.
  var arrivalBanner: String { didSet { d.set(arrivalBanner, forKey: "p.banner") } }
  /// Копирование в буфер и пипетка (Alex, 17.12): по умолчанию только компакт.
  var copyBanner: String { didSet { d.set(copyBanner, forKey: "p.copyBanner") } }
  var aiNames: Bool { didSet { d.set(aiNames, forKey: "p.aiNames") } }

  // Музыка
  var liveEq: Bool { didSet { d.set(liveEq, forKey: "p.liveEq") } }
  /// Текст песни под названием (LRCLIB).
  var lyrics: Bool { didSet { d.set(lyrics, forKey: "p.lyrics"); Lyrics.shared.sync(NowPlaying.shared) } }

  var onboarded: Bool { didSet { d.set(onboarded, forKey: "p.onboarded") } }

  @ObservationIgnored var onScreensChange: (() -> Void)?

  var launchAtLogin: Bool {
    get { SMAppService.mainApp.status == .enabled }
    set {
      do { if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
      catch { komoriLog("вход в систему: \(error.localizedDescription)") }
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
    // Раньше тут при каждом запуске снова ставился «Полный баннер», и выбор «Только компакт» терялся (Alex, 17.12).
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

/// Четыре доступа из первого запуска и настроек: что выдано и куда идти за остальным.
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

  /// Пока открыт первый запуск или настройки — раз в секунду смотрим, не выдали ли доступ.
  func watch(_ on: Bool) {
    timer?.invalidate(); timer = nil
    refresh()
    guard on else { return }
    timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.refresh() }
  }

  /// Запросить: системный диалог там, где он есть, иначе — Настройки на нужной странице.
  func request(_ k: Kind) {
    switch k {
    case .accessibility:
      let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
      if !AXIsProcessTrustedWithOptions(opts) { NSWorkspace.shared.open(k.settingsURL) }
    case .bluetooth:
      if CBManager.authorization == .notDetermined { bt = CBCentralManager(delegate: self, queue: .main) }
      else { NSWorkspace.shared.open(k.settingsURL) }
    case .folders:
      // Первое чтение папки само вызывает вопрос macOS — два раза, про Загрузки и про Рабочий стол.
      let fm = FileManager.default
      _ = try? fm.contentsOfDirectory(atPath: fm.urls(for: .downloadsDirectory, in: .userDomainMask)[0].path)
      _ = try? fm.contentsOfDirectory(atPath: fm.urls(for: .desktopDirectory, in: .userDomainMask)[0].path)
    case .screen:
      if !CGRequestScreenCaptureAccess() { NSWorkspace.shared.open(k.settingsURL) }
    case .calendar:
      // Два системных вопроса подряд: календари, потом напоминания. Уже запрещённое — открываем Настройки.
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
