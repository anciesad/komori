import AppKit
import KomoriCore
import Quartz
import SwiftUI

/// Borderless panel above the menu bar. Doesn't activate the app, lives on all Spaces
/// and above full-screen apps.
final class IslandPanel: NSPanel {
  init(frame: NSRect) {
    super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    isFloatingPanel = true
    level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
    collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
    backgroundColor = .clear
    isOpaque = false
    hasShadow = false
    isMovable = false
    hidesOnDeactivate = false
    becomesKeyOnlyIfNeeded = false
    animationBehavior = .none
    ignoresMouseEvents = true
  }

  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }

  /// Give the keyboard back to the active app, if the island holds it.
  static func giveKeyboardBack() {
    guard let panel = NSApp.keyWindow as? IslandPanel else { return }
    panel.orderOut(nil)
    panel.orderFrontRegardless()
  }

  /// The system hangs the "Take Photo on iPhone" window as a sheet on the button's window, i.e. the island's transparent panel.
  /// The sheet dims the whole panel grey and freezes the island (Alex, Dec 18). We move it to an invisible host window.
  override func beginSheet(_ sheet: NSWindow, completionHandler handler: ((NSApplication.ModalResponse) -> Void)? = nil) {
    if let host = IPhoneImport.shared.sheetHost() {
      komoriLog("iphone: sheet moved from the island to the host")
      host.beginSheet(sheet, completionHandler: handler)
    } else {
      super.beginSheet(sheet, completionHandler: handler)
    }
  }
  override func beginCriticalSheet(_ sheet: NSWindow, completionHandler handler: ((NSApplication.ModalResponse) -> Void)? = nil) {
    if let host = IPhoneImport.shared.sheetHost() {
      komoriLog("iphone: important sheet moved from the island to the host")
      host.beginCriticalSheet(sheet, completionHandler: handler)
    } else {
      super.beginCriticalSheet(sheet, completionHandler: handler)
    }
  }
  // The window must overlap the menu bar: don't let the system move it.
  override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// A click on the inactive panel goes straight to SwiftUI (no "first click to focus").
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// The panel's root view: accepts files dropped on the island.
final class DropContainer: NSView {
  weak var controller: IslandController?

  override init(frame: NSRect) {
    super.init(frame: frame)
    registerForDraggedTypes([.fileURL, .png, .tiff, .string])
  }

  required init?(coder: NSCoder) { fatalError() }

  /// Drags from Komori itself (a shelf row) back onto the island are not accepted:
  /// draggingSource is non-nil only for drags inside our own app.
  private func blocked(_ s: NSDraggingInfo) -> Bool {
    controller?.model.privatePanel != false || s.draggingSource != nil || ShelfStore.shared.draggingOut
  }

  override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
    blocked(sender) ? [] : .copy
  }

  override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
    blocked(sender) ? [] : .copy
  }

  /// AirDrop pocket: the right 80 pt of the drop zone (+4 gap); the island is at the centre of the panel.
  private func overPocket(_ s: NSDraggingInfo) -> Bool {
    let p = convert(s.draggingLocation, from: nil)
    let x = p.x - bounds.midX
    komoriLog("drop: x \(Int(x)) from centre, AirDrop pocket from \(Int(T.drop.width / 2 - T.pad - AirDropPocket.width - 4))")
    return x > T.drop.width / 2 - T.pad - AirDropPocket.width - 4 && x <= T.drop.width / 2 + 8
  }

  override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    guard !blocked(sender) else { return false }
    // Released on the AirDrop pocket: show the system "Send to" window, don't put it on the shelf.
    // Decide by the release point, not by the zone state: by the time of the drop, mouse polling may have reset it.
    if let m = controller?.model, overPocket(sender),
       let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
      ShareCenter.shared.model = m
      ShareCenter.shared.anchor = controller?.panel
      ShareCenter.shared.onShare = { [weak controller] in controller?.collapse() }
      DispatchQueue.main.async { ShareCenter.shared.airDrop(urls) }
      return true
    }
    return ShelfStore.shared.accept(sender.draggingPasteboard)
  }
}

/// The island on one screen: panel, hover with hysteresis, outside clicks, keyboard.
final class IslandController {
  static let panelSize = CGSize(width: 680, height: 540)

  private(set) var screen: NSScreen
  let model: IslandModel
  let panel: IslandPanel
  private var timer: Timer?
  private var globalClick: Any?
  private var localKey: Any?
  private var localScroll: Any?
  /// Trackpad gesture: nil = not decided yet, true = horizontal (row swipe), false = vertical (scrolling).
  private var swipeAxis: Bool?
  private var swipeBuzzed = false

  // Hover (SPEC §4)
  private var lastPoint: CGPoint?
  private var lastTime: CFTimeInterval = 0
  private var crossingUntil: CFTimeInterval = 0
  private var openStart: CFTimeInterval?
  private var closeAt: CFTimeInterval?
  private var armed = false
  private var pickerStarted: CFTimeInterval?
  /// After a row menu item is chosen, the pointer is where the menu was, often outside the island already.
  /// Don't close until the pointer comes back to the island (or 8 s pass), so you can, say, drag out the photo with the background removed.
  private var holdAfterMenuUntil: TimeInterval = 0
  private var lastCaps: Bool?
  private var pendingCaps: (on: Bool, at: CFTimeInterval)?
  /// "Caps Lock switches to ABC": then the layout indicator shows the switch anyway.
  static var capsSwitchesLayout: Bool { UserDefaults(suiteName: "com.apple.HIToolbox")?.integer(forKey: "TISRomanSwitchState") == 1 }
  private var lastPhase: IslandModel.Phase = .idle

