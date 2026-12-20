import AppKit
import Observation
import SwiftUI

enum Page: Int, CaseIterable {
  case music, shelf, devices, timer, calendar
  /// Лимиты нейросетей — в правом спутнике (Figma, флоу 12, 18.12).
  case limits
  /// Созвон — вторая вкладка правого спутника (Figma, флоу 13, 18.12).
  case call
  /// Перевод выделенного (Флоу 14): открывается хоткеем ⌃⌥T, без спутников.
  case translate
  /// Вкладка «Перевод» с полем ввода — правый спутник, под «Лимитами» (Флоу 14, A, 18.12).
  case translator
  /// Виджеты — первая вкладка правого спутника (Figma, флоу 15, 20.12). В конце списка: номера старых вкладок не сдвигаются.
  case widgets

  /// Вкладки острова — снизу, как в iOS (Figma, 17.12): Музыка · Полка · Таймер · Календарь.
  /// «Зарядку» убрали (решение Alex, 16.12), баннеры подключения зарядки и AirPods остаются.
  static let tabs: [Page] = [.music, .shelf, .timer, .calendar]

  var title: String {
    switch self {
    case .music: L("Плеер")
    case .shelf: L("Полка")
    case .devices: L("Зарядка")
    case .timer: L("Таймер")
    case .calendar: L("Календарь")
    case .limits: L("Лимиты")
    case .call: L("Созвон")
    case .translate, .translator: L("Перевод")
    case .widgets: L("Виджеты")
    }
  }

  var icon: String {
    switch self {
    case .music: "music-note"
    case .shelf: "inbox"
    case .devices: "bolt"
    case .timer: "stopwatch"
    case .calendar: "calendar"
    case .limits: "stars"
    case .call: "videocamera-record"
    case .translate, .translator: "translate"
    case .widgets: "widget-2"
    }
  }
}

enum HudKind { case volume, brightness, keyboard }

struct HudState: Equatable {
  var kind: HudKind
  var value: Double
  var muted = false
}

/// Событие устройства: сначала баннер 1900 мс, потом compact до 4200 мс.
struct DeviceEvent: Equatable {
  enum Kind: Equatable {
    case charging, unplugged, airpods
    /// AirDrop отправлен (Figma, флоу 11): ✓ и значок AirDrop.
    case airdrop
  }
  var kind: Kind
  var id = UUID()
  var start = Date()
}

/// Прилёт на полку: баннер 2200 мс, потом compact до 4200 мс.
struct LimitResetEvent: Equatable {
  var agent: LimitAgent
  var window: LimitWindow
  var id = UUID()
  var start = Date()
}

struct ShelfEvent: Equatable {
  var itemID: UUID
  /// Сколько пришло разом (перетащили пачку) — показываем веер и счётчик, а не один файл.
  var count = 1
  var id = UUID()
  var start = Date()
}

/// Что несут к нотчу, пока кнопка мыши зажата.
struct DropState: Equatable {
  var over = false
  var kind: ShelfItem.Kind
  var detail: String
  var url: URL?
  var count: Int
  /// До трёх файлов для веера (Figma «Приём · несколько · A»).
  var urls: [URL] = []
  /// Все ли — картинки (для «3 картинки» / «3 файла»).
  var allImages = false
  /// Курсор над карманом AirDrop справа (только для файлов).
  var airdrop = false
}

/// Всё, что влияет на размер острова. Меняется только целиком через `apply`,
/// поэтому пружина выбирается по правилу SPEC §3: peek → peek, страница → page, рост → morphOpen, иначе morphClose.
struct IslandState: Equatable {
  /// Первый запуск: шаг 0 — привет, 1…4 — разрешения, 5 — готово (Figma, раздел 08).
  var onboard: Int?
  var onboardDenied = false
  var onboardH: CGFloat = 400
  var translateH: CGFloat = 200
  var translatorH: CGFloat = 244
  /// Вкладка «Виджеты»: высота зависит от набора плиток и режима (правка, галерея, настройки).
  var widgetsH: CGFloat = 204
  /// Полоса виджетов под плеером: сколько чипов (0 — полосы нет) и высота листа под открытым чипом.
  var stripN = 0
  var stripSheet: CGFloat = 0
  var expanded = false
  var peeking = false
  var musicActive = false
  var session = false
  /// Эфир без перемотки: полосы нет, плеер ниже на её высоту.
  var live = false
  var page: Page = .music
  var routeOpen = false
  /// Лист таймера сна под плеером (Figma «Флоу 2», 17.12).
  var sleepOpen = false
  var hud: HudState?
  /// Смена раскладки (Figma, флоу 1, 18.12): compact на 1,2 с с системной иконкой и кодом языка, приоритет как у HUD.
  var layout: String?
  /// Лимит нейросети: compact «осталось мало» (id агента) и баннер «Лимит снова 100%».
  var limitLow: String?
  /// Какое-то приложение держит микрофон: compact «в созвоне».
  var call = false
  var callTick = 0
  /// Однострочный баннер: «слушает» или «Ждём снимок».
  var lineBanner: LineBannerEvent?
  /// Файл с iPhone лёг на полку.
  var photo: IPhoneResult?
  var limitReset: LimitResetEvent?
  var device: DeviceEvent?
  var deviceBanner = false
  var shelf: ShelfEvent?
  var shelfBanner = false
  var shelfCount = 0
  /// Сколько строк полки выделено (пачка): > 0 — снизу панель из трёх кнопок.
  var shelfSelected = 0
  var picker = false
  var drop: DropState?
  var trackToast = false
  /// Название держится, пока курсор над компактом.
  var toastHold = false
  /// Таймер: nil — не запущен; иначе — что показывать (идёт / пауза / готово) и правое ухо компакта.
  var timer: TimerPhase?
  /// Календарь: строк в сетке месяца и есть ли карточка ближайшего события.
  var calRows = 5
  var calCard = false
  /// Баннер подключения календаря вместо карточки события (55 вместо 52).
  var calBanner = false
  /// Число событий выбранного дня (список E1: 1 строка — 36, 2 — 74, 3+ — 112).
  var calList = 0
  /// До ближайшего события ≤ 15 мин — компакт «10 мин».
  var calSoon: String?
}

