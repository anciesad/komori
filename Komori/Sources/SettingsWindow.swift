import KomoriCore
import EventKit
import AppKit
import SwiftUI

/// Settings window: like System Settings (Alex, Dec 21), sections in a sidebar on the left, a scrolling grouped form
/// on the right. The toolbar tabs it replaced made the window as tall as the longest section, taller than a 14" screen.
/// Opened from the menu bar menu and with ⌘, over the expanded island.
@Observable final class SettingsNav {
  var section: SettingsView.Section? = .general
}

final class SettingsWindow: NSObject, NSWindowDelegate {
  static let shared = SettingsWindow()
  private var window: NSWindow?
  private let nav = SettingsNav()
  private let resumeKey = "settings.permissionSection"

  // macOS can quit and reopen Komori when the user grants screen recording.
  // A prompt from the island alone must never open a settings window.
  func permissionWillPrompt() {
    guard window?.isVisible == true, window?.isMiniaturized == false else { return }
    UserDefaults.standard.set((nav.section ?? .general).rawValue, forKey: resumeKey)
  }

  func restoreAfterPermissionChange() {
    let defaults = UserDefaults.standard
    guard let value = defaults.string(forKey: resumeKey) else { return }
    defaults.removeObject(forKey: resumeKey)
    guard let section = SettingsView.Section(rawValue: value) else { return }
    show(section)
  }

  // AppKit sends windowWillClose even during Quit & Reopen. Only a close
  // initiated by the user (close button or Command-W) should cancel restoration.
  func windowShouldClose(_ sender: NSWindow) -> Bool {
    UserDefaults.standard.removeObject(forKey: resumeKey)
    return true
  }

  /// Language change: the sidebar and the forms follow by themselves; the window title is AppKit's.
  func relabel() {
    window?.title = L((nav.section ?? .general).rawValue)
    if UserDefaults.standard.string(forKey: resumeKey) != nil { permissionWillPrompt() }
  }

  func show(_ section: SettingsView.Section? = nil) {
    if let section { nav.section = section }
    else if window?.isVisible != true { nav.section = .general }
    if window == nil {
      let host = NSHostingController(rootView: SettingsRoot(nav: nav))
      let w = NSWindow(contentViewController: host)
      w.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
      w.titlebarAppearsTransparent = true
      w.toolbarStyle = .unified
      // Proportions of System Settings; never taller than the screen.
      let vis = NSScreen.main?.visibleFrame.height ?? 900
      w.setContentSize(NSSize(width: 880, height: min(740, vis - 60)))
      w.contentMinSize = NSSize(width: 760, height: 460)
      w.isReleasedWhenClosed = false
      w.hidesOnDeactivate = false
      w.delegate = self
      // The window follows the user to the Space (or full-screen app) they are on. Without it the window stayed on the
      // Space where it was first opened, and "Settings…" from another Space seemed to do nothing (Alex, Dec 21).
      w.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
      window = w
    }
    // Every time it is opened (not when it is already on screen): in the middle of the screen, like a new window (Alex, Dec 21).
    if let w = window, !w.isVisible, let v = (NSScreen.main ?? w.screen)?.visibleFrame {
      w.setFrameOrigin(NSPoint(x: v.midX - w.frame.width / 2, y: v.midY - w.frame.height / 2))
    }
    relabel()
    // An accessory app: the cooperative activate() can be refused when another app is in front, then the window
    // stayed behind it. Ask firmly; the user clicked "Settings…" themselves.
    NSApp.activate(ignoringOtherApps: true)
    window?.makeKeyAndOrderFront(nil)
    window?.orderFrontRegardless()
  }
}

/// Sidebar + detail, the System Settings layout (macOS 27): a search field, sections with coloured glyphs,
/// the version at the bottom of the sidebar, and each pane opening with an icon, a title and a line about it.
struct SettingsRoot: View {
  @Bindable var nav: SettingsNav
  @State private var query = ""
  @State private var hit: String?

  /// Grouped like System Settings: the app, the island's tabs in the island's order, then keys and permissions.
  private static let groups: [[SettingsView.Section]] = [[.general, .appearance, .banners], [.music, .shelf, .afterCopy, .tools], [.keys, .permissions, .about]]
  private static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""

  var body: some View {
    NavigationSplitView {
      // System Settings metrics (Alex's reference, Dec 21): large rows (32 pt) with 22 pt icon tiles, groups split
      // by an empty gap, and a tall search field with air below the traffic lights and above the list.
      Group {
        if query.trimmingCharacters(in: .whitespaces).isEmpty {
          List(selection: Binding<SettingsView.Section?>(get: {
            nav.section?.sidebar
          }, set: { if let section = $0 { nav.section = section == .tools ? .timer : section } })) {
            ForEach(Array(Self.groups.enumerated()), id: \.offset) { _, g in
              SwiftUI.Section {
                ForEach(g) { s in
                  Label { Text(L(s.rawValue)) } icon: { SettingsIcon(section: s, size: 22) }.tag(s)
                }
              }
            }
          }
        } else {
          // Like System Settings: while searching, the sidebar lists the settings themselves with their path.
          let hits = SettingHit.search(query)
          List(hits, selection: $hit) { h in
            HStack(alignment: .top, spacing: 8) {
              SettingsIcon(section: h.section, size: 22)
              VStack(alignment: .leading, spacing: 1) {
                Text(h.title).lineLimit(4).fixedSize(horizontal: false, vertical: true)
                Text(h.path).font(.caption).lineLimit(3).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
              }
            }
            .padding(.vertical, 3)
            .help(h.title + "\n" + h.path)
            .tag(h.id)
          }
          .overlay {
            if hits.isEmpty { Text(L("Ничего не найдено")).foregroundStyle(.secondary) }
          }
          .onChange(of: hit) { _, id in
            if let h = hits.first(where: { $0.id == id }) { nav.section = h.section == .tools ? .timer : h.section }
          }
        }
      }
      .environment(\.sidebarRowSize, .large)
      .safeAreaInset(edge: .top, spacing: 0) { SidebarSearch(text: $query) }
      .safeAreaInset(edge: .bottom, spacing: 0) {
        Text("Komori \(Self.version)")
          .font(.system(size: 11)).foregroundStyle(.tertiary)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, 20).padding(.bottom, 14)
      }
      // In an NSHostingController the split view ignores the ideal width alone and opened ~145 pt wide (Alex, Dec 21).
      .frame(minWidth: 250, idealWidth: 260)
      .navigationSplitViewColumnWidth(min: 250, ideal: 260, max: 320)
      .toolbar(removing: .sidebarToggle)
    } detail: {
      let s = nav.section ?? .general
      VStack(spacing: 0) {
        if s.sidebar == .tools {
          Picker(L("Выбери раздел"), selection: Binding(get: { nav.section ?? .timer }, set: { nav.section = $0 })) {
            ForEach(SettingsView.Section.toolPages) { page in Text(L(page.rawValue)).tag(page) }
          }.labelsHidden().pickerStyle(.segmented).padding([.horizontal, .top])
        }
        SettingsView(section: s).id(s)
      }
        .navigationTitle(L(s.rawValue))
    }
    .onChange(of: query) { hit = nil }
    .onChange(of: nav.section) { SettingsWindow.shared.relabel() }
  }
}

