import SwiftUI

/// Вход/выход контента: opacity 0→1, scale 0.94→1, blur 6→0 (contentIn / contentOut).
struct ContentFX: ViewModifier {
  let on: Bool
  func body(content: Content) -> some View {
    content
      .opacity(on ? 1 : 0)
      .scaleEffect(on || T.reducedMotion ? 1 : T.contentScaleFrom, anchor: .top)
      .blur(radius: on || T.reducedMotion ? 0 : T.contentBlurFrom)
  }
}

struct ReleasedFX: ViewModifier {
  let on: Bool
  func body(content: Content) -> some View {
    content
      .opacity(on ? 1 : 0)
      .scaleEffect(on || T.reducedMotion ? 1 : 0.55, anchor: .top)
      .offset(y: on || T.reducedMotion ? 0 : -36)
      .blur(radius: on || T.reducedMotion ? 0 : T.contentBlurFrom * 1.5)
  }
}

/// Листание страниц: контент уезжает вбок на 48 pt с blur 4.
struct SlideFX: ViewModifier {
  let dx: CGFloat
  var dy: CGFloat = 0
  func body(content: Content) -> some View {
    let still = dx == 0 && dy == 0
    content
      .opacity(still ? 1 : 0)
      .offset(x: T.reducedMotion ? 0 : dx, y: T.reducedMotion ? 0 : dy)
      .blur(radius: still || T.reducedMotion ? 0 : 4)
  }
}

extension AnyTransition {
  static var islandContent: AnyTransition {
    .asymmetric(
      insertion: .modifier(active: ContentFX(on: false), identity: ContentFX(on: true)).animation(T.spring(T.contentIn)),
      removal: .modifier(active: ContentFX(on: false), identity: ContentFX(on: true)).animation(T.spring(T.contentOut))
    )
  }

  /// Баннеры устройств выпадают из нотча: scale 0.55, y −36, blur — пружина released.
  static var released: AnyTransition {
    .asymmetric(
      insertion: .modifier(active: ReleasedFX(on: false), identity: ReleasedFX(on: true)).animation(T.spring(T.released)),
      removal: .modifier(active: ContentFX(on: false), identity: ContentFX(on: true)).animation(T.spring(T.contentOut))
    )
  }

  static func pageSlide(_ dir: Int) -> AnyTransition {
    // Вкладки в спутнике стоят столбиком — страницы листаются вертикально (Alex, 17.12):
    // вкладка ниже — контент уезжает вверх, выше — вниз. Пружина та же.
    if T.tabsSatellite {
      return .asymmetric(
        insertion: .modifier(active: SlideFX(dx: 0, dy: CGFloat(dir) * 32), identity: SlideFX(dx: 0)).animation(T.spring(T.page)),
        removal: .modifier(active: SlideFX(dx: 0, dy: CGFloat(-dir) * 32), identity: SlideFX(dx: 0)).animation(T.spring(T.page))
      )
    }
    return .asymmetric(
      insertion: .modifier(active: SlideFX(dx: CGFloat(dir) * 48), identity: SlideFX(dx: 0)).animation(T.spring(T.page)),
      removal: .modifier(active: SlideFX(dx: CGFloat(-dir) * 48), identity: SlideFX(dx: 0)).animation(T.spring(T.page))
    )
  }
}

struct IslandRoot: View {
  @Bindable var model: IslandModel
  let controller: IslandController