@Observable
final class IslandModel {
  enum Phase { case idle, compact, peek, expanded, banner, drop, onboarding }

  let notch: CGSize
  let hasNotch: Bool
  let np = NowPlaying.shared
  let audio = AudioOutputs.shared
  let power = PowerMonitor.shared
  let pods = AirPodsMonitor.shared

  private(set) var s = IslandState()
  var pageDir = 1
  var slidePages = false
  var eqHover = false
  var trackDir = 1
  /// Раскрыли не мышью — автозакрытие по уходу курсора взводится, только когда курсор побывал над островом.
  var openedByPointer = true
  /// Номер HUD-события: при каждом нажатии клавиши TTL продлевается.
  @ObservationIgnored var hudUntil: CFTimeInterval = 0
  @ObservationIgnored var layoutUntil: CFTimeInterval = 0
  @ObservationIgnored var limitLowUntil: CFTimeInterval = 0

  /// Осталось ≤15%: compact на 6 с, клик открывает «Лимиты».
  func showLimitLow(_ a: LimitAgent) {
    limitLowUntil = CACurrentMediaTime() + 6
    apply(T.morphOpen) { $0.limitLow = a.id; $0.peeking = false }
  }

  /// Созвон начался или кончился: compact «в созвоне» и высота вкладки «Созвон».
  func syncCall() {
    let c = CallMonitor.shared.inCall
    apply(c ? T.morphOpen : T.morphClose) { $0.call = c; $0.callTick &+= 1 }
  }

  /// Приложение начало слушать микрофон: баннер «слушает» на 2 с (не поверх compact «в созвоне»).
  func showListening(_ a: CallMonitor.App) {
    guard !s.expanded, !s.call || CallMonitor.shared.micApps.count > 1 else { return }
    apply(T.morphOpen) { $0.lineBanner = LineBannerEvent(kind: .listening(a)) }
  }

  /// Фокус включили или выключили (Флоу 14): компакт на 2 с вместо системного уведомления.
  func showFocus(_ m: FocusMonitor.Mode, on: Bool) {
    guard !s.expanded else { return }
    apply(T.morphOpen) { $0.lineBanner = LineBannerEvent(kind: .focus(name: m.name, symbol: m.symbol, tint: m.tint, on: on)) }
  }

  func startPhotoWait() {
    apply(T.morphOpen) { $0.expanded = false; $0.lineBanner = LineBannerEvent(kind: .waitingPhoto) }
  }

  /// Пришёл файл с iPhone (или съёмку отменили — nil).
  func finishPhoto(_ r: IPhoneResult?) {
    guard let r else {
      if case .waitingPhoto = s.lineBanner?.kind { apply { $0.lineBanner = nil } }
      return
    }
    store.quietArrivals = true
    store.addFile(r.url, source: .dropped)
    store.quietArrivals = false
    apply(T.morphOpen) { $0.lineBanner = nil; $0.expanded = false; $0.photo = r }
  }

  func showLimitReset(_ a: LimitAgent, _ w: LimitWindow) {
    apply(T.morphOpen) {
      guard !$0.expanded else { return }
      $0.limitReset = LimitResetEvent(agent: a, window: w)
      $0.peeking = false
    }
  }
  /// Системная иконка текущей раскладки (template), обновляется вместе с кодом.
  @ObservationIgnored var layoutIcon: NSImage?

  @ObservationIgnored var lastLayoutChange: CFTimeInterval = 0

  func showLayout(code: String, icon: NSImage?) {
    if !code.hasPrefix("caps:") { lastLayoutChange = CACurrentMediaTime() }
    // Остров открыт или курсор на нём (peek): компакт раскладки не показываем — иначе остров дёргался
    // между компактом и открытием по наведению (Alex, 18.12). Курсор и так на острове, смену видно в системе.
    guard !s.expanded, !s.peeking else { return }
    layoutUntil = CACurrentMediaTime() + 1.2
    layoutIcon = icon
    if s.layout != nil {
      // Уже на экране — повторное переключение: меняем код и перезапускаем 1,2 с, без новой анимации появления.
      withAnimation(T.spring(T.contentIn)) { s.layout = code }
    } else {
      apply { $0.layout = code; $0.peeking = false }
    }
  }
  @ObservationIgnored var toastUntil: CFTimeInterval = 0
  @ObservationIgnored private var lastTrackKey = ""
  @ObservationIgnored private var wasPlaying = false
  var trackToast: Bool { s.trackToast }