/// One search result: a setting (or a whole section), its section's icon and its path.
struct SettingHit: Identifiable {
  let section: SettingsView.Section
  let title: String
  let path: String
  var id: String { section.rawValue + "/" + title }

  static func search(_ query: String) -> [SettingHit] {
    let q = query.trimmingCharacters(in: .whitespaces).lowercased()
    var out: [SettingHit] = []
    for s in SettingsView.Section.allCases {
      if L(s.rawValue).localizedStandardContains(q) || s.rawValue.localizedStandardContains(q) { out.append(SettingHit(section: s, title: L(s.rawValue), path: L("Раздел настроек"))) }
      for (t, g) in s.index where [t, L(t), g.map { L($0) } ?? ""].contains(where: { $0.localizedStandardContains(q) }) {
        out.append(SettingHit(section: s, title: L(t), path: L(s.rawValue) + (g.map { " → " + L($0) } ?? "")))
      }
    }
    return out
  }
}

/// The sidebar search of System Settings: a tall rounded field, not the small toolbar one `.searchable` gives.
private struct SidebarSearch: View {
  @Binding var text: String
  var body: some View {
    HStack(spacing: 6) {
      Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
      TextField(L("Поиск"), text: $text).textFieldStyle(.plain)
      if !text.isEmpty {
        Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }.buttonStyle(.plain)
      }
    }
    .font(.system(size: 14))
    .padding(.horizontal, 10)
    .frame(height: 30)
    .background(Capsule().fill(Color.primary.opacity(0.07)))
    .overlay(Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
    .padding(.horizontal, 10)
    .padding(.top, 8)
    .padding(.bottom, 12)
  }
}

/// A System Settings icon: a rounded tile with a glyph, following "Icon and widget style" in Appearance.
/// Default: a coloured tile with a white glyph; Dark (and tinted/clear): a dark tile with a coloured glyph.
struct SettingsIcon: View {
  let symbol: String
  let tint: Color
  let size: CGFloat
  init(symbol: String, tint: Color, size: CGFloat) { self.symbol = symbol; self.tint = tint; self.size = size }
  init(section: SettingsView.Section, size: CGFloat) { self.init(symbol: section.symbol, tint: section.tint, size: size) }
  private static var darkStyle: Bool {
    let t = UserDefaults.standard.string(forKey: "AppleIconAppearanceTheme") ?? ""
    return t.contains("Dark") || t.contains("Clear") || t.contains("Tinted")
  }
  var body: some View {
    let dark = Self.darkStyle
    let shape = RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
    ZStack {
      if dark {
        shape.fill(LinearGradient(colors: [Color(white: 0.2), Color(white: 0.1)], startPoint: .top, endPoint: .bottom))
        shape.strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5)
      } else {
        shape.fill(tint.gradient)
      }
      // The glyph fits in 60% of the tile, as in System Settings (Alex, Dec 21: they were too big).
      Image(systemName: symbol)
        .resizable().scaledToFit()
        .fontWeight(.semibold)
        .frame(width: size * 0.6, height: size * 0.6)
        .foregroundStyle(dark ? AnyShapeStyle(tint.gradient) : AnyShapeStyle(.white))
    }
    .frame(width: size, height: size)
  }
}

/// The top of a pane, like General in System Settings: an icon tile, the title and what lives here.
struct SectionHero: View {
  let section: SettingsView.Section
  let banner: Prefs.Banner
  var body: some View {
    VStack(spacing: 8) {
      if [.appearance, .music, .shelf, .banners].contains(section) {
        SettingsPreview(section: section, banner: banner)
      } else {
        SettingsIcon(section: section, size: 40)
      }
      Text(L(section.rawValue)).font(.system(size: 17, weight: .bold))
      if section == .about {
        Text("Komori " + (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""))
          .foregroundStyle(.secondary)
      }
    }
    .frame(maxWidth: .infinity)
    .padding(.vertical, 10)
  }
}

