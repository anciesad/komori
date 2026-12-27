import SwiftUI

/// First launch (Figma, section 08): the island grows out of the notch: hello, permissions
/// (each can be skipped), "not granted" with a link to System Settings, "done", and it collapses into the notch.
struct OnboardView: View {
  @Bindable var model: IslandModel
  private let perms = Permissions.shared

  private var step: Int { model.s.onboard ?? 0 }
  private var kind: Permissions.Kind? { (1...Permissions.Kind.count).contains(step) ? Permissions.Kind.step(step - 1) : nil }

  var body: some View {
    VStack(spacing: 0) {
      header
      ZStack(alignment: .top) {
        page
          .id("\(step)-\(model.s.onboardDenied)")
          .transition(.asymmetric(
            insertion: .opacity.combined(with: .offset(x: 16)).animation(T.spring(T.contentIn).delay(0.06)),
            removal: .opacity.combined(with: .offset(x: -16)).animation(DS.Motion.hover)))
      }
      .padding(.horizontal, T.pad)
      .padding(.bottom, T.pad)
    }
    .frame(width: T.expandedWidth)
    .fixedSize(horizontal: false, vertical: true)
    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { model.onboardHeight($0) }
    .frame(maxHeight: .infinity, alignment: .top)
    .foregroundStyle(.white)
    // Moving on when macOS reports the access is the model's job (a timer, on any page): see OnboardFlow.
  }

  // MARK: Header: "Komori" on the left, on the right "Hello", step dots or "Done".

  private var header: some View {
    HStack {
      Text("Komori").font(DS.Typo.label).foregroundStyle(DS.Ink.secondary)
      Spacer()
      if step == Permissions.Kind.count + 1 {
        EmptyView()
      } else if step == 0 {
        Text(L("Привет")).font(DS.Typo.label).foregroundStyle(DS.Ink.secondary)
      } else {
        HStack(spacing: 2) {
          ForEach(1...Permissions.Kind.count, id: \.self) { i in
            Capsule().fill(Color.white.opacity(i == step ? 1 : 0.3)).frame(width: i == step ? 12 : 4, height: 4)
          }
        }
        .animation(T.spring(T.contentIn), value: step)
      }
    }
    .padding(.horizontal, T.pad + 2)
    .frame(height: 32)
    .padding(.bottom, 6)
  }

  // MARK: Pages

  @ViewBuilder private var page: some View {
    if step == 0 {
      VStack(spacing: 12) {
        Card(h: 132, fill: DS.Fill.tonal) { GrowIllustration() }
        Title(L("Это Komori. Вырез с камерой вверху экрана теперь показывает музыку, заряд и ловит то, что ты копируешь"))
        Tiles([("music-note-bold", L("Плеер"), nil), ("inbox-bold", L("Полка"), nil), ("bolt-bold", L("Зарядка"), DS.Palette.green)])
        Note(L("Выбери, какие функции включить. Любой шаг можно пропустить и вернуться к нему в настройках."))
        WideButton(L("Начать"), primary: true) { model.onboardNext() }
      }
    } else if let k = kind, model.s.onboardDenied {
      VStack(spacing: 12) {
        Card(h: 84) { DeniedSwitch() }
        Title(Self.denied[k.rawValue].0)
        Note(Self.denied[k.rawValue].1)
        // These two lists have a "+" and take a dragged app: the way out if Komori still isn't there.
        if k == .accessibility || k == .screen { NotListed() }
        HStack(spacing: 8) {
          WideButton(L("Пропустить"), primary: false) { model.onboardNext() }
          // System Settings opens in the middle of the screen: step aside and wait for the switch there.
          WideButton(L("Открыть Настройки"), primary: true) { perms.openSettings(k); model.onboardWait() }
        }
      }
    } else if let k = kind {
      let c = Self.copy[k.rawValue]
      VStack(spacing: 12) {
        Card(h: 168) { DialogIllustration(kind: k) }
        Title(c.title)
        Tiles(c.tiles)
        Note(c.note)
        HStack(spacing: 8) {
          WideButton(L("Позже"), primary: false) { model.onboardNext() }
          // The island steps aside by itself when a macOS prompt is about to appear; with System Settings we do it here.
          WideButton(L("Разрешить"), primary: true) { perms.request(k); model.onboardWait() }
        }
      }
    } else {
      VStack(spacing: 12) {
        Card(h: 72) {
          ZStack {
            Circle().fill(DS.Palette.green.opacity(0.18)).frame(width: 48, height: 48)
            Solar("check-circle-bold", size: 26, color: DS.Palette.green)
          }
        }
        Title(L("Наведи курсор на вырез с камерой вверху экрана, и Komori откроется"))
        ForEach(Array(stride(from: 0, to: Permissions.Kind.count, by: 4)), id: \.self) { offset in
          let row = Permissions.Kind.onboarding.dropFirst(offset).prefix(4)
          Tiles(row.map { ($0.icon, $0.short, nil) }, checks: row.map { perms.granted[$0] == true })
        }
        WideButton(L("Готово"), primary: true) { model.finishOnboarding() }
      }
    }
  }