  var body: some View {
    let size = model.size
    let shape = IslandShape(radius: model.radius, shoulder: model.shoulder)
    let expanded = model.phase == .expanded

    ZStack(alignment: .top) {
      // Тень — отдельный слой, меняется только её прозрачность.
      shape
        .fill(Color.black)
        .frame(width: size.width, height: size.height)
        .shadow(color: .black.opacity(0.45), radius: 25, y: 18)
        .shadow(color: .black.opacity(0.3), radius: 7, y: 4)
        .animation(T.spring(expanded ? T.contentIn : T.contentOut)) { $0.opacity(expanded ? 1 : 0) }

      ZStack(alignment: .top) {
        shape.fill(Color.black)
          .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { model.renderedHeight = $0 }
          .id(model.redrawKey)
        content
          .frame(width: size.width, height: size.height, alignment: .top)
          .clipShape(shape)
        // Шапка (заголовок) обрезается формой острова, как контент: не висит снаружи, пока форма растёт (Alex, 17.12).
        TabBar(model: model)
          .frame(width: size.width, height: size.height, alignment: .top)
          .clipShape(shape)
      }
      .frame(width: size.width, height: size.height)
      .contentShape(shape)
      .onTapGesture {
        guard model.phase != .expanded else { return }
        // Compact ведёт в свою вкладку: «в созвоне» → «Созвон», «осталось мало» → «Лимиты».
        switch model.contentKey {
        case "call": controller.expand(page: CallPage.tabFeature ? .call : nil)
        case "limit-low" where Prefs.shared.openTab != "Последнюю": controller.expand(page: .limits)
        default: controller.expand()
        }
      }
      // На экране без нотча idle невидим: остров появляется только с активностью или по наведению.
      .animation(T.spring(T.contentOut)) { $0.opacity(!model.hasNotch && model.phase == .idle ? 0 : 1) }

      // Спутник с вкладками слева от раскрытого острова (Figma «Флоу 10 · N2»).
      ZStack {
        if T.tabsSatellite && expanded && model.contentKey != "onboard" && model.page != .translate {
          SatelliteTabs(model: model)
            .transition(.asymmetric(
              insertion: .modifier(active: SatFX(on: false), identity: SatFX(on: true)).animation(T.spring(T.split).delay(0.04)),
              removal: .modifier(active: SatFX(on: false), identity: SatFX(on: true)).animation(T.spring(T.contentOut))
            ))
        }
      }
      .frame(width: T.satW, height: T.satH, alignment: .top)
      .offset(x: -(size.width / 2 + T.satGapX + T.satW / 2), y: T.satTop)

      // Правый спутник «Лимиты» (Figma, флоу 12): капсула 44×44 в 10 pt справа от острова, сверху 6.
      ZStack {
        if T.tabsSatellite && expanded && model.contentKey != "onboard" && model.page != .translate {
          RightSatellite(model: model)
            .transition(.asymmetric(
              insertion: .modifier(active: SatFX(on: false, right: true), identity: SatFX(on: true, right: true)).animation(T.spring(T.split).delay(0.04)),
              removal: .modifier(active: SatFX(on: false, right: true), identity: SatFX(on: true, right: true)).animation(T.spring(T.contentOut))
            ))
        }
      }
      .frame(width: 44, height: RightSatellite.height, alignment: .top)
      .offset(x: size.width / 2 + 10 + 22, y: 6)

      // Круг split: вторая активность справа от острова.
      ZStack {
        if model.splitMusic {
          SplitBubble(np: model.np)
            .onTapGesture { controller.expand(page: .music) }
            .transition(.asymmetric(
              insertion: .modifier(active: BubbleFX(on: false), identity: BubbleFX(on: true)).animation(T.spring(T.split)),
              removal: .modifier(active: BubbleFX(on: false), identity: BubbleFX(on: true)).animation(T.spring(T.split))
            ))
        }
      }
      .frame(width: 32, height: 32)
      .offset(x: size.width / 2 + 6 + 16)
    }
    .frame(width: IslandController.panelSize.width, height: IslandController.panelSize.height, alignment: .top)
    .overlay { TooltipLayer(islandWidth: model.size.width, panelWidth: IslandController.panelSize.width) }
    .coordinateSpace(.named(TooltipCenter.space))
    .onChange(of: model.phase) { _, p in if p != .expanded { TooltipCenter.shared.hideAll() } }
    .environment(\.colorScheme, .dark)
  }