struct SettingsView: View {
  enum Section: String, CaseIterable, Identifiable {
    case general = "Основные", banners = "Баннеры", shelf = "Полка", music = "Плеер", timer = "Таймер", calendar = "Календарь"
    case limits = "Лимиты", translate = "Перевод", keys = "Сочетания клавиш", permissions = "Разрешения", afterCopy = "После копирования"
    case appearance = "Внешний вид", about = "О Komori", tools = "Инструменты"
    static let toolPages: [Self] = [.timer, .calendar, .limits, .translate]
    var sidebar: Self { Self.toolPages.contains(self) ? .tools : self }
    var id: String { rawValue }
    var symbol: String {
      switch self {
      case .appearance: "paintbrush.fill"
      case .tools: "square.grid.2x2.fill"
      case .about: "info.circle.fill"
      case .general: "gearshape.fill"
      case .banners: "bell.badge.fill"
      case .timer: "timer"
      case .calendar: "calendar"
      case .translate: "character.bubble.fill"
      case .afterCopy: "doc.on.clipboard.fill"
      case .shelf: "tray.fill"
      case .music: "music.note"
      case .limits: "sparkles"
      case .keys: "keyboard.fill"
      case .permissions: "hand.raised.fill"
      }
    }
    var tint: Color {
      switch self {
      case .appearance: .purple
      case .tools: .orange
      case .about: .gray
      case .general: .gray
      case .banners: .red
      case .timer: .orange
      case .calendar: .red
      case .translate: .cyan
      case .afterCopy: .green
      case .shelf: .blue
      case .music: .pink
      case .limits: .orange
      case .keys: .indigo
      case .permissions: .blue
      }
    }
    /// The settings in this section for the sidebar search: (row title, group header). Russian keys, shown through L().
    var index: [(String, String?)] {
      switch self {
      case .general:
        [("Язык", nil), ("Запускать при входе", nil), ("Проверять обновления автоматически", "Обновления"), ("Версия", "Обновления")]
      case .tools: []
      case .about:
        [
         ("Сообщить об ошибке…", "Ошибка или идея"), ("Скопировать диагностику", "Ошибка или идея")]
      case .appearance:
        [("Экран без выреза", nil), ("Скрывать личные данные", "Режим презентации"), ("Автоматически при повторе экрана", "Режим презентации"),
         ("На экране с вырезом", "Высота острова"), ("На экране без выреза", "Высота острова"),
         ("Скрывать на скриншотах и записи экрана", "Видимость"), ("Показывать на экране блокировки", "Видимость"),
         ("Прятать в полноэкранном режиме", "Видимость"),
         ("Открывать наведением", "Остров"), ("Задержка наведения", "Остров"), ("Какую вкладку открывать", "Остров"),
         ("Уменьшить движение", "Остров")]
      case .shelf:
        [("Копирование в Figma", "Что ловить"), ("Экспорт в Загрузки", "Что ловить"), ("Скриншоты ⌘⇧4", "Что ловить"),
         ("Цвет и текст из буфера", "Что ловить"), ("Буфер с iPhone на полку", "Что ловить"),
         ("Хранить", nil), ("Файлы", nil), ("Придумывать имена скриншотам", nil)]
      case .music:
        (!MediaBrowser.installed.isEmpty ? [("Вкладки браузера", "вкладки YouTube и Twitch")] : [])
          + [("Открывать источник нажатием на обложку", nil), ("Менять громкость прокруткой по обложке", nil), ("Переключать источники смахиванием", nil), ("Пауза по нажатию на волну", nil), ("Живой эквалайзер", "Эквалайзер"), ("Текст песни в плеере", "LRCLIB")]
      case .banners:
        BannerRow.all.map { ($0.title, $0.group) }
      case .timer:
        [("Длительность по умолчанию", nil), ("Звук в конце", nil), ("Усыплять Mac", "Таймер сна")]
      case .calendar:
        [("Показывать календари", nil), ("Напоминания", nil), ("Первый день недели", nil)]
      case .translate:
        [("Переводить на", nil), ("Варианты слов", nil)]
      case .afterCopy:
        [("При копировании показывать", "Подсказки"), ("Принимать повторным ⌘C", "Подсказки"), ("Сколько показывать", "Подсказки")]
          + HintRows.kinds.map { ($0.1, "Что распознавать") }
          + [("Основная валюта", "Как показывать"), ("Единицы", "Как показывать"), ("Ссылки", "Как показывать")]
      case .limits:
        [("Claude", nil), ("ChatGPT", nil), ("Claude Code", "Читать лимиты"), ("Antigravity", "Читать лимиты")]
      case .keys:
        HotKeys.Name.allCases.map { ($0.title, "Везде") } + [("Свайп двумя пальцами по острову", "Везде")]
          + SettingsView.keys.map { ($0.1, "Над раскрытым островом") }
      case .permissions:
        Permissions.Kind.onboarding.filter { $0 != .browser }.map { ($0.title, nil) }
          + MediaBrowser.installed.map { ($0.displayName, "Доступ к браузерам") }
      }
    }
  }
  let section: Section
  @State private var showBrowserAccess = false
  @State private var previewBanner: Prefs.Banner = .volume
  @Bindable private var p = Prefs.shared
  private let perms = Permissions.shared

  var body: some View {
    Form {
      SwiftUI.Section { SectionHero(section: section, banner: previewBanner) }
      detail
    }
      .formStyle(.grouped)
      .onAppear { perms.watch(true) }
      .onDisappear { perms.watch(false) }
  }

