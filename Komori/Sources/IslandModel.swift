import AppKit
import Observation
import SwiftUI
import KomoriCore

enum Page: Int, CaseIterable {
  case music, shelf, devices, timer, calendar
  /// AI limits live in the right satellite (Figma, flow 12, Dec 18).
  case limits
  /// Call is the second tab of the right satellite (Figma, flow 13, Dec 18).
  case call
  /// Translate the selection (Flow 14): opened with the ⌃⌥T hotkey, without satellites.
  case translate
  /// Translate tab with a text field: right satellite, under Limits (Flow 14, A, Dec 18).
  case translator
  /// Widgets is the first tab of the right satellite (Figma, flow 15, Dec 20). Added at the end of the list so old tab numbers don't shift.
  case widgets

  /// Island tabs at the bottom, like in iOS (Figma, Dec 17): Music · Shelf · Timer · Calendar.
  /// The Charging page was removed (Alex's decision, Dec 16); the charging and AirPods connect banners stay.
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

/// Device event: banner for 1900 ms first, then compact view until 4200 ms.
struct DeviceEvent: Equatable {
  enum Kind: Equatable {
    case charging, unplugged, airpods
    /// AirDrop sent (Figma, flow 11): ✓ and the AirDrop icon.
    case airdrop
  }
  var kind: Kind
  var id = UUID()
  var start = Date()
}

/// Shelf arrival: banner for 2200 ms, then compact view until 4200 ms.
struct LimitResetEvent: Equatable {
  var agent: LimitAgent
  var window: LimitWindow
  var id = UUID()
  var start = Date()
}

struct ShelfEvent: Equatable {
  var itemID: UUID
  /// How many arrived at once (a batch was dragged): show a fan and a counter instead of a single file.
  var count = 1
  var id = UUID()
  var start = Date()
}

/// What is being carried to the notch while the mouse button is held.
struct DropState: Equatable {
  var over = false
  var kind: ShelfItem.Kind
  var detail: String
  var url: URL?
  var count: Int
  /// Up to three files for the fan (Figma "Drop · several · A").
  var urls: [URL] = []
  /// Whether all of them are images (for "3 images" / "3 files").
  var allImages = false
  /// The pointer is over the AirDrop pocket on the right (files only).
  var airdrop = false
}

/// Everything that affects the island's size. It only changes as a whole through `apply`,
/// so the spring is picked by the SPEC §3 rule: peek → peek, page → page, growth → morphOpen, otherwise morphClose.
struct IslandState: Equatable {
  /// First launch: step 0 is hello, 1…4 permissions, 5 done (Figma, section 08).
  var onboard: Int?
  var onboardDenied = false
  /// A macOS permission prompt is up: onboarding steps aside into the notch so it doesn't cover the prompt.
  var onboardWaiting = false
  var onboardH: CGFloat = 400
  var translateH: CGFloat = 200
  var translatorH: CGFloat = 244
  /// Widgets tab: the height depends on the tile set and the mode (edit, gallery, settings).
  var widgetsH: CGFloat = 204
  /// Widget strip under the player: how many chips (0 = no strip) and the height of the sheet under an open chip.
  var stripN = 0
  var stripSheet: CGFloat = 0
  var expanded = false
  var peeking = false
  var musicActive = false
  var session = false
  /// Live stream without seeking: no progress bar, the player is lower by its height.
  var live = false
  var sourceDots = false
  var liveDotGap: CGFloat { live && sourceDots ? 12 : 0 }
  var page: Page = .music
  var routeOpen = false
  /// Sleep timer sheet under the player (Figma "Flow 2", Dec 17).
  var sleepOpen = false
  var hud: HudState?
  /// Layout switch (Figma, flow 1, Dec 18): compact view for 1.2 s with the system icon and the language code, same priority as the HUD.
  var layout: String?
  /// AI limit: "running low" compact view (agent id) and the "Limit back to 100%" banner.
  var limitLow: String?
  /// Some app holds the microphone: "in a call" compact view.
  var call = false
  /// The app and the mute state the compact view shows. When the call ends the app stays here, so the leaving view keeps its icon.
  var callApp: CallMonitor.App?
  var callMuted = false
  var callTick = 0
  /// One-line banner: "listening" or "Waiting for photo".
  var lineBanner: LineBannerEvent?
  /// A file from iPhone landed on the shelf.
  var photo: IPhoneResult?
  var limitReset: LimitResetEvent?
  var device: DeviceEvent?
  var deviceBanner = false
  var shelf: ShelfEvent?
  var shelfBanner = false
  /// A hint after ⌘C: "what you copied | what it becomes" (Figma flow 18).
  var hint: CopyHintEvent?
  /// The update (Figma flow 19): .offer is the card, the other stages are compact views.
  var update: UpdateCenter.Stage = .none
  var updateVersion = ""
  var updateLines = 0
  var shelfCount = 0
  /// How many shelf rows are selected (batch): > 0 shows a three-button bar at the bottom.
  var shelfSelected = 0
  var picker = false
  var drop: DropState?
  var trackToast = false
  /// The title stays while the pointer is over the compact view.
  var toastHold = false
  /// Timer: nil = not running; otherwise what to show (running / paused / done) and the compact view's right ear.
  var timer: TimerPhase?
  /// Calendar: rows in the month grid and whether there is a next-event card.
  var calRows = 5
  var calCard = false
  /// Calendar connect banner instead of the event card (55 instead of 52).
  var calBanner = false
  /// Number of events on the selected day (list E1: 1 row = 36, 2 = 74, 3+ = 112).
  var calList = 0
  /// ≤ 15 min to the next event: "10 min" compact view.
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
  /// Expanded without the mouse: auto-close on pointer leave is armed only once the pointer has been over the island.
  var openedByPointer = true
  /// HUD event number: each key press extends the TTL.
  @ObservationIgnored var hudUntil: CFTimeInterval = 0
  @ObservationIgnored var layoutUntil: CFTimeInterval = 0
  @ObservationIgnored var limitLowUntil: CFTimeInterval = 0

