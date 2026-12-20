import AppKit
import Quartz
import SwiftUI

/// Панель без рамки над строкой меню. Не активирует приложение, живёт на всех рабочих столах
/// и поверх полноэкранных приложений.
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

  /// Окно «Сделать фото на iPhone» система вешает листом на окно кнопки — на прозрачную панель острова.
  /// Лист затемняет всю панель серым и замораживает остров (Alex, 18.12). Перевешиваем его на невидимое окно-хозяина.
  override func beginSheet(_ sheet: NSWindow, completionHandler handler: ((NSApplication.ModalResponse) -> Void)? = nil) {
    if let host = IPhoneImport.shared.sheetHost() {
      komoriLog("айфон: лист с острова перевешен на хозяина")
      host.beginSheet(sheet, completionHandler: handler)
    } else {
      super.beginSheet(sheet, completionHandler: handler)
    }
  }
  override func beginCriticalSheet(_ sheet: NSWindow, completionHandler handler: ((NSApplication.ModalResponse) -> Void)? = nil) {
    if let host = IPhoneImport.shared.sheetHost() {
      komoriLog("айфон: важный лист с острова перевешен на хозяина")
      host.beginCriticalSheet(sheet, completionHandler: handler)
    } else {
      super.beginCriticalSheet(sheet, completionHandler: handler)
    }
  }
  // Окно должно заходить на строку меню — не даём системе его сдвигать.
  override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Клик по неактивной панели сразу доходит до SwiftUI (без «первого клика для фокуса»).
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Корневой вид панели: принимает файлы, брошенные на остров.
final class DropContainer: NSView {
  weak var controller: IslandController?

  override init(frame: NSRect) {
    super.init(frame: frame)
    registerForDraggedTypes([.fileURL, .png, .tiff, .string])
  }

  required init?(coder: NSCoder) { fatalError() }

  /// Перетаскивание из самой Komori (строка полки) обратно на остров не принимаем:
  /// draggingSource не nil только для перетаскивания внутри нашего приложения.
  private func fromSelf(_ s: NSDraggingInfo) -> Bool { s.draggingSource != nil || ShelfStore.shared.draggingOut }

  override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
    fromSelf(sender) ? [] : .copy
  }

  override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
    fromSelf(sender) ? [] : .copy
  }

  /// Карман AirDrop — правые 80 pt зоны приёма (+4 зазора), по центру панели остров.
  private func overPocket(_ s: NSDraggingInfo) -> Bool {
    let p = convert(s.draggingLocation, from: nil)
    let x = p.x - bounds.midX
    komoriLog("drop: x \(Int(x)) от центра, карман AirDrop с \(Int(T.drop.width / 2 - T.pad - AirDropPocket.width - 4))")
    return x > T.drop.width / 2 - T.pad - AirDropPocket.width - 4 && x <= T.drop.width / 2 + 8
  }

  override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    guard !fromSelf(sender) else { return false }
    // Отпустили на кармане AirDrop — системное окно «Кому отправить», на полку не кладём.
    // Решаем по точке, где отпустили, а не по состоянию зоны: к моменту drop опрос мыши уже мог её сбросить.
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

/// Остров на одном экране: панель, наведение с гистерезисом, клик вне, клавиатура.
final class IslandController {
  static let panelSize = CGSize(width: 680, height: 540)

  let screen: NSScreen
  let model: IslandModel
  let panel: IslandPanel
  private var timer: Timer?
  private var globalClick: Any?
  private var localKey: Any?
  private var localScroll: Any?
  /// Жест на трекпаде: nil — ещё не решили, true — горизонтальный (свайп строки), false — вертикальный (прокрутка).
  private var swipeAxis: Bool?
  private var swipeBuzzed = false

  // Наведение (SPEC §4)
  private var lastPoint: CGPoint?
  private var lastTime: CFTimeInterval = 0
  private var openStart: CFTimeInterval?
  private var closeAt: CFTimeInterval?
  private var armed = false
  private var pickerStarted: CFTimeInterval?
  /// После пункта в меню строки курсор стоит там, где было меню, — часто уже за островом.
  /// Не закрываемся, пока курсор не вернётся на остров (или 8 с не пройдут), чтобы можно было, например, утащить фото без фона.
  private var holdAfterMenuUntil: TimeInterval = 0
  private var lastCaps: Bool?
  private var pendingCaps: (on: Bool, at: CFTimeInterval)?
  /// «Caps Lock переключает на ABC» — тогда смену и так покажет индикатор раскладки.
  static var capsSwitchesLayout: Bool { UserDefaults(suiteName: "com.apple.HIToolbox")?.integer(forKey: "TISRomanSwitchState") == 1 }
  private var lastPhase: IslandModel.Phase = .idle

