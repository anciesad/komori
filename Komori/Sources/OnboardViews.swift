import SwiftUI

/// First launch (Figma, section 08): the island grows out of the notch: hello, four permissions
/// (each can be skipped), "not granted" with a link to System Settings, "done", and it collapses into the notch.
struct OnboardView: View {
  @Bindable var model: IslandModel
  private let perms = Permissions.shared
  @State private var askedAt: Date?

  private var step: Int { model.s.onboard ?? 0 }
  private var kind: Permissions.Kind? { (1...Permissions.Kind.count).contains(step) ? Permissions.Kind(rawValue: step - 1) : nil }

  var body: some View {
    VStack(spacing: 0) {
      header
      ZStack(alignment: .top) {
        page
          .id("\(step)-\(model.s.onboardDenied)")
          .transition(.asymmetric(
            insertion: .opacity.combined(with: .offset(x: 16)).animation(T.spring(T.contentIn).delay(0.06)),
            removal: .opacity.combined(with: .offset(x: -16)).animation(.easeOut(duration: 0.15))))
      }
      .padding(.horizontal, T.pad)
      .padding(.bottom, T.pad)
    }
    .frame(width: T.expandedWidth)
    .fixedSize(horizontal: false, vertical: true)
    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { model.onboardHeight($0) }
    .frame(maxHeight: .infinity, alignment: .top)
    .foregroundStyle(.white)
    // Access granted: move on by ourselves. Came back to the island without access: show "not granted".
    .onChange(of: kind.flatMap { perms.granted[$0] }) { _, ok in
      if ok == true, askedAt != nil { askedAt = nil; model.onboardNext() }
    }
    .onHover { h in
      guard h, let k = kind, let a = askedAt, Date().timeIntervalSince(a) > 2, perms.granted[k] != true, !model.s.onboardDenied else { return }
      model.onboardDenied(true)
    }
  }

  // MARK: Header: "Komori" on the left, on the right "Hello", step dots or "Done".