  @ViewBuilder private var detail: some View {
    switch section {
    case .general:
      SwiftUI.Section {
        Picker(L("Язык"), selection: $p.language) {
          Text("English").tag("en")
          Text("Русский").tag("ru")
        }
        Toggle(L("Запускать при входе"), isOn: Binding(get: { _ = p.loginTick; return p.launchAtLogin }, set: { p.launchAtLogin = $0 }))

      }
      SwiftUI.Section(L("Обновления")) {
        UpdatesRows()
      }
    case .tools: EmptyView()
    case .about:
      SwiftUI.Section {
        BugReportRow()
      } header: {
        Text(L("Ошибка или идея"))
      } footer: {
        Text(L("Откроет форму на GitHub с версией, macOS и разрешениями. Диагностика: последние строки журнала без текста в кавычках, путей и адресов. Её можно приложить к отчёту."))
          .multilineTextAlignment(.leading).padding(.horizontal, 10).frame(maxWidth: .infinity, alignment: .leading)
          .font(.caption).foregroundStyle(.secondary)
      }
    case .appearance:
      SwiftUI.Section(L("Высота острова")) {
        Picker(L("Экран без выреза"), selection: $p.noNotchScreens) {
          Text(L("Рисовать вырез 185×32")).tag("Рисовать нотч 185×32")
          Text(L("Не показывать")).tag("Не показывать")
        }
        Picker(L("На экране с вырезом"), selection: $p.heightNotch) {
          Text(L("Как вырез")).tag(0)
          ForEach([30, 32, 34, 36, 38], id: \.self) { Text(L("%d pt", $0)).tag($0) }
        }
        Picker(L("На экране без выреза"), selection: $p.heightPlain) {
          ForEach([24, 26, 28, 30, 32, 34, 36, 38, 40], id: \.self) { Text(L("%d pt", $0)).tag($0) }
        }
        .disabled(p.noNotchScreens == "Не показывать")
      }
      SwiftUI.Section {
        Toggle(L("Скрывать личные данные"), isOn: $p.presentationMode)
        Toggle(L("Автоматически при повторе экрана"), isOn: $p.mirrorPrivacy)
      } header: { Text(L("Режим презентации")) } footer: {
        Text(L("В панели останутся только системные индикаторы. Перед демонстрацией отдельного окна включи режим вручную."))
      }
      SwiftUI.Section(L("Видимость")) {
        Toggle(isOn: $p.hideFromCapture) { Text(L("Скрывать на скриншотах и записи экрана")); Text(L("остров виден только вам")) }
        Toggle(isOn: $p.lockScreen) { Text(L("Показывать на экране блокировки")); Text(L("музыка и зарядка видны, пока Mac заблокирован")) }
        Toggle(isOn: $p.hideInFullScreen) { Text(L("Прятать в полноэкранном режиме")); Text(L("фильм или видео на весь экран: остров появится, если навести на вырез")) }
      }
      SwiftUI.Section(L("Остров")) {
        Toggle(isOn: $p.hoverOpen) { Text(L("Открывать наведением")); Text(L("иначе только кликом")) }
        Picker(L("Задержка наведения"), selection: $p.hoverDelay) {
          ForEach([100, 150, 250, 400], id: \.self) { Text(L("%d мс", $0)).tag($0) }
        }
        .disabled(!p.hoverOpen)
        Picker(selection: $p.openTab) {
          ForEach(["Последнюю", "Самую живую", "Музыку", "Полку"], id: \.self) { Text(L($0 == "Самую живую" ? "Автоматически" : $0 == "Музыку" ? "Плеер" : $0)).tag($0) }
        } label: { Text(L("Какую вкладку открывать")); Text(L("«Последнюю» — всегда ту, что была открыта перед закрытием")) }
      }
      SwiftUI.Section {
        Picker(L("Уменьшить движение"), selection: $p.reduceMotion) {
          ForEach(["Как в системе", "Всегда", "Никогда"], id: \.self) { Text(L($0)).tag($0) }
        }
      }
    case .shelf:
      SwiftUI.Section(L("Что ловить")) {
        Toggle(L("Копирование в Figma"), isOn: $p.catchFigma)
        Toggle(L("Экспорт в Загрузки"), isOn: $p.catchDownloads)
        Toggle(L("Скриншоты ⌘⇧4"), isOn: $p.catchScreens)
        // Both need the Downloads and Desktop folders: say so here instead of silently catching nothing.
        if perms.state(.folders) != .granted, p.catchDownloads || p.catchScreens {
          LabeledContent {
            Button(perms.state(.folders) == .denied ? L("Открыть Настройки") : L("Разрешить")) {
              if perms.state(.folders) == .denied { perms.openSettings(.folders) } else { perms.request(.folders) }
            }
          } label: {
            Text(L("Нет доступа к папкам")); Text(L("экспорт и скриншоты не попадут на полку"))
          }
        }
        Toggle(L("Цвет и текст из буфера"), isOn: $p.catchClipboard)
        Toggle(isOn: $p.iphoneClipboard) { Text(L("Буфер с iPhone на полку")); Text(L("скопированное на телефоне, с пометкой «с iPhone»")) }
      }
      SwiftUI.Section {
        Picker(L("Хранить"), selection: $p.keepHours) {
          Text(L("1 час")).tag(1); Text(L("24 часа")).tag(24); Text(L("7 дней")).tag(168)
        }
        Picker(selection: $p.arrivalBanner) {
          ForEach(["Полный баннер", "Только компакт"], id: \.self) { Text(L($0 == "Только компакт" ? "Компактный вид" : $0)).tag($0) }
        } label: { Text(L("Файлы")); Text(L("скриншоты, экспорт из Figma, Загрузки, перетащенное")) }
        Toggle(isOn: $p.aiNames) { Text(L("Придумывать имена скриншотам")); Text(L("на устройстве, по тексту на картинке")) }
      }
    case .banners:
      ForEach(BannerRow.groups, id: \.self) { g in
        SwiftUI.Section(L(g)) {
          ForEach(BannerRow.all.filter { $0.group == g }) { r in
            Toggle(isOn: Binding(get: { p.banner(r.kind) }, set: { previewBanner = r.kind; p.setBanner(r.kind, $0) })) {
              Text(L(r.title))
              if let n = r.note { Text(L(n)) }
            }
          }
        }
      }
    case .timer:
      SwiftUI.Section {
        Picker(L("Длительность по умолчанию"), selection: $p.timerMinutes) {
          ForEach([1, 5, 10, 15, 25, 30, 45, 60], id: \.self) { Text(L("%d мин", $0)).tag($0) }
        }
        Picker(L("Звук в конце"), selection: $p.timerSound) {
          Text(L("Без звука")).tag("")
          Divider()
          ForEach(Self.sounds, id: \.self) { Text($0).tag($0) }
        }
        .onChange(of: p.timerSound) { _, n in if !n.isEmpty { NSSound(named: n)?.play() } }
      }
      SwiftUI.Section(L("Таймер сна")) {
        Toggle(isOn: $p.sleepMac) { Text(L("Усыплять Mac")); Text(L("после паузы музыки, иначе только пауза")) }
      }
    case .calendar:
      CalendarRows(p: p)
    case .translate:
      TranslateRows()
    case .afterCopy:
      HintRows(p: p)
    case .music:
      SwiftUI.Section(L("Быстрые действия в плеере")) {
        Toggle(L("Открывать источник нажатием на обложку"), isOn: $p.compactSource)
        Toggle(L("Менять громкость прокруткой по обложке"), isOn: $p.compactVolume)
        Toggle(L("Переключать источники смахиванием"), isOn: $p.compactSwipe)
        Toggle(L("Пауза по нажатию на волну"), isOn: $p.compactPause)
      }
      SwiftUI.Section {
        if !MediaBrowser.installed.isEmpty {
          Toggle(isOn: $p.browserTabs) {
            Text(L("Вкладки браузера"))
            Text(L("Вкладки YouTube и Twitch из поддерживаемых браузеров отображаются отдельно. Для загрузки обложек Komori передаёт YouTube идентификаторы видео."))
          }
          .onChange(of: p.browserTabs) { showBrowserAccess = p.browserTabs }
          if p.browserTabs {
            DisclosureGroup(L("Доступ к браузерам"), isExpanded: $showBrowserAccess) { BrowserAccessRows() }
          }
        }
        Toggle(isOn: $p.liveEq) { Text(L("Живой эквалайзер")); Text(L("волна в такт звуку, нужна запись звука")) }
        Toggle(isOn: $p.lyrics) { Text(L("Текст песни в плеере")); Text(L("строка под названием, из открытой базы LRCLIB")) }
      }
    case .limits:
      SwiftUI.Section {
        Toggle(isOn: $p.limitsClaude) { Text("Claude"); Text(L("из приложения Claude для Mac, только чтение")) }
        Toggle(isOn: $p.limitsChatGPT) { Text("ChatGPT"); Text(L("из журналов Codex: CLI, приложение и расширение, только чтение")) }
      }
      SwiftUI.Section {
        StatusLineConnectRow(hook: .claude)
        if StatusLineHook.antigravity.installed || StatusLineHook.antigravity.connected {
          StatusLineConnectRow(hook: .antigravity)
        }
      } header: { Text(L("Читать лимиты")) } footer: {
        Text(L("Показываем только установленных агентов. Komori ничего не отправляет и никуда не входит.")).foregroundStyle(.secondary)
          .multilineTextAlignment(.leading).padding(.horizontal, 10).frame(maxWidth: .infinity, alignment: .leading)
      }
    case .keys:
      SwiftUI.Section {
        ForEach(HotKeys.Name.allCases) { n in LabeledContent(n.title) { HotKeyRecorder(name: n) } }
        VStack(alignment: .leading, spacing: 2) { Text(L("Свайп двумя пальцами по острову")); Text(L("вниз — открыть, вверх — закрыть")).font(.caption).foregroundStyle(.secondary) }
      } header: {
        Text(L("Везде"))
      } footer: {
        Text(L("Нажмите на сочетание и введите новое. ⌫ выключает, Esc отменяет.")).font(.caption).foregroundStyle(.secondary)
          .multilineTextAlignment(.leading).padding(.horizontal, 10).frame(maxWidth: .infinity, alignment: .leading)
      }
      SwiftUI.Section(L("Над раскрытым островом")) {
        ForEach(Self.keys, id: \.0) { k in LabeledContent(k.1) { Text(k.0).foregroundStyle(.secondary).monospaced() } }
      }
    case .permissions:
      SwiftUI.Section {
        ForEach(Permissions.Kind.onboarding.filter { $0 != .browser }) { k in
          HStack(spacing: 10) {
            SettingsIcon(symbol: k.symbol, tint: k.tint, size: 22)
            VStack(alignment: .leading, spacing: 1) {
              Text(k.title)
              Text(k.note).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            // Three states: allowed; never asked (the button shows the macOS prompt);
            // refused (macOS won't ask again, the button opens System Settings on the right page).
            if perms.isRequesting(k) {
              ProgressView().controlSize(.small)
              Button(L("Открыть Настройки")) { perms.openSettings(k) }
            } else {
              switch perms.state(k) {
              case .granted:
                Label(L("Разрешено"), systemImage: "checkmark.circle.fill").foregroundStyle(.secondary)
              case .notAsked:
                Button(L("Разрешить")) { perms.request(k) }
              case .denied:
                Text(L("Отказано")).foregroundStyle(.secondary)
                Button(L("Открыть Настройки")) { perms.openSettings(k) }
              }
            }
          }
        }
        if !MediaBrowser.installed.isEmpty {
          DisclosureGroup(L("Доступ к браузерам"), isExpanded: $showBrowserAccess) { BrowserAccessRows() }
        }
      } footer: {
        VStack(alignment: .leading, spacing: 6) {
          Text(L("Komori ничего не записывает и не отправляет. Всё обрабатывается на Mac.")).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading)
          // Accessibility and screen recording take a dragged app (or "+") if Komori isn't in their list.
          Button(L("Komori нет в списке? Перетащи его туда из Finder")) { Permissions.revealApp() }
            .buttonStyle(.link).font(.caption)
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
      }
    }
  }

  /// System alert sounds for the timer, as in Sound settings.
  static let sounds: [String] = {
    let dir = URL(fileURLWithPath: "/System/Library/Sounds")
    let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
    return names.filter { $0.hasSuffix(".aiff") }.map { String($0.dropLast(5)) }.sorted()
  }()

  /// Computed, not stored: the language can change while Komori runs.
  static var keys: [(String, String)] { [
    ("1 – 4", L("Плеер, полка, таймер, календарь")), ("5 – 7", L("Виджеты, лимиты, перевод")), ("[ ]", L("Соседняя вкладка")), ("Space", L("Пауза или быстрый просмотр")),
    ("⌘C", L("Скопировать строку")), ("⇧⌘C", L("Скопировать текст")), ("⌫", L("Удалить строку")),
    ("⌘A", L("Выделить всю полку")), ("⌘Z", L("Вернуть удалённое")), ("⌘,", L("Настройки")), ("Esc", L("Снять выделение / закрыть")),
  ] }
}


/// Settings → Banners: one switch per event the island shows in the notch.
struct BannerRow: Identifiable {
  let kind: Prefs.Banner
  let title: String
  var note: String?
  let group: String
  var id: String { kind.rawValue }
  static let groups = ["Звук и экран", "Клавиатура", "Устройства", "Остальное"]
  static let all: [BannerRow] = [
    BannerRow(kind: .volume, title: "Громкость", note: "Если выключить, появится индикатор macOS.", group: "Звук и экран"),
    BannerRow(kind: .brightness, title: "Яркость", note: "Если выключить, появится индикатор macOS.", group: "Звук и экран"),
    BannerRow(kind: .keyboard, title: "Подсветка клавиатуры", group: "Звук и экран"),
    BannerRow(kind: .layout, title: "Раскладка", group: "Клавиатура"),
    BannerRow(kind: .caps, title: "Caps Lock", group: "Клавиатура"),
    BannerRow(kind: .charging, title: "Зарядка", note: "Подключение и отключение питания", group: "Устройства"),
    BannerRow(kind: .airpods, title: "AirPods", note: "Уровень заряда при подключении", group: "Устройства"),
    BannerRow(kind: .airdrop, title: "AirDrop", note: "файл отправлен", group: "Устройства"),
    BannerRow(kind: .focus, title: "Фокусирование", note: "режим включился или выключился", group: "Остальное"),
    BannerRow(kind: .microphone, title: "Микрофон", note: "Использование микрофона и переключение звука с клавиатуры", group: "Остальное"),
    BannerRow(kind: .limits, title: "Лимиты", note: "заканчиваются или обновились", group: "Остальное"),
  ]
}

/// Settings → Calendar: which calendars the island shows, reminders, the first weekday.
private struct CalendarRows: View {
  @Bindable var p: Prefs
  @State private var cals: [EKCalendar] = []
  private let store = CalendarStore.shared
  var body: some View {
    SwiftUI.Section {
      Toggle(isOn: $p.reminders) { Text(L("Напоминания")); Text(L("Отмечать напоминания выполненными прямо в календаре")) }
      Picker(L("Первый день недели"), selection: $p.weekStart) {
        Text(L("Понедельник")).tag(2)
        Text(L("Воскресенье")).tag(1)
        Text(L("Как в системе")).tag(0)
      }
    }
    SwiftUI.Section {
      if cals.isEmpty {
        LabeledContent {
          Button(L("Разрешить")) { store.allow() }
        } label: {
          Text(L("Нет доступа к календарям")); Text(L("Для выбора календарей нужен доступ."))
        }
      }
      ForEach(cals, id: \.calendarIdentifier) { c in
        Toggle(isOn: Binding(get: { !p.calendarsHidden.contains(c.calendarIdentifier) },
                             set: { on in if on { p.calendarsHidden.remove(c.calendarIdentifier) } else { p.calendarsHidden.insert(c.calendarIdentifier) } })) {
          HStack(spacing: 8) {
            Circle().fill(Color(nsColor: c.color ?? .gray)).frame(width: 10, height: 10)
            VStack(alignment: .leading, spacing: 1) {
              Text(c.title)
              Text(c.source.title).font(.caption).foregroundStyle(.secondary)
            }
          }
        }
      }
    } header: { Text(L("Показывать календари")) }
    .onAppear { cals = store.eventCalendars() }
    // The answer to the macOS prompt can take any time.
    .onChange(of: store.access) { _, _ in cals = store.eventCalendars() }
    .onReceive(NotificationCenter.default.publisher(for: .EKEventStoreChanged)) { _ in cals = store.eventCalendars() }
  }
}

/// Settings → Translate: the target language (the same one the header menu in the island sets) and word options.
private struct TranslateRows: View {
  @Bindable private var tr = Translator.shared
  /// The target as listed: the default comes from the system locale (ru-AM), the list has plain "ru".
  private var current: String {
    let id = tr.to.minimalIdentifier
    if tr.targets.contains(where: { $0.minimalIdentifier == id }) { return id }
    return tr.targets.first { $0.languageCode == tr.to.languageCode }?.minimalIdentifier ?? id
  }
  var body: some View {
    SwiftUI.Section {
      Picker(L("Переводить на"), selection: Binding(get: { current }, set: { tr.to = Locale.Language(identifier: $0) })) {
        if !tr.targets.contains(where: { $0.minimalIdentifier == current }) {
          Text(Translator.name(tr.to)).tag(current)
        }
        ForEach(tr.targets, id: \.minimalIdentifier) { Text(Translator.name($0)).tag($0.minimalIdentifier) }
      }
      DictStatusRow()
    } footer: {
      Text(L("Тот же язык, что во вкладке «Перевод». Если текст уже на нём, переводим на второй язык пары."))
        .font(.caption).foregroundStyle(.secondary)
        .multilineTextAlignment(.leading).padding(.horizontal, 10).frame(maxWidth: .infinity, alignment: .leading)
    }
  }
}

/// "Word options": whether a bilingual dictionary is enabled first in Dictionary (sense chips in the Translate tab).
private struct DictStatusRow: View {
  @State private var hint = DictSetup.settingsStatus
  var body: some View {
    LabeledContent {
      HStack(spacing: 8) {
        if hint != nil { Button(L("Открыть Словарь")) { DictSetup.openDictionary() } }
      }
    } label: {
      Text(L("Варианты слов"))
      Text(hint.map { L("Перетащите «%@» в начало списка в настройках «Словаря»", $0.name) } ?? L("другие значения слова чипами под переводом"))
    }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
      hint = DictSetup.settingsStatus
      if hint == nil { DictSetup.hidden = false }
    }
  }
}