  static var copy: [(title: String, tiles: [(String, String, Color?)], note: String)] { [
    (L("Разреши Komori управлять громкостью, яркостью и подсветкой с клавиатуры и ставить видео в браузере на паузу"),
     [("volume-loud-bold", L("Громкость"), nil), ("sun-2-bold", L("Яркость"), nil), ("keyboard-bold", L("Подсветка"), nil)],
     L("macOS откроет Настройки. Включи там Komori и вернись сюда, мы заметим сами.")),
    (L("Komori покажет заряд AirPods и переключит на них звук одним нажатием"),
     [("airbuds-bold", "AirPods", nil), ("airbuds-case-linear", L("Кейс"), nil), ("laptop-minimalistic-bold-duotone", "MacBook", nil)],
     L("Нажми «Разрешить», когда macOS спросит про Bluetooth.")),
    (L("Полка будет ловить экспорт из Figma и свежие скриншоты"),
     [("download-minimalistic-linear", L("Загрузки"), nil), ("monitor-linear", L("Рабочий стол"), nil), ("camera-minimalistic-linear", "⌘⇧4", nil)],
     L("macOS спросит два раза: про Загрузки и про Рабочий стол.")),
    (L("Пипетка покажет цвет под курсором и увеличит участок экрана"),
     [("pipette-linear", L("Пипетка"), nil), ("shield-check-linear", L("Без записи"), nil)],
     L("Включи Komori в разделе записи экрана. Изображение остаётся на Mac.")),
    (L("Календарь в острове покажет события дня и напоминания, их можно отмечать выполненными"),
     [("calendar-bold", L("События"), nil), ("checklist-minimalistic-linear", L("Напоминания"), nil), ("check-circle-bold", L("Галочки"), nil)],
     L("macOS спросит два раза: про календари и про напоминания.")),
    (L("Эквалайзер будет двигаться в такт музыке"), [(Permissions.Kind.audio.icon, L("Звук системы"), nil)], L("Komori анализирует системный звук на Mac и не сохраняет запись.")),
    (L("Проверь, как выглядишь перед звонком"), [(Permissions.Kind.camera.icon, L("Камера"), nil)], L("Проверь изображение с камеры. Komori не записывает видео.")),
    (L("Переключайся между вкладками YouTube и Twitch прямо в плеере"), [(Permissions.Kind.browser.icon, L("Браузер"), nil)], L("Komori запросит доступ к браузеру по умолчанию. Другие браузеры можно подключить в настройках плеера.")),
    (L("Управляй Spotify, даже когда играет другое приложение"), [(Permissions.Kind.spotify.icon, "Spotify", nil)], L("Komori откроет Spotify и запросит разрешение на управление.")),
    (L("Управляй Apple Music из выреза"), [(Permissions.Kind.music.icon, "Apple Music", nil)], L("Komori откроет Музыку и запросит разрешение на управление.")),
    (L("Таймер сможет перевести Mac в режим сна"), [(Permissions.Kind.sleep.icon, L("Таймер сна"), nil)], L("Разреши Komori управлять System Events. Mac уснёт только по выбранному таймеру.")),
  ] }

