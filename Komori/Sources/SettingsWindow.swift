import AppKit
import SwiftUI

/// Settings window: like System Settings (Alex, Dec 21), sections in a sidebar on the left, a scrolling grouped form
/// on the right. The toolbar tabs it replaced made the window as tall as the longest section, taller than a 14" screen.
/// Opened from the menu bar menu and with ⌘, over the expanded island.
@Observable final class SettingsNav {
  var section: SettingsView.Section? = .general
}

final class SettingsWindow {
  static let shared = SettingsWindow()
  private var window: NSWindow?
  private let nav = SettingsNav()

  /// Language change: the sidebar and the forms follow by themselves; the window title is AppKit's.
  func relabel() {
    window?.title = L((nav.section ?? .general).rawValue)
  }

  func show(_ section: SettingsView.Section = .general) {
    nav.section = section
    if window == nil {
      let host = NSHostingController(rootView: SettingsRoot(nav: nav))
      let w = NSWindow(contentViewController: host)
      w.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
      w.titlebarAppearsTransparent = true
      w.toolbarStyle = .unified
      w.setContentSize(NSSize(width: 720, height: 580))
      w.contentMinSize = NSSize(width: 640, height: 420)
      w.isReleasedWhenClosed = false
      w.setFrameAutosaveName("KomoriSettings")
      // The window follows the user to the Space (or full-screen app) they are on. Without it the window stayed on the
      // Space where it was first opened, and "Settings…" from another Space seemed to do nothing (Alex, Dec 21).
      w.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
      if w.frame.origin == .zero { w.center() }
      window = w
    }
    relabel()
    // An accessory app: the cooperative activate() can be refused when another app is in front, then the window
    // stayed behind it. Ask firmly; the user clicked "Settings…" themselves.
    NSApp.activate(ignoringOtherApps: true)
    window?.makeKeyAndOrderFront(nil)
    window?.orderFrontRegardless()
  }
}

/// Sidebar + detail, the System Settings layout.
struct SettingsRoot: View {
  @Bindable var nav: SettingsNav
  var body: some View {
    NavigationSplitView {
      List(SettingsView.Section.allCases, selection: $nav.section) { s in
        Label(L(s.rawValue), systemImage: s.symbol).tag(s)
      }
      .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 240)
      .toolbar(removing: .sidebarToggle)
    } detail: {
      let s = nav.section ?? .general
      SettingsView(section: s)
        .id(s)
        .navigationTitle(L(s.rawValue))
    }
    .onChange(of: nav.section) { SettingsWindow.shared.relabel() }
  }
}

struct SettingsView: View {
  enum Section: String, CaseIterable, Identifiable {
    case general = "Основные", shelf = "Полка", music = "Музыка", limits = "Лимиты", keys = "Клавиши", permissions = "Разрешения"
    var id: String { rawValue }
    var symbol: String {
      switch self {
      case .general: "gearshape"
      case .shelf: "tray"
      case .music: "music.note"
      case .limits: "sparkles"
      case .keys: "keyboard"
      case .permissions: "lock.shield"
      }
    }
  }
  let section: Section
  @Bindable private var p = Prefs.shared
  private let perms = Permissions.shared