  private var header: some View {
    HStack {
      Text("Komori").font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.5))
      Spacer()
      if step == Permissions.Kind.count + 1 {
        EmptyView()
      } else if step == 0 {
        Text(L("Привет")).font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.5))
      } else {
        HStack(spacing: 4) {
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
        Card(h: 80, fill: Color(red: 0.2, green: 0.3, blue: 0.56)) { GrowIllustration() }
        Title(L("Это Komori. Вырез с камерой вверху экрана теперь показывает музыку, заряд и ловит то, что ты копируешь"))
        Tiles([("music-note-bold", L("Музыка"), nil), ("inbox-bold", L("Полка"), nil), ("bolt-bold", L("Зарядка"), Color(red: 0.2, green: 0.84, blue: 0.4))])
        Note(L("Дальше попросим пять разрешений. Любое можно пропустить и включить потом в настройках."))
        WideButton(L("Начать"), primary: true) { model.onboardNext() }
      }
    } else if let k = kind, model.s.onboardDenied {
      VStack(spacing: 12) {
        Card(h: 84) { DeniedSwitch() }
        Title(Self.denied[k.rawValue].0)
        Note(Self.denied[k.rawValue].1)
        HStack(spacing: 8) {
          WideButton(L("Пропустить"), primary: false) { askedAt = nil; model.onboardNext() }
          WideButton(L("Открыть Настройки"), primary: true) { askedAt = Date(); perms.openSettings(k); model.onboardDenied(false) }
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
          WideButton(L("Позже"), primary: false) { askedAt = nil; model.onboardNext() }
          WideButton(L("Разрешить"), primary: true) { askedAt = Date(); perms.request(k) }
        }
      }
    } else {
      VStack(spacing: 12) {
        Card(h: 72) {
          ZStack {
            Circle().fill(Color(red: 0.2, green: 0.84, blue: 0.4).opacity(0.18)).frame(width: 48, height: 48)
            Solar("check-circle-bold", size: 26, color: Color(red: 0.2, green: 0.84, blue: 0.4))
          }
        }
        Title(L("Наведи курсор на вырез с камерой вверху экрана, и Komori откроется"))
        Tiles(Permissions.Kind.allCases.map { ($0.icon, $0.short, nil) }, checks: Permissions.Kind.allCases.map { perms.granted[$0] == true })
        WideButton(L("Готово"), primary: true) { model.finishOnboarding() }
      }
    }
  }

  static var copy: [(title: String, tiles: [(String, String, Color?)], note: String)] { [
    (L("Громкость, яркость и подсветка клавиатуры появятся у камеры вверху экрана, а не плашкой посреди экрана"),
     [("volume-loud-bold", L("Громкость"), nil), ("sun-2-bold", L("Яркость"), nil), ("keyboard-bold", L("Подсветка"), nil)],
     L("macOS откроет Настройки. Включи там Komori и вернись сюда, мы заметим сами.")),
    (L("Komori покажет заряд AirPods и переключит на них звук одним нажатием"),
     [("airbuds-bold", "AirPods", nil), ("airbuds-case-linear", L("Кейс"), nil), ("laptop-minimalistic-bold-duotone", "MacBook", nil)],
     L("Нажми «Разрешить», когда macOS спросит про Bluetooth.")),
    (L("Полка будет ловить экспорт из Figma и свежие скриншоты"),
     [("download-minimalistic-linear", L("Загрузки"), nil), ("monitor-linear", L("Рабочий стол"), nil), ("camera-minimalistic-linear", "⌘⇧4", nil)],
     L("macOS спросит два раза: про Загрузки и про Рабочий стол.")),
    (L("Пипетка увидит цвет под курсором, а эквалайзер поймает ритм музыки"),
     [("pipette-linear", L("Пипетка"), nil), ("soundwave-linear", L("Эквалайзер"), nil), ("shield-check-linear", L("Без записи"), nil)],
     L("Komori ничего не записывает и никуда не отправляет. Картинка и звук остаются на Mac.")),
    (L("Календарь в острове покажет события дня и напоминания, их можно отмечать выполненными"),
     [("calendar-bold", L("События"), nil), ("checklist-minimalistic-linear", L("Напоминания"), nil), ("check-circle-bold", L("Галочки"), nil)],
     L("macOS спросит два раза: про календари и про напоминания.")),
  ] }

  static var denied: [(String, String)] { [
    (L("Доступа пока нет. Громкость покажет системная плашка"),
     L("Настройки → Конфиденциальность и безопасность → Универсальный доступ → включи Komori.")),
    (L("Доступа пока нет. Заряд AirPods у камеры не появится"),
     L("Настройки → Конфиденциальность и безопасность → Bluetooth → включи Komori.")),
    (L("Доступа пока нет. Полка не увидит экспорт и скриншоты"),
     L("Настройки → Конфиденциальность и безопасность → Файлы и папки → Komori → Загрузки и Рабочий стол.")),
    (L("Доступа пока нет. Пипетка и живой эквалайзер выключены"),
     L("Настройки → Конфиденциальность и безопасность → Запись экрана и системного звука → включи Komori.")),
    (L("Доступа пока нет. Календарь в острове будет пустым"),
     L("Настройки → Конфиденциальность и безопасность → Календари и Напоминания → включи Komori.")),
  ] }
}

// MARK: - Details

private struct Card<C: View>: View {
  let h: CGFloat
  /// The hello image has a "desktop" background, otherwise a black island on black isn't visible.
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

private struct Tiles: View {
  let items: [(String, String, Color?)]
  var checks: [Bool]? = nil
  init(_ items: [(String, String, Color?)], checks: [Bool]? = nil) { self.items = items; self.checks = checks }
  var body: some View {
    HStack(spacing: 0) {
      ForEach(Array(items.enumerated()), id: \.offset) { i, it in
        if i > 0 { Rectangle().fill(Color.white.opacity(0.08)).frame(width: 1, height: 36) }
        VStack(spacing: 6) {
          Solar(it.0, size: 18, color: it.2 ?? .white)
            .frame(width: 34, height: 34)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.black))
            .overlay(alignment: .topTrailing) {
              if let c = checks, c[i] {
                Image(systemName: "checkmark").font(.system(size: 7, weight: .heavy)).foregroundStyle(.black)
                  .frame(width: 13, height: 13).background(Circle().fill(Color(red: 0.2, green: 0.84, blue: 0.4)))
                  .offset(x: 4, y: -4)
              }
            }
          Text(it.1).font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.75))
        }
        .frame(maxWidth: .infinity)
      }
    }
    .padding(.vertical, 12)
    .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.07)))
  }
}

