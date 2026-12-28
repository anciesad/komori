import AppKit
import KomoriCore
import Carbon.HIToolbox
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
  static var fakeIndex = 0
  private var islands: [IslandController] = []
  private var statusItem: NSStatusItem?

  /// Continuity Camera asks the responder chain who will accept the image; the app delegate is at the end of the chain.
  @objc func validRequestor(forSendType sendType: NSPasteboard.PasteboardType?, returnType: NSPasteboard.PasteboardType?) -> Any? {
    IPhoneImport.shared.validRequestor(forSendType: sendType, returnType: returnType)
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    LegacyMigration.run()
    T.load()
    _ = Prefs.shared
    Prefs.shared.onScreensChange = { [weak self] in self?.buildIslands() }
    CalendarStore.shared.onRemindersChange = { [weak self] in self?.islands.forEach { $0.model.syncCalendar() } }
    Prefs.shared.onWindowsChange = { [weak self] in
      // Leaving the lock-screen space: fresh windows go back to the normal spaces.
      if !Prefs.shared.lockScreen && LockScreenSpace.shared.active { self?.buildIslands() } else { self?.islands.forEach { $0.applyWindowPrefs() } }
    }
    // "Reduce motion" switched in System Settings while Komori runs.
    NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main) { _ in
      Prefs.shared.applyMotion()
    }
    NowPlaying.shared.start()
    AudioOutputs.shared.refresh()
    PowerMonitor.shared.start()
    BrightnessMonitor.shared.start()
    InputSourceMonitor.shared.start()
    LimitsStore.shared.start()
    CallMonitor.shared.onChange = { [weak self] in self?.notchIsland?.model.syncCall() }
    CallMonitor.shared.onMicStart = { [weak self] a in self?.notchIsland?.model.showListening(a) }
    CallMonitor.shared.start()
    FocusMonitor.shared.onChange = { [weak self] m, on in self?.notchIsland?.model.showFocus(m, on: on) }
    FocusMonitor.stopLeftovers()
    FocusMonitor.shared.start()
    IPhoneImport.shared.modelProvider = { [weak self] in self?.notchIsland?.model }
    // ⌃⌥M: global microphone mute (Figma, flow 13). ⌘⇧I: open or close the island.
    // Carbon hotkeys work without Accessibility, unlike a global key monitor.
    // The shortcuts can be changed in the Keys settings (defaults ⇧⌘I, ⌃⌥T, ⌃⌥M).
    HotKeys.shared.register(.mute) { [weak self] in
      if CallMonitor.shared.toggleMute() { self?.notchIsland?.model.showMicrophone(on: !CallMonitor.shared.muted) }
    }
    HotKeys.shared.register(.translate) { [weak self] in
      (self?.pointerIsland ?? self?.notchIsland)?.openTranslate()
    }
    HotKeys.shared.register(.toggle) { [weak self] in
      guard let island = self?.pointerIsland ?? self?.notchIsland else { komoriLog("hotkey: no island"); return }
      komoriLog("hotkey \(HotKeys.shared.combo(.toggle).label): \(island.model.expanded ? "closing" : "opening")")
      if island.model.expanded { island.collapse() } else { island.expandByKey() }
    }
    MediaKeys.shared.start()
    // A macOS permission prompt appears right under the notch: onboarding steps aside, an open island closes.
    Permissions.shared.willPrompt = { [weak self] in
      SettingsWindow.shared.permissionWillPrompt()
      self?.islands.forEach { $0.model.s.onboard != nil ? $0.model.onboardWait() : $0.collapse() }
    }
    AirPodsMonitor.shared.refreshBattery()
    ShelfStore.shared.start()
    WidgetStore.shared.onLayout = { [weak self] in self?.islands.forEach { $0.model.syncWidgets() } }
    WCatalog.warm()
    WidgetStore.shared.start()
    Geo.warm()
    Prefs.shared.updateMirroring()
    buildIslands()
    MainActor.assumeIsolated {
      UpdateCenter.shared.onChange = { [weak self] in self?.notchIsland?.model.syncUpdate() }
      UpdateCenter.shared.checkUpdated()
    }
    _ = Updater.shared
    hookSystemEvents()
    NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
      Prefs.shared.updateMirroring()
      self?.screensChanged()
    }
    setupStatusItem()
    SettingsWindow.shared.restoreAfterPermissionChange()
    // First launch: the island grows out of the notch by itself.
    if !Prefs.shared.onboarded {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in self?.notchIsland?.model.startOnboarding(resume: true) }
    }
    // Debugging without a mouse: `swift scripts/komorictl.swift expand|collapse|peek|route|page2`
    DistributedNotificationCenter.default().addObserver(forName: Notification.Name("komori.debug"), object: nil, queue: .main) { [weak self] n in
      guard let cmd = n.object as? String, let island = self?.islands.first(where: { $0.model.hasNotch }) ?? self?.islands.first else { return }
      switch cmd {
      case "expand": island.model.expand(byPointer: false)
      case "diag": BugReport.copyDiagnostics()
      case "lockon": Prefs.shared.lockScreen = true
      case "lockoff": Prefs.shared.lockScreen = false
      case "collapse": island.collapse()
      case "peek": island.model.setPeek(true)
      case "unpeek": island.model.setPeek(false)
      case "route": island.model.toggleRoute()
      case "page1": island.model.setPage(.music)
      case "page2": island.model.setPage(.shelf)
      case "page3": island.model.setPage(.timer)
      case "page4": island.model.setPage(.calendar)
      case "hold": island.model.holdOpen(30)
      case "sleepsheet": island.model.toggleSleep()
      case "sleep30": SleepTimer.shared.set(30)
      case "sleepoff": SleepTimer.shared.off()
      case "timer": TimerStore.shared.start(minutes: 25, label: "Фокус"); island.model.syncTimer()
      case "timer1": TimerStore.shared.start(minutes: 1, label: "Фокус"); island.model.syncTimer()
      case "plus": TimerStore.shared.addMinute(); island.model.syncTimer()
      case "sleepdry": SleepAction.dryRun = true; TimerStore.shared.sleep = true; TimerStore.shared.start(minutes: 1, label: "Сон"); island.model.syncTimer()
      case "sleeptoggle": TimerStore.shared.sleep.toggle()
      case let c where c.hasPrefix("selday"): CalendarStore.shared.selected = Calendar.current.date(byAdding: .day, value: Int(c.dropFirst(7)) ?? 7, to: Date())
      case "timerstop": TimerStore.shared.cancel(); island.model.syncTimer()
      case "airpods": island.model.showDevice(.airpods)
      case "airdropsent": island.model.showDevice(.airdrop)
      case let c where c.hasPrefix("limitsdemo"):
        let n = Int(c.split(separator: " ").last ?? "") ?? 0
        LimitsStore.shared.demo = n == 0 ? nil : LimitsStore.demoAgents(n)
        LimitsStore.shared.refresh()
      case let c where c.hasPrefix("lang "): Prefs.shared.language = String(c.dropFirst(5))
      case "ccconnect": komoriLog("ccconnect: \(StatusLineHook.claude.connect() ?? "ok")"); LimitsStore.shared.refresh()
      case "agyconnect": komoriLog("agyconnect: \(StatusLineHook.antigravity.connect() ?? "ok")"); LimitsStore.shared.refresh()
      case "agydisconnect": komoriLog("agydisconnect: \(StatusLineHook.antigravity.disconnect() ?? "ok")"); LimitsStore.shared.refresh()
      case "page8": if island.model.s.expanded { island.model.setPage(.translator) } else { island.expand(page: .translator) }
      case "trtype": TabTranslator.shared.input = "The weather is lovely today, let's go for a walk along the river."
      case "lyricson": Prefs.shared.lyrics = true
      case "trword": TabTranslator.shared.input = "run"
      case "trdog": TabTranslator.shared.input = "dog"
      case "trru": TabTranslator.shared.input = "говорить"
      case "trhint": TabTranslator.shared.senses = []; TabTranslator.shared.dictHint = DictSetup.Hint(name: L("Русский") + " — " + "English", enabled: true)
      case "trclear": TabTranslator.shared.clear()
      case "trswap": TabTranslator.shared.swap()
      case "page6": if island.model.s.expanded { island.model.setPage(.call) } else { island.expand(page: .call) }
      case "callfake":
        CallMonitor.shared.fake = CallMonitor.App(bundleID: "us.zoom.xos", name: "Zoom", icon: NSWorkspace.shared.urlForApplication(withBundleIdentifier: "us.zoom.xos").map { NSWorkspace.shared.icon(forFile: $0.path) } ?? NSApp.applicationIconImage)
        island.model.syncCall()
      case let c where c.hasPrefix("callfake "):
        let bid = String(c.dropFirst(9))
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid)
        CallMonitor.shared.fake = CallMonitor.App(bundleID: bid, name: url.map { FileManager.default.displayName(atPath: $0.path) } ?? bid,
                                                  icon: url.map { NSWorkspace.shared.icon(forFile: $0.path) } ?? NSApp.applicationIconImage)
        island.model.syncCall()
      case "callend": CallMonitor.shared.fake = nil; island.model.syncCall()
      case "tap": island.tapIsland()
      // Hints after ⌘C without touching the clipboard: `hint <text>` shows it, `hinttest` logs what each sample becomes.
      case let c where c.hasPrefix("hint "):
        let text = String(c.dropFirst(5))
        Task { @MainActor in
          CopyHints.last = nil
          if let h = await CopyHints.detect(text) { island.model.showHint(h); komoriLog("hint: \(h.kind) → \(h.output ?? "—")") } else { komoriLog("hint: none") }
        }
      case "hintopen": CopyHints.pinOpen = true; island.model.setHintOpen(true)
      case "hintclose": CopyHints.pinOpen = false; island.model.hintHold = false; island.model.setHintOpen(false)
      // Update in the island without a real update: `update card|progress 42|installing|restarting|timer|failed|done|off`.
      case "updatecheck": Updater.shared.check()
      case "updatego": MainActor.assumeIsolated { UpdateCenter.shared.update() }
      case let c where c.hasPrefix("update "): MainActor.assumeIsolated { UpdateCenter.shared.debug(String(c.dropFirst(7))) }
      case "hinttest":
        Task { @MainActor in
          for t in ["#FF6A00", "rgb(255 106 0)", "hsl(25 100% 50%)", "$40", "€12,50", "1 500 ₽", "40 USD", "15:00 PST", "3pm ET", "17:00 МСК",
                    "https://youtu.be/dQw4w9WgXcQ?si=abc123&t=42", "https://example.com/a?utm_source=x&utm_medium=y&id=5", "70°F", "5 ft 11 in",
                    "12 oz", "10 miles", "1240*12+300", "2+2", "+7 999 123-45-67", "10-20", "12/24", "Dec 24", "24.12", "24 декабря",
                    "2026-12-31", "ephemeral", "The weather is lovely today", "просто текст", "12345"] {
            CopyHints.last = nil
            let h = await CopyHints.detect(t)
            komoriLog("hinttest: \(t) → \(h.map { "\($0.kind) | \($0.left) | \($0.right) | out \($0.output ?? "—") | ear \(Int($0.ear))" } ?? "none")")
          }
        }
      case "listenfake": island.model.showListening(CallMonitor.App(bundleID: "com.apple.FaceTime", name: "FaceTime", icon: NSWorkspace.shared.icon(forFile: "/System/Applications/FaceTime.app")))
      case let c where c.hasPrefix("shelfdrop "):
        let path = String(c.dropFirst(10))
        if let it = ShelfStore.shared.items.first(where: { $0.fileURL?.lastPathComponent == (path as NSString).lastPathComponent }) { ShelfStore.shared.remove(it); komoriLog("shelfdrop: ok \(it.fileURL?.path ?? "")") } else { komoriLog("shelfdrop: none") }
      case "sheettest": IPhoneImport.shared.sheetTest()
      case "iphonemenutest": IPhoneImport.shared.testCancel = true; IPhoneImport.shared.showMenu()
      case "photowait": island.model.startPhotoWait()
      case let c where c.hasPrefix("photofake "): island.model.finishPhoto(IPhoneResult(url: URL(fileURLWithPath: String(c.dropFirst(10))), pages: 3))
      case "page5": if island.model.s.expanded { island.model.setPage(.limits) } else { island.expand(page: .limits) }
      case "page9": if island.model.s.expanded { island.model.setPage(.widgets) } else { island.expand(page: .widgets) }
      case let c where c.hasPrefix("w "):
        // Widgets: w demo 1 · w edit · w done · w gallery · w pick crypto · w conf 0 · w detail 0 · w back · w save · w remove 0 · w chip 0 · w set key value · w size full
        let a = c.split(separator: " ").dropFirst().map(String.init)
        let w = WidgetStore.shared
        let n = a.count > 1 ? Int(a[1]) ?? 0 : 0
        switch a.first ?? "" {
        case "demo": w.demo(n)
        case "mix": if a.count > 2 { w.mix(a[1] == "full" ? .full : .half, Array(a.dropFirst(2))) }
        case "edit": w.startEdit()
        case "done": w.done()
        case "gallery": w.openGallery()
        case "pick": if a.count > 1, let k = WidgetKind(rawValue: a[1]) { w.pick(k) }
        case "conf": if w.items.indices.contains(n) { w.configure(w.items[n].id) }
        case "detail": if w.items.indices.contains(n) { w.openDetail(w.items[n].id) }
        case "back": island.model.widgetsBack()
        case "save": w.saveDraft()
        case "remove": if w.items.indices.contains(n) { w.remove(w.items[n].id) }
        case "undo": w.undoRemove()
        case "chip": if w.strip.indices.contains(n) { island.model.openWidget(w.strip[n]) }
        case "sort": if a.count > 1 { w.loadSort = a[1] == "cpu" ? .cpu : a[1] == "net" ? .network : .memory }
        case "picker":
          // w picker city|shortcut|zone|coin|currency [slot]
          switch a.count > 1 ? a[1] : "city" {
          case "shortcut": w.openPicker(.shortcut)
          case "zone": w.openPicker(.zone("tz1"))
          case "coin": w.openPicker(.coin)
          case "currency": w.openPicker(.currency(a.count > 2 ? a[2] : "cur"))
          default: w.openPicker(.city)
          }
        case "cal": CalendarFeed.shared.fake()
        case "offline": WNetState.shared.toggleForced()
        case "search": w.search(a.dropFirst().joined(separator: " "))
        case "period": if a.count > 1 { w.period = a[1]; if let d = w.detailItem { CryptoFeed.shared.loadHistory(CryptoFeed.key(d), period: a[1]) } }
        case "set": if a.count > 2 { w.edit { $0[a[1]] = a.dropFirst(2).joined(separator: " ") } }
        case "size": if a.count > 1 { w.edit { $0.size = a[1] == "full" ? .full : .half } }
        case "strip": w.edit { $0.strip.toggle() }
        case "drag":
          // w drag 0 3: tile 0 is carried to the centre of tile 3 (like with a finger), w drop: released.
          let cells = WidgetLayout(w.items, roundLast: false).cells
          let to = a.count > 2 ? Int(a[2]) ?? 0 : 0
          if cells.indices.contains(n), cells.indices.contains(to) {
            let c = cells[to].rect
            w.dragMoved(w.items[n].id, at: CGPoint(x: c.midX + 20, y: c.midY + 6), grab: CGSize(width: 60, height: 30), cells: cells)
          }
        case "drop": w.dragEnded()
        case "solo":
          // w solo N: only tile N stays in the player strip (to check a single chip).
          for c in w.items where c.strip { w.toggleStrip(c.id) }
          if w.items.indices.contains(n) { w.toggleStrip(w.items[n].id) }
        case "hover": withAnimation(DS.Motion.fadeOut) { w.debugHover.toggle() }
        case "state": komoriLog("widgets: mode \(w.mode.rawValue), tiles \(w.items.count), in strip \(w.strip.count), height \(Int(WidgetsPage.height(w))), island \(Int(island.model.size.height))")
        default: komoriLog("widgets: unknown command \(c)")
        }
      case "limitlow": if let a = LimitsStore.shared.agents.min(by: { $0.lowest < $1.lowest }) { island.model.showLimitLow(a) }
      case "limitreset": if let a = LimitsStore.shared.agents.first, let w = a.windows.first { island.model.showLimitReset(a, w) }
      case "capson": island.model.showLayout(code: "caps:1", icon: nil)
      case "capsoff": island.model.showLayout(code: "caps:0", icon: nil)
      case "layout": if let (c, i) = InputSourceMonitor.current() { komoriLog("layout: \(c), icon \(i.map { "\(Int($0.size.width))×\(Int($0.size.height))" } ?? "none")"); island.model.showLayout(code: c, icon: i) }
      case "airdropclose": ShareCenter.shared.closeSheet()
      case let c where c.hasPrefix("acceptfiles "):
        let pb = NSPasteboard(name: NSPasteboard.Name("komori.test"))
        pb.clearContents()
        pb.writeObjects(c.dropFirst(12).split(separator: "|").map { URL(fileURLWithPath: String($0)) as NSURL })
        island.model.holdOpen(30)
        _ = ShelfStore.shared.accept(pb)
      case "figparse":
        let h = NSPasteboard.general.string(forType: .html) ?? ""
        let t0 = CACurrentMediaTime()
        if let c = FigmaClip.parse(html: h) { komoriLog("figparse: \(c.type) \"\(c.name)\" \(c.size.map { "\(Int($0.width))×\(Int($0.height))" } ?? "-") layers \(c.layers) selected \(c.count) text \(c.text ?? "-") colour \(c.color?.hexString ?? "-") in \(Int((CACurrentMediaTime() - t0) * 1000)) ms") } else { komoriLog("figparse: failed") }
      case let c where c.hasPrefix("airdroptest "): ShareCenter.shared.model = island.model; ShareCenter.shared.anchor = island.panel; ShareCenter.shared.onShare = { [weak island] in island?.collapse() }; ShareCenter.shared.airDrop([URL(fileURLWithPath: String(c.dropFirst(12)))])
      case "toggle": NowPlaying.shared.toggle()
      case "saveart": if let img = NowPlaying.shared.artwork, let t = img.tiffRepresentation, let r = NSBitmapImageRep(data: t), let d = r.representation(using: .png, properties: [:]) { try? d.write(to: URL(fileURLWithPath: NSTemporaryDirectory() + "komori-art.png")); komoriLog("art \(img.size)") }
      case "live": island.model.apply { $0.live.toggle() }
      case "sel": let m = island.model; m.shelfSelection = Set(m.store.items.prefix(2).map(\.id))
      case "unsel": island.model.clearSelection()
      case "onboard": island.model.startOnboarding()
      case "clear": island.model.holdOpen(30); ShelfStore.shared.removeAll()
      case let c where c.hasPrefix("addfile "): island.model.holdOpen(30); ShelfStore.shared.addFile(URL(fileURLWithPath: String(c.dropFirst(8))), source: .dropped)
      case let c where c.hasPrefix("quick "):
        // quick <action number 0…6>: on the first row with "qa-" in its name.
        let a = QuickAction.allCases[Int(c.dropFirst(6)) ?? 0]
        if let it = ShelfStore.shared.items.first(where: { $0.name.hasPrefix("qa-") && $0.source != .komori }) { island.model.holdOpen(30); ShelfStore.shared.run(a, on: it) }
      case "qaclean": island.model.holdOpen(); ShelfStore.shared.remove(ShelfStore.shared.items.filter { $0.name.hasPrefix("qa-") })
      case let c where c.hasPrefix("rmname "): ShelfStore.shared.remove(ShelfStore.shared.items.filter { $0.name == String(c.dropFirst(7)) })
      case "hstate": let st = ShelfStore.shared; komoriLog("hstate items \(st.items.count) model \(island.model.s.shelfCount) vanish \(st.vanish.count) undo \(st.undo?.items.count ?? -1) h \(Int(island.model.size.height)) exp \(island.model.s.expanded) page \(island.model.page) drawn \(Int(island.model.renderedHeight)) temp \(island.model.hasTemp) music \(island.model.s.musicActive) phase \(island.model.phase)")
      case "restore": island.model.holdOpen(30); ShelfStore.shared.restoreRemoved()
      case "fill":
        for hex in ["#FF6B3D", "#4598FF", "#34C759", "#AF52DE", "#FFD60A", "#2457AA"] {
          let c = NSColor(hex: hex) ?? .black
          ShelfStore.shared.add(ShelfItem(kind: .color, source: .dropped, name: hex, detail: c.rgbString, hex: hex))
        }
      case "onnext": island.model.onboardNext()
      case "onend": island.model.finishOnboarding()
      case "settings-shelf": SettingsWindow.shared.show(.shelf)
      case "settings-copy": SettingsWindow.shared.show(.afterCopy)
      case "settings": SettingsWindow.shared.show()
      case "perms": Permissions.shared.dump()
      case "perm screen": Permissions.shared.debugRegisterScreen()
      case "onboard fake": island.model.onboardFake = [:]
      case "onboard real": island.model.onboardFake = nil
      case let c where c.hasPrefix("onboard fake "):
        // onboard fake <step index> granted|denied|notAsked
        let p = c.split(separator: " ")
        if p.count == 4, let i = Int(p[2]) {
          var f = island.model.onboardFake ?? [:]
          f[i] = p[3] == "granted" ? .granted : p[3] == "denied" ? .denied : .notAsked
          island.model.onboardFake = f
        }
      case "onboard wait": island.model.onboardWait()
      case "onboard resume": island.model.onboardResume()
      case "onboard allow":
        if let n = island.model.s.onboard, let k = Permissions.Kind.step(n - 1) { Permissions.shared.request(k); island.model.onboardWait() }
      case let c where c.hasPrefix("onboard ") && Int(c.dropFirst(8)) != nil: island.model.onboardJump(Int(c.dropFirst(8))!)
      case "settings permissions": SettingsWindow.shared.show(.permissions)
      case "settings shelf": SettingsWindow.shared.show(.shelf)
      case "settings close": NSApp.windows.first { $0.isVisible && $0.styleMask.contains(.titled) }?.performClose(nil)
      case "settings-keys": SettingsWindow.shared.show(.keys)
      case "settings banners": SettingsWindow.shared.show(.banners)
      case "settings timer": SettingsWindow.shared.show(.timer)
      case "settings calendar": SettingsWindow.shared.show(.calendar)
      case "settings translate": SettingsWindow.shared.show(.translate)
      case "kbd": island.model.showHUD(HudState(kind: .keyboard, value: KeyboardLight.level ?? 0.5))
      case "kbdlevel": komoriLog("backlight: \(KeyboardLight.level.map { String($0) } ?? "no API")")
      case "lyricsfake": Lyrics.shared.fake()
      case "hotkey": if island.model.expanded { island.collapse() } else { island.expandByKey() }
      case "focuson": island.model.showFocus(FocusMonitor.mode("com.apple.donotdisturb.mode.default"), on: true)
      case "focuswork": island.model.showFocus(FocusMonitor.mode("com.apple.focus.work"), on: true)
      // Only the banner, the microphone isn't touched.
      case "micoff": island.model.showMicrophone(on: false)
      case "micon": island.model.showMicrophone(on: true)
      case "focusoff": island.model.showFocus(FocusMonitor.mode("com.apple.donotdisturb.mode.default"), on: false)
      case "iphonetext": island.model.apply(T.morphOpen) { $0.lineBanner = LineBannerEvent(kind: .iphoneText) }
      case "iphonelink": if let u = URL(string: "https://www.figma.com/community/file/komori") { island.model.apply(T.morphOpen) { $0.photo = IPhoneResult(url: u, pages: 0, link: u) } }
      case "translated": island.model.apply(T.morphOpen) { $0.lineBanner = LineBannerEvent(kind: .translated) }
      case "translatetest": Translator.shared.start("The quick brown fox jumps over the lazy dog, and the island shows the translation right under the camera."); island.expand(page: .translate); island.keyOpened = true
      case "translateword": Translator.shared.start("serendipity"); island.expand(page: .translate); island.keyOpened = true
      case "remfake": CalendarStore.shared.fakeReminders()
      case "np": let np = NowPlaying.shared; komoriLog("np: «\(np.title)» / «\(np.artist)» / «\(np.album)» dur \(np.duration) art \(np.artworkID ?? "-") bundle \(np.bundleID ?? "-") playing \(np.playing) sound \(AudioLevels.shared.bands != nil)")
    case "pos": let np = NowPlaying.shared; komoriLog(String(format: "pos %.2f playing %d", np.position(), np.playing ? 1 : 0))
      case "volume": island.model.showHUD(HudState(kind: .volume, value: AudioOutputs.shared.volume, muted: AudioOutputs.shared.muted))
      case "brightness": island.model.showHUD(HudState(kind: .brightness, value: 0.62))
      case "charging": island.model.showDevice(.charging)
      case "unplugged": island.model.showDevice(.unplugged)
      case "airpods": AirPodsMonitor.shared.refreshBattery { island.model.showDevice(.airpods) }
      case "picker": island.pickColor()
      case "eqhover": withAnimation { island.model.eqHover.toggle() }
      case "fakenext", "fakeprev":
        // Simulate a track change without a command to the player (for recording the animation).
        let np = NowPlaying.shared
        island.model.trackDir = cmd == "fakenext" ? 1 : -1
        let demo: [(String, String, NSColor)] = [("Midnight City", "M83", .systemPurple), ("Nightcall", "Kavinsky", .systemPink), ("Genesis", "Grimes", .systemTeal), ("Everything In Its Right Place (Live in Paris, Remastered 2025)", "Radiohead", .systemOrange)]
        AppDelegate.fakeIndex = (AppDelegate.fakeIndex + (cmd == "fakenext" ? 1 : demo.count - 1)) % demo.count
        let d = demo[AppDelegate.fakeIndex]
        np.title = d.0
        np.artist = d.1
        np.artwork = NSImage(size: NSSize(width: 200, height: 200), flipped: false) { r in
          d.2.setFill(); r.fill()
          NSColor.white.withAlphaComponent(0.25).setFill()
          NSBezierPath(ovalIn: r.insetBy(dx: 50, dy: 50)).fill()
          return true
        }
      case "removebg": if let it = ShelfStore.shared.items.first(where: { $0.hasSubject }) { ShelfStore.shared.removeBackground(it) }
      case "copytext": if let it = ShelfStore.shared.items.first(where: { !($0.lines ?? []).isEmpty }) { ShelfStore.shared.copyText(it) }
      case "rename": if let it = ShelfStore.shared.items.first(where: { !($0.lines ?? []).isEmpty }) { Task { await ShelfStore.shared.rename(it) } }
      case "shelf-color": ShelfStore.shared.add(ShelfItem(kind: .color, source: .clipboard, name: "#5E5CE6", detail: "rgb 94 92 230", hex: "#5E5CE6"))
      case "shelf-text": ShelfStore.shared.add(ShelfItem(kind: .text, source: .clipboard, name: "Team plans from $9 a month", detail: "26 characters", text: "Team plans from $9 a month"))
      case let c where c.hasPrefix("shelf-file "):
        ShelfStore.shared.addFile(URL(fileURLWithPath: String(c.dropFirst(11))), source: .screenshot)
      case let c where c.hasPrefix("dropm "):
        // "dropm 1 /a.png|/b.pdf|/c.jpg": a fan of several files.
        let parts = c.dropFirst(6).split(separator: " ", maxSplits: 1).map(String.init)
        island.debugDrop = true
        let urls = (parts.count > 1 ? parts[1] : "").split(separator: "|").map { URL(fileURLWithPath: String($0)) }
        var d = ShelfStore.dropState(urls, over: parts.first != "0")
        d?.airdrop = parts.first == "2"
        island.model.setDrop(d)
      case let c where c.hasPrefix("drop "):
        // Simulation: a file is carried to the notch (over 0|1), "drop off": carried away.
        // "drop 1 /path/to/file": with that file's preview.
        let parts = c.dropFirst(5).split(separator: " ", maxSplits: 1).map(String.init)
        let arg = parts.first ?? "off"
        let url = parts.count > 1 ? URL(fileURLWithPath: parts[1]) : nil
        island.debugDrop = arg != "off"
        if arg == "off" { island.model.setDrop(nil) } else {
          island.model.setDrop(DropState(over: arg == "1", kind: .png, detail: url.map { ShelfStore.fileDetail($0) } ?? "1440×900 · @2x · 412 KB", url: url, count: 1))
        }
      default: break
      }
    }
  }

  func applicationWillTerminate(_ notification: Notification) {
    FocusMonitor.shared.stop()
    NowPlaying.shared.stop()
  }

  /// One island per screen: on the notched screen it hides in the notch, on an external one it appears when needed.
  private func buildIslands() {
    let old = notchIsland?.model.s
    islands.forEach { $0.close() }
    let draw = Prefs.shared.noNotchScreens != "Не показывать"
    // The notch is a different size in points on different MacBooks and display scalings
    // (185×32 on a 16" MacBook Pro at the default scaling). Every view sizes itself from T.notch, so measure it first.
    T.notch = IslandController.measuredNotch() ?? T.designNotch
    // To try other notch sizes on your own Mac: defaults write io.github.anciesad.komori debugNotch -string "220x38"
    if let v = UserDefaults.standard.string(forKey: "debugNotch")?.split(separator: "x").compactMap({ Double($0) }), v.count == 2 {
      T.notch = CGSize(width: v[0], height: v[1])
    }
    komoriLog("notch: \(Int(T.notch.width))×\(Int(T.notch.height)) pt")
    islands = NSScreen.screens.filter { draw || $0.safeAreaInsets.top > 0 }.map { IslandController(screen: $0) }
    builtFor = Self.layout()
    // New islands start empty. What was going on moves over: first launch, a call, an update.
    guard let old, let m = notchIsland?.model else { return }
    if old.onboard != nil { m.startOnboarding(resume: true) }
    if CallMonitor.shared.inCall { m.syncCall() }
    MainActor.assumeIsolated {
      // The card was on screen and the user hadn't answered: it comes back once more.
      if old.update == .offer { UpdateCenter.shared.shownThisSession = false }
      if UpdateCenter.shared.stage != .none { m.syncUpdate() }
    }
  }

  /// The screens the islands were built for.
  private var builtFor: [ScreenLayout] = []
  private struct ScreenLayout: Equatable { let id: CGDirectDisplayID; let frame: CGRect; let top: CGFloat; let left: CGRect?; let right: CGRect? }
  private static func layout() -> [ScreenLayout] {
    NSScreen.screens.map { ScreenLayout(id: $0.displayID, frame: $0.frame, top: $0.safeAreaInsets.top, left: $0.auxiliaryTopLeftArea, right: $0.auxiliaryTopRightArea) }
  }

  /// macOS also reports changes that move nothing (the Dock, a colour profile, waking up): the islands stay as they are then,
  /// so an open tab or a running banner isn't lost.
  private func screensChanged() {
    guard Self.layout() != builtFor else {
      for i in islands { if let s = NSScreen.screens.first(where: { $0.displayID == i.screen.displayID }) { i.place(on: s) } }
      return
    }
    buildIslands()
  }

  /// The island on the built-in (notched) screen: for device events.
  private var notchIsland: IslandController? { islands.first { $0.model.hasNotch } ?? islands.first }

  /// The island on the screen where the pointer is now: for the HUD.
  private var pointerIsland: IslandController? {
    let p = NSEvent.mouseLocation
    return islands.first { NSMouseInRect(p, $0.screen.frame, false) || $0.screen.frame.contains(CGPoint(x: p.x, y: p.y - 1)) } ?? notchIsland
  }

  private func hookSystemEvents() {
    ShelfStore.shared.onArrive = { [weak self] item, n in
      self?.notchIsland?.model.shelfArrived(item, count: n)
    }
    ShelfStore.shared.onHint = { [weak self] h in self?.notchIsland?.model.showHint(h) }
    MainActor.assumeIsolated { CopyHints.warmRates() }
    ShelfStore.shared.onRepeat = { [weak self] s in self?.notchIsland?.model.repeatCopy(s) ?? false }
    ShelfStore.shared.onChange = { [weak self] in
      self?.islands.forEach { $0.model.syncShelf() }
    }
    AudioOutputs.shared.onVolumeChange = { [weak self] v, muted in
      self?.pointerIsland?.model.showHUD(HudState(kind: .volume, value: v, muted: muted))
    }
    MediaKeys.shared.onKeyboardLight = { [weak self] v in
      self?.notchIsland?.model.showHUD(HudState(kind: .keyboard, value: v))
    }
    BrightnessMonitor.shared.onChange = { [weak self] v in
      self?.notchIsland?.model.showHUD(HudState(kind: .brightness, value: v))
    }
    PowerMonitor.shared.onPlugChange = { [weak self] ac in
      self?.notchIsland?.model.showDevice(ac ? .charging : .unplugged)
    }
    LimitsStore.shared.onLow = { [weak self] a, _ in self?.notchIsland?.model.showLimitLow(a) }
    LimitsStore.shared.onReset = { [weak self] a, w in self?.notchIsland?.model.showLimitReset(a, w) }
    InputSourceMonitor.shared.onChange = { [weak self] code, icon in
      self?.pointerIsland?.model.showLayout(code: code, icon: icon)
    }
    AirPodsMonitor.shared.onConnect = { [weak self] _ in
      self?.notchIsland?.model.showDevice(.airpods)
    }
  }

  private func setupStatusItem() {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    item.button?.image = Self.menuBarMark()
    let menu = NSMenu()
    Prefs.shared.onLanguageChange = { [weak self] in
      guard let self else { return }
      self.statusItem.map { NSStatusBar.system.removeStatusItem($0) }
      self.setupStatusItem()
      SettingsWindow.shared.relabel()
    }
    let st = NSMenuItem(title: L("Настройки…"), action: #selector(openSettings), keyEquivalent: ",")
    st.target = self
    menu.addItem(st)
    let privacy = NSMenuItem(title: L("Режим презентации"), action: #selector(togglePresentation), keyEquivalent: "")
    privacy.tag = 61
    privacy.target = self
    menu.addItem(privacy)
    let ob = NSMenuItem(title: L("Показать первый запуск"), action: #selector(showOnboarding), keyEquivalent: "")
    ob.target = self
    menu.addItem(ob)
    // While an update waits: "Update to 0.1.2" (shown in menuNeedsUpdate).
    let upd = NSMenuItem(title: "", action: #selector(updateNow), keyEquivalent: "")
    upd.target = self
    upd.isHidden = true
    upd.tag = 19
    menu.addItem(upd)
    menu.delegate = self
    menu.addItem(.separator())
    let bug = NSMenuItem(title: L("Сообщить об ошибке…"), action: #selector(reportBug), keyEquivalent: "")
    bug.target = self
    menu.addItem(bug)
    let diag = NSMenuItem(title: L("Скопировать диагностику"), action: #selector(copyDiagnostics), keyEquivalent: "")
    diag.target = self
    menu.addItem(diag)
    menu.addItem(.separator())
    let quit = NSMenuItem(title: L("Выйти из Komori"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    menu.addItem(quit)
    item.menu = menu
    statusItem = item
  }

  @objc private func updateNow() { MainActor.assumeIsolated { UpdateCenter.shared.update() } }

  /// The Komori bat from Resources/Brand, as a one-colour template so macOS tints it for light and dark menu bars.
  /// 18 pt tall: at 16 pt the eyes get lost.
  private static func menuBarMark() -> NSImage? {
    guard let url = Res.url("Brand/menubar-template.svg"), let img = NSImage(contentsOf: url) else {
      return NSImage(systemSymbolName: "capsule.fill", accessibilityDescription: "Komori")
    }
    img.size = NSSize(width: 28, height: 18)
    img.isTemplate = true
    img.accessibilityDescription = "Komori"
    return img
  }

  @objc private func togglePresentation() { Prefs.shared.presentationMode.toggle() }
  @objc private func openSettings() { SettingsWindow.shared.show() }
  @objc private func reportBug() { BugReport.open() }
  @objc private func copyDiagnostics() { BugReport.copyDiagnostics() }
  @objc private func showOnboarding() { notchIsland?.model.startOnboarding() }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()

extension AppDelegate: NSMenuDelegate {
  func menuNeedsUpdate(_ menu: NSMenu) {
    menu.item(withTag: 61)?.state = Prefs.shared.presentationMode ? .on : .off
    guard let item = menu.item(withTag: 19) else { return }
    let (pending, version) = MainActor.assumeIsolated { (UpdateCenter.shared.pending, UpdateCenter.shared.version) }
    item.isHidden = !pending
    item.title = L("Обновить до %@", version)
  }
}