  var body: some View {
    Form { detail }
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
        Picker(L("Экран без выреза"), selection: $p.noNotchScreens) {
          Text(L("Рисовать вырез 185×32")).tag("Рисовать нотч 185×32")
          Text(L("Не показывать")).tag("Не показывать")
        }
      }
      SwiftUI.Section(L("Обновления")) {
        UpdatesRows()
      }
      SwiftUI.Section {
        BugReportRow()
      } header: {
        Text(L("Ошибка или идея"))
      } footer: {
        Text(L("Откроет форму на GitHub с версией, macOS и разрешениями. Диагностика: последние строки журнала без текста в кавычках, путей и адресов. Её можно приложить к отчёту."))
          .font(.caption).foregroundStyle(.secondary)
      }
      SwiftUI.Section(L("Перевод")) {
        DictStatusRow()
      }
      SwiftUI.Section(L("Высота острова")) {
        Picker(L("На экране с вырезом"), selection: $p.heightNotch) {
          Text(L("Как вырез")).tag(0)
          ForEach([30, 32, 34, 36, 38], id: \.self) { Text(L("%d pt", $0)).tag($0) }
        }
        Picker(L("На экране без выреза"), selection: $p.heightPlain) {
          ForEach([24, 26, 28, 30, 32, 34, 36, 38, 40], id: \.self) { Text(L("%d pt", $0)).tag($0) }
        }
        .disabled(p.noNotchScreens == "Не показывать")
      }
      SwiftUI.Section(L("Видимость")) {
        Toggle(isOn: $p.hideFromCapture) { Text(L("Скрывать на скриншотах и записи экрана")); Text(L("остров виден только вам")) }
        Toggle(isOn: $p.lockScreen) { Text(L("Показывать на экране блокировки")); Text(L("музыка и зарядка видны, пока Mac заблокирован")) }
      }
      SwiftUI.Section(L("Остров")) {
        Toggle(isOn: $p.hoverOpen) { Text(L("Открывать наведением")); Text(L("иначе только кликом")) }
        Picker(L("Задержка наведения"), selection: $p.hoverDelay) {
          ForEach([100, 150, 250, 400], id: \.self) { Text(L("%d мс", $0)).tag($0) }
        }
        .disabled(!p.hoverOpen)
        Picker(selection: $p.openTab) {
          ForEach(["Последнюю", "Самую живую", "Музыку", "Полку"], id: \.self) { Text(L($0)).tag($0) }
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
            Button(perms.state(.folders) == .denied ? L("Открыть Настройки") : L("Разрешить")) { perms.request(.folders) }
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
        Picker(selection: $p.copyBanner) {
          ForEach(["Только компакт", "Полный баннер"], id: \.self) { Text(L($0)).tag($0) }
        } label: { Text(L("Копирование и пипетка")); Text(L("что показать у камеры, когда скопировал текст или взял цвет")) }
        Picker(selection: $p.arrivalBanner) {
          ForEach(["Полный баннер", "Только компакт"], id: \.self) { Text(L($0)).tag($0) }
        } label: { Text(L("Файлы")); Text(L("скриншоты, экспорт из Figma, Загрузки, перетащенное")) }
        Toggle(isOn: $p.aiNames) { Text(L("Придумывать имена скриншотам")); Text(L("на устройстве, по тексту на картинке")) }
      }
    case .music:
      SwiftUI.Section {
        Toggle(isOn: $p.liveEq) { Text(L("Живой эквалайзер")); Text(L("волна в такт звуку, нужна запись звука")) }
        Toggle(isOn: $p.lyrics) { Text(L("Текст песни в плеере")); Text(L("строка под названием, из открытой базы LRCLIB")) }
        LabeledContent(L("После паузы")) { Text(L("5 с у камеры, потом прячется")).foregroundStyle(.secondary) }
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
      }
    case .keys:
      SwiftUI.Section {
        ForEach(HotKeys.Name.allCases) { n in LabeledContent(n.title) { HotKeyRecorder(name: n) } }
        LabeledContent(L("Свайп двумя пальцами по острову")) { Text(L("вниз — открыть, вверх — закрыть")).foregroundStyle(.secondary) }
      } header: {
        Text(L("Везде"))
      } footer: {
        Text(L("Нажмите на сочетание и введите новое. ⌫ выключает, Esc отменяет.")).font(.caption).foregroundStyle(.secondary)
      }
      SwiftUI.Section(L("Над раскрытым островом")) {
        ForEach(Self.keys, id: \.0) { k in LabeledContent(k.1) { Text(k.0).foregroundStyle(.secondary).monospaced() } }
      }
    case .permissions:
      SwiftUI.Section {
        ForEach(Permissions.Kind.allCases) { k in
          HStack(spacing: 10) {
            Image(systemName: k.symbol).font(DS.Typo.labelStrong).foregroundStyle(.white)
              .frame(width: 22, height: 22)
              .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(k.tint))
            VStack(alignment: .leading, spacing: 1) {
              Text(k.title)
              Text(k.note).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            // Three states: allowed; never asked (the button shows the macOS prompt);
            // refused (macOS won't ask again, the button opens System Settings on the right page).
            switch perms.state(k) {
            case .granted:
              Label(L("Разрешено"), systemImage: "checkmark.circle.fill").foregroundStyle(.secondary)
            case .notAsked:
              Button(L("Разрешить")) { perms.request(k) }
            case .denied:
              Text(L("Отказано")).foregroundStyle(.secondary)
              Button(L("Открыть Настройки")) { perms.request(k) }
            }
          }
        }
      } footer: {
        VStack(spacing: 6) {
          Text(L("Komori ничего не записывает и не отправляет. Всё обрабатывается на Mac.")).font(.caption).foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
          // Accessibility and screen recording take a dragged app (or "+") if Komori isn't in their list.
          Button(L("Komori нет в списке? Перетащи его туда из Finder")) { Permissions.revealApp() }
            .buttonStyle(.link).font(.caption)
        }
        .frame(maxWidth: .infinity)
      }
    }
  }

  static let keys: [(String, String)] = [
    ("1 / 2", L("Музыка / Полка")), ("[ ]", L("Соседняя вкладка")), ("Space", L("Пауза или быстрый просмотр")),
    ("⌘C", L("Скопировать строку")), ("⇧⌘C", L("Скопировать текст")), ("⌫", L("Удалить строку")),
    ("⌘A", L("Выделить всю полку")), ("⌘Z", L("Вернуть удалённое")), ("⌘,", L("Настройки")), ("Esc", L("Снять выделение / закрыть")),
  ]
}


/// "Word options": whether a bilingual dictionary is enabled first in Dictionary (sense chips in the Translate tab).
private struct DictStatusRow: View {
  @State private var hint = DictSetup.settingsStatus
  var body: some View {
    LabeledContent {
      HStack(spacing: 8) {
        Text(hint == nil ? L("включено") : L("нужно настроить")).foregroundStyle(.secondary)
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
    LabeledContent(L("Версия")) {
      HStack(spacing: 8) {
        Text(Updater.version).foregroundStyle(.secondary).monospacedDigit()
        if Updater.shared.available {
          Button(L("Проверить обновления")) { Updater.shared.check() }
        }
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