private struct WideButton: View {
  let title: String
  let primary: Bool
  let action: () -> Void
  init(_ title: String, primary: Bool, action: @escaping () -> Void) { self.title = title; self.primary = primary; self.action = action }
  @State private var hover = false
  var body: some View {
    Button(action: action) {
      Text(title).font(.system(size: 13, weight: .semibold))
        .foregroundStyle(primary ? .black : .white)
        .frame(maxWidth: .infinity).frame(height: 40)
        .background(
          UnevenRoundedRectangle(topLeadingRadius: 12, bottomLeadingRadius: T.rInner, bottomTrailingRadius: T.rInner, topTrailingRadius: 12, style: .continuous)
            .fill(primary ? Color.white.opacity(hover ? 0.9 : 1) : Color.white.opacity(hover ? 0.16 : 0.1)))
        .contentShape(Rectangle())
    }
    .buttonStyle(PressStyle(scale: 0.96))
    .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
  }
}

/// Notch → compact → expanded player. The images are reference frames from Figma (sections 01 and 03, placeholder song
/// «Тёплый свет»), matching the app one to one. A shared scale of 0.32 of the real size.
private struct GrowIllustration: View {
  static let k: CGFloat = 0.32
  private func shot(_ name: String, _ w: CGFloat, _ h: CGFloat) -> some View {
    Group {
      if let u = Res.url("onboard-\(name).png"), let img = NSImage(contentsOf: u) {
        Image(nsImage: img).resizable().interpolation(.high)
      } else { Color.black }
    }
    .frame(width: w * Self.k, height: h * Self.k)
  }
  var body: some View {
    HStack(alignment: .top, spacing: 8) {
      shot("idle", 185, 32)
      Solar("arrow-right-linear", size: 11, color: .white.opacity(0.4)).padding(.top, 0)
      shot("compact", 265, 32)
      Solar("arrow-right-linear", size: 11, color: .white.opacity(0.4)).padding(.top, 0)
      shot("player", 380, 202)
    }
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
          .overlay(Circle().strokeBorder(Color(white: 0.17), lineWidth: 2))
          .offset(x: 5, y: 5)
      }
      VStack(spacing: 6) {
        Capsule().fill(Color.white.opacity(0.25)).frame(width: 128, height: 4)
        Capsule().fill(Color.white.opacity(0.15)).frame(width: 92, height: 4)
      }
      HStack(spacing: 6) {
        RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.white.opacity(0.14)).frame(width: 76, height: 22)
        RoundedRectangle(cornerRadius: 6, style: .continuous).fill(kind == .screen ? kind.tint : Color(red: 0.04, green: 0.52, blue: 1)).frame(width: 76, height: 22)
      }
    }
    .padding(16)
    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(white: 0.17)))
    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
  }
}

/// "Not granted": the Komori row with its switch off, as in System Settings.
private struct DeniedSwitch: View {
  var body: some View {
    HStack(spacing: 10) {
      RoundedRectangle(cornerRadius: 6, style: .continuous).fill(.black).frame(width: 24, height: 24)
        .overlay(alignment: .top) { Capsule().fill(.white).frame(width: 10, height: 3).padding(.top, 6) }
      Text("Komori").font(.system(size: 13, weight: .medium))
      Spacer()
      Capsule().fill(Color.white.opacity(0.2)).frame(width: 34, height: 20)
        .overlay(alignment: .leading) { Circle().fill(.white).frame(width: 16, height: 16).padding(.leading, 2) }
    }
    .padding(.horizontal, 12)
    .frame(width: 260, height: 44)
    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(white: 0.17)))
  }
}