  static var denied: [(String, String)] { [
    (L("Без универсального доступа часть клавиш и управление видео в браузере могут не работать"),
     L("Настройки → Конфиденциальность и безопасность → Универсальный доступ → включи Komori.")),
    (L("Доступа пока нет. Заряд AirPods у камеры не появится"),
     L("Настройки → Конфиденциальность и безопасность → Bluetooth → включи Komori.")),
    (L("Доступа пока нет. Полка не увидит экспорт и скриншоты"),
     L("Настройки → Конфиденциальность и безопасность → Файлы и папки → Komori → Загрузки и Рабочий стол.")),
    (L("Без записи экрана лупа пипетки недоступна"),
     L("Настройки → Конфиденциальность и безопасность → Запись экрана и системного звука → включи Komori.")),
    (L("Доступа пока нет. Календарь в острове будет пустым"),
     L("Настройки → Конфиденциальность и безопасность → Календари и Напоминания → включи Komori.")),
    (L("Звук системы"), L("Включи Komori в разделе записи системного звука.")),
    (L("Камера"), L("Включи Komori в разделе «Камера».")),
    (L("Браузер"), L("Открой «Автоматизация» → Komori и включи нужное приложение.")),
    ("Spotify", L("Открой «Автоматизация» → Komori и включи нужное приложение.")),
    ("Apple Music", L("Открой «Автоматизация» → Komori и включи нужное приложение.")),
    (L("Таймер сна"), L("Открой «Автоматизация» → Komori и включи нужное приложение.")),
  ] }
}

// MARK: - Details

private struct Card<C: View>: View {
  let h: CGFloat
  /// The hello image sits on a lighter fill, otherwise a black island on black isn't visible.
  var fill: Color = Color.white.opacity(0.07)
  @ViewBuilder let content: () -> C
  var body: some View {
    content()
      .frame(maxWidth: .infinity)
      .frame(height: h)
      .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(fill))
      .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
  }
}

private struct Title: View {
  let t: String
  init(_ t: String) { self.t = t }
  var body: some View {
    Text(t).font(.system(size: 14, weight: .semibold)).multilineTextAlignment(.center)
      .fixedSize(horizontal: false, vertical: true)
      .padding(.horizontal, 16)
  }
}

private struct Note: View {
  let t: String
  init(_ t: String) { self.t = t }
  var body: some View {
    Text(t).font(.system(size: 11)).foregroundStyle(.white.opacity(0.4)).multilineTextAlignment(.center)
      .fixedSize(horizontal: false, vertical: true)
      .padding(.horizontal, 12)
  }
}

/// "Komori isn't in the list?" with a link that shows the app in Finder, ready to drag into the list.
private struct NotListed: View {
  @State private var hover = false
  var body: some View {
    Button { Permissions.revealApp() } label: {
      Text(L("Komori нет в списке? Перетащи его туда из Finder"))
        .font(DS.Typo.meta)
        .foregroundStyle(hover ? DS.Ink.primary : DS.Ink.secondary)
        .underline(hover)
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
    }
    .buttonStyle(.plain)
    .onHover { h in withAnimation(DS.Motion.hover) { hover = h } }
  }
}

private struct Tiles: View {
  let items: [(String, String, Color?)]
  var checks: [Bool]? = nil
  init(_ items: [(String, String, Color?)], checks: [Bool]? = nil) { self.items = items; self.checks = checks }
  var body: some View {
    HStack(spacing: 0) {
      ForEach(Array(items.enumerated()), id: \.offset) { i, it in
        if i > 0 { Rectangle().fill(DS.Fill.chip).frame(width: 1, height: 36) }
        VStack(spacing: 6) {
          Solar(it.0, size: 18, color: it.2 ?? .white)
            .frame(width: 34, height: 34)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.black))
            .overlay(alignment: .topTrailing) {
              if let c = checks, c[i] {
                CheckMark().stroke(.black, style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round)).frame(width: 8, height: 8)
                  .frame(width: 13, height: 13).background(Circle().fill(DS.Palette.green))
                  .offset(x: 4, y: -4)
              }
            }
          Text(it.1).font(DS.Typo.meta).foregroundStyle(.white.opacity(0.75))
        }
        .frame(maxWidth: .infinity)
      }
    }
    .padding(.vertical, 12)
    .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(DS.Fill.plateHover))
  }
}