  init(notch: CGSize, hasNotch: Bool) {
    self.notch = notch
    self.hasNotch = hasNotch
  }

  // Удобный доступ для вью
  var expanded: Bool { s.expanded }
  var page: Page { s.page }
  var routeOpen: Bool { s.routeOpen }
  var session: Bool { s.session }
  var musicActive: Bool { s.musicActive }
  var hud: HudState? { s.hud }
  var device: DeviceEvent? { s.device }
  var shelfEvent: ShelfEvent? { s.shelf }
  var picker: Bool { s.picker }
  /// Цвет под лупой прямо сейчас (живой образец в компакте пипетки).
  var pickerLive: NSColor?
  var drop: DropState? { s.drop }
  let store = ShelfStore.shared
  /// Строка полки под курсором — для Space / ⌘C / Delete.
  var shelfHover: UUID?
  /// Свайп строки полки: какая строка и насколько уехала влево (≤ 0); tracking — палец ещё на трекпаде.
  var shelfSwipe: ShelfSwipe?
  /// Открыли остров с компакта/баннера «прилетело на полку» — эта строка выделена, пока не наведут на другую.
  var shelfFocus: UUID?

  /// Временная compact-активность (устройство, прилёт на полку, пипетка) — музыка уходит в круг справа.
  func hasTemp(_ st: IslandState) -> Bool {
    st.device != nil || st.shelf != nil || st.limitLow != nil || st.call || st.picker || st.timer?.compact != nil || st.calSoon != nil
  }
  var hasTemp: Bool { hasTemp(s) }

  // MARK: - Производные

  func phase(_ st: IslandState) -> Phase {
    if st.onboard != nil { return .onboarding }
    if st.hud != nil { return .banner }
    if st.layout != nil { return .compact }
    if st.drop != nil { return .drop }
    if st.expanded { return .expanded }
    if st.limitReset != nil || st.photo != nil || st.lineBanner != nil { return .banner }
    if st.device != nil && st.deviceBanner { return .banner }
    if st.shelf != nil && st.shelfBanner && st.device == nil { return .banner }
    // Пипетка: курсор после нажатия ещё над островом, но подглядывание (рост на peekDelta) здесь не нужно —
    // компакт остаётся высотой чёлки.
    if st.peeking && !st.picker { return .peek }
    if hasTemp(st) || st.musicActive { return .compact }
    return .idle
  }

  var phase: Phase { phase(s) }

