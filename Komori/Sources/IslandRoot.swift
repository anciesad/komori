import SwiftUI

/// Content in/out: opacity 0→1, scale 0.94→1, blur 6→0 (contentIn / contentOut).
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

/// Paging: content slides sideways by 48 pt with blur 4.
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

  /// Device banners drop out of the notch: scale 0.55, y −36, blur, released spring.
  static var released: AnyTransition {
    .asymmetric(
      insertion: .modifier(active: ReleasedFX(on: false), identity: ReleasedFX(on: true)).animation(T.spring(T.released)),
      removal: .modifier(active: ContentFX(on: false), identity: ContentFX(on: true)).animation(T.spring(T.contentOut))
    )
  }

  static func pageSlide(_ dir: Int) -> AnyTransition {
    // Tabs in the satellite are stacked in a column, so pages scroll vertically (Alex, Dec 17):
    // a lower tab moves content up, a higher one moves it down. Same spring.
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
    if model.privatePanel {
      ZStack(alignment: .top) {
        Color.clear
        if let hud = model.hud {
          HudView(hud: hud)
            .frame(width: T.hud.width, height: T.hud.height)
            .background(IslandShape(radius: model.radius, shoulder: model.shoulder).fill(.black))
            .environment(\.colorScheme, .dark)
        }
      }.frame(width: IslandController.panelSize.width, height: IslandController.panelSize.height)
        .allowsHitTesting(false)
    } else {
      panelContent
    }
  }

  @ViewBuilder private var panelContent: some View {
    let size = model.size
    let shape = IslandShape(radius: model.radius, shoulder: model.shoulder)
    let expanded = model.phase == .expanded

    ZStack(alignment: .top) {
      // The shadow is a separate layer; only its opacity changes.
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
        // The header (title) is clipped by the island shape, like the content: it doesn't hang outside while the shape grows (Alex, Dec 17).
        TabBar(model: model)
          .frame(width: size.width, height: size.height, alignment: .top)
          .clipShape(shape)
      }
      .frame(width: size.width, height: size.height)
      .contentShape(shape)
      .onTapGesture { controller.tapIsland() }
      // On a screen without a notch idle is invisible: the island appears only with an activity or on hover.
      .animation(T.spring(T.contentOut)) { $0.opacity(!model.hasNotch && model.phase == .idle ? 0 : 1) }

      // Tabs satellite to the left of the expanded island (Figma "Flow 10 · N2").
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

      // Right "Limits" satellite (Figma, flow 12): a 44×44 capsule 10 pt to the right of the island, 6 from the top.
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

      // Split circle: the second activity to the right of the island.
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
        CallCompactView(app: model.s.callApp, muted: model.s.callMuted, width: model.baseSize.width)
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
      } else if key == "update-card" {
        UpdateCard()
          .id(key)
          .transition(.islandContent)
      } else if key.hasPrefix("update-") {
        UpdateCompactView(stage: model.s.update, model: model, width: model.baseSize.width)
          .id(key)
          .transition(.islandContent)
      } else if key.hasPrefix("hint-open-"), let h = model.s.hint {
        CopyHintPage(event: h, model: model)
          .id(key)
          .transition(.islandContent)
      } else if key.hasPrefix("hint-"), let h = model.s.hint {
        CopyHintView(hint: h.shown, width: model.baseSize.width)
          .id(key)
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

/// Tabs as a capsule under the notch (Figma "Flow 10 · B", Dec 17): a 32 row right under the header, a centred 188×32 capsule,
/// background white 8%, r12, padding 3, gap 2; tabs 44×26, r9, icon 16. Inactive: Linear 50%; hover: icon 100%, no background;
/// active: Bold on a white 14% plate with an inner shadow, the plate moves with a spring. Header and capsule stay put,
/// only the content height below changes.
struct TabBar: View {
  @Bindable var model: IslandModel
  @Namespace private var ns
  @State private var hovered: Page?

  var body: some View {
    let shown = model.phase == .expanded && model.contentKey != "onboard"
    let tabs = Page.tabs
    ZStack(alignment: .topLeading) {
      if model.page == .music, model.session, model.np.sources.ids.count > 1 {
        PlayerSwitcher(model: model).padding(.leading, T.pad)
      } else {
        PageTitle(model: model)
          .padding(.leading, T.pad)
          .frame(height: 32)
      }

      if !T.tabsSatellite {
      HStack(spacing: 2) {
        ForEach(Array(tabs.enumerated()), id: \.element) { i, p in
          let on = model.page == p
          let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
          Button {
            model.setPage(p)
          } label: {
            ZStack {
              // Hover: no background, just a brighter icon (Alex, Dec 17).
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
              withAnimation(DS.Motion.hover(entering: h)) { hovered = h ? p : (hovered == p ? nil : hovered) }
            }
          }
          .buttonStyle(PressStyle(scale: 0.9))
          .islandTip(p.title, keys: "\(i + 1)")
        }
      }
      .animation(T.spring(T.page), value: model.page)
      .padding(3)
      .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(DS.Fill.chip))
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

/// The satellite rolls out from under the island: offset right towards the island, scale 0.6, blur.
/// The satellite slides outwards from behind the island: the left one right to left, the right one left to right (Alex, Dec 18).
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

/// Satellite: a separate black drop to the left of the island, like a split Dynamic Island (Figma "Flow 10 · N2", Dec 17).
/// 44 wide, full capsule r22; 36×36 circular tabs (r18 = 22 − 4) in a column, padding 4, gap 2.
/// Inactive: Linear 50%; hover: icon 100% without background; active: Bold on a white 14% plate with an inner shadow.
/// While the timer runs, an orange ring closes around its tab: progress in the same colour as the timer outline.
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
            // The timer ring is smaller than the tab circle (26 pt) so the tab doesn't look bigger than its neighbours (Alex, Dec 17).
            if p == .timer, let t = model.s.timer, t.state != .done {
              Circle().stroke(Color.white.opacity(0.12), lineWidth: 2).frame(width: 26, height: 26)
              Circle()
                .trim(from: 0, to: max(0.002, t.progress))
                .stroke(timerOrange.opacity(t.state == .paused ? 0.5 : 1), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .frame(width: 26, height: 26)
                .animation(DS.Motion.progress, value: t.progress)
            }
            Solar("\(p.icon)-\(on ? "bold" : "linear")", size: 16)
              .opacity(on || hovered == p ? 1 : 0.5)
          }
          .frame(width: 36, height: 36)
          .contentShape(Circle())
          .onHover { h in
            withAnimation(DS.Motion.hover(entering: h)) { hovered = h ? p : (hovered == p ? nil : hovered) }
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

/// Left ear of the expanded island: the page title (12, white 55%); the shelf adds a counter, the calendar shows the month.
/// Title change: from transparency and blur (blur 6), slightly from below/above following the tab direction, scale 0.96.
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

/// Shared navigation title for the island header and nested widget pages.
struct PageTitleButton: View {
  let title: String
  var extra: String? = nil
  var back = true
  let action: () -> Void
  @State private var hover = false

  var body: some View {
    let highlighted = back && (hover || WidgetStore.shared.debugHover)
    Button {
      if back { action() }
    } label: {
      HStack(spacing: 4) {
        if back {
          Solar("alt-arrow-left-linear", size: 14)
            .opacity(highlighted ? T.headIconHover : T.headIconDim)
            .accessibilityHidden(true)
        }
        Text(title).foregroundStyle(.white).lineLimit(1)
        if let extra {
          Text(extra)
            .foregroundStyle(.white.opacity(0.55))
            .contentTransition(.numericText())
            .transition(.opacity)
        }
      }
      .font(.system(size: 12, weight: .semibold).monospacedDigit())
      .padding(.leading, 4).padding(.trailing, 7)
      .frame(height: 24)
      .background(RoundedRectangle(cornerRadius: DS.Radius.small, style: .continuous)
        .fill(DS.Fill.plateHover).opacity(highlighted ? 1 : 0))
      .contentShape(Rectangle())
    }
    .buttonStyle(PressStyle(scale: 0.94))
    .onHover { h in withAnimation(DS.Motion.hover(entering: h)) { hover = h } }
    .allowsHitTesting(back)
    .accessibilityHint(back ? L("Назад") : "")
  }
}

struct PageTitle: View {
  @Bindable var model: IslandModel
  @State private var prevIndex: CGFloat = 0
  /// Title in white, extra text in grey, no dot: "Shelf 66" (Alex, Dec 17).
  var body: some View {
    let (title, extra) = parts
    // Widgets: in the gallery, settings and details the title is a "back" button.
    let back = model.page == .widgets && WidgetStore.shared.canGoBack
    let dir = CGFloat(Page.tabs.firstIndex(of: model.page) ?? 0) >= prevIndex ? 1.0 : -1.0
    // On tab change the title fades in from transparency in place, without moving (Alex, Dec 17).
    ZStack(alignment: .leading) {
      PageTitleButton(title: title, extra: extra, back: back, action: model.widgetsBack)
      .padding(.leading, -4).padding(.trailing, -7)
      .id(model.page == .widgets ? "w-" + title : "p-\(model.page.rawValue)")
      .transition(.asymmetric(
        insertion: .modifier(active: TitleFX(on: false, dy: 5 * dir), identity: TitleFX(on: true, dy: 0))
          .animation(T.spring(T.trackSwap).delay(0.05)),
        removal: .modifier(active: TitleFX(on: false, dy: -5 * dir), identity: TitleFX(on: true, dy: 0))
          .animation(DS.Motion.hover)))
    }
    .animation(T.spring(T.page), value: extra)
    .animation(DS.Motion.state, value: model.page)
    .onChange(of: model.page) { o, _ in prevIndex = CGFloat(Page.tabs.firstIndex(of: o) ?? 0) }
    .frame(height: 32)
  }
  private var parts: (String, String?) {
    switch model.page {
    case .shelf: return (L("Полка"), model.s.shelfCount > 0 ? "\(model.s.shelfCount)" : nil)
    case .calendar:
      // Month as the title, the year (if not the current one) in grey.
      let t = CalendarStore.shared.monthTitle.split(separator: " ")
      return (String(t.first ?? ""), t.count > 1 ? String(t[1]) : nil)
    case .widgets: return (WidgetStore.shared.title, nil)
    default: return (model.page.title, nil)
    }
  }
}

/// Press springs (scale 0.84, press).
struct PressStyle: ButtonStyle {
  var scale: CGFloat = 0.84
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .scaleEffect(configuration.isPressed && !T.reducedMotion ? scale : 1)
      .animation(T.spring(T.press), value: configuration.isPressed)
  }
}

/// Page title to the right of the camera (in the right "ear").
struct PageHead: View {
  let title: String
  var body: some View {
    Text(title)
      .font(DS.Typo.labelStrong)
      .foregroundStyle(.white.opacity(0.55))
      .frame(height: 32)
  }
}