/// Settings → General → Updates: the version, automatic checks and a manual check (Sparkle).
private struct UpdatesRows: View {
  @State private var automatic = Updater.shared.automatic
  var body: some View {
    if Updater.shared.available {
      Toggle(L("Проверять обновления автоматически"), isOn: $automatic)
        .onChange(of: automatic) { _, v in Updater.shared.automatic = v }
    }
    let c = UpdateCenter.shared
    LabeledContent(L("Версия")) {
      HStack(spacing: 8) {
        if c.checking { ProgressView().controlSize(.small) }
        else if let n = c.checkNote { Text(n).foregroundStyle(.secondary) }
        Text(Updater.version).foregroundStyle(.secondary).monospacedDigit()
        if Updater.shared.available {
          Button(L("Проверить сейчас")) { Updater.shared.check() }.disabled(c.checking)
        }
      }
    }
    if c.pending {
      LabeledContent(L("Доступна %@", c.version)) {
        Button(UpdateLook.updateWord) { c.update() }
      }
    }
    if !Updater.shared.available {
      Text(L("Обновления работают в сборках с GitHub")).font(.caption).foregroundStyle(.secondary)
    }
  }
}

/// Settings → General: report a bug on GitHub, copy diagnostics.
private struct BugReportRow: View {
  @State private var copied = false
  var body: some View {
    HStack {
      Button(L("Сообщить об ошибке…")) { BugReport.open() }
      Button(copied ? L("Диагностика скопирована") : L("Скопировать диагностику")) {
        BugReport.copyDiagnostics()
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copied = false }
      }
      Spacer()
      Button(L("Поддержать Komori…")) { BugReport.openSupport() }
    }
  }
}