/// The design system's pair of wide buttons (onboarding, the update card): height 40, outer bottom corners concentric.
struct WideButton: View {
  let title: String
  let primary: Bool
  let action: () -> Void
  init(_ title: String, primary: Bool, action: @escaping () -> Void) { self.title = title; self.primary = primary; self.action = action }
  @State private var hover = false
  var body: some View {
    Button(action: action) {
      Text(title).font(DS.Typo.bodyStrong)
        .foregroundStyle(primary ? .black : .white)
        .frame(maxWidth: .infinity).frame(height: 40)
        .background(
          UnevenRoundedRectangle(topLeadingRadius: 12, bottomLeadingRadius: T.rInner, bottomTrailingRadius: T.rInner, topTrailingRadius: 12, style: .continuous)
            .fill(primary ? Color.white.opacity(hover ? 0.9 : 1) : Color.white.opacity(hover ? 0.16 : 0.1)))
        .contentShape(Rectangle())
    }
    .buttonStyle(PressStyle(scale: 0.96))
    .onHover { h in withAnimation(DS.Motion.hover) { hover = h } }
  }
}

/// Notch → compact → expanded player. The images are reference frames from Figma (sections 01 and 03, placeholder song
/// «Тёплый свет»), matching the app one to one. A shared scale of 0.32 of the real size.
private struct GrowIllustration: View {
  /// Only the open player, hanging from the top edge the way the island hangs from the screen (Alex, 20.12).
  static let k: CGFloat = 0.56
  var body: some View {
    // The picture has its text baked in, so there is one per language.
    let name = Lang.ru ? "onboard-player.png" : "onboard-player-en.png"
    Group {
      if let u = Res.url(name) ?? Res.url("onboard-player.png"), let img = NSImage(contentsOf: u) {
        Image(nsImage: img).resizable().interpolation(.high)
      } else { Color.black }
    }
    .frame(width: 380 * Self.k, height: 202 * Self.k)
    .frame(maxHeight: .infinity, alignment: .top)
  }
}

/// Sketch of a system dialog: the Komori icon with an access badge, lines of text, two buttons.
private struct DialogIllustration: View {
  let kind: Permissions.Kind
  var body: some View {
    VStack(spacing: 10) {
      ZStack(alignment: .bottomTrailing) {
        RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.black).frame(width: 40, height: 40)
          .overlay(alignment: .top) { Capsule().fill(.white).frame(width: 16, height: 5).padding(.top, 9) }
        Solar(kind.icon, size: 9).frame(width: 16, height: 16).background(Circle().fill(kind.tint))
          .overlay(Circle().strokeBorder(DS.Solid.mid, lineWidth: 2))
          .offset(x: 5, y: 5)
      }
      VStack(spacing: 6) {
        Capsule().fill(Color.white.opacity(0.25)).frame(width: 128, height: 4)
        Capsule().fill(Color.white.opacity(0.15)).frame(width: 92, height: 4)
      }
      HStack(spacing: 6) {
        RoundedRectangle(cornerRadius: 6, style: .continuous).fill(DS.Fill.tonal).frame(width: 76, height: 22)
        RoundedRectangle(cornerRadius: 6, style: .continuous).fill(kind == .screen ? kind.tint : DS.Palette.blue).frame(width: 76, height: 22)
      }
    }
    .padding(16)
    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(DS.Solid.mid))
    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
  }
}

/// "Not granted": the Komori row with its switch off, as in System Settings.
private struct DeniedSwitch: View {
  var body: some View {
    HStack(spacing: 10) {
      RoundedRectangle(cornerRadius: 6, style: .continuous).fill(.black).frame(width: 24, height: 24)
        .overlay(alignment: .top) { Capsule().fill(.white).frame(width: 10, height: 3).padding(.top, 6) }
      Text("Komori").font(DS.Typo.body)
      Spacer()
      Capsule().fill(DS.Fill.tonalPressed).frame(width: 34, height: 20)
        .overlay(alignment: .leading) { Circle().fill(.white).frame(width: 16, height: 16).padding(.leading, 2) }
    }
    .padding(.horizontal, 12)
    .frame(width: 260, height: 44)
    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(DS.Solid.mid))
  }
}