  @ViewBuilder
  private var content: some View {
    let key = model.contentKey
    ZStack(alignment: .top) {
      if key == "music" {
        MusicLayer(model: model)
          .transition(model.slidePages ? .pageSlide(model.pageDir) : .islandContent)
      } else if key == "music-empty" {
        EmptyMusicPage(model: model)
          .transition(model.slidePages ? .pageSlide(model.pageDir) : .islandContent)
      } else if key == "page-2" {
        DevicesPage(model: model)
          .transition(model.slidePages ? .pageSlide(model.pageDir) : .islandContent)
      } else if key == "page-1" {
        ShelfPage(model: model, controller: controller)
          .transition(model.slidePages ? .pageSlide(model.pageDir) : .islandContent)
      } else if key == "page-3" {
        TimerPage(model: model)
          .transition(model.slidePages ? .pageSlide(model.pageDir) : .islandContent)
      } else if key == "page-4" {
        CalendarPage(model: model)
          .transition(model.slidePages ? .pageSlide(model.pageDir) : .islandContent)
      } else if key == "page-5" {
        LimitsPage(model: model)
          .transition(model.slidePages ? .pageSlide(model.pageDir) : .islandContent)
      } else if key == "page-6" {
        CallPage(model: model)
          .transition(model.slidePages ? .pageSlide(model.pageDir) : .islandContent)
      } else if key == "page-8" {
        TranslatorTab(model: model)
          .transition(model.slidePages ? .pageSlide(model.pageDir) : .islandContent)
      } else if key == "page-\(Page.widgets.rawValue)" {
        WidgetsPage(model: model)
          .transition(model.slidePages ? .pageSlide(model.pageDir) : .islandContent)
      } else if key == "page-7" {
        TranslatePage(model: model)
          .transition(.islandContent)
      } else if key == "call" {
        CallCompactView(width: model.baseSize.width)
          .transition(.islandContent)
      } else if key.hasPrefix("line-"), let e = model.s.lineBanner {
        LineBannerView(e: e)
          .id(key)
          .transition(.islandContent)
      } else if key.hasPrefix("iphone-"), let r = model.s.photo {
        IPhoneResultBanner(r: r)
          .id(key)
          .transition(.released)
      } else if key == "limit-low", let id = model.s.limitLow, let a = LimitsStore.shared.agents.first(where: { $0.id == id }) {
        LimitLowCompact(agent: a, width: model.baseSize.width)
          .transition(.islandContent)
      } else if key.hasPrefix("limit-banner"), let e = model.s.limitReset {
        LimitResetBanner(agent: e.agent, window: e.window)
          .id(key)
          .transition(.released)
      } else if key == "layout", let code = model.s.layout {
        LayoutCompactView(code: code, icon: model.layoutIcon, width: model.baseSize.width)
          .transition(.islandContent)
      } else if key == "timer-compact", let t = model.s.timer, let txt = t.compact {
        TimerCompactView(progress: t.progress, text: txt, width: model.baseSize.width)
          .transition(.islandContent)
      } else if key == "cal-compact", let txt = model.s.calSoon {
        CalendarCompactView(text: txt, width: model.baseSize.width)
          .transition(.islandContent)
      } else if key == "onboard" {
        OnboardView(model: model)
          .transition(.islandContent)
      } else if key == "drop", let d = model.drop {
        ShelfDropView(drop: d)
          .transition(.islandContent)
      } else if key == "picker" {
        PickerCompactView(width: model.baseSize.width, live: model.pickerLive)
          .transition(.islandContent)
      } else if key.hasPrefix("shelf-banner"), let it = model.shelfItem {
        ShelfBannerView(item: it, count: model.s.shelf?.count ?? 1)
          .id(key)
          .transition(.released)
      } else if key.hasPrefix("shelf-"), let it = model.shelfItem {
        ShelfCompactView(item: it, width: model.baseSize.width, count: model.s.shelf?.count ?? 1)
          .id(key)
          .transition(.islandContent)
      } else if key == "hud", let hud = model.hud {
        HudView(hud: hud)
          .transition(.islandContent)
      } else if key.hasPrefix("device-banner"), let d = model.device {
        DeviceBannerView(event: d, power: model.power, pods: model.pods)
          .id(key)
          .transition(.released)
      } else if key.hasPrefix("device-"), let d = model.device {
        DeviceCompactView(event: d, power: model.power, pods: model.pods, width: model.baseSize.width)
          .id(key)
          .transition(.islandContent)
      }
    }
  }
}

struct BubbleFX: ViewModifier {
  let on: Bool
  func body(content: Content) -> some View {
    content
      .scaleEffect(on ? 1 : 0.3)
      .offset(x: on || T.reducedMotion ? 0 : -32)
      .opacity(on ? 1 : 0)
  }
}

/// Вкладки — капсула под вырезом (Figma «Флоу 10 · B», 17.12): строка 32 сразу под шапкой, капсула 188×32 по центру,
/// фон white 8%, r12, отступ 3, зазор 2; вкладки 44×26, r9, иконка 16. Неактивная — Linear 50%, наведение — иконка 100%, без фона;
/// активная — Bold на плашке white 14% с внутренней тенью, плашка переезжает пружиной. Шапка и капсула стоят на месте,
/// меняется только высота контента ниже.
struct TabBar: View {
  @Bindable var model: IslandModel
  @Namespace private var ns
  @State private var hovered: Page?