/// «После копирования»: hints after ⌘C (Figma flow 18, settings frame).
struct HintRows: View {
  @Bindable var p: Prefs
  static let kinds: [(CopyHint.Kind, String, String)] = [
    (.color, "Цвет", "paintpalette"), (.money, "Деньги", "dollarsign.circle"), (.time, "Время с часовым поясом", "clock"),
    (.link, "Ссылки", "link"), (.units, "Единицы", "ruler"), (.math, "Примеры", "plus.forwardslash.minus"),
    (.translate, "Перевод", "character.bubble"), (.date, "Даты", "calendar"),
  ]

  var body: some View {
    SwiftUI.Section(L("Подсказки")) {
      Picker(selection: $p.afterCopy) {
        ForEach(["Подсказку или «Скопировано»", "Только подсказки", "Ничего"], id: \.self) { Text(L($0)).tag($0) }
      } label: { Text(L("При копировании показывать")); Text(L("одно копирование, одна карточка у камеры")) }
      Toggle(isOn: $p.hintRepeat) { Text(L("Принимать повторным ⌘C")); Text(L("или кликни по острову")) }
      Picker(L("Сколько показывать"), selection: $p.hintSeconds) {
        ForEach([2, 3, 5], id: \.self) { Text(L("%d с", $0)).tag($0) }
      }
    }
    SwiftUI.Section(L("Что распознавать")) {
      ForEach(Self.kinds, id: \.0) { k in
        Toggle(isOn: Binding(get: { !p.hintsOff.contains(k.0.rawValue) },
                             set: { on in p.hintsOff = on ? p.hintsOff.filter { $0 != k.0.rawValue } : p.hintsOff + [k.0.rawValue] })) {
          Label(L(k.1), systemImage: k.2)
        }
      }
    }
    .disabled(p.afterCopy == "Ничего")
    SwiftUI.Section(L("Как показывать")) {
      Picker(L("Основная валюта"), selection: $p.hintCurrency) {
        Text(L("По региону Mac") + (Locale.current.currency.map { " (\($0.identifier))" } ?? "")).tag("")
        ForEach(WCurrencies.popular.map(\.code), id: \.self) { c in Text(WCurrencies.name(c) + " (\(c))").tag(c) }
      }
      Picker(L("Единицы"), selection: $p.hintUnits) {
        Text(L("По региону Mac")).tag("")
        Text(L("Метрические")).tag("Метрические")
        Text(L("Американские")).tag("Американские")
      }
      Picker(selection: $p.hintLinks) {
        ForEach(["Только предлагать", "Чистить сразу"], id: \.self) { Text(L($0 == "Чистить сразу" ? "Очищать автоматически" : $0)).tag($0) }
      } label: { Text(L("Ссылки")); Text(L("utm, fbclid, si и другие хвосты")) }
    }
    .disabled(p.afterCopy == "Ничего")
    SwiftUI.Section {
      Text(L("Молчит на паролях (1Password, Bitwarden, Связка ключей), на тексте длиннее 500 символов и на том, что Komori копирует сам."))
        .foregroundStyle(.secondary)
    }
  }
}