  /// ≤15% left: compact view for 6 s, click opens Limits.
  func showLimitLow(_ a: LimitAgent) {
    guard Prefs.shared.banner(.limits) else { return }
    limitLowUntil = CACurrentMediaTime() + 6
    apply(T.morphOpen) { $0.limitLow = a.id; $0.peeking = false }
  }

  /// A call started or ended, or the microphone was muted: "in a call" compact view and the Call tab height.
  /// The view reads all of it from here, not from CallMonitor: the monitor changes just before this call, and the redraw that
  /// caused could swallow the state change. The view then stayed after the call, with a microphone on both sides.
  func syncCall() {
    let mon = CallMonitor.shared
    let c = mon.inCall
    apply(c ? T.morphOpen : T.morphClose) {
      $0.call = c
      if let a = mon.leadApp { $0.callApp = a }
      $0.callMuted = mon.muted
      $0.callTick &+= 1
    }
  }

  /// An app started listening to the microphone: "listening" banner for 2 s (not over the "in a call" compact view).
  func showListening(_ a: CallMonitor.App) {
    guard Prefs.shared.banner(.microphone) else { return }
    guard !s.expanded, !s.call || CallMonitor.shared.micApps.count > 1 else { return }
    apply(T.morphOpen) { $0.lineBanner = LineBannerEvent(kind: .listening(a)) }
  }

  /// Focus turned on or off (Flow 14): compact view for 2 s instead of the system notification.
  func showFocus(_ m: FocusMonitor.Mode, on: Bool) {
    guard Prefs.shared.banner(.focus) else { return }
    guard !s.expanded else { return }
    apply(T.morphOpen) { $0.lineBanner = LineBannerEvent(kind: .focus(name: m.name, symbol: m.symbol, tint: m.tint, on: on)) }
  }

  /// ⌃⌥M: the microphone is muted for every app and stays so, which nothing on screen used to say.
  /// During a call the island already shows it.
  func showMicrophone(on: Bool) {
    guard Prefs.shared.banner(.microphone), !s.expanded, !s.call else { return }
    switch s.lineBanner?.kind {
    case .waitingPhoto, .waitingAccess: return
    default: apply(T.morphOpen) { $0.lineBanner = LineBannerEvent(kind: .microphone(on: on)) }
    }
  }

  func startPhotoWait() {
    apply(T.morphOpen) { $0.expanded = false; $0.lineBanner = LineBannerEvent(kind: .waitingPhoto) }
  }

  /// A file arrived from iPhone (or the capture was cancelled: nil).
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
    guard Prefs.shared.banner(.limits) else { return }
    apply(T.morphOpen) {
      guard !$0.expanded else { return }
      $0.limitReset = LimitResetEvent(agent: a, window: w)
      $0.peeking = false
    }
  }
  /// System icon of the current input source (template), updated together with the code.
  @ObservationIgnored var layoutIcon: NSImage?

  @ObservationIgnored var lastLayoutChange: CFTimeInterval = 0