  func baseSize(_ st: IslandState) -> CGSize {
    // Зарядка: справа «95%» и батарейка — уху нужно больше места, иначе её режет камера.
    // Пипетка: справа образец и HEX — ухо тоже шире.
    if let raw = st.layout {
      let code = raw.hasPrefix("caps:") ? "ABC" : raw
      let e = max(18, ceil((code as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13, weight: .semibold)]).width))
      let side = Self.ear(e)
      return CGSize(width: notch.width + 2 * side, height: notch.height)
    }
    let side = st.picker ? T.compactSide + 64
      : (st.device?.kind == .charging || st.device?.kind == .unplugged) ? Self.ear(35)
      : st.device == nil && st.shelf == nil && st.limitLow != nil ? Self.textEar("88%")
      : st.device == nil && st.shelf == nil && st.call ? Self.ear(CallCompactView.ear)
      : st.device == nil && st.shelf == nil && st.timer?.compact != nil ? Self.textEar(st.timer!.compact!)
      : st.device == nil && st.shelf == nil && st.calSoon != nil ? Self.textEar(st.calSoon!)
      : T.compactSide
    return st.musicActive || hasTemp(st) ? CGSize(width: notch.width + 2 * side, height: notch.height) : notch
  }

  var baseSize: CGSize { baseSize(s) }

  /// Адаптивная ширина compact (Figma, 17.12): ухо = отступ 5 + контент E (мин. 22) + зазор 6 до зоны камеры.
  /// Левое ухо той же ширины — остров всегда по центру. «13:12» → 287, «10 мин» → 311, батарейка → 277.
  /// Однострочный баннер (AirPods): высота 40, отступ 8, E = max(фото 24, батарейка 37) → 287 (Figma, 17.12).
  /// Баннер устройства — обычный compact высотой выреза (Alex, 18.12: «все делаем компакты»):
  /// ухо = 5 + E + 6, E = max(фото 22, батарейка 32).
  static let lineBannerE: CGFloat = 32
  static var lineBanner: CGSize { CGSize(width: T.notch.width + 2 * ear(lineBannerE), height: T.notch.height) }
  static func ear(_ e: CGFloat) -> CGFloat { T.compactInset + max(T.compactSlot, e) + 6 }
  /// E для текста справа: ширина строки + паддинги по 3.
  static func textEar(_ s: String, size: CGFloat = 13) -> CGFloat {
    ear(ceil((s as NSString).size(withAttributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: .semibold)]).width) + 6)
  }

  func size(_ st: IslandState) -> CGSize {
    switch phase(st) {
    case .idle, .compact:
      var b = baseSize(st)
      if st.trackToast && st.musicActive && !hasTemp(st) { b.height += T.trackToastH }
      return b
    case .peek:
      let b = baseSize(st)
      return CGSize(width: b.width + T.peekDelta.width, height: b.height + T.peekDelta.height)
    case .expanded: return CGSize(width: T.expandedWidth, height: pageHeight(st))
    case .banner: return st.hud != nil ? T.hud : st.limitReset != nil ? LimitResetBanner.size
      : st.photo != nil ? IPhoneResultBanner.size : st.lineBanner != nil ? st.lineBanner!.size : (st.device != nil && st.deviceBanner ? Self.lineBanner : T.shelfBannerSize)
    case .drop: return T.drop
    case .onboarding: return CGSize(width: T.expandedWidth, height: st.onboardH)
    }
  }

  var size: CGSize { size(s) }

  func pageHeight(_ st: IslandState) -> CGFloat {
    switch st.page {
    case .music:
      // Снизу панель вкладок: +48 (отступ 8 + вкладки 40), низ острова 12 — тот же.
      if !st.session { return T.emptyMusicHeight + T.tabBarH }
      return (st.routeOpen ? routeHeight : T.musicHeight + (st.sleepOpen ? SleepSheet.h : 0)) - (st.live ? Self.liveCut : 0) + T.tabBarH
        + (Self.stripShown(st) ? Self.stripH + (st.stripSheet > 0 ? 8 + st.stripSheet : 0) : 0)
    case .shelf:
      return ShelfPage.height(count: st.shelfCount, selected: st.shelfSelected)
    case .devices:
      return DevicesPage.height
    case .timer:
      return TimerPage.height(st.timer)
    case .limits:
      return LimitsPage.height(LimitsStore.shared.agents)
    case .call:
      return CallPage.height()
    case .translate:
      return st.translateH
    case .translator:
      return st.translatorH
    case .widgets:
      return st.widgetsH
    case .calendar:
      return CalendarPage.height(rows: st.calRows, card: st.calCard, banner: st.calBanner, list: st.calList)
    }
  }

  /// Полоса виджетов: чипы 32 под кнопками плеера с отступом 12 — низ острова остаётся 12.
  static let stripH: CGFloat = 44
  /// Полоса видна, пока под плеером не открыт «где играет» или таймер сна: им нужно то же место.
  static func stripShown(_ st: IslandState) -> Bool { st.session && st.stripN > 0 && !st.routeOpen && !st.sleepOpen }

  /// Высота «где играет» зависит от числа выводов: 198 + отступ 8 + громкость 36 + строки по 44 (зазор 2) + низ 12.
  /// Высота строки полосы (26) и зазора под ней (8): у эфира её нет.
  static let liveCut: CGFloat = 34

  var routeHeight: CGFloat {
    let n = CGFloat(max(1, min(4, audio.devices.count)))
    return 198 + 8 + 36 + n * 44 + (n - 1) * 2 + 12 + 2
  }

  var radius: CGFloat {
    switch phase {
    case .idle: T.rIdle
    case .compact: T.rCompact
    case .peek: T.rPeek
    case .expanded, .drop, .onboarding: T.rExpanded
    case .banner:
      // Однострочные баннеры h40 — радиус 20, как у баннера AirPods; «Ждём снимок» — обычный compact.
      if s.hud != nil { T.rHud }
      else if s.limitReset == nil && s.photo == nil, s.lineBanner != nil { T.rCompact }
      else if s.device != nil && s.deviceBanner { T.rCompact }
      else { T.rBanner }
    }
  }

  var shoulder: CGFloat {
    // Однострочные баннеры теперь compact — плечи как у compact.
    if phase == .banner, s.hud == nil, s.limitReset == nil, s.photo == nil, s.lineBanner != nil || (s.device != nil && s.deviceBanner) { return T.shoulderIdle }
    return phase == .expanded || phase == .banner || phase == .drop || phase == .onboarding ? T.shoulderExpanded : T.shoulderIdle
  }

  /// Вторая активность в круге справа: музыка, когда остров занят временной compact-активностью.
  var splitMusic: Bool {
    (phase == .compact || phase == .peek) && hasTemp && s.musicActive
  }

  /// Ключ контента: при смене ключа старый контент уходит, новый входит.
  /// Музыка в compact и в раскрытом виде — один слой: элементы перелетают.
  var contentKey: String {
    switch phase {
    case .banner:
      if s.hud != nil { return "hud" }
      if let e = s.limitReset { return "limit-banner-\(e.id.uuidString)" }
      if let r = s.photo { return "iphone-\(r.id.uuidString)" }
      if let e = s.lineBanner { return "line-\(e.id.uuidString)" }
      if s.device == nil, let e = s.shelf { return "shelf-banner-\(e.id.uuidString)" }
      return "device-banner-\(s.device?.id.uuidString ?? "")"
    case .expanded:
      switch s.page {
      case .music: return s.session ? "music" : "music-empty"
      case .timer: return "page-3"
      case .calendar: return "page-4"
      default: return "page-\(s.page.rawValue)"
      }
    case .drop: return "drop"
    case .onboarding: return "onboard"
    case .compact, .peek:
      if s.layout != nil { return "layout" }
      if s.picker { return "picker" }
      if let d = s.device { return "device-\(d.id.uuidString)" }
      if s.limitLow != nil { return "limit-low" }
      if let e = s.shelf { return "shelf-\(e.id.uuidString)" }
      if s.call { return "call" }
      if s.timer?.compact != nil { return "timer-compact" }
      if s.calSoon != nil { return "cal-compact" }
      return s.musicActive ? "music" : ""
    case .idle: return ""
    }
  }

  // MARK: - Изменение состояния

  /// Одна точка входа: пружина выбирается по росту площади, если не задана явно.
  func apply(_ spring: T.SpringTok? = nil, _ mutate: (inout IslandState) -> Void) {
    var n = s
    mutate(&n)
    guard n != s else { return }
    let a = size(s), b = size(n)
    let grow = b.width * b.height >= a.width * a.height
    withAnimation(T.spring(spring ?? (grow ? T.morphOpen : T.morphClose))) { s = n }
  }

  func holdToast(_ on: Bool) {
    guard s.toastHold != on else { return }
    if on, np.title.isEmpty { return }
    komoriLog("наведение на трек: \(on ? "показал" : "убрал") название")
    apply(on ? T.morphOpen : nil) { $0.toastHold = on; $0.trackToast = on }
  }

  func setPeek(_ on: Bool) {
    guard s.peeking != on, !s.expanded else { return }
    apply(T.peek) { $0.peeking = on }
  }

  func expand(byPointer: Bool = true, page: Page? = nil) {
    openedByPointer = byPointer
    slidePages = false
    eqHover = false
    // С компакта или баннера полки открываем полку на прилетевшем (правило 1).
    // «Последнюю» (по умолчанию, Alex 18.12): всегда вкладка, открытая перед закрытием, даже с компакта.
    // В остальных режимах компакт с активностью открывает свою вкладку.
    let pref = Prefs.shared.openTab
    let last = pref == "Последнюю"
    let arrived = page == nil && !last ? s.shelf?.itemID : nil
    shelfFocus = arrived
    let fixed: Page? = pref == "Музыку" ? .music : pref == "Полку" ? .shelf : nil
    let fallback: Page = pref == "Последнюю" ? (Self.lastPage ?? openPage()) : (fixed ?? openPage())
    let target = page ?? (last ? fallback : arrived != nil ? .shelf : (compactPage() ?? fallback))
    apply(T.morphOpen) {
      $0.page = Page.tabs.contains(target) || RightSatellite.pages.contains(target) || target == .translate ? target : .music
      $0.expanded = true
      $0.peeking = false
    }
  }

  // MARK: - Какую вкладку открыть (SPEC §«Открытие острова», решение Alex 16.12)

  /// Вкладку выбрали руками — держится ещё 30 с после закрытия, чтобы быстрое открыть-закрыть не сбивало.
  private var manualPage: Page?
  private var manualUntil: Date = .distantPast

  /// Вкладка, открытая перед последним закрытием (переживает перезапуск).
  static var lastPage: Page? {
    get { (UserDefaults.standard.object(forKey: "lastPage") as? Int).flatMap(Page.init(rawValue:)) }
    set { UserDefaults.standard.set(newValue?.rawValue, forKey: "lastPage") }
  }

  /// Вкладка активности, которая сейчас показана компактом (музыка, таймер, событие, AirPods). nil — компакта нет.
  func compactPage() -> Page? {
    guard phase == .compact || phase == .peek else { return nil }
    if s.device?.kind == .airpods { return .music }
    if s.shelf != nil { return .shelf }
    if s.timer?.compact != nil { return .timer }
    if s.calSoon != nil { return .calendar }
    if s.musicActive && s.device == nil && s.limitLow == nil && !s.call { return .music }
    return nil
  }

  func openPage() -> Page {
    let now = Date()
    // 5. Ручной выбор.
    if let m = manualPage, now < manualUntil { return m }
    // 1. Свежее событие: прилёт на полку меньше минуты назад; AirPods — к плееру (выбор вывода звука).
    if let first = store.items.first, now.timeIntervalSince(first.created) < 60 { return .shelf }
    if s.device?.kind == .airpods { return .music }
    // 2–3. Играет музыка или пауза меньше 5 минут — плеер.
    if s.session && (np.playing || now.timeIntervalSince(np.lastPlayingAt) < 300) { return .music }
    // 4. Ничего не играет: полка, если в ней что-то есть, иначе последний плеер.
    return store.items.isEmpty ? .music : .shelf
  }

  func collapse() {
    guard s.expanded || s.peeking else { return }
    if manualPage != nil { manualUntil = Date().addingTimeInterval(30) }
    if s.expanded, Page.tabs.contains(s.page) || RightSatellite.pages.contains(s.page) { Self.lastPage = s.page }
    shelfFocus = nil
    clearSelection()
    WidgetStore.shared.closeSheet()
    apply(T.morphClose) {
      $0.expanded = false
      $0.peeking = false
      $0.routeOpen = false
      $0.sleepOpen = false
    }
  }

  func setPage(_ p: Page) {
    guard s.expanded, p != s.page else { return }
    manualPage = p
    manualUntil = .distantFuture
    pageDir = p.rawValue > s.page.rawValue ? 1 : -1
    slidePages = true
    // Сначала меняем тип перехода, затем страницу (иначе уходящий слой возьмёт старый переход).
    DispatchQueue.main.async {
      self.apply(T.page) {
        $0.routeOpen = false
      $0.sleepOpen = false
        $0.page = p
      }
    }
  }

  func stepPage(_ d: Int) {
    let all = Page.tabs
    let i = all.firstIndex(of: s.page) ?? 0
    setPage(all[(i + d + all.count) % all.count])
  }

  /// Чип в полосе плеера ведёт в сам виджет (Alex, 20.12): у крипты, погоды и нагрузки — на страницу деталей,
  /// у календаря — на вкладку календаря, у остальных — к их плитке на вкладке виджетов.
  func openWidget(_ c: WidgetConfig) {
    let w = WidgetStore.shared
    holdOpen()
    switch c.kind {
    case .calendar:
      if CalendarStore.shared.access { setPage(.calendar) } else { CalendarStore.shared.allow(); CalendarFeed.shared.load() }
    case .crypto, .weather, .load:
      w.openDetail(c.id, fromPlayer: true)
      setPage(.widgets)
    default:
      w.focus(c.id)
      setPage(.widgets)
    }
  }

  /// «Назад» на вкладке виджетов; из деталей, открытых чипом плеера, — обратно в плеер.
  func widgetsBack() {
    let w = WidgetStore.shared
    let home = w.mode == .detail && w.detailFromPlayer
    holdOpen()
    w.back()
    if home { setPage(.music) }
  }

  /// Виджеты → состояние острова: высота вкладки и полоса под плеером.
  func syncWidgets() {
    let w = WidgetStore.shared
    let h = WidgetsPage.height(w)
    let strip = w.strip
    let sheet = w.stripOpen.flatMap { id in strip.first { $0.id == id } }.map { WidgetStrip.sheetHeight($0) } ?? 0
    // Остров уменьшается под курсором — не закрываемся.
    if s.expanded, (s.page == .widgets && h < s.widgetsH) || sheet < s.stripSheet || strip.count < s.stripN { holdOpen() }
    apply(T.page) {
      $0.widgetsH = h
      $0.stripN = strip.count
      $0.stripSheet = sheet
    }
  }

  func toggleSleep() {
    WidgetStore.shared.closeSheet()
    let open = !s.sleepOpen
    apply { $0.sleepOpen = open; $0.routeOpen = false }
  }

  func toggleRoute() {
    WidgetStore.shared.closeSheet()
    let open = !s.routeOpen
    if open { audio.refresh() }
    apply { $0.routeOpen = open; $0.sleepOpen = false }
  }

  /// Таймер → состояние острова (раз в тик и после нажатий).
  func syncTimer() {
    TimerStore.shared.tick()
    let t = TimerStore.shared.phase
    guard t != s.timer else { return }
    let morph = (t == nil) != (s.timer == nil) || t?.state != s.timer?.state
    apply(morph ? nil : T.page) { $0.timer = t }
  }

  private var calCheckedAt = Date.distantPast
  /// Календарь: раз в минуту перечитываем события; карточка, строки сетки и компакт «10 мин».
  func syncCalendar() {
    let c = CalendarStore.shared
    // Пока висит баннер подключения — проверяем чаще: вернулись из Настроек, и всё подтянулось.
    if Date().timeIntervalSince(c.refreshedAt) > (c.connect != nil ? 3 : 60) { c.refresh() }
    let card = true
    let rows = c.rows
    let soon = c.soon
    let banner = c.connect != nil
    let day = c.selected ?? Date()
    let list = banner ? 0 : c.events(on: day).count + c.reminders(on: day).count
    guard card != s.calCard || rows != s.calRows || soon != s.calSoon || banner != s.calBanner || list != s.calList else { return }
    apply { $0.calCard = card; $0.calRows = rows; $0.calSoon = soon; $0.calBanner = banner; $0.calList = list }
  }

  /// Синхронизация с «Сейчас играет»: появление/уход compact анимируется пружиной контейнера.
  func syncMusic() {
    // Трек сменился, пока остров в компакте: на пару секунд показываем название под нотчем.
    Lyrics.shared.sync(np)
    let key = np.title + "\u{1}" + np.artist
    // Включили музыку после паузы (хоткей, AirPods) — тоже показываем, что заиграло.
    let started = np.playing && !wasPlaying
    if np.playing != wasPlaying { AudioLevels.shared.setActive(np.playing) }
    wasPlaying = np.playing
    if key != lastTrackKey || (started && !lastTrackKey.isEmpty) {
      let first = lastTrackKey.isEmpty
      lastTrackKey = key
      if !first && !np.title.isEmpty && (np.showsCompact || np.playing) && (phase == .compact || phase == .idle) && !hasTemp {
        // Один круг бегущей строки без пауз (Alex, 16.12): закрываем, когда начало вернулось на место.
        let w = ((np.title + "  " + np.artist) as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13, weight: .semibold)]).width
        let box = notch.width + 2 * T.compactSide - 24
        let plan = Marquee<EmptyView>.oncePlan(textW: w)
        let need = w > box ? plan.duration + 0.9 : T.trackToastMs / 1000
        toastUntil = CACurrentMediaTime() + need
        apply(T.morphOpen) { $0.trackToast = true }
      }
    }
    let active = np.showsCompact
    let has = np.hasSession
    let live = np.isLive
    guard active != s.musicActive || has != s.session || live != s.live else { return }
    apply {
      $0.musicActive = active
      $0.session = has
      $0.live = live
      if !has { $0.routeOpen = false; $0.sleepOpen = false }
    }
  }

  // MARK: - HUD и устройства

  private var powerEventAt: CFTimeInterval = 0

  func showHUD(_ h: HudState) {
    // macOS сам меняет яркость, когда подключают или снимают зарядку. Это не действие человека:
    // 4 с после события зарядки HUD яркости не показываем, баннер зарядки важнее.
    if h.kind == .brightness, CACurrentMediaTime() - powerEventAt < 4 { return }
    hudUntil = CACurrentMediaTime() + T.hudHide / 1000
    if s.hud != nil {
      // Уже на экране — меняем только значение, без морфинга контейнера.
      withAnimation(T.spring(T.contentIn)) { s.hud = h }
    } else {
      apply { $0.hud = h; $0.peeking = false }
    }
  }

  func showDevice(_ kind: DeviceEvent.Kind) {
    if kind == .charging || kind == .unplugged { powerEventAt = CACurrentMediaTime() }
    apply(T.morphOpen) {
      if kind == .charging || kind == .unplugged, $0.hud?.kind == .brightness { $0.hud = nil }
      $0.device = DeviceEvent(kind: kind)
      // Зарядка — только компакт, без раскрытого баннера (решение Alex, 16.12). AirPods — с баннером.
      $0.deviceBanner = !$0.expanded && (kind == .airpods || kind == .airdrop)
      $0.peeking = false
    }
  }

  // MARK: - Полка

  func syncShelf() {
    // Удалённые строки из выделения убираем.
    let ids = Set(store.items.map(\.id))
    if !shelfSelection.isSubset(of: ids) { shelfSelection.formIntersection(ids) }
    apply { $0.shelfCount = store.items.count; $0.shelfSelected = shelfSelection.count }
  }

  // MARK: Первый запуск (Figma, раздел 08)

  func startOnboarding() {
    clearSelection()
    Permissions.shared.watch(true)
    apply(T.morphOpen) {
      $0.expanded = false
      $0.peeking = false
      $0.onboard = 0
      $0.onboardDenied = false
    }
  }

  /// Шаг вперёд; уже выданные разрешения пропускаем сами.
  func onboardNext() {
    guard var step = s.onboard else { return }
    step += 1
    let last = Permissions.Kind.count
    while (1...last).contains(step), Permissions.shared.granted[Permissions.Kind(rawValue: step - 1)!] == true { step += 1 }
    let n = step
    apply(T.contentIn) { $0.onboard = min(n, last + 1); $0.onboardDenied = false }
  }

  func onboardDenied(_ on: Bool) { apply(T.contentIn) { $0.onboardDenied = on } }

  func translatorHeight(_ h: CGFloat) {
    guard abs(h - s.translatorH) > 0.5 else { return }
    apply(T.contentIn) { $0.translatorH = h }
  }

  func translateHeight(_ h: CGFloat) {
    guard abs(h - s.translateH) > 0.5 else { return }
    apply(T.contentIn) { $0.translateH = h }
  }

  /// «Скопировать» в переводе: остров сворачивается в компакт «Скопировано» на 1,5 с.
  func translatedCopied() {
    collapse()
    apply(T.morphOpen) { $0.lineBanner = LineBannerEvent(kind: .translated) }
  }

  func onboardHeight(_ h: CGFloat) {
    guard abs(h - s.onboardH) > 0.5 else { return }
    apply(T.contentIn) { $0.onboardH = h }
  }

  func finishOnboarding() {
    Prefs.shared.onboarded = true
    Permissions.shared.watch(false)
    apply(T.morphClose) { $0.onboard = nil; $0.onboardDenied = false }
  }

  // MARK: Пачка (Figma, раздел 09)

  /// Выделенные строки полки. ⌘-клик добавляет/убирает, ⇧-клик — диапазон от последнего, Esc снимает.
  var shelfSelection: Set<UUID> = [] {
    didSet { if oldValue.count != shelfSelection.count { apply(T.contentIn) { $0.shelfSelected = shelfSelection.count } } }
  }
  var shelfAnchor: UUID?
  /// Пачку тащат наружу — выбранные строки бледнеют.
  var batchDragging = false

  var selecting: Bool { !shelfSelection.isEmpty }

  func shelfClick(_ id: UUID, cmd: Bool, shift: Bool) {
    let items = store.items
    if shift, let a = shelfAnchor, let i = items.firstIndex(where: { $0.id == a }), let j = items.firstIndex(where: { $0.id == id }) {
      shelfSelection.formUnion(items[min(i, j)...max(i, j)].map(\.id))
    } else if cmd || selecting {
      if shelfSelection.contains(id) { shelfSelection.remove(id) } else { shelfSelection.insert(id) }
      shelfAnchor = id
    } else {
      return
    }
  }

  /// Остров сжался под курсором (удалили пачку, очистили полку) — не закрываемся из-за этого.
  @ObservationIgnored var holdOpenUntil: CFTimeInterval = 0
  /// Высота, которую остров реально занял на экране (меряется из вида), и ключ принудительной перерисовки.
  @ObservationIgnored var renderedHeight: CGFloat = 0
  var redrawKey = 0
  func redraw() { withAnimation(T.spring(T.morphClose)) { redrawKey += 1 } }
  func holdOpen(_ s: Double = 1.2) { holdOpenUntil = max(holdOpenUntil, CACurrentMediaTime() + s) }

  func clearSelection() {
    guard selecting else { return }
    shelfSelection = []
    shelfAnchor = nil
  }

  var selectedItems: [ShelfItem] { store.items.filter { shelfSelection.contains($0.id) } }

  func shelfArrived(_ item: ShelfItem, count: Int = 1) {
    // Копия с iPhone (Флоу 14): свой компакт с иконкой iPhone, для ссылки — баннер «iPhone / только что».
    if item.source == .iphone {
      apply(T.morphOpen) {
        $0.shelfCount = store.items.count
        guard !$0.expanded else { return }
        if let t = item.text, let link = ShelfStore.webLink(t) {
          $0.photo = IPhoneResult(url: link, pages: 0, link: link)
        } else if let f = item.fileURL, [.image, .png, .jpg].contains(item.kind) {
          $0.lineBanner = LineBannerEvent(kind: .iphoneImage(f))
        } else {
          $0.lineBanner = LineBannerEvent(kind: .iphoneText)
        }
        $0.peeking = false
      }
      return
    }
    apply(T.morphOpen) {
      $0.shelfCount = store.items.count
      // Над раскрытой полкой новая строка просто въезжает в список.
      guard !$0.expanded else { return }
      $0.shelf = ShelfEvent(itemID: item.id, count: count)
      // Обычное копирование (⌘C) — частое и тихое: сразу компакт в одну строку, без раскрытого баннера.
      // Копирование и пипетка — свой выбор, по умолчанию только компакт (Alex, 17.12).
      // Всё, что пришло через буфер обмена (в том числе слой или картинка, скопированные в Figma), — тоже «копирование».
      let quick = [.clipboard, .eyedropper, .figma].contains(item.source)
      $0.shelfBanner = (quick ? Prefs.shared.copyBanner : Prefs.shared.arrivalBanner) == "Полный баннер"
      $0.peeking = false
    }
  }

  var shelfItem: ShelfItem? {
    guard let e = s.shelf else { return nil }
    return store.items.first { $0.id == e.itemID }
  }

  func setPicker(_ on: Bool) {
    apply {
      $0.picker = on
      if on { $0.expanded = false; $0.routeOpen = false; $0.sleepOpen = false; $0.peeking = false }
    }
  }

  func setDrop(_ d: DropState?) {
    guard d != s.drop else { return }
    if let d, s.drop != nil {
      // Над островом / мимо — только подсветка рамки, без морфинга контейнера.
      withAnimation(T.spring(T.press)) { s.drop = d }
      return
    }
    apply { $0.drop = d; $0.peeking = false }
  }

  /// Истечение TTL (вызывается из тика контроллера).
  func expireTimers() {
    let now = CACurrentMediaTime()
    if s.trackToast && ((now >= toastUntil && !s.toastHold) || s.expanded || s.peeking || hasTemp || s.hud != nil) {
      apply { $0.trackToast = false; $0.toastHold = false }
    }
    if s.hud != nil && now >= hudUntil {
      apply { $0.hud = nil }
    }
    if s.layout != nil && now >= layoutUntil {
      apply { $0.layout = nil }
    }
    if s.limitLow != nil && now >= limitLowUntil { apply { $0.limitLow = nil } }
    if let e = s.lineBanner {
      let age = Date().timeIntervalSince(e.start)
      if age > e.life { apply { $0.lineBanner = nil } }
    }
    if let r = s.photo, Date().timeIntervalSince(r.start) > 4.5 { apply { $0.photo = nil } }
    if let e = s.limitReset, Date().timeIntervalSince(e.start) > 4.2 { apply { $0.limitReset = nil } }
    if let d = s.device {
      let age = Date().timeIntervalSince(d.start) * 1000
      if s.deviceBanner && age >= T.deviceBannerMs {
        apply { $0.deviceBanner = false }
      }
      if age >= T.deviceShow {
        apply { $0.device = nil; $0.deviceBanner = false }
      }
    }
    if let e = s.shelf {
      let age = Date().timeIntervalSince(e.start) * 1000
      if s.shelfBanner && age >= T.shelfBanner {
        apply { $0.shelfBanner = false }
      }
      if age >= T.shelfShow || s.expanded {
        apply { $0.shelf = nil; $0.shelfBanner = false }
      }
    }
  }

  func next() {
    trackDir = 1
    np.next()
  }

  func prev() {
    trackDir = -1
    np.prev()
  }
}


struct ShelfSwipe: Equatable {
  var id: UUID
  var dx: CGFloat
  var tracking: Bool
  /// Открытая кнопка «Удалить» — 76 pt; дальше 150 pt — отпустил, и строка удаляется (как в Почте).
  static let reveal: CGFloat = 76
  static let deleteAt: CGFloat = 150
}