  // Перетаскивание к нотчу
  private var buttonsWereDown = false
  private var dragStartCount = 0
  private var dragActive = false
  /// Открыто системное меню строки полки — остров не сворачивается.
  var menuOpen = false
  /// Отладка: зона приёма показана командой, без настоящего перетаскивания.
  var debugDrop = false
  private var menuObservers: [Any] = []

  init(screen: NSScreen) {
    self.screen = screen
    let hasNotch = screen.safeAreaInsets.top > 0
    var notch = T.notch
    if hasNotch, let l = screen.auxiliaryTopLeftArea, let r = screen.auxiliaryTopRightArea {
      notch = CGSize(width: screen.frame.width - l.width - r.width, height: screen.safeAreaInsets.top)
    }
    // Ручная высота из настроек (у выреза 0 — как сам вырез).
    let ph = Prefs.shared
    if hasNotch, ph.heightNotch > 0 { notch.height = CGFloat(ph.heightNotch) }
    if !hasNotch { notch.height = CGFloat(max(24, min(40, ph.heightPlain))) }
    model = IslandModel(notch: notch, hasNotch: hasNotch)
    let f = screen.frame
    let s = Self.panelSize
    panel = IslandPanel(frame: NSRect(x: f.midX - s.width / 2, y: f.maxY - s.height, width: s.width, height: s.height))
    let host = FirstMouseHostingView(rootView: IslandRoot(model: model, controller: self))
    host.sizingOptions = []
    host.frame = NSRect(origin: .zero, size: s)
    host.autoresizingMask = [.width, .height]
    // Контейнер принимает файлы, брошенные на нотч (сам SwiftUI-слой — внутри).
    let drop = DropContainer(frame: NSRect(origin: .zero, size: s))
    drop.addSubview(host)
    drop.controller = self
    panel.contentView = drop
    panel.orderFrontRegardless()
    applyWindowPrefs()

    model.syncMusic()
    // Полка загружена с диска до создания острова — высоту страницы считаем сразу по числу элементов.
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
          // Выбрали пункт меню, а курсор снаружи — закрываемся через пару секунд (Alex, 17.12; было 8 с).
          self.holdAfterMenuUntil = CACurrentMediaTime() + 1.6
        }
      })
    }
    localScroll = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] e in
      guard let self, e.window === self.panel else { return e }
      if self.handleOpenSwipe(e) { return nil }
      return self.handleSwipe(e) ? nil : e
    }
    localKey = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
      guard let self, e.window === self.panel, self.model.expanded else { return e }
      return self.handleKey(e) ? nil : e
    }
  }

  /// Скрытие с записи экрана и экран блокировки — из настроек.
  func applyWindowPrefs() {
    panel.sharingType = Prefs.shared.hideFromCapture ? .none : .readOnly
    LockScreenSpace.shared.apply([panel], on: Prefs.shared.lockScreen)
  }

  func close() {
    LockScreenSpace.shared.apply([panel], on: false)
    timer?.invalidate()
    if let g = globalClick { NSEvent.removeMonitor(g) }
    if let l = localScroll { NSEvent.removeMonitor(l) }
    if let l = localKey { NSEvent.removeMonitor(l) }
    menuObservers.forEach { NotificationCenter.default.removeObserver($0) }
    panel.orderOut(nil)
  }

  // MARK: - Действия

  func expand(page: Page? = nil) {
    model.expand(byPointer: true, page: page)
    armed = true
    closeAt = nil
    panel.makeKey()
  }

  /// Открыт хоткеем: курсор может быть где угодно, поэтому уход курсора не закрывает остров.
  /// Закрывают тот же хоткей, Esc или клик мимо; как только курсор зайдёт на остров — дальше обычное поведение.
  var keyOpened = false
  /// ⌃⌥T: берём выделение и открываем «Перевод». Ничего не выделено — короткий компакт не нужен, просто молчим.
  func openTranslate() {
    Translator.shared.grabSelection { [weak self] text in
      guard let self, let text else { komoriLog("перевод: нет выделения"); return }
      Translator.shared.start(text)
      self.expand(page: .translate)
      self.keyOpened = true
      self.armed = false
    }
  }

  func expandByKey() {
    expand()
    keyOpened = true
    armed = false
  }

  func collapse() {
    if keyOpened { komoriLog("остров открыт хоткеем, закрываю: \(Thread.callStackSymbols.dropFirst().first ?? "")") }
    keyOpened = false
    model.shelfSwipe = nil
    model.collapse()
    resignKeyIfNeeded()
  }

  private func resignKeyIfNeeded() {
    // Отдаём клавиатуру обратно активному приложению.
    guard panel.isKeyWindow else { return }
    panel.orderOut(nil)
    panel.orderFrontRegardless()
  }

  /// Пипетка: остров сворачивается в compact «Пипетка», дальше системный NSColorSampler.
  func pickColor() {
    resignKeyIfNeeded()
    model.setPicker(true)
    pickerStarted = CACurrentMediaTime()
    // Своя лупа (Loupe.swift): системный NSColorSampler на macOS 27 у Komori не возвращает цвет.
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
      guard let self else { return }
      komoriLog("пипетка: показываю лупу")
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

  /// Конец выбора: цвет на полку (или отмена), компакт пипетки уходит, иконка Dock — тоже.
  func finishPick(_ c: NSColor?) {
    guard model.picker else { return }
    komoriLog("пипетка: \(c.map { $0.hexString } ?? "отмена")")
    if let c { ShelfStore.shared.addColor(c) }
    model.setPicker(false)
    pickerStarted = nil
  }


  /// Свайп двумя пальцами (подсмотрено у Boring Notch, своё): вниз по свёрнутому острову — открыть,
  /// вверх по шапке раскрытого — закрыть. Направление — по пальцам, при любой «естественной» прокрутке.
  private var openSwipe: CGFloat = 0
  /// После закрытия свайпом наведение не открывает остров, пока курсор не уйдёт с него.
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
    // Горизонтальные жесты (строки полки) не трогаем.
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
        // Курсор остаётся над островом — наведение не должно тут же снова открыть peek (Alex, 18.12).
        hoverBlocked = true
        collapse()
      }
      return true
    }
    return false
  }

  private var hoveredShelfItem: ShelfItem? {
    guard model.page == .shelf, let id = model.shelfHover else { return nil }
    return model.store.items.first { $0.id == id }
  }

  /// Свайп строки полки двумя пальцами (Alex, 16.12). Системный swipeActions в панели острова не срабатывал,
  /// поэтому ведём жест сами по scrollWheel: ось решается по первому заметному движению, вертикальное идёт в прокрутку.
  private func handleSwipe(_ e: NSEvent) -> Bool {
    guard model.expanded, model.page == .shelf, e.hasPreciseScrollingDeltas else { return false }
    if !e.momentumPhase.isEmpty { return swipeAxis == true }   // инерцию горизонтального жеста глотаем
    if e.phase.contains(.began) || e.phase.contains(.mayBegin) {
      swipeAxis = nil
      swipeBuzzed = false
      // Палец на другой строке — открытую закрываем.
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
    // Влево пальцами — строка влево при любой настройке «естественной» прокрутки.
    let finger = e.isDirectionInvertedFromDevice ? e.scrollingDeltaX : -e.scrollingDeltaX
    cur = min(0, cur + finger)
    // За порогом удаления — лёгкий «щелчок» трекпада один раз.
    let past = -cur > ShelfSwipe.deleteAt
    if past != swipeBuzzed {
      swipeBuzzed = past
      NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }
    model.shelfSwipe = ShelfSwipe(id: id, dx: cur, tracking: true)
    return true
  }

  private func handleKey(_ e: NSEvent) -> Bool {
    // Вкладка «Перевод»: все клавиши — полю ввода, кроме Esc (закрыть остров) и ⌘, (настройки).
    if model.page == .translator {
      if e.keyCode == 53 { collapse(); return true }
      if e.charactersIgnoringModifiers == ",", e.modifierFlags.contains(.command) { collapse(); SettingsWindow.shared.show(); return true }
      return false
    }
    // Виджеты: Esc — шаг назад (из настроек, галереи, правки), потом закрыть; пока печатают в поле — клавиши полю.
    if model.page == .widgets {
      if e.keyCode == 53 {
        if WidgetStore.shared.mode != .view { model.widgetsBack(); return true }
        collapse(); return true
      }
      if panel.firstResponder is NSTextView { return false }
    }
    // ⌘, — настройки.
    if e.charactersIgnoringModifiers == ",", e.modifierFlags.contains(.command) {
      collapse(); SettingsWindow.shared.show(); return true
    }
    // ⌘A на полке — выделить всё (пачка).
    if e.keyCode == 0, e.modifierFlags.contains(.command), model.page == .shelf, !model.store.items.isEmpty {
      model.shelfSelection = Set(model.store.items.map(\.id)); return true
    }
    // ⌘Z — вернуть последнее удалённое с полки.
    if e.keyCode == 6, e.modifierFlags.contains(.command), model.store.undo != nil {
      model.store.restoreRemoved(); return true
    }
    // Полка: строка под курсором — Space быстрый просмотр, ⌘C, ⇧⌘C, Delete.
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
    case 53: // Esc — сначала снимает пачку, потом закрывает остров
      if model.selecting { model.clearSelection(); return true }
      collapse()
      return true
    case 49: // Space — пауза / играть на странице музыки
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
    case "]": model.stepPage(1)
    case "[": model.stepPage(-1)
    default: return false
    }
    return true
  }

  // MARK: - Файл несут к нотчу

  /// Пока кнопка зажата и меняется drag-pasteboard, идёт перетаскивание. Ближе ~220 pt к нотчу — зона приёма.
  private func trackDrag(_ p: CGPoint, onScreen: Bool, buttons: Bool) {
    let pb = NSPasteboard(name: .drag)
    if buttons && !buttonsWereDown { dragStartCount = pb.changeCount }
    buttonsWereDown = buttons
    if !buttons {
      dragActive = false
      model.store.draggingOut = false
      if model.drop != nil && !debugDrop {
        // Отпустили: performDragOperation уже положил файл — зона схлопывается.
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
      // Карман AirDrop справа: последние 80 pt зоны (+4 зазора).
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

  // MARK: - Наведение с гистерезисом

  /// Прямоугольник по центру верха экрана в координатах «от центра, вниз от верха».
  private func inside(_ size: CGSize, _ p: CGPoint, insetX: CGFloat = 0, insetBottom: CGFloat = 0) -> Bool {
    abs(p.x) <= size.width / 2 + insetX && p.y >= -2 && p.y <= size.height + insetBottom
      || overSatellite(size, p)
  }

  /// Спутник с вкладками слева от раскрытого острова — тоже «остров» для наведения и кликов (с мостиком в зазоре).
  private func overSatellite(_ size: CGSize, _ p: CGPoint) -> Bool {
    guard T.tabsSatellite, model.phase == .expanded, model.page != .translate else { return false }
    let right = -size.width / 2
    if p.x >= right - T.satGapX - T.satW - 2 && p.x <= right && p.y >= -2 && p.y <= T.satTop + T.satH + 2 { return true }
    // Правый спутник «Лимиты»: 44×44 в 10 pt справа, сверху 6 (с мостиком в зазоре).
    let left = size.width / 2
    return p.x >= left && p.x <= left + 10 + 44 + 2 && p.y >= -2 && p.y <= 6 + RightSatellite.height + 2
  }

  /// Страховка высоты полки (Alex, 17.12): раз в 0,5 с сверяем число строк в модели острова с полкой
  /// и высоту нарисованного острова с расчётной. Разошлись дольше секунды — чиним и пишем в лог.
  private var watchNext: CFTimeInterval = 0
  private var renderMismatchSince: CFTimeInterval?
  private func shelfWatchdog(_ now: CFTimeInterval) {
    guard now >= watchNext else { return }
    watchNext = now + 0.5
    let st = model.store
    if st.vanish.isEmpty, model.s.shelfCount != st.items.count {
      komoriLog("страховка: в модели \(model.s.shelfCount) строк, на полке \(st.items.count) — пересчитал")
      model.syncShelf()
    }
    let want = model.size.height, got = model.renderedHeight
    if got > 0, abs(want - got) > 2 {
      if let s = renderMismatchSince {
        if now - s > 1.2 {
          komoriLog("страховка: остров нарисован \(Int(got)), должен \(Int(want)) — перерисовал")
          renderMismatchSince = nil
          model.redraw()
        }
      } else { renderMismatchSince = now }
    } else { renderMismatchSince = nil }
  }

  private func tick() {
    model.syncMusic()
    model.syncTimer()
    SleepTimer.shared.tick()
    model.syncCalendar()
    model.expireTimers()
    // Caps Lock (Figma, флоу 1, 18.12): глобальное состояние модификаторов, без доступа к клавиатуре.
    let caps = NSEvent.modifierFlags.contains(.capsLock)
    // Показываем при любой реальной смене состояния: при «Caps Lock переключает раскладку» её включает долгое нажатие.
    // Короткое нажатие у Alex меняет раскладку, и macOS на миг включает Caps Lock раньше, чем приходит смена языка.
    // Поэтому ждём 0,35 с: пришла смена раскладки или Caps Lock вернулся — индикатор Caps Lock не показываем.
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
    // Страховка: если система так и не ответила, компакт пипетки не висит вечно — через 25 с уходит.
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
    }
    if lastPoint != p || lastPoint == nil {
      lastPoint = p
      lastTime = now
    }

    trackDrag(p, onScreen: onScreen, buttons: buttons)

    let phase = model.phase
    if phase != lastPhase {
      openStart = nil
      closeAt = nil
      let exitSize = model.size
      armed = phase == .peek || (onScreen && inside(exitSize, p, insetX: T.exitInsetX, insetBottom: T.exitInsetBottom))
      if phase == .expanded && model.openedByPointer && !keyOpened { armed = true }
      lastPhase = phase
    }

    // Мышь проходит сквозь панель везде, кроме самого острова.
    let size = model.size
    var overIsland = onScreen && inside(size, p, insetX: 2, insetBottom: 2)
    // Круг split справа от острова тоже кликабелен.
    if model.splitMusic && onScreen && p.x >= size.width / 2 && p.x <= size.width / 2 + 6 + 34 && p.y <= 34 { overIsland = true }
    // Пока тянут строку полки наружу, прозрачная панель 680×540 вокруг острова не должна ловить перетаскивание:
    // иначе она закрывала собой рабочий стол и окна, и бросить файл можно было только далеко от острова (Alex, 17.12).
    let draggingOut = model.store.draggingOut || model.batchDragging
    let wantMouse = draggingOut ? overIsland : overIsland || (phase == .expanded && buttons && panel.isKeyWindow)
    if panel.ignoresMouseEvents == wantMouse { panel.ignoresMouseEvents = !wantMouse }

    switch phase {
    case .banner, .drop, .onboarding:
      // Баннеры и зона приёма наведением не открываются и не закрываются.
      openStart = nil
      closeAt = nil
    case .idle, .compact:
      // Зона входа — сам остров. Нужна пауза 150 мс и медленное движение.
      // Зона эквалайзера в compact — кнопка паузы, она peek не открывает.
      let exempt = phase == .compact && !model.hasTemp && p.x >= size.width / 2 - 44
      let over = onScreen && inside(size, p)
      if !over { hoverBlocked = false }
      // Компакт раскладки появился под курсором: наведение не открывает остров, пока курсор не уйдёт и не вернётся.
      if over && model.s.layout != nil { hoverBlocked = true; openStart = nil }
      // Играющий трек в компакте (Alex, 17.12): наведение показывает название и исполнителя, как при смене трека,
      // и держит их, пока курсор на острове. Нажатие раскрывает плеер.
      let musicHover = phase == .compact && !model.hasTemp && model.s.musicActive
      if model.s.toastHold {
        openStart = nil
        if !over || buttons { model.holdToast(false) }
      } else if musicHover && over && !exempt && !buttons && !hoverBlocked {
        if speed > T.maxIntentSpeed { openStart = now }
        if openStart == nil { openStart = now }
        if let s = openStart, (now - s) * 1000 >= T.hoverOpen {
          openStart = nil
          model.holdToast(true)
        }
      } else if over && !exempt && !buttons && Prefs.shared.hoverOpen && !hoverBlocked {
        if speed > T.maxIntentSpeed { openStart = now }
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
        // Остров только что сжался из-за действия на нём: ждём, пока курсор вернётся, и не закрываемся.
        armed = false
        closeAt = nil
        // Действие на острове (удаление и т.п.), курсор снаружи: после паузы закрываемся сами, не ждём его возвращения.
        holdAfterMenuUntil = model.holdOpenUntil + 0.6
      } else if onScreen && inside(size, p, insetX: T.exitInsetX, insetBottom: T.exitInsetBottom) {
        armed = true
        closeAt = nil
      } else if !armed && phase == .expanded && now < holdAfterMenuUntil {
        closeAt = nil
      } else if buttons || menuOpen || model.picker {
        // Тянем ползунок или открыто меню строки и вышли за остров — не закрываемся, пока кнопка зажата.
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