  // Dragging to the notch
  private var buttonsWereDown = false
  private var dragStartCount = 0
  private var dragActive = false
  /// The system menu of a shelf row is open: the island doesn't collapse.
  var menuOpen = false
  /// Debug: the drop zone is shown by a command, without a real drag.
  var debugDrop = false
  private var menuObservers: [Any] = []

  /// The notch of the built-in screen in points: the gap between the two menu bar areas beside the camera.
  /// nil when no screen has a notch (or the system reports something implausible).
  static func measuredNotch() -> CGSize? {
    for s in NSScreen.screens where s.safeAreaInsets.top > 0 {
      guard let l = s.auxiliaryTopLeftArea, let r = s.auxiliaryTopRightArea else { continue }
      let w = s.frame.width - l.width - r.width
      if w > 80 && w < 400 { return CGSize(width: w, height: s.safeAreaInsets.top) }
    }
    return nil
  }

  init(screen: NSScreen) {
    self.screen = screen
    let hasNotch = screen.safeAreaInsets.top > 0
    var notch = T.notch
    if hasNotch, let l = screen.auxiliaryTopLeftArea, let r = screen.auxiliaryTopRightArea {
      notch = CGSize(width: screen.frame.width - l.width - r.width, height: screen.safeAreaInsets.top)
    }
    // Manual height from settings (0 for the notch means the notch itself).
    let ph = Prefs.shared
    if hasNotch, ph.heightNotch > 0 { notch.height = CGFloat(ph.heightNotch) }
    if !hasNotch { notch.height = CGFloat(max(24, min(40, ph.heightPlain))) }
    model = IslandModel(notch: notch, hasNotch: hasNotch)
    let s = Self.panelSize
    panel = IslandPanel(frame: Self.panelFrame(on: screen))
    let host = FirstMouseHostingView(rootView: IslandRoot(model: model, controller: self))
    host.sizingOptions = []
    host.frame = NSRect(origin: .zero, size: s)
    host.autoresizingMask = [.width, .height]
    // The container accepts files dropped on the notch (the SwiftUI layer is inside it).
    let drop = DropContainer(frame: NSRect(origin: .zero, size: s))
    drop.addSubview(host)
    drop.controller = self
    panel.contentView = drop
    panel.orderFrontRegardless()
    applyWindowPrefs()

    model.syncMusic()
    // The shelf is loaded from disk before the island is created, so the page height is computed right away from the item count.
    model.syncShelf()
    model.syncWidgets()
    timer = Timer(timeInterval: 1.0 / 120.0, repeats: true) { [weak self] _ in self?.tick() }
    RunLoop.main.add(timer!, forMode: .common)

    globalClick = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
      guard let self, self.model.expanded, !self.menuOpen else { return }
      self.collapse()
    }
    for (n, v) in [(NSMenu.didBeginTrackingNotification, true), (NSMenu.didEndTrackingNotification, false)] {
      menuObservers.append(NotificationCenter.default.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in
        guard let self else { return }
        self.menuOpen = v
        if !v && self.model.expanded {
          self.armed = false
          self.closeAt = nil
          // A menu item was chosen and the pointer is outside: close after a couple of seconds (Alex, Dec 17; was 8 s).
          self.holdAfterMenuUntil = CACurrentMediaTime() + 1.6
        }
      })
    }
    localScroll = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] e in
      guard let self, e.window === self.panel else { return e }
      if self.model.privatePanel { return e }
      if e.phase.contains(.began) || e.phase.contains(.mayBegin) {
        self.openSwipeDone = false
        self.openSwipe = 0
        self.sourceSwipeDone = false
        self.sourceSwipeArmed = false
      }
      if self.handleCompactVolume(e) { return nil }
      if self.handleSourceSwipe(e) { return nil }
      if self.handleOpenSwipe(e) { return nil }
      return self.handleSwipe(e) ? nil : e
    }
    localKey = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
      guard let self, e.window === self.panel, self.model.expanded else { return e }
      return self.handleKey(e) ? nil : e
    }
  }

  private static func panelFrame(on screen: NSScreen) -> NSRect {
    let f = screen.frame, s = panelSize
    return NSRect(x: f.midX - s.width / 2, y: f.maxY - s.height, width: s.width, height: s.height)
  }

  /// The same display after macOS re-read the screens: a fresh NSScreen, and the panel back in place if it was moved.
  func place(on s: NSScreen) {
    screen = s
    let f = Self.panelFrame(on: s)
    if panel.frame != f { panel.setFrame(f, display: true) }
  }

  /// Hiding from screen recording and the lock screen: from settings.
  func applyWindowPrefs() {
    panel.sharingType = Prefs.shared.hideFromCapture ? .none : .readOnly
    LockScreenSpace.shared.apply([panel], on: Prefs.shared.lockScreen)
  }

  func close() {
    model.stop()
    LockScreenSpace.shared.apply([panel], on: false)
    timer?.invalidate()
    if let g = globalClick { NSEvent.removeMonitor(g) }
    if let l = localScroll { NSEvent.removeMonitor(l) }
    if let l = localKey { NSEvent.removeMonitor(l) }
    menuObservers.forEach { NotificationCenter.default.removeObserver($0) }
    panel.orderOut(nil)
  }

  // MARK: - Actions

  /// A click on the closed island (compact, peek or banner).
  func tapIsland() {
    guard !model.privatePanel, model.phase != .expanded else { return }
    // A hint after ⌘C: the click accepts it (or undoes a cleaned link) and doesn't open the island.
    if model.contentKey.hasPrefix("hint-"), model.tapHint() { model.setPeek(false); return }
    if model.contentKey.hasPrefix("update-") && model.contentKey != "update-card", model.tapUpdate() { model.setPeek(false); return }
    // A call or "listening": bring the app itself forward, that's where the call is (Alex, Dec 21).
    if model.contentKey == "call", let a = CallMonitor.shared.leadApp {
      model.setPeek(false)
      a.activate()
      return
    }
    if case .listening(let a)? = model.s.lineBanner?.kind, model.contentKey.hasPrefix("line-") { a.activate(); return }
    // A compact view leads to its own tab: "running low" → Limits.
    switch model.contentKey {
    case "call": expand(page: CallPage.tabFeature ? .call : nil)
    case "limit-low" where Prefs.shared.openTab != "Последнюю": expand(page: .limits)
    default: expand()
    }
  }

  func expand(page: Page? = nil) {
    guard !model.privatePanel else { return }
    model.expand(byPointer: true, page: page)
    armed = true
    closeAt = nil
    panel.makeKey()
  }

  /// Opened with the hotkey: the pointer can be anywhere, so the pointer leaving doesn't close the island.
  /// It's closed by the same hotkey, Esc or a click outside; once the pointer enters the island, normal behaviour resumes.
  var keyOpened = false
  /// ⌃⌥T: take the selection and open Translate. Nothing selected: no need for a short compact view, stay quiet.
  func openTranslate() {
    guard !model.privatePanel else { return }
    Translator.shared.selection.grab { [weak self] text in
      guard let self, !self.model.privatePanel, let text else { komoriLog("translate: no selection"); return }
      Translator.shared.start(text)
      self.expand(page: .translate)
      self.keyOpened = true
      self.armed = false
    }
  }

  func expandByKey() {
    guard !model.privatePanel else { return }
    expand()
    keyOpened = true
    armed = false
  }

  func collapse() {
    if keyOpened { komoriLog("island opened by hotkey, closing: \(Thread.callStackSymbols.dropFirst().first ?? "")") }
    keyOpened = false
    model.shelfSwipe = nil
    model.collapse()
    resignKeyIfNeeded()
  }

  private func resignKeyIfNeeded() {
    if panel.isKeyWindow { IslandPanel.giveKeyboardBack() }
  }

  /// Eyedropper: the island collapses into the "Eyedropper" compact view, then the system NSColorSampler runs.
  func pickColor() {
    // Without screen recording the loupe would only see the wallpaper: ask instead of failing silently.
    // The first press shows the macOS prompt, later ones open System Settings → Screen Recording.
    let perms = Permissions.shared
    if perms.state(.screen) != .granted {
      perms.request(.screen)
      perms.refresh()
      return
    }
    resignKeyIfNeeded()
    model.setPicker(true)
    pickerStarted = CACurrentMediaTime()
    // Our own loupe (Loupe.swift): on macOS 27 the system NSColorSampler doesn't return a colour to Komori.
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
      guard let self else { return }
      komoriLog("eyedropper: showing the loupe")
      self.model.pickerLive = nil
      Loupe.shared.onHover = { [weak self] c in
        guard let self, self.model.pickerLive?.hexString != c.hexString else { return }
        self.model.pickerLive = c
      }
      Loupe.shared.pick(on: self.screen) { [weak self] c in
        Loupe.shared.onHover = nil
        self?.finishPick(c)
      }
    }
  }

  /// End of picking: colour goes to the shelf (or cancel), the eyedropper compact view goes away, and so does the Dock icon.
  func finishPick(_ c: NSColor?) {
    guard model.picker else { return }
    komoriLog("eyedropper: \(c.map { $0.hexString } ?? "cancelled")")
    if let c { ShelfStore.shared.addColor(c) }
    model.setPicker(false)
    pickerStarted = nil
  }


  /// Two-finger swipe (idea seen in Boring Notch, own implementation): down on the collapsed island opens it,
  /// up on the expanded island's header closes it. Direction follows the fingers, whatever the natural scrolling setting.
  private var openSwipe: CGFloat = 0
  /// After closing with a swipe, hover doesn't reopen the island until the pointer leaves it.
  private var hoverBlocked = false
  private var openSwipeFromHead = false
  private var openSwipeDone = false
  private func handleOpenSwipe(_ e: NSEvent) -> Bool {
    guard e.hasPreciseScrollingDeltas else { return false }
    if !e.momentumPhase.isEmpty { return openSwipeDone }
    if e.phase.contains(.began) || e.phase.contains(.mayBegin) {
      openSwipe = 0
      openSwipeDone = false
      openSwipeFromHead = (lastPoint?.y ?? 99) <= 40
    }
    if openSwipeDone { return true }
    // Horizontal gestures (shelf rows) are left alone.
    guard abs(e.scrollingDeltaY) > abs(e.scrollingDeltaX) else { return false }
    let down = e.isDirectionInvertedFromDevice ? e.scrollingDeltaY : -e.scrollingDeltaY
    openSwipe += down
    let phase = model.phase
    if phase == .idle || phase == .compact || phase == .peek {
      if openSwipe > 24 {
        openSwipeDone = true
        expand()
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
      }
      return true
    }
    if phase == .expanded && openSwipeFromHead {
      if openSwipe < -36 {
        openSwipeDone = true
        // The pointer stays over the island: hover must not reopen peek right away (Alex, Dec 18).
        hoverBlocked = true
        collapse()
      }
      return true
    }
    return false
  }

  private var sourceSwipeX: CGFloat = 0
  private var sourceSwipeY: CGFloat = 0
  private var sourceSwipeArmed = false
  private var sourceSwipeDone = false

  private var compactPlayer: Bool {
    model.phase == .compact && model.contentKey == "music" && !menuOpen && !model.privatePanel
  }

  private var coverGesture: CoverScroll?

  private func handleCompactVolume(_ event: NSEvent) -> Bool {
    let precise = event.hasPreciseScrollingDeltas
    let start = event.phase.contains(.began) || event.phase.contains(.mayBegin)
    if start { coverGesture = nil }
    guard event.momentumPhase.isEmpty else { return coverGesture?.axis == .vertical }
    guard Prefs.shared.compactVolume, compactPlayer,
          event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty else {
      coverGesture = nil
      return false
    }
    let x = event.locationInWindow.x - panel.frame.width / 2
    let y = panel.frame.height - event.locationInWindow.y
    let left = -model.notch.width / 2 - T.compactSide
    let over = (left...(left + T.compactSide)).contains(x) && (0...model.notch.height).contains(y)
    var dy = event.scrollingDeltaY
    if precise && !event.phase.isEmpty {
      if start && over { coverGesture = CoverScroll() }
      guard let amount = coverGesture?.add(dx: event.scrollingDeltaX, dy: dy) else { return false }
      if coverGesture?.axis == .horizontal { return false }
      guard over, amount != 0 else { return coverGesture?.axis == .vertical }
      dy = amount
    } else if !over || abs(dy) <= 1.4 * abs(event.scrollingDeltaX) { return false }
    let delta = dy * (event.isDirectionInvertedFromDevice ? -1 : 1)
    let audio = AudioOutputs.shared
    let step = InteractionPolicy.volumeStep(delta: delta, precise: event.hasPreciseScrollingDeltas)
    if audio.muted && step < 0 { return true }
    audio.setVolume((audio.muted ? 0 : audio.volume) + step)
    return true
  }

  private func handleSourceSwipe(_ event: NSEvent) -> Bool {
    let compact = compactPlayer && Prefs.shared.compactSwipe
    guard event.hasPreciseScrollingDeltas, compact || (model.phase == .expanded && model.page == .music),
          model.np.sources.ids.count > 1, !menuOpen else { return false }
    if !event.momentumPhase.isEmpty { return sourceSwipeDone }
    if event.phase.contains(.began) || event.phase.contains(.mayBegin) {
      sourceSwipeX = 0
      sourceSwipeY = 0
      sourceSwipeDone = false
      let point = event.locationInWindow
      let y = panel.frame.height - point.y - T.tabBarH
      sourceSwipeArmed = compact
        ? (0...model.notch.height).contains(panel.frame.height - point.y) && abs(point.x - panel.frame.width / 2) < model.baseSize.width / 2
        : (40...108).contains(y) && abs(point.x - panel.frame.width / 2) < T.expandedWidth / 2 - T.pad
    }
    if sourceSwipeDone { return true }
    guard sourceSwipeArmed else { return false }
    sourceSwipeX += event.isDirectionInvertedFromDevice ? event.scrollingDeltaX : -event.scrollingDeltaX
    sourceSwipeY += event.scrollingDeltaY
    if abs(sourceSwipeY) > 8 && abs(sourceSwipeY) > abs(sourceSwipeX) {
      sourceSwipeArmed = false
      return false
    }
    if abs(sourceSwipeX) >= 32, abs(sourceSwipeX) > 1.3 * abs(sourceSwipeY),
       let id = model.np.sources.neighbor(sourceSwipeX < 0 ? 1 : -1) {
      model.trackDir = sourceSwipeX < 0 ? 1 : -1
      model.np.selectSource(id)
      sourceSwipeDone = true
      NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }
    return abs(sourceSwipeX) > abs(sourceSwipeY)
  }

  private var hoveredShelfItem: ShelfItem? {
    guard model.page == .shelf, let id = model.shelfHover else { return nil }
    return model.store.items.first { $0.id == id }
  }

  /// Two-finger swipe on a shelf row (Alex, Dec 16). The system swipeActions didn't fire in the island panel,
  /// so we drive the gesture ourselves from scrollWheel: the axis is decided by the first noticeable movement; vertical goes to scrolling.
  private func handleSwipe(_ e: NSEvent) -> Bool {
    guard model.expanded, model.page == .shelf, e.hasPreciseScrollingDeltas else { return false }
    if !e.momentumPhase.isEmpty { return swipeAxis == true }   // swallow the momentum of a horizontal gesture
    if e.phase.contains(.began) || e.phase.contains(.mayBegin) {
      swipeAxis = nil
      swipeBuzzed = false
      // Finger on another row: close the open one.
      if let s = model.shelfSwipe, s.id != model.shelfHover { model.shelfSwipe = nil }
    }
    if swipeAxis == nil, e.phase.contains(.changed) || e.phase.contains(.began) {
      let dx = abs(e.scrollingDeltaX), dy = abs(e.scrollingDeltaY)
      if dx + dy > 2 { swipeAxis = dx > dy * 1.2 }
    }
    guard swipeAxis == true, let id = model.shelfHover ?? model.shelfSwipe?.id else { return false }
    if e.phase.contains(.ended) || e.phase.contains(.cancelled) {
      let dx = model.shelfSwipe?.id == id ? model.shelfSwipe!.dx : 0
      if -dx > ShelfSwipe.deleteAt, let it = model.store.items.first(where: { $0.id == id }) {
        model.shelfSwipe = ShelfSwipe(id: id, dx: -T.expandedWidth, tracking: false)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in
          self?.model.holdOpen()
          self?.model.store.remove(it)
          self?.model.shelfSwipe = nil
        }
      } else if -dx > ShelfSwipe.reveal * 0.6 {
        model.shelfSwipe = ShelfSwipe(id: id, dx: -ShelfSwipe.reveal, tracking: false)
      } else {
        model.shelfSwipe = nil
      }
      return true
    }
    var cur = model.shelfSwipe?.id == id ? model.shelfSwipe!.dx : 0
    // Fingers to the left: row goes left whatever the natural scrolling setting.
    let finger = e.isDirectionInvertedFromDevice ? e.scrollingDeltaX : -e.scrollingDeltaX
    cur = min(0, cur + finger)
    // Past the delete threshold: a light trackpad "click", once.
    let past = -cur > ShelfSwipe.deleteAt
    if past != swipeBuzzed {
      swipeBuzzed = past
      NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }
    model.shelfSwipe = ShelfSwipe(id: id, dx: cur, tracking: true)
    return true
  }

  private func handleKey(_ e: NSEvent) -> Bool {
    guard !model.privatePanel else { return false }
    // Translate tab: all keys go to the text field, except Esc (close the island) and ⌘, (settings).
    if model.page == .translator {
      if e.keyCode == 53 { collapse(); return true }
      if e.charactersIgnoringModifiers == ",", e.modifierFlags.contains(.command) { collapse(); SettingsWindow.shared.show(); return true }
      return false
    }
    // Widgets: Esc steps back (from settings, gallery, edit), then closes; while typing in a field, keys go to the field.
    if model.page == .widgets {
      if e.keyCode == 53 {
        if WidgetStore.shared.mode != .view { model.widgetsBack(); return true }
        collapse(); return true
      }
      if panel.firstResponder is NSTextView { return false }
    }
    // ⌘, opens settings.
    if e.charactersIgnoringModifiers == ",", e.modifierFlags.contains(.command) {
      collapse(); SettingsWindow.shared.show(); return true
    }
    // ⌘A on the shelf selects everything (batch).
    if e.keyCode == 0, e.modifierFlags.contains(.command), model.page == .shelf, !model.store.items.isEmpty {
      model.shelfSelection = Set(model.store.items.map(\.id)); return true
    }
    // ⌘Z restores the last item removed from the shelf.
    if e.keyCode == 6, e.modifierFlags.contains(.command), model.store.undo != nil {
      model.store.restoreRemoved(); return true
    }
    // Shelf: the row under the pointer: Space for Quick Look, ⌘C, ⇧⌘C, Delete.
    if let it = hoveredShelfItem {
      let cmd = e.modifierFlags.contains(.command), shift = e.modifierFlags.contains(.shift)
      switch (e.keyCode, cmd, shift) {
      case (49, false, _): ShelfActions.quickLook(it); return true
      case (51, false, _), (117, false, _): model.holdOpen(); model.store.remove(it); return true
      case (8, true, true): model.store.copyText(it); return true
      case (8, true, false): model.store.copy(it); model.store.flash(it, L("Скопировано")); return true
      case (15, true, _): if let u = it.fileURL { NSWorkspace.shared.activateFileViewerSelecting([u]) }; return true
      default: break
      }
    }
    switch e.keyCode {
    case 53: // Esc first clears the batch, then closes the island
      if model.selecting { model.clearSelection(); return true }
      collapse()
      return true
    case 49: // Space: pause / play on the music page
      if model.page == .music, model.session { model.np.toggle(); return true }
      return false
    default:
      break
    }
    switch e.charactersIgnoringModifiers {
    case "1": model.setPage(.music)
    case "2": model.setPage(.shelf)
    case "3": model.setPage(.timer)
    case "4": model.setPage(.calendar)
    // The right rail: its tooltips promised 5, 6, 7 (widgets, limits, translate) but the keys did nothing.
    case "5", "6", "7", "8":
      let i = Int(e.charactersIgnoringModifiers ?? "")! - 5
      guard RightSatellite.pages.indices.contains(i) else { return false }
      model.setPage(RightSatellite.pages[i])
    case "]": model.stepPage(1)
    case "[": model.stepPage(-1)
    default: return false
    }
    return true
  }

  // MARK: - A file is being carried to the notch

  /// While the button is held and the drag pasteboard changes, a drag is in progress. Closer than ~220 pt to the notch is the drop zone.
  private func trackDrag(_ p: CGPoint, onScreen: Bool, buttons: Bool) {
    let pb = NSPasteboard(name: .drag)
    if buttons && !buttonsWereDown { dragStartCount = pb.changeCount }
    buttonsWereDown = buttons
    if !buttons {
      dragActive = false
      model.store.draggingOut = false
      if model.drop != nil && !debugDrop {
        // Released: performDragOperation has already taken the file, so the zone collapses.
        model.setDrop(nil)
      }
      return
    }
    if !dragActive && pb.changeCount != dragStartCount && !model.store.draggingOut && !model.store.isOnShelf(pb) {
      dragActive = true
    }
    guard dragActive else { return }
    let near = onScreen && p.y <= model.notch.height + 220 && abs(p.x) <= 300
    if near {
      let over = inside(T.drop, p, insetX: 0, insetBottom: 8)
      // AirDrop pocket on the right: the last 80 pt of the zone (+4 gap).
      let pocket = p.x > T.drop.width / 2 - T.pad - AirDropPocket.width - 4
      if var d = model.drop {
        d.over = over
        d.airdrop = over && pocket && (d.url != nil || !d.urls.isEmpty)
        model.setDrop(d)
      } else if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
                let d = ShelfStore.dropState(urls, over: over) {
        model.setDrop(d)
      } else if let peek = ShelfStore.peekDrag(pb) {
        model.setDrop(DropState(over: over, kind: peek.kind, detail: peek.detail, url: peek.url, count: peek.count))
      }
    } else if model.drop != nil {
      model.setDrop(nil)
    }
  }

  // MARK: - Hover with hysteresis

  /// A rectangle at the top centre of the screen in "from centre, down from top" coordinates.
  private func inside(_ size: CGSize, _ p: CGPoint, insetX: CGFloat = 0, insetBottom: CGFloat = 0) -> Bool {
    abs(p.x) <= size.width / 2 + insetX && p.y >= -2 && p.y <= size.height + insetBottom
      || overSatellite(size, p)
  }

  /// The tabs satellite to the left of the expanded island also counts as "island" for hover and clicks (with a bridge across the gap).
  private func overSatellite(_ size: CGSize, _ p: CGPoint) -> Bool {
    guard T.tabsSatellite, model.phase == .expanded, model.page != .translate else { return false }
    let right = -size.width / 2
    if p.x >= right - T.satGapX - T.satW - 2 && p.x <= right && p.y >= -2 && p.y <= T.satTop + T.satH + 2 { return true }
    // Right "Limits" satellite: 44×44, 10 pt to the right, 6 from the top (with a bridge across the gap).
    let left = size.width / 2
    return p.x >= left && p.x <= left + 10 + 44 + 2 && p.y >= -2 && p.y <= 6 + RightSatellite.height + 2
  }

  /// Shelf height safety net (Alex, Dec 17): every 0.5 s compare the row count in the island model with the shelf
  /// and the drawn island height with the computed one. If they differ for more than a second, fix it and log it.
  private var watchNext: CFTimeInterval = 0
  private var renderMismatchSince: CFTimeInterval?
  private func shelfWatchdog(_ now: CFTimeInterval) {
    guard now >= watchNext else { return }
    watchNext = now + 0.5
    let st = model.store
    if st.vanish.isEmpty, model.s.shelfCount != st.items.count {
      komoriLog("safety net: the model has \(model.s.shelfCount) rows, the shelf has \(st.items.count), recomputed")
      model.syncShelf()
    }
    let want = model.size.height, got = model.renderedHeight
    if got > 0, abs(want - got) > 2 {
      if let s = renderMismatchSince {
        if now - s > 1.2 {
          komoriLog("safety net: island drawn at \(Int(got)), should be \(Int(want)), redrawn")
          renderMismatchSince = nil
          model.redraw()
        }
      } else { renderMismatchSince = now }
    } else { renderMismatchSince = nil }
  }

  // MARK: Full screen

  /// An app is full screen on this display (a film, a video, a presentation): see `FullScreenRule`.
  private var fullScreenApp = false
  /// The island is faded out because of full screen.
  private var fullScreenHidden = false
  /// The pointer brought the island back while full screen; it stays until the pointer leaves the island.
  private var fullScreenRevealed = false

  /// Reads the on-screen window list (no permission needed for layers and bounds) and the type of the display's
  /// current space. The menu bar's window is not enough: on macOS 27 it can stay listed in a full-screen space.
  private func checkFullScreen() {
    guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return }
    // CG coordinates: origin at the top left of the main display.
    let main = NSScreen.screens.first?.frame ?? screen.frame
    let f = screen.frame
    let top = main.maxY - f.maxY, bottom = top + f.height
    let me = ProcessInfo.processInfo.processIdentifier
    var menuBar = false, covering = false
    for w in list {
      guard let b = w[kCGWindowBounds as String] as? [String: CGFloat],
            let x = b["X"], let y = b["Y"], let width = b["Width"], let height = b["Height"] else { continue }
      let layer = w[kCGWindowLayer as String] as? Int ?? 0
      let pid = w[kCGWindowOwnerPID as String] as? Int32 ?? 0
      guard x < f.maxX - main.minX - 1, x + width > f.minX - main.minX + 1 else { continue }  // on this display
      if layer == 24 || layer == 25, abs(y - top) < 2, height < 60, width >= f.width - 2 { menuBar = true }
      if layer == 0, pid != me, width >= f.width - 2, y <= top + 60, y + height >= bottom - 2 { covering = true }
    }
    let was = fullScreenApp
    let space = DisplaySpaces.currentType(on: screen)
    fullScreenApp = FullScreenRule.isFullScreen(spaceType: space, menuBar: menuBar, covering: covering)
    if was != fullScreenApp { komoriLog("full screen: \(fullScreenApp ? "an app is full screen" : "none") (space type \(space.map(String.init) ?? "unknown"), menu bar \(menuBar), covering window \(covering))") }
  }

  private func applyFullScreen(_ p: CGPoint, onScreen: Bool) {
    let phase = model.phase
    let quiet = phase == .idle || phase == .compact
    if !(fullScreenApp && Prefs.shared.hideInFullScreen && quiet) {
      fullScreenRevealed = false
      setFullScreenHidden(false)
      return
    }
    // Pointing at the notch (or the island, if it was showing) is the user asking for it.
    let notch = CGSize(width: max(T.notch.width, 120), height: T.notch.height)
    if onScreen && (inside(notch, p) || (fullScreenRevealed && inside(model.size, p, insetX: 8, insetBottom: 8))) {
      fullScreenRevealed = true
    } else {
      fullScreenRevealed = false
    }
    setFullScreenHidden(!fullScreenRevealed)
  }

  private func setFullScreenHidden(_ hide: Bool) {
    guard hide != fullScreenHidden else { return }
    fullScreenHidden = hide
    model.fullScreen = hide
    komoriLog("full screen: island \(hide ? "hidden" : "shown")")
    NSAnimationContext.runAnimationGroup { c in
      c.duration = T.reducedMotion ? 0 : (hide ? 0.25 : 0.15)
      panel.animator().alphaValue = hide ? 0 : 1
    }
  }

  /// Frame counter of tick(): slow checks run on every 4th frame (30 times a second is plenty for them).
  private var frame = 0
  private func tick() {
    frame &+= 1
    model.syncMusic()
    model.syncTimer()
    SleepTimer.shared.tick()
    // The visible grid needs prompt layout updates. In the background only
    // the upcoming-event indicator needs polling. Edits also sync directly.
    let calendarVisible = model.expanded && model.page == .calendar
    if frame == 1 || frame % (calendarVisible ? 4 : 120) == 0 { model.syncCalendar() }
    model.expireTimers()
    // Caps Lock (Figma, flow 1, Dec 18): global modifier state, no keyboard access needed.
    let caps = NSEvent.modifierFlags.contains(.capsLock)
    // Show it on any real state change: with "Caps Lock switches layout" a long press turns it on.
    // For Alex a short press switches the layout, and macOS briefly turns Caps Lock on before the language change arrives.
    // So wait 0.35 s: if a layout change arrived or Caps Lock went back, don't show the Caps Lock indicator.
    let capsNow = CACurrentMediaTime()
    if let last = lastCaps, last != caps {
      if let p = pendingCaps, p.on != caps { pendingCaps = nil } else { pendingCaps = (caps, capsNow) }
    }
    lastCaps = caps
    if let p = pendingCaps, capsNow - p.at >= 0.35 {
      pendingCaps = nil
      if model.lastLayoutChange < p.at - 0.05 { model.showLayout(code: p.on ? "caps:1" : "caps:0", icon: nil) }
    }

    let now = CACurrentMediaTime()
    shelfWatchdog(now)
    // Safety net: if the system never answers, the eyedropper compact view doesn't hang forever; it goes away after 25 s.
    if let st = pickerStarted, now - st > 60 { finishPick(nil) }
    let loc = NSEvent.mouseLocation
    let f = screen.frame
    let onScreen = loc.x >= f.minX && loc.x <= f.maxX && loc.y >= f.minY && loc.y <= f.maxY + 1
    let p = CGPoint(x: loc.x - f.midX, y: f.maxY - loc.y)
    let buttons = NSEvent.pressedMouseButtons != 0

    var speed: Double = 0
    if let lp = lastPoint {
      let dt = max(1, (now - lastTime) * 1000)
      speed = hypot(p.x - lp.x, p.y - lp.y) / dt
      if p.y <= model.notch.height && InteractionPolicy.passingAcross(dx: p.x - lp.x, dy: p.y - lp.y, milliseconds: dt) {
        crossingUntil = now + 0.09
      }
    }
    if lastPoint != p || lastPoint == nil {
      lastPoint = p
      lastTime = now
    }

    if model.privatePanel {
      if model.expanded || model.s.peeking { collapse() }
      if model.drop != nil { model.setDrop(nil) }
      if fullScreenHidden { setFullScreenHidden(false) }
      if !panel.ignoresMouseEvents { panel.ignoresMouseEvents = true }
      coverGesture = nil
      sourceSwipeArmed = false
      sourceSwipeDone = false
      openStart = nil
      return
    }
    trackDrag(p, onScreen: onScreen, buttons: buttons)
    // Full screen: the window list twice a second is enough; hiding and revealing follow the pointer every frame.
    if frame % 60 == 0 { checkFullScreen() }
    applyFullScreen(p, onScreen: onScreen)

    let phase = model.phase
    if phase != lastPhase {
      openStart = nil
      closeAt = nil
      let exitSize = model.size
      armed = phase == .peek || (onScreen && inside(exitSize, p, insetX: T.exitInsetX, insetBottom: T.exitInsetBottom))
      if phase == .expanded && model.openedByPointer && !keyOpened { armed = true }
      lastPhase = phase
    }

    // The mouse passes through the panel everywhere except the island itself.
    let size = model.size
    var overIsland = onScreen && inside(size, p, insetX: 2, insetBottom: 2)
    // The split circle to the right of the island is clickable too.
    if model.splitMusic && onScreen && p.x >= size.width / 2 && p.x <= size.width / 2 + 6 + 34 && p.y <= 34 { overIsland = true }
    // Onboarding is waiting in the notch for a macOS prompt: pointing at the notch brings it back.
    if model.s.onboardWaiting { model.onboardPointer(onNotch: overIsland) }
    // While a shelf row is dragged out, the transparent 680×540 panel around the island must not catch the drag:
    // otherwise it covered the desktop and windows, and a file could only be dropped far from the island (Alex, Dec 17).
    let draggingOut = model.store.draggingOut || model.batchDragging
    let wantMouse = draggingOut ? overIsland : overIsland || (phase == .expanded && buttons && panel.isKeyWindow)
    if panel.ignoresMouseEvents == wantMouse { panel.ignoresMouseEvents = !wantMouse }

    switch phase {
    case .banner where model.s.update == .offer:
      // The update card stays while the pointer is on it (UpdateCenter counts the 8 s / 2 s).
      openStart = nil
      closeAt = nil
      let on = onScreen && inside(size, p, insetX: T.exitInsetX, insetBottom: T.exitInsetBottom)
      if model.updateHold != on { model.updateHold = on }
    case .banner where model.s.hint?.open == true:
      // The open hint page stays while the pointer is on it and folds back into the compact view when it leaves.
      openStart = nil
      if CopyHints.pinOpen || onScreen && inside(size, p, insetX: T.exitInsetX, insetBottom: T.exitInsetBottom) {
        closeAt = nil
        if !model.hintHold { model.hintHold = true }
      } else if !buttons {
        if closeAt == nil { closeAt = now + T.hoverCloseGrace / 1000 }
        if let c = closeAt, now >= c { closeAt = nil; model.hintHold = false; model.setHintOpen(false) }
      }
    case .banner, .drop, .onboarding:
      // Banners and the drop zone are not opened or closed by hover.
      openStart = nil
      closeAt = nil
    case .idle, .compact:
      // The entry zone is the island itself. It needs a 150 ms pause and slow movement.
      // The equalizer area in the compact view is a pause button; it doesn't open peek.
      let exempt = compactPlayer && !model.hasTemp && (
        (Prefs.shared.compactPause && p.x >= size.width / 2 - 44) ||
        ((Prefs.shared.compactVolume || Prefs.shared.compactSource) && p.x <= -size.width / 2 + T.compactSide)
      )
      let over = onScreen && inside(size, p)
      if !over { hoverBlocked = false }
      // The layout compact view appeared under the pointer: hover doesn't open the island until the pointer leaves and comes back.
      if over && model.s.layout != nil { hoverBlocked = true; openStart = nil }
      // Playing track in the compact view (Alex, Dec 17): hover shows the title and artist, like on a track change,
      // and keeps them while the pointer is on the island. A click expands the player.
      let musicHover = phase == .compact && !model.hasTemp && model.s.musicActive
      // A hint after ⌘C stays while the pointer is on it and doesn't open into peek.
      let onHint = model.s.hint != nil && over
      if model.hintHold != onHint { model.hintHold = onHint }
      // Only the steps with something to press, and only while they are what the island shows:
      // waiting for a timer must not stop the island from opening.
      let onUpdate = over && ["update-downloading", "update-failed"].contains(model.contentKey)
      if model.updateHover != onUpdate { withAnimation(DS.Motion.hover(entering: onUpdate)) { model.updateHover = onUpdate } }
      if let h = model.s.hint {
        // Resting on an offered hint opens it into its page with the variants.
        if over && !buttons && h.stage == .offer && !h.hint.rows.isEmpty {
          if speed > T.maxIntentSpeed || now < crossingUntil { openStart = now }
          if openStart == nil { openStart = now }
          if let s = openStart, (now - s) * 1000 >= T.hoverOpen { openStart = nil; model.setHintOpen(true) }
        } else {
          openStart = nil
        }
      } else if model.s.toastHold {
        openStart = nil
        if !over || buttons { model.holdToast(false) }
      } else if musicHover && over && !exempt && !buttons && !hoverBlocked {
        if speed > T.maxIntentSpeed || now < crossingUntil { openStart = now }
        if openStart == nil { openStart = now }
        if let s = openStart, (now - s) * 1000 >= T.hoverOpen {
          openStart = nil
          model.holdToast(true)
        }
      } else if onUpdate {
        // An update step under the pointer shows Cancel / Retry instead of opening peek.
        openStart = nil
      } else if over && !exempt && !buttons && Prefs.shared.hoverOpen && !hoverBlocked {
        if speed > T.maxIntentSpeed || now < crossingUntil { openStart = now }
        if openStart == nil { openStart = now }
        if let s = openStart, (now - s) * 1000 >= T.hoverOpen {
          openStart = nil
          model.setPeek(true)
        }
      } else {
        openStart = nil
      }
    case .peek, .expanded:
      if keyOpened {
        if onScreen && inside(size, p, insetX: T.exitInsetX, insetBottom: T.exitInsetBottom) { keyOpened = false; armed = true }
        else { armed = false; closeAt = nil; return }
      }
      if now < model.holdOpenUntil && !(onScreen && inside(size, p, insetX: T.exitInsetX, insetBottom: T.exitInsetBottom)) {
        // The island just shrank because of an action on it: wait for the pointer to come back and don't close.
        armed = false
        closeAt = nil
        // An action on the island (delete etc.) with the pointer outside: close by ourselves after a pause, without waiting for it to return.
        holdAfterMenuUntil = model.holdOpenUntil + 0.6
      } else if onScreen && inside(size, p, insetX: T.exitInsetX, insetBottom: T.exitInsetBottom) {
        armed = true
        closeAt = nil
      } else if !armed && phase == .expanded && now < holdAfterMenuUntil {
        closeAt = nil
      } else if buttons || menuOpen || model.picker {
        // Dragging a slider or a row menu is open and the pointer left the island: don't close while the button is held.
        closeAt = nil
      } else if armed || (phase == .expanded && holdAfterMenuUntil > 0 && now >= holdAfterMenuUntil) {
        holdAfterMenuUntil = 0
        armed = true
        if closeAt == nil { closeAt = now + T.hoverCloseGrace / 1000 }
      }
      if let c = closeAt, now >= c {
        closeAt = nil
        if phase == .peek { model.setPeek(false) } else { collapse() }
      }
    }
  }
}