  var body: some View {
    let shown = model.phase == .expanded && model.contentKey != "onboard"
    let tabs = Page.tabs
    ZStack(alignment: .topLeading) {
      PageTitle(model: model)
        .padding(.leading, T.pad)
        .frame(height: 32)

      if !T.tabsSatellite {
      HStack(spacing: 2) {
        ForEach(Array(tabs.enumerated()), id: \.element) { i, p in
          let on = model.page == p
          let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
          Button {
            model.setPage(p)
          } label: {
            ZStack {
              // Наведение — без фона, только иконка ярче (Alex, 17.12).
              if on {
                shape
                  .fill(Color.white.opacity(0.14).shadow(.inner(color: .white.opacity(0.1), radius: 0, x: 0, y: 1)))
                  .matchedGeometryEffect(id: "pill", in: ns)
              }
              Solar("\(p.icon)-\(on ? "bold" : "linear")", size: 16)
                .opacity(on || hovered == p ? 1 : 0.5)
            }
            .frame(width: 44, height: 26)
            .contentShape(Rectangle())
            .onHover { h in
              withAnimation(.easeOut(duration: h ? 0.12 : 0.2)) { hovered = h ? p : (hovered == p ? nil : hovered) }
            }
          }
          .buttonStyle(PressStyle(scale: 0.9))
          .islandTip(p.title, keys: "\(i + 1)")
        }
      }
      .animation(T.spring(T.page), value: model.page)
      .padding(3)
      .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.08)))
      .frame(width: T.expandedWidth, height: T.tabBarH)
      .offset(y: 32)
      }
    }
    .frame(width: T.expandedWidth, height: model.size.height, alignment: .topLeading)
    .animation(shown ? T.spring(T.contentIn).delay(0.06) : T.spring(T.contentOut)) {
      $0.opacity(shown ? 1 : 0).blur(radius: shown || T.reducedMotion ? 0 : 6)
    }
    .allowsHitTesting(shown)
  }
}

/// Спутник выкатывается из-под острова: сдвиг вправо к острову, scale 0.6, blur.
/// Спутник выезжает из-за острова наружу: левый — справа налево, правый — слева направо (Alex, 18.12).
struct SatFX: ViewModifier {
  let on: Bool
  var right = false
  func body(content: Content) -> some View {
    content
      .scaleEffect(on || T.reducedMotion ? 1 : 0.6, anchor: right ? .leading : .trailing)
      .offset(x: on || T.reducedMotion ? 0 : (right ? -24 : 24))
      .opacity(on ? 1 : 0)
      .blur(radius: on || T.reducedMotion ? 0 : 4)
  }
}

/// Спутник: отдельная чёрная капля слева от острова, как разделённый Dynamic Island (Figma «Флоу 10 · N2», 17.12).
/// 44 шириной, полная капсула r22; вкладки 36×36 кругами (r18 = 22 − 4) в столбик, отступ 4, зазор 2.
/// Неактивная — Linear 50%, наведение — иконка 100% без фона; активная — Bold на плашке white 14% с внутренней тенью.
/// Пока идёт таймер, вокруг его вкладки замыкается оранжевое кольцо — прогресс того же цвета, что контур таймера.
struct SatelliteTabs: View {
  @Bindable var model: IslandModel
  @Namespace private var ns
  @State private var hovered: Page?