  func showLayout(code: String, icon: NSImage?) {
    if !code.hasPrefix("caps:") { lastLayoutChange = CACurrentMediaTime() }
    guard Prefs.shared.banner(code.hasPrefix("caps:") ? .caps : .layout) else { return }
    // The island is open or the pointer is on it (peek): don't show the layout compact view, otherwise the island jerked
    // between the compact view and hover-open (Alex, Dec 18). The pointer is on the island anyway, and the system shows the switch.
    guard !s.expanded, !s.peeking else { return }
    layoutUntil = CACurrentMediaTime() + 1.2
    layoutIcon = icon
    if s.layout != nil {
      // Already on screen, switched again: change the code and restart the 1.2 s, without a new appear animation.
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

  // Convenient access for views
  var expanded: Bool { s.expanded }
  var page: Page { s.page }
  var routeOpen: Bool { s.routeOpen }
  var session: Bool { s.session }
  var musicActive: Bool { s.musicActive }
  var hud: HudState? { s.hud }
  var device: DeviceEvent? { s.device }
  var shelfEvent: ShelfEvent? { s.shelf }
  var picker: Bool { s.picker }
  /// The colour under the loupe right now (live swatch in the eyedropper compact view).
  var pickerLive: NSColor?
  var drop: DropState? { s.drop }
  let store = ShelfStore.shared
  /// The shelf row under the pointer, for Space / ⌘C / Delete.
  var shelfHover: UUID?
  /// Shelf row swipe: which row and how far it moved left (≤ 0); tracking = finger still on the trackpad.
  var shelfSwipe: ShelfSwipe?
  /// The island was opened from the "landed on the shelf" compact view/banner: this row stays highlighted until another one is hovered.
  var shelfFocus: UUID?

  /// Temporary compact activity (device, shelf arrival, eyedropper): music moves to the circle on the right.
  func hasTemp(_ st: IslandState) -> Bool {
    st.device != nil || st.shelf != nil || st.hint != nil || st.limitLow != nil || st.call || st.picker || st.timer?.compact != nil || st.calSoon != nil
      || Self.updateCompact(st)
  }
  /// The update's compact steps (not the card).
  static func updateCompact(_ st: IslandState) -> Bool { st.update != .none && st.update != .offer }
  /// Another compact view is showing: the update step waits behind it.
  static func otherTemp(_ st: IslandState) -> Bool {
    st.device != nil || st.shelf != nil || st.hint != nil || st.limitLow != nil || st.call || st.picker || st.timer?.compact != nil || st.calSoon != nil
  }
  var hasTemp: Bool { hasTemp(s) }

  // MARK: - Derived values

  func phase(_ st: IslandState) -> Phase {
    if st.onboard != nil, !st.onboardWaiting { return .onboarding }
    if st.hud != nil { return .banner }
    if st.layout != nil { return .compact }
    if st.drop != nil { return .drop }
    if st.expanded { return .expanded }
    if st.hint?.open == true { return .banner }
    if st.update == .offer { return .banner }
    if st.limitReset != nil || st.photo != nil || st.lineBanner != nil { return .banner }
    if st.device != nil && st.deviceBanner { return .banner }
    if st.shelf != nil && st.shelfBanner && st.device == nil { return .banner }
    // Eyedropper: after the click the pointer is still over the island, but peeking (growing by peekDelta) isn't wanted here:
    // the compact view stays at notch height.
    if st.peeking && !st.picker { return .peek }
    if hasTemp(st) || st.musicActive { return .compact }
    return .idle
  }

  var privatePanel: Bool {
    let p = Prefs.shared
    return InteractionPolicy.privatePanel(manual: p.presentationMode, automatic: p.mirrorPrivacy, mirrored: p.mirrored)
  }
  var phase: Phase { phase(s) }

  func baseSize(_ st: IslandState) -> CGSize {
    // Charging: "95%" and the battery on the right need a wider ear, otherwise the camera cuts it off.
    // Eyedropper: swatch and HEX on the right, so the ear is wider too.
    if let raw = st.layout {
      let code = raw.hasPrefix("caps:") ? "ABC" : raw
      let e = max(18, ceil((code as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13, weight: .semibold)]).width))
      let side = Self.ear(e)
      return CGSize(width: notch.width + 2 * side, height: notch.height)
    }
    let side = st.picker ? T.compactSide + 64
      : st.hint != nil ? Self.ear(st.hint!.shown.ear)
      : (st.device?.kind == .charging || st.device?.kind == .unplugged) ? Self.ear(35)
      : st.device == nil && st.shelf == nil && st.limitLow != nil ? Self.textEar("88%")
      : st.device == nil && st.shelf == nil && st.call ? Self.ear(CallCompactView.ear)
      : st.device == nil && st.shelf == nil && st.timer?.compact != nil ? Self.textEar(st.timer!.compact!)
      : st.device == nil && st.shelf == nil && st.calSoon != nil ? Self.textEar(st.calSoon!)
      : !Self.otherTemp(st) && Self.updateCompact(st) ? Self.ear(UpdateLook.ear(st.update, version: st.updateVersion))
      : T.compactSide
    return st.musicActive || hasTemp(st) ? CGSize(width: notch.width + 2 * side, height: notch.height) : notch
  }

  var baseSize: CGSize { baseSize(s) }