/// A local sample only. No device changes, clipboard reads or real notifications.
private struct SettingsPreview: View {
  let section: SettingsView.Section
  let banner: Prefs.Banner
  private let p = Prefs.shared
  @State private var replay = 0
  @State private var open = false
  @State private var plain = false
  @Environment(\.accessibilityReduceMotion) private var reduced
  private var height: CGFloat {
    guard section == .appearance else { return T.notch.height }
    return plain ? CGFloat(p.heightPlain) : (p.heightNotch == 0 ? (IslandController.measuredNotch()?.height ?? T.notch.height) : CGFloat(p.heightNotch))
  }
  private var hud: HudKind? {
    switch banner {
    case .volume: .volume
    case .brightness: .brightness
    case .keyboard: .keyboard
    default: nil
    }
  }
  private var device: DeviceEvent.Kind? {
    switch banner {
    case .charging: .charging
    case .airpods: .airpods
    case .airdrop: .airdrop
    default: nil
    }
  }
  private var sample: ShelfItem {
    let item = ShelfItem(kind: .png, source: .dropped, name: example, detail: "1200 × 800")
    item.thumbnail = NSImage(systemSymbolName: "photo.fill", accessibilityDescription: nil)
    return item
  }
  private var example: String {
    if section == .shelf { return L("Пример файла") + ".png" }
    if section == .banners { return L(BannerRow.all.first { $0.kind == banner }?.title ?? "") }
    return "Komori"
  }
  private var visible: Bool {
    if section == .appearance && plain && p.noNotchScreens == "Не показывать" { return false }
    return open && (section != .banners || p.banner(banner))
  }
  private var icon: String {
    switch section {
    case .shelf: return "photo.fill"
    case .banners:
      switch banner {
      case .volume: return "speaker.wave.2.fill"
      case .brightness: return "sun.max.fill"
      case .charging: return "battery.100.bolt"
      case .keyboard, .layout, .caps: return "keyboard.fill"
      case .airpods: return "airpodspro"
      case .airdrop: return "airplayaudio"
      case .focus: return "moon.fill"
      case .microphone: return "mic.fill"
      case .limits: return "chart.bar.fill"
      }
    default: return "music.note"
    }
  }
  var body: some View {
    let large = visible && (section == .banners || (section == .shelf && p.arrivalBanner == "Полный баннер"))
    Button { replay += 1 } label: {
      ZStack(alignment: .top) {
        LinearGradient(colors: [.indigo.opacity(0.64), .cyan.opacity(0.35)], startPoint: .topLeading, endPoint: .bottomTrailing)
        Group {
          if visible && section == .banners, let hud {
            HudView(hud: HudState(kind: hud, value: 0.68))
          } else if visible && section == .banners, let device {
            DeviceBannerView(event: DeviceEvent(kind: device), power: .shared, pods: .shared)
              .id(replay).frame(width: IslandModel.lineBanner.width, height: IslandModel.lineBanner.height)
          } else if visible && section == .shelf {
            if large {
              ShelfBannerView(item: sample).id(replay)
                .scaleEffect(0.8, anchor: .top).frame(width: 320, height: 68, alignment: .top)
            } else {
              ShelfCompactView(item: sample, width: 250)
                .transition(.offset(y: -24).combined(with: .opacity))
            }
          } else {
            compact(large: large)
          }
        }
        .environment(\.colorScheme, .dark)
        .background(IslandShape(radius: 14, shoulder: 5).fill(.black))
        .opacity(plain && !visible ? 0 : 1)
        .animation(reduced || T.reducedMotion ? nil : .spring(duration: 0.36), value: visible)
        .animation(reduced || T.reducedMotion ? nil : .easeInOut(duration: 0.2), value: height)
        .transaction { if reduced || T.reducedMotion { $0.disablesAnimations = true; $0.animation = nil } }
      }.frame(height: 82).clipShape(RoundedRectangle(cornerRadius: 12))
    }
    .buttonStyle(.plain).help(L("Нажми, чтобы повторить")).accessibilityLabel(L("Предпросмотр"))
    .onChange(of: p.heightPlain) { plain = true }
    .onChange(of: p.noNotchScreens) { plain = true }
    .onChange(of: p.heightNotch) { plain = false }
    .onChange(of: p.bannersOff) { replay += 1 }
    .onChange(of: p.keepHours) { replay += 1 }
    .onChange(of: p.catchDownloads) { replay += 1 }
    .onChange(of: p.catchScreens) { replay += 1 }
    .onChange(of: p.catchClipboard) { replay += 1 }
    .onChange(of: p.iphoneClipboard) { replay += 1 }
    .onChange(of: p.aiNames) { replay += 1 }
    .onChange(of: p.catchFigma) { replay += 1 }
    .onChange(of: p.arrivalBanner) { replay += 1 }
    .task(id: replay) {
      guard !reduced && !T.reducedMotion else { open = true; return }
      open = false
      do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
      open = true
    }
  }