  var body: some View {
    let tabs = Page.tabs
    VStack(spacing: 2) {
      ForEach(Array(tabs.enumerated()), id: \.element) { i, p in
        let on = model.page == p
        Button {
          model.setPage(p)
        } label: {
          ZStack {
            if on {
              Circle()
                .fill(Color.white.opacity(0.14).shadow(.inner(color: .white.opacity(0.1), radius: 0, x: 0, y: 1)))
                .matchedGeometryEffect(id: "sat", in: ns)
            }
            // Кольцо таймера — меньше круга вкладки (26 pt), чтобы вкладка не казалась крупнее соседних (Alex, 17.12).
            if p == .timer, let t = model.s.timer, t.state != .done {
              Circle().stroke(Color.white.opacity(0.12), lineWidth: 2).frame(width: 26, height: 26)
              Circle()
                .trim(from: 0, to: max(0.002, t.progress))
                .stroke(timerOrange.opacity(t.state == .paused ? 0.5 : 1), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .frame(width: 26, height: 26)
                .animation(.linear(duration: 0.3), value: t.progress)
            }
            Solar("\(p.icon)-\(on ? "bold" : "linear")", size: 16)
              .opacity(on || hovered == p ? 1 : 0.5)
          }
          .frame(width: 36, height: 36)
          .contentShape(Circle())
          .onHover { h in
            withAnimation(.easeOut(duration: h ? 0.12 : 0.2)) { hovered = h ? p : (hovered == p ? nil : hovered) }
          }
        }
        .buttonStyle(PressStyle(scale: 0.88))
        .islandTip(p.title, keys: "\(i + 1)")
      }
    }
    .animation(T.spring(T.page), value: model.page)
    .padding(4)
    .background(Capsule(style: .continuous).fill(Color.black))
    .shadow(color: .black.opacity(0.45), radius: 25, y: 18)
    .shadow(color: .black.opacity(0.3), radius: 7, y: 4)
    .environment(\.colorScheme, .dark)
  }
}

/// Левое ухо раскрытого острова — название страницы (12, white 55%); у полки — со счётчиком, у календаря — месяц.
/// Смена заголовка: из прозрачности и размытия (blur 6), чуть снизу/сверху по направлению вкладок, scale 0.96.
struct TitleFX: ViewModifier {
  let on: Bool
  let dy: CGFloat
  func body(content: Content) -> some View {
    content
      .opacity(on ? 1 : 0)
      .blur(radius: on || T.reducedMotion ? 0 : 6)
      .scaleEffect(on || T.reducedMotion ? 1 : 0.96, anchor: .leading)
      .offset(y: T.reducedMotion ? 0 : dy)
  }
}

struct PageTitle: View {
  @Bindable var model: IslandModel
  @State private var prevIndex: CGFloat = 0
  @State private var backHover = false
  /// Заголовок белым, дополнительный текст — серым, без точки: «Полка 66» (Alex, 17.12).
  var body: some View {
    let (title, extra) = parts
    // Виджеты: в галерее, настройках и деталях заголовок — кнопка «назад».
    let back = model.page == .widgets && WidgetStore.shared.canGoBack
    let backHover = backHover || WidgetStore.shared.debugHover
    let dir = CGFloat(Page.tabs.firstIndex(of: model.page) ?? 0) >= prevIndex ? 1.0 : -1.0
    // При смене вкладки заголовок проявляется из прозрачности на месте, без сдвига (Alex, 17.12).
    ZStack(alignment: .leading) {
      Button {
        guard back else { return }
        model.widgetsBack()
      } label: {
        HStack(spacing: 4) {
          if back { Solar("alt-arrow-left-linear", size: 14).opacity(backHover ? T.headIconHover : T.headIconDim) }
          Text(title).foregroundStyle(.white).lineLimit(1)
          if let extra {
            Text(extra)
              .foregroundStyle(.white.opacity(0.55))
              .contentTransition(.numericText())
              .transition(.opacity)
          }
        }
        // «Назад» под курсором: та же плашка white 7% r7, что у кнопок шапки; текст с места не сдвигается.
        .padding(.leading, 4).padding(.trailing, 7)
        .frame(height: 24)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.white.opacity(0.07)).opacity(back && backHover ? 1 : 0))
        .contentShape(Rectangle())
      }
      .buttonStyle(PressStyle(scale: 0.94))
      .padding(.leading, -4).padding(.trailing, -7)
      .onHover { h in withAnimation(.easeOut(duration: h ? 0.12 : 0.2)) { self.backHover = h && back } }
      .allowsHitTesting(back)
      .id(model.page == .widgets ? "w-" + title : "p-\(model.page.rawValue)")
      .transition(.asymmetric(
        insertion: .modifier(active: TitleFX(on: false, dy: 5 * dir), identity: TitleFX(on: true, dy: 0))
          .animation(.spring(response: 0.38, dampingFraction: 0.9).delay(0.05)),
        removal: .modifier(active: TitleFX(on: false, dy: -5 * dir), identity: TitleFX(on: true, dy: 0))
          .animation(.easeOut(duration: 0.16))))
    }
    .font(.system(size: 12, weight: .semibold).monospacedDigit())
    .animation(T.spring(T.page), value: extra)
    .animation(.easeOut(duration: 0.2), value: model.page)
    .onChange(of: model.page) { o, _ in prevIndex = CGFloat(Page.tabs.firstIndex(of: o) ?? 0) }
    .frame(height: 32)
  }
  private var parts: (String, String?) {
    switch model.page {
    case .shelf: return (L("Полка"), model.s.shelfCount > 0 ? "\(model.s.shelfCount)" : nil)
    case .calendar:
      // Месяц — заголовок, год (если не текущий) — серым.
      let t = CalendarStore.shared.monthTitle.split(separator: " ")
      return (String(t.first ?? ""), t.count > 1 ? String(t[1]) : nil)
    case .widgets: return (WidgetStore.shared.title, nil)
    default: return (model.page.title, nil)
    }
  }
}

/// Нажатие пружинит (scale 0.84, press).
struct PressStyle: ButtonStyle {
  var scale: CGFloat = 0.84
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .scaleEffect(configuration.isPressed && !T.reducedMotion ? scale : 1)
      .animation(T.spring(T.press), value: configuration.isPressed)
  }
}

/// Заголовок страницы справа от камеры (в правом «ухе»).
struct PageHead: View {
  let title: String
  var body: some View {
    Text(title)
      .font(.system(size: 12, weight: .semibold))
      .foregroundStyle(.white.opacity(0.55))
      .frame(height: 32)
  }
}