  /// Adaptive compact width (Figma, Dec 17): ear = padding 5 + content E (min 22) + 6 gap to the camera zone.
  /// The left ear has the same width so the island is always centred. "13:12" → 287, "10 min" → 311, battery → 277.
  /// One-line banner (AirPods): height 40, padding 8, E = max(photo 24, battery 37) → 287 (Figma, Dec 17).
  /// A device banner is a regular compact view at notch height (Alex, Dec 18: "make everything compact"):
  /// ear = 5 + E + 6, E = max(photo 22, battery 32).
  static let lineBannerE: CGFloat = 32
  static var lineBanner: CGSize { CGSize(width: T.notch.width + 2 * ear(lineBannerE), height: T.notch.height) }
  static func ear(_ e: CGFloat) -> CGFloat { T.compactInset + max(T.compactSlot, e) + 6 }
  /// E for text on the right: line width + 3 padding on each side.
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
    case .banner: return st.hud != nil ? T.hud : st.update == .offer ? CGSize(width: T.expandedWidth, height: UpdateLook.cardHeight(lines: st.updateLines)) : st.hint?.open == true ? CGSize(width: T.expandedWidth, height: st.hint!.hint.pageHeight) : st.limitReset != nil ? LimitResetBanner.size
      : st.photo != nil ? IPhoneResultBanner.size : st.lineBanner != nil ? st.lineBanner!.size : (st.device != nil && st.deviceBanner ? Self.lineBanner : T.shelfBannerSize)
    case .drop: return T.drop
    case .onboarding: return CGSize(width: T.expandedWidth, height: st.onboardH)
    }
  }

  var size: CGSize { size(s) }

  func pageHeight(_ st: IslandState) -> CGFloat {
    switch st.page {
    case .music:
      // Tab bar at the bottom: +48 (padding 8 + tabs 40); the island's bottom padding stays 12.
      if !st.session { return T.emptyMusicHeight + T.tabBarH }
      return (st.routeOpen ? routeHeight : T.musicHeight + (st.sleepOpen ? SleepSheet.h : 0)) - (st.live ? Self.liveCut : 0) + st.liveDotGap + T.tabBarH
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

  /// Widget strip: 32 chips under the player buttons with a 12 gap; the island's bottom padding stays 12.
  static let stripH: CGFloat = 44
  /// The strip is visible unless "playing on" or the sleep timer is open under the player: they need the same space.
  static func stripShown(_ st: IslandState) -> Bool { st.session && st.stripN > 0 && !st.routeOpen && !st.sleepOpen }

  /// "Playing on" height depends on the number of outputs: 198 + padding 8 + volume 36 + rows of 44 (gap 2) + bottom 12.
  /// Height of the progress row (26) and the gap below it (8): a live stream doesn't have it.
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
      // One-line h40 banners: radius 20, like the AirPods banner; "Waiting for photo" is a regular compact view.
      if s.hud != nil { T.rHud }
      else if s.limitReset == nil && s.photo == nil, s.lineBanner != nil { T.rCompact }
      else if s.device != nil && s.deviceBanner { T.rCompact }
      else { T.rBanner }
    }
  }

  var shoulder: CGFloat {
    // One-line banners are compact now, so the shoulders match the compact view.
    if phase == .banner, s.hud == nil, s.limitReset == nil, s.photo == nil, s.lineBanner != nil || (s.device != nil && s.deviceBanner) { return T.shoulderIdle }
    return phase == .expanded || phase == .banner || phase == .drop || phase == .onboarding ? T.shoulderExpanded : T.shoulderIdle
  }

  /// Second activity in the circle on the right: music, while the island is busy with a temporary compact activity.
  var splitMusic: Bool {
    (phase == .compact || phase == .peek) && hasTemp && s.musicActive
  }

  /// Content key: when the key changes, the old content leaves and the new one enters.
  /// Music in compact and expanded form is one layer: elements fly between them.
  var contentKey: String {
    switch phase {
    case .banner:
      if s.hud != nil { return "hud" }
      if let h = s.hint, h.open { return "hint-open-\(h.id.uuidString)" }
      if s.update == .offer { return "update-card" }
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
      if let h = s.hint { return "hint-\(h.id.uuidString)-\(h.stage)" }
      if let d = s.device { return "device-\(d.id.uuidString)" }
      if s.limitLow != nil { return "limit-low" }
      if let e = s.shelf { return "shelf-\(e.id.uuidString)" }
      if s.call { return "call" }
      if s.timer?.compact != nil { return "timer-compact" }
      if s.calSoon != nil { return "cal-compact" }
      if Self.updateCompact(s) { return "update-\(s.update.rawValue)" }
      return s.musicActive ? "music" : ""
    case .idle: return ""
    }
  }

  // MARK: - State changes

  /// Single entry point: the spring is picked by area growth unless given explicitly.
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
    komoriLog("hover on track: title \(on ? "shown" : "hidden")")
    apply(on ? T.morphOpen : nil) { $0.toastHold = on; $0.trackToast = on }
  }

  func setPeek(_ on: Bool) {
    guard s.peeking != on, !s.expanded else { return }
    apply(T.peek) { $0.peeking = on }
  }

  func expand(byPointer: Bool = true, page: Page? = nil) {
    guard !privatePanel else { return }
    // First launch isn't finished: the notch brings onboarding back, not the regular island.
    if s.onboard != nil { onboardResume(); return }
    openedByPointer = byPointer
    slidePages = false
    eqHover = false
    // From the shelf compact view or banner, open the shelf on the new item (rule 1).
    // "Last" (default, Alex Dec 18): always the tab that was open before closing, even from a compact view.
    // In other modes a compact view with an activity opens its own tab.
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

  // MARK: - Which tab to open (SPEC "Opening the island", Alex's decision Dec 16)

  /// A tab chosen by hand sticks for another 30 s after closing, so a quick open-close doesn't reset it.
  private var manualPage: Page?
  private var manualUntil: Date = .distantPast

  /// The tab open before the last close (survives a restart).
  static var lastPage: Page? {
    get { (UserDefaults.standard.object(forKey: "lastPage") as? Int).flatMap(Page.init(rawValue:)) }
    set { UserDefaults.standard.set(newValue?.rawValue, forKey: "lastPage") }
  }

  /// The activity tab currently shown as a compact view (music, timer, event, AirPods). nil = no compact view.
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
    // 5. Manual choice.
    if let m = manualPage, now < manualUntil { return m }
    // 1. Fresh event: something landed on the shelf less than a minute ago; AirPods go to the player (output choice).
    if let first = store.items.first, now.timeIntervalSince(first.created) < 60 { return .shelf }
    if s.device?.kind == .airpods { return .music }
    // 2–3. Music playing or paused for less than 5 minutes: the player.
    if s.session && (np.playing || now.timeIntervalSince(np.lastPlayingAt) < 300) { return .music }
    // 4. Nothing playing: the shelf if it has something, otherwise the last player.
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
    // Change the transition type first, then the page (otherwise the leaving layer takes the old transition).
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

  /// A chip in the player strip leads to the widget itself (Alex, Dec 20): crypto, weather and load go to the details page,
  /// calendar to the calendar tab, everything else to its tile on the widgets tab.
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

  /// "Back" on the widgets tab; from details opened by a player chip, back to the player.
  func widgetsBack() {
    let w = WidgetStore.shared
    let home = w.mode == .detail && w.detailFromPlayer && w.loadGroup == nil
    holdOpen()
    w.back()
    if home { setPage(.music) }
  }

  /// Widgets → island state: tab height and the strip under the player.
  func syncWidgets() {
    let w = WidgetStore.shared
    let h = WidgetsPage.height(w)
    let strip = w.strip
    let sheet = w.stripOpen.flatMap { id in strip.first { $0.id == id } }.map { WidgetStrip.sheetHeight($0) } ?? 0
    // The island shrinks under the pointer: don't close.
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

  /// Timer → island state (every tick and after presses).
  func syncTimer() {
    TimerStore.shared.tick()
    let t = TimerStore.shared.phase
    guard t != s.timer else { return }
    let morph = (t == nil) != (s.timer == nil) || t?.state != s.timer?.state
    apply(morph ? nil : T.page) { $0.timer = t }
  }

  private var calCheckedAt = Date.distantPast
  /// Calendar: re-read events once a minute; card, grid rows and the "10 min" compact view.
  func syncCalendar() {
    let c = CalendarStore.shared
    // While the connect banner is showing, check more often: back from Settings and everything comes in.
    if Date().timeIntervalSince(c.refreshedAt) > (c.connect != nil ? 3 : 60) { c.refresh() }
    let card = true
    let rows = c.rows
    let soon = c.soon
    let banner = c.connect != nil
    let day = c.selected ?? Date()
    let list = banner ? 0 : c.eventCount(on: day) + c.reminders(on: day).count
    guard card != s.calCard || rows != s.calRows || soon != s.calSoon || banner != s.calBanner || list != s.calList else { return }
    apply { $0.calCard = card; $0.calRows = rows; $0.calSoon = soon; $0.calBanner = banner; $0.calList = list }
  }

  /// Sync with Now Playing: the compact view appearing/leaving is animated by the container spring.
  func syncMusic() {
    // The track changed while the island is compact: show the title under the notch for a couple of seconds.
    Lyrics.shared.sync(np)
    let key = np.title + "\u{1}" + np.artist
    // Music started after a pause (hotkey, AirPods): show what started playing too.
    let started = np.playing && !wasPlaying
    if np.playing != wasPlaying { AudioLevels.shared.setActive(np.playing) }
    wasPlaying = np.playing
    if key != lastTrackKey || (started && !lastTrackKey.isEmpty) {
      let first = lastTrackKey.isEmpty
      lastTrackKey = key
      if !first && !np.title.isEmpty && (np.showsCompact || np.playing) && (phase == .compact || phase == .idle) && !hasTemp {
        // One marquee loop without pauses (Alex, Dec 16): close when the start is back in place.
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
    let dots = np.sources.ids.count > 1
    guard active != s.musicActive || has != s.session || live != s.live || dots != s.sourceDots else { return }
    apply {
      $0.musicActive = active
      $0.session = has
      $0.live = live
      $0.sourceDots = dots
      if !has { $0.routeOpen = false; $0.sleepOpen = false }
    }
  }

  // MARK: - HUD and devices

  private var powerEventAt: CFTimeInterval = 0

  func showHUD(_ h: HudState) {
    let pref: Prefs.Banner = switch h.kind { case .volume: .volume; case .brightness: .brightness; case .keyboard: .keyboard }
    guard Prefs.shared.banner(pref) else { return }
    // macOS changes the brightness by itself when the charger is connected or removed. That's not a user action:
    // for 4 s after a charging event the brightness HUD isn't shown; the charging banner matters more.
    if h.kind == .brightness, CACurrentMediaTime() - powerEventAt < 4 { return }
    hudUntil = CACurrentMediaTime() + T.hudHide / 1000
    if s.hud != nil {
      // Already on screen: change only the value, without morphing the container.
      withAnimation(T.spring(T.contentIn)) { s.hud = h }
    } else {
      apply { $0.hud = h; $0.peeking = false }
    }
  }

  func showDevice(_ kind: DeviceEvent.Kind) {
    if kind == .charging || kind == .unplugged { powerEventAt = CACurrentMediaTime() }
    let pref: Prefs.Banner = switch kind { case .charging, .unplugged: .charging; case .airpods: .airpods; case .airdrop: .airdrop }
    guard Prefs.shared.banner(pref) else { return }
    apply(T.morphOpen) {
      if kind == .charging || kind == .unplugged, $0.hud?.kind == .brightness { $0.hud = nil }
      $0.device = DeviceEvent(kind: kind)
      // Charging is compact only, without the expanded banner (Alex's decision, Dec 16). AirPods get a banner.
      $0.deviceBanner = !$0.expanded && (kind == .airpods || kind == .airdrop)
      $0.peeking = false
    }
  }

  // MARK: - Shelf

  func syncShelf() {
    // Remove deleted rows from the selection.
    let ids = Set(store.items.map(\.id))
    if !shelfSelection.isSubset(of: ids) { shelfSelection.formIntersection(ids) }
    apply { $0.shelfCount = store.items.count; $0.shelfSelected = shelfSelection.count }
  }

  // MARK: First launch (Figma, section 08)

  /// Every decision about steps lives in `OnboardFlow` (KomoriCore, covered by `swift test`); here it only meets macOS and the island.
  @ObservationIgnored private var flow = OnboardFlow(answers: Permissions.Kind.onboarding.map {
    $0.target != nil || [.bluetooth, .folders, .calendar, .camera, .audio].contains($0) ? .prompt : .settings
  })
  /// Asks macOS twice a second while first launch is open, on every page, also while the island waits in the notch.
  @ObservationIgnored private var onboardTimer: Timer?
  static let onboardStepKey = "onboard.step"

  /// Debug `onboard fake …`: made-up answers instead of macOS, to walk every page and transition.
  @ObservationIgnored var onboardFake: [Int: PermState]?

  private func onboardState(_ i: Int) -> PermState {
    if let f = onboardFake { return f[i] ?? .notAsked }
    guard let k = Permissions.Kind.step(i) else { return .notAsked }
    switch Permissions.shared.onboardState(k) {
    case .granted: return .granted
    case .notAsked: return .notAsked
    case .denied: return .denied
    }
  }

  /// `resume`: the app was relaunched in the middle of first launch (macOS offers "Quit & Reopen" for screen recording).
  func startOnboarding(resume: Bool = false) {
    clearSelection()
    Permissions.shared.watch(true)
    let saved = UserDefaults.standard.object(forKey: Self.onboardStepKey) as? Int
    flow.start(saved: resume ? saved : nil, state: onboardState)
    if resume, saved != nil { komoriLog("onboarding: continuing, saved step \(saved!), showing \(flow.screen)") }
    onboardTimer?.invalidate()
    onboardTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.onboardTick() }
    syncOnboard(T.morphOpen, opening: true)
  }

  /// "Start", "Later", "Skip".
  func onboardNext() {
    flow.next(state: onboardState)
    syncOnboard(T.contentIn)
  }

  /// "Allow" and "Open Settings" (and any macOS prompt during first launch): step aside into the notch and wait.
  func onboardWait() {
    flow.wait(now: Date(), state: onboardState)
    syncOnboard(T.morphClose)
  }

  /// Back from the notch without waiting for an answer (debug, hotkey).
  func onboardResume() {
    flow.stopWaiting()
    syncOnboard(T.morphOpen)
  }

  /// The pointer over the island while it waits in the notch: resting there brings it back.
  func onboardPointer(onNotch: Bool) {
    guard flow.isWaiting else { return }
    flow.pointer(onNotch: onNotch, now: Date())
    syncOnboard(T.morphOpen)
  }

  /// For the debug command `onboard N`.
  func onboardJump(_ n: Int) {
    flow.jump(to: n)
    syncOnboard(T.contentIn)
  }

  /// The island is going away (the screens changed): another one takes over.
  func stop() { onboardTimer?.invalidate(); onboardTimer = nil }

  private func onboardTick() {
    guard s.onboard != nil else { onboardTimer?.invalidate(); onboardTimer = nil; return }
    Permissions.shared.refresh()
    flow.tick(now: Date(), state: onboardState)
    syncOnboard(T.morphOpen)
  }

  /// Puts the flow's screen on the island; does nothing if nothing changed.
  private func syncOnboard(_ spring: T.SpringTok, opening: Bool = false) {
    let f = flow
    let pos = f.position
    let changed = s.onboard != pos || s.onboardDenied != f.isDenied || s.onboardWaiting != f.isWaiting
    guard changed || opening else { return }
    // Leaving the notch is a morph open, going into it a morph close, the rest a page change.
    let anim = s.onboardWaiting != f.isWaiting ? (f.isWaiting ? T.morphClose : T.morphOpen) : spring
    if changed { komoriLog("onboarding: \(f.screen)") }
    apply(anim) {
      if opening { $0.expanded = false; $0.peeking = false }
      $0.onboard = pos
      $0.onboardDenied = f.isDenied
      $0.onboardWaiting = f.isWaiting
      if f.isWaiting {
        if $0.lineBanner?.kind != .waitingAccess { $0.lineBanner = LineBannerEvent(kind: .waitingAccess) }
      } else if case .waitingAccess = $0.lineBanner?.kind {
        $0.lineBanner = nil
      }
    }
    // Switching screen recording on can end in "Quit & Reopen": after it, first launch continues from here.
    UserDefaults.standard.set(pos, forKey: Self.onboardStepKey)
  }

  func translatorHeight(_ h: CGFloat) {
    guard abs(h - s.translatorH) > 0.5 else { return }
    apply(T.contentIn) { $0.translatorH = h }
  }

  func translateHeight(_ h: CGFloat) {
    guard abs(h - s.translateH) > 0.5 else { return }
    apply(T.contentIn) { $0.translateH = h }
  }

  /// "Copy" in Translate: the island collapses into a "Copied" compact view for 1.5 s.
  func translatedCopied() {
    collapse()
    IslandPanel.giveKeyboardBack()
    apply(T.morphOpen) { $0.lineBanner = LineBannerEvent(kind: .translated) }
  }

  /// "Replace" in Translate: close first, so that the keyboard is back in the app when the text goes in.
  func replaceWithTranslation() {
    collapse()
    IslandPanel.giveKeyboardBack()
    Translator.shared.selection.replace(with: Translator.shared.result) { [weak self] in self?.translatedCopied() }
  }

  func onboardHeight(_ h: CGFloat) {
    guard abs(h - s.onboardH) > 0.5 else { return }
    apply(T.contentIn) { $0.onboardH = h }
  }

  func finishOnboarding() {
    Prefs.shared.onboarded = true
    UserDefaults.standard.removeObject(forKey: Self.onboardStepKey)
    Permissions.shared.watch(false)
    onboardTimer?.invalidate(); onboardTimer = nil
    apply(T.morphClose) {
      $0.onboard = nil; $0.onboardDenied = false; $0.onboardWaiting = false
      if case .waitingAccess = $0.lineBanner?.kind { $0.lineBanner = nil }
    }
  }

  // MARK: Batch (Figma, section 09)

  /// Selected shelf rows. ⌘-click adds/removes, ⇧-click selects a range from the last one, Esc clears.
  var shelfSelection: Set<UUID> = [] {
    didSet { if oldValue.count != shelfSelection.count { apply(T.contentIn) { $0.shelfSelected = shelfSelection.count } } }
  }
  var shelfAnchor: UUID?
  /// The batch is being dragged out: the selected rows fade.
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

  /// The island shrank under the pointer (batch deleted, shelf cleared): don't close because of that.
  @ObservationIgnored var holdOpenUntil: CFTimeInterval = 0
  /// The height the island actually takes on screen (measured from the view), and a key to force a redraw.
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
    // Copied on iPhone (Flow 14): its own compact view with the iPhone icon; for a link, the "iPhone / just now" banner.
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
    // After copying: "copied" only in the first mode («Только подсказки» and «Ничего» keep quiet).
    let copied = [ShelfItem.Source.clipboard, .figma].contains(item.source)
    if copied && Prefs.shared.afterCopy != "Подсказку или «Скопировано»" {
      apply { $0.shelfCount = store.items.count }
      return
    }
    apply(T.morphOpen) {
      $0.shelfCount = store.items.count
      // Over the expanded shelf, the new row simply slides into the list.
      guard !$0.expanded else { return }
      $0.hint = nil
      $0.shelf = ShelfEvent(itemID: item.id, count: count)
      // Regular copying (⌘C) is frequent and quiet: straight to a one-line compact view, without the expanded banner.
      // Copying and the eyedropper have their own setting, compact only by default (Alex, Dec 17).
      // Anything that came through the clipboard (including a layer or image copied in Figma) also counts as "copying".
      let quick = [.clipboard, .eyedropper, .figma].contains(item.source)
      $0.shelfBanner = (quick ? Prefs.shared.copyBanner : Prefs.shared.arrivalBanner) == "Полный баннер"
      $0.peeking = false
    }
  }

  // MARK: Hints after ⌘C

  /// While the pointer is on the hint it doesn't go out.
  var hintHold = false {
    didSet { if oldValue && !hintHold, s.hint != nil { apply { $0.hint?.start = Date() } } }
  }

  func showHint(_ h: CopyHint) {
    var h = h
    // «Чистить сразу»: the clean link goes on the clipboard right away; the island offers "Undo".
    var stage = CopyHintEvent.Stage.offer
    if h.kind == .link, Prefs.shared.hintLinks == "Чистить сразу", let out = h.output {
      store.copyHex(out)
      stage = .cleaned
      h.remote = false
    }
    apply(T.morphOpen) {
      guard !$0.expanded else { return }
      $0.hint = CopyHintEvent(hint: h, stage: stage)
      $0.shelf = nil
      $0.shelfBanner = false
      $0.lineBanner = nil
      $0.photo = nil
      $0.peeking = false
    }
  }

  /// A click on the hint: accept it, or undo the cleaned link.
  func tapHint() -> Bool {
    guard let e = s.hint else { return false }
    switch e.stage {
    case .offer:
      // The page is open: the highlighted row.
      if e.open, e.hint.rows.indices.contains(e.sel) { copyHintRow(e.hint.rows[e.sel].output); return true }
      guard let out = e.hint.output else { apply { $0.hint = nil }; return true }
      store.copyHex(out)
      apply { $0.hint?.stage = .accepted; $0.hint?.start = Date() }
    case .cleaned:
      store.copyHex(e.hint.source)
      apply { $0.hint = nil }
    case .accepted, .added:
      apply { $0.hint = nil }
    }
    return true
  }

  // MARK: Update in the island

  /// The pointer is on the card: it stays. Left: it goes out 2 s later.
  var updateHold = false {
    didSet { if oldValue && !updateHold { updateLeftAt = CACurrentMediaTime() } }
  }
  /// The pointer is on a compact step: download shows "Cancel", an error "Retry".
  var updateHover = false
  private var updateShownAt: CFTimeInterval = 0
  private var updateLeftAt: CFTimeInterval?
  private var doneAt: CFTimeInterval = 0
  private var failedAt: CFTimeInterval = 0
  /// Full-screen app: the island is hidden, so the card waits.
  var fullScreen = false

  /// The island is free for the card: nothing else in it (a playing track doesn't count), no call, no full screen.
  private var updateFree: Bool {
    s.onboard == nil && !s.expanded && s.drop == nil && s.hud == nil && s.layout == nil && !s.peeking && !hasTemp(s)
      && s.limitReset == nil && s.photo == nil && s.lineBanner == nil && !(s.device != nil && s.deviceBanner)
      && !(s.shelf != nil && s.shelfBanner) && !fullScreen
  }

  /// UpdateCenter changed, or a tick while the card waits for a free island.
  func syncUpdate() {
    let c = MainActor.assumeIsolated { (stage: UpdateCenter.shared.stage, version: UpdateCenter.shared.version, lines: UpdateCenter.shared.notes.count,
                                         once: UpdateCenter.shared.shownThisSession, forced: UpdateCenter.shared.forced) }
    var want = c.stage
    if want == .offer && s.update != .offer {
      // Once per session, and only into a free island; asked for (Check now) it comes at the first free moment too.
      guard updateFree, !c.once || c.forced else { want = s.update == .offer ? .offer : .none; if s.update != want { apply { $0.update = want } }; return }
      MainActor.assumeIsolated { UpdateCenter.shared.shownThisSession = true }
      updateShownAt = CACurrentMediaTime()
      // "Later" is pressed with the pointer on the card: without this the next card would think it is still there and never leave.
      updateHold = false
      updateLeftAt = nil
      komoriLog("updates: card \(c.version)")
    }
    if want == .done && s.update != .done { doneAt = CACurrentMediaTime() }
    if want == .failed && s.update != .failed { failedAt = CACurrentMediaTime() }
    guard s.update != want || s.updateVersion != c.version || s.updateLines != c.lines else { return }
    apply(want == .offer ? T.morphOpen : nil) { $0.update = want; $0.updateVersion = c.version; $0.updateLines = c.lines }
  }

  private func expireUpdate() {
    let now = CACurrentMediaTime()
    let stage = MainActor.assumeIsolated { UpdateCenter.shared.stage }
    if stage == .offer && s.update != .offer { syncUpdate() }
    if stage == .afterTimer { MainActor.assumeIsolated { UpdateCenter.shared.timerEnded() } }
    // The card goes out by itself after 8 s without the pointer, 2 s after the pointer left; that counts as "Later".
    if s.update == .offer && !updateHold {
      let out = updateLeftAt.map { now - $0 > 2 } ?? (now - updateShownAt > 8)
      if out || s.expanded { MainActor.assumeIsolated { UpdateCenter.shared.later() } }
    }
    if s.update == .done && now - doneAt > 4 { MainActor.assumeIsolated { UpdateCenter.shared.finishDone() } }
    // An error doesn't stay in the island for good: 10 s, longer while the pointer is on it.
    if s.update == .failed {
      if updateHover { failedAt = now }
      if now - failedAt > 10 { MainActor.assumeIsolated { UpdateCenter.shared.finishFailed() } }
    }
  }

  /// A click on a compact step: an error retries, the download cancels. "Updated to" just goes away and the island
  /// opens as usual; nothing here leads to GitHub (Alex, Dec 23).
  func tapUpdate() -> Bool {
    switch s.update {
    case .done: MainActor.assumeIsolated { UpdateCenter.shared.finishDone() }; return false
    case .failed: MainActor.assumeIsolated { UpdateCenter.shared.retry() }
    case .downloading: MainActor.assumeIsolated { UpdateCenter.shared.cancel() }
    default: return false
    }
    return true
  }

  /// Hover opens the hint into its page; leaving closes it back to the compact view, which then runs out as usual.
  func setHintOpen(_ on: Bool) {
    guard let e = s.hint, e.stage == .offer, e.open != on, !e.hint.rows.isEmpty else { return }
    apply(on ? T.morphOpen : nil) { $0.hint?.open = on; $0.hint?.sel = 0; $0.hint?.start = Date() }
  }

  /// The pointer is on a row of the page: it is what ⌘C again copies.
  func selectHintRow(_ i: Int) {
    guard s.hint?.open == true, s.hint?.sel != i else { return }
    withAnimation(DS.Motion.hover) { s.hint?.sel = i }
  }

  /// A row of the page: copy it.
  func copyHintRow(_ out: String) {
    guard s.hint != nil else { return }
    store.copyHex(out)
    apply { $0.hint?.open = false; $0.hint?.stage = .accepted; $0.hint?.start = Date() }
  }

  /// Time: "Add to calendar".
  func addHintEvent() {
    guard let e = s.hint, let at = e.hint.event else { return }
    if CalendarStore.shared.addEvent(title: e.hint.source.trimmingCharacters(in: .whitespacesAndNewlines), start: at) {
      apply { $0.hint?.open = false; $0.hint?.stage = .added; $0.hint?.start = Date() }
    } else {
      // No calendar access: Calendar opens on that day instead.
      NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Calendar.app"))
      dismissHint()
    }
  }

  /// The same ⌘C again while the hint shows: accept.
  func repeatCopy(_ text: String) -> Bool {
    guard Prefs.shared.hintRepeat, let e = s.hint, e.stage == .offer, e.hint.output != nil || e.open,
          e.hint.source.trimmingCharacters(in: .whitespacesAndNewlines) == text,
          Date().timeIntervalSince(e.start) < e.life + 0.6 else { return false }
    return tapHint()
  }

  func dismissHint() {
    guard s.hint != nil else { return }
    apply { $0.hint = nil }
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
      // Over the island / outside: only the border highlight, without morphing the container.
      withAnimation(T.spring(T.press)) { s.drop = d }
      return
    }
    apply { $0.drop = d; $0.peeking = false }
  }

  /// TTL expiry (called from the controller's tick).
  func expireTimers() {
    expireUpdate()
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
    if let h = s.hint {
      if !hintHold, !h.open, Date().timeIntervalSince(h.start) > h.life || s.expanded { dismissHint() }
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
  /// The open "Delete" button is 76 pt; past 150 pt, release and the row is deleted (like in Mail).
  static let reveal: CGFloat = 76
  static let deleteAt: CGFloat = 150
}