  private func compact(large: Bool) -> some View {
    VStack(spacing: 0) {
      HStack {
        Image(systemName: icon)
        Spacer()
        if section == .music {
          if p.liveEq && (reduced || T.reducedMotion) {
            Image(systemName: "waveform")
          } else if p.liveEq {
            Equalizer(playing: true, mode: .eq, barW: 2, gap: 2, height: 16)
          } else {
            Image(systemName: "play.fill")
          }
        } else {
          Image(systemName: "checkmark")
        }
      }.padding(.horizontal, 12).frame(height: height).opacity(visible ? 1 : 0)
      if large { Text(example).font(.system(size: 12, weight: .medium)).padding(.bottom, 9) }
    }
    .foregroundStyle(.white)
    .frame(width: visible ? 250 : 180)
  }
}

private struct BrowserAccessRows: View {
  private let permissions = Permissions.shared
  private let player = NowPlaying.shared

  var body: some View {
    Text(L("Для каждого браузера macOS запрашивает доступ отдельно. Если браузер закрыт, Komori откроет его для запроса."))
      .font(.caption).foregroundStyle(.secondary)
    ForEach(MediaBrowser.installed) { browser in
      HStack {
        VStack(alignment: .leading, spacing: 2) {
          Text(browser.displayName)
          if player.failedBrowsers.contains(browser) {
            Text(L("Нет связи с браузером. Доступ можно проверить в разделе «Автоматизация» в настройках macOS."))
              .font(.caption).foregroundStyle(.secondary)
          } else if player.limitedBrowsers.contains(browser) {
            Text(L("Стрелка в плеере открывает вкладку с видео."))
              .font(.caption).foregroundStyle(.secondary)
          }
        }
        Spacer()
        if permissions.isRequesting(.browser, browser: browser) {
          ProgressView().controlSize(.small)
          Button(L("Открыть Настройки")) { permissions.openSettings(.browser) }
        } else if permissions.browserStates[browser] == .granted {
          Label(L("Разрешено"), systemImage: "checkmark.circle.fill").foregroundStyle(.secondary)
        } else {
          Button(permissions.browserStates[browser] == .denied ? L("Открыть Настройки") : L("Разрешить")) {
            permissions.requestBrowser(browser)
          }
        }
      }
    }
  }
}
