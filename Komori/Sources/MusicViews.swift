import AppKit
import SwiftUI

/// Now Playing: ONE layer for the compact view and the expanded page.
/// Artwork and equalizer fly on the container spring (their frames and positions change),
/// the title slides out of the artwork, the bottom block fades in.
struct MusicLayer: View {
  @Bindable var model: IslandModel
  @State private var dragX: CGFloat = 0
  @State private var coverPressed = false
  @State private var coverHover = false
  @State private var coverDragging = false

  private var np: NowPlaying { model.np }

  var body: some View {
    let ex = model.phase == .expanded
    let W = T.expandedWidth
    let Wc = model.notch.width + 2 * T.compactSide
    let cl = (W - Wc) / 2
    let pad = T.pad
    let C: CGFloat = 68
    let ci = T.compactInset
    let slot = T.compactSlot
    let fade = T.spring(ex ? T.contentIn : T.contentOut)

    // Equalizer: compact is 5 capsules of 2 pt, gap 2, height 16 in a 22 slot; expanded is also 2 pt, gap 2,
    // height 22 (Alex's Figma layout, Dec 16: 18×22).
    let eqW: CGFloat = 2
    let eqGap: CGFloat = 2
    let eqH: CGFloat = ex ? 22 : 16
    let eqTotal = 5 * eqW + 4 * eqGap
    let eqX = ex ? W - pad - eqTotal : cl + Wc - ci - slot / 2 - eqTotal / 2
    let cap = ex ? T.tabBarH : 0 // the tabs capsule under the header pushes the player down
    let eqY = ex ? cap + 40 + C / 2 - eqH / 2 : (model.notch.height - eqH) / 2

    // Video artwork keeps its proportions (16:9 → 104×58): wider and shorter than a square, centred in the 68 row.
    // Square artwork stays 68×68 as before. In compact it's always a 22 square.
    let aspect: CGFloat = np.artwork.map { $0.size.height > 0 ? $0.size.width / $0.size.height : 1 } ?? 1
    // Wide artwork is for video only. Spotify sometimes gives music as 144×129: still a square, by cropping (Alex, Dec 18).
    let wide = aspect > 1.1 && np.kind == .video
    let coverW: CGFloat = ex ? (wide ? 104 : C) : slot
    let coverSize: CGFloat = ex ? (wide ? max(48, (104 / aspect).rounded()) : C) : slot
    let coverX = ex ? pad : cl + ci
    let coverY = ex ? cap + 40 + (C - coverSize) / 2 : ci
    let metaX: CGFloat = pad + coverW + 12

    ZStack(alignment: .topLeading) {
      // Right ear is the sleep timer: a moon, and when set, the countdown (Figma "Flow 2", Dec 17).
      SleepHeadButton(model: model)
        .frame(width: (W - model.notch.width) / 2 - pad, height: 32, alignment: .trailing)
        .animation(fade) { $0.blur(radius: ex || T.reducedMotion ? 0 : 6).opacity(ex ? 1 : 0) }
        .offset(x: W - pad - ((W - model.notch.width) / 2 - pad))
        .allowsHitTesting(ex)

      // Artwork
      Cover(image: np.artwork, id: (np.sources.selected ?? "") + "\u{1}" + np.title + "\u{1}" + np.artist, size: coverSize, width: coverW, radius: ex ? 14 : 7, dir: model.trackDir)
        // Press: sinks from its own centre (before offsets, otherwise the anchor moves to the island's centre) and springs back.
        // Hover lifts it slightly (×1.04) from its centre; press sinks it (×0.94).
        .scaleEffect(T.reducedMotion || !ex ? 1 : coverPressed ? 0.94 : coverHover ? 1.04 : 1, anchor: .center)
        .brightness(coverPressed ? -0.06 : 0)
        .animation(T.spring(T.press), value: coverPressed)
        .animation(DS.Motion.hover, value: coverHover)
        .contentShape(Rectangle())
        // The pointer is an arrow everywhere, like in macOS system apps: the "hand" was only here and on widget tiles (Alex, Dec 20).
        .shadow(color: .black.opacity(ex ? 0.45 : 0), radius: 15, y: 10)
        // The artwork is dragged with a finger: it follows the pointer with rubber-banding and tilts (±10° over 160 pt).
        .offset(x: dragX)
        .rotationEffect(.degrees(Double(max(-160, min(160, dragX))) / 16), anchor: .bottom)
        .offset(x: coverX, y: coverY)
        .gesture(ex ? coverGesture : nil)

      // Track change in the compact view (hotkey, track ended): the island stretches down with the title under the notch.
      // A long title scrolls, the edges fade on both sides.
      // Hover keeps the title: then it loops until the pointer leaves.
      Marquee(pause: 0, bothEdges: true, alignment: .center, once: !model.s.toastHold) {
        // "Track · Artist": track in white, artist at 55%.
        (Text(np.title).foregroundStyle(.white)
          + Text(np.artist.isEmpty ? "" : "  " + np.artist).foregroundStyle(.white.opacity(0.55)))
          .font(DS.Typo.bodyStrong)
      }
      .id(np.title + np.artist + (model.s.toastHold ? "·hover" : ""))
      .frame(width: Wc - 2 * 12, height: T.trackToastH - 6)
      .offset(x: cl + 12, y: model.notch.height)
      .opacity(model.trackToast && !ex ? 1 : 0)
      .blur(radius: model.trackToast && !ex || T.reducedMotion ? 0 : 4)
      .animation(T.spring(model.trackToast ? T.contentIn : T.contentOut), value: model.trackToast)
      .allowsHitTesting(false)
      .environment(\.still, !model.trackToast || ex)

      // Title and artist
      // The title and the second line (artist or lyric line) are always single-line, centred on the artwork.
      Meta(title: np.title, artist: np.artist, dir: model.trackDir, live: model.s.live)
        .frame(width: W - metaX - pad - eqTotal - 12, alignment: .leading)
        .scaleEffect(ex || T.reducedMotion ? 1 : 0.45, anchor: .topLeading)
        .animation(fade) { $0.blur(radius: ex || T.reducedMotion ? 0 : 6).opacity(ex ? 1 : 0) }
        .offset(x: ex ? metaX : cl + 34, y: ex ? 53 + cap : 6)
        .allowsHitTesting(ex)
        .environment(\.still, !ex)

      // Equalizer (in compact, a pause button on hover)
      Equalizer(playing: np.playing, mode: !ex && Prefs.shared.compactPause && model.eqHover ? (np.playing ? .pause : .play) : .eq, barW: eqW, gap: eqGap, height: eqH)
        .frame(width: eqTotal, height: eqH)
        .offset(x: eqX, y: eqY)
        .allowsHitTesting(false)

      if !ex && Prefs.shared.compactSource {
        Color.clear.frame(width: T.compactSide, height: model.notch.height)
          .contentShape(Rectangle())
          .onTapGesture { np.openSource() }
          .offset(x: cl)
      }
      if !ex && Prefs.shared.compactPause {
        // 44×32 zone on the right: hover shows pause, click pauses without expanding.
        Color.clear
          .frame(width: 44, height: model.notch.height)
          .contentShape(Rectangle())
          .onHover { h in model.eqHover = h }
          .onTapGesture { np.toggle() }
          .offset(x: cl + Wc - 44)
      }

      if ex, np.sources.ids.count > 1 {
        HStack(spacing: 5) {
          ForEach(np.sources.ids, id: \.self) { id in
            Circle().fill(id == np.sources.selected ? Color.white : DS.Ink.quiet)
              .frame(width: 4, height: 4)
          }
        }
        .frame(width: W, height: 8)
        .offset(y: 108 + cap + model.s.liveDotGap / 2)
        .animation(DS.Motion.state, value: np.sources.selected)
        .allowsHitTesting(false).accessibilityHidden(true)
      }

      // Bottom block: progress bar and buttons
      VStack(spacing: 8) {
        if !model.s.live { Scrubber(np: np).opacity(np.tabWithoutTiming ? 0 : 1).allowsHitTesting(!np.tabWithoutTiming) }
        Controls(model: model)
      }
      .frame(width: W - 2 * pad)
      .scaleEffect(ex || T.reducedMotion ? 1 : 0.94, anchor: .top)
      .animation(fade) { $0.blur(radius: ex || T.reducedMotion ? 0 : 6).opacity(ex ? 1 : 0) }
      .offset(x: pad, y: (ex || T.reducedMotion ? 116 : 98) + T.tabBarH + model.s.liveDotGap)
      .allowsHitTesting(ex)
      .environment(\.still, !ex)

      // Source app badge on the artwork, bottom right: circle 20, sticks out by 4 (Figma 172:10932).
      SourceBadge(np: np)
        .onTapGesture { if ex { openSource() } }
        .animation(fade) { $0.scaleEffect(ex || T.reducedMotion ? 1 : 0.5).opacity(ex ? 1 : 0) }
        .offset(x: coverX + coverW - 16, y: coverY + coverSize - 16)
        .allowsHitTesting(ex)

      // Widget strip: chips under the player buttons, a sheet under an open chip (Figma, flow 15).
      if ex && IslandModel.stripShown(model.s) {
        WidgetStrip(model: model)
          .offset(x: pad, y: 202 + T.tabBarH - (model.s.live ? IslandModel.liveCut : 0) + model.s.liveDotGap)
          .transition(.asymmetric(
            insertion: .modifier(active: ContentFX(on: false), identity: ContentFX(on: true)).animation(T.spring(T.contentIn).delay(0.05)),
            removal: .modifier(active: ContentFX(on: false), identity: ContentFX(on: true)).animation(T.spring(T.contentOut))))
      }

      // Sleep timer: sheet under the player
      SleepSheet(model: model)
        .frame(width: W)
        .animation(T.spring(ex && model.s.sleepOpen ? T.contentIn : T.contentOut)) {
          $0.blur(radius: ex && model.s.sleepOpen || T.reducedMotion ? 0 : 4).opacity(ex && model.s.sleepOpen ? 1 : 0)
        }
        .offset(y: (ex && model.s.sleepOpen || T.reducedMotion ? 198 : 184) + T.tabBarH - (model.s.live ? IslandModel.liveCut : 0) + model.s.liveDotGap)
        .allowsHitTesting(ex && model.s.sleepOpen)

      // Playing on + volume: the island stretches down
      RoutePanel(model: model)
        .frame(width: W)
        .animation(T.spring(ex && model.routeOpen ? T.contentIn : T.contentOut)) {
          $0.blur(radius: ex && model.routeOpen || T.reducedMotion ? 0 : 4).opacity(ex && model.routeOpen ? 1 : 0)
        }
        .offset(y: (ex && model.routeOpen || T.reducedMotion ? 198 : 184) + T.tabBarH - (model.s.live ? IslandModel.liveCut : 0) + model.s.liveDotGap)
        .allowsHitTesting(ex && model.routeOpen)
    }
    .frame(width: W, height: max(T.musicRouteHeight, model.routeHeight), alignment: .topLeading)
    // Artwork hover is computed from its rectangle on the whole layer: .onHover on the artwork itself
    // didn't fire over the whole area (neighbouring layers took some events). A small 4 pt margin.
    .onContinuousHover(coordinateSpace: .local) { phase in
      switch phase {
      case .active(let p):
        let r = CGRect(x: coverX, y: coverY, width: coverW, height: coverSize).insetBy(dx: -4, dy: -4)
        let h = ex && r.contains(p)
        if h != coverHover { coverHover = h }
      case .ended:
        if coverHover { coverHover = false }
      }
    }
    .onChange(of: ex) { _, now in if now { model.eqHover = false } }
  }

  /// Tapping the artwork or the app badge opens the source app and collapses the island.
  private func openSource() {
    model.collapse()
    np.openSource()
  }

  /// The artwork can be grabbed and thrown: ±10° tilt over 160 pt, a throw past 40 pt or 400 pt/s skips the track.
  /// One gesture on the artwork: press and it sinks; release in place opens the source;
  /// move more than 4 pt and it's a card throw (next / previous track).
  private var coverGesture: some Gesture {
    DragGesture(minimumDistance: 0)
      .onChanged { v in
        let moved = coverDragging || abs(v.translation.width) > 4 || abs(v.translation.height) > 4
        if moved {
          coverDragging = true
          coverPressed = false
          dragX = v.translation.width * 0.55
        } else {
          coverPressed = true
        }
      }
      .onEnded { v in
        defer { coverPressed = false; coverDragging = false }
        guard coverDragging else { openSource(); return }
        let dx = v.translation.width
        let vx = v.predictedEndTranslation.width - dx
        if dx < -40 || vx < -120 { model.next() } else if dx > 40 || vx > 120 { model.prev() }
        withAnimation(T.spring(T.released)) { dragX = 0 }
      }
  }
}

// MARK: - Player parts

struct SourceApp: View {
  let np: NowPlaying
  var body: some View {
    HStack(spacing: 7) {
      if let icon = np.appIcon {
        Image(nsImage: icon)
          .resizable()
          .interpolation(.high)
          .frame(width: 18, height: 18)
      }
      Text(np.appName)
        .font(DS.Typo.labelStrong)
        .foregroundStyle(.white.opacity(0.7))
        .lineLimit(1)
    }
  }
}

/// Source badge on the artwork. Round icons (Spotify): the icon itself at 16 in a black 20 circle.
/// macOS app icons are rounded squares: then the 16 icon goes in a black 20 superellipse (r6), not clipped to a circle.
struct SourceBadge: View {
  let np: NowPlaying
  var body: some View {
    if let icon = np.appIcon {
      let round = (np.bundleID ?? "").lowercased().contains("spotify")
      ZStack {
        if round { Circle().fill(Color.black) } else { RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.black) }
        Image(nsImage: icon).resizable().interpolation(.high)
          .frame(width: round ? 19 : 18, height: round ? 19 : 18) // Spotify's icon has margins: compensate
          .clipShape(round ? AnyShape(Circle().inset(by: 1.5)) : AnyShape(RoundedRectangle(cornerRadius: 4.5, style: .continuous)))
      }
      .frame(width: 20, height: 20)
      .contentShape(Rectangle())
      .help(np.appName)
    }
  }
}

// MARK: - Sleep timer (Figma "Flow 2", option A, Dec 17)

/// The player's sleep timer is a regular timer labelled "Sleep" (one shared state, Alex Dec 17): 15/30/45/60 min in the sheet
/// start a timer on the Timer page labelled "Sleep", and a "Sleep" timer shows in the player as a countdown.
/// Cancelling from either side stops both. "End of track" has no duration and lives only in the player.
@Observable
final class SleepTimer {
  static let shared = SleepTimer()
  private(set) var trackEnd = false
  private var trackKey = ""
  private var timer: TimerStore { TimerStore.shared }

  private var timed: Bool { timer.active && timer.sleep }
  var active: Bool { trackEnd || timed }
  /// What's selected in the sheet: minutes, 0 = "End of track".
  var choice: Int? {
    if trackEnd { return 0 }
    guard timed else { return nil }
    let m = Int((timer.total / 60).rounded())
    return [15, 30, 45, 60].contains(m) ? m : nil
  }

  func set(_ m: Int) {
    let np = NowPlaying.shared
    if m == 0 {
      if timed { timer.cancel() }
      trackEnd = true; trackKey = np.title + "\u{1}" + np.artist
    } else {
      trackEnd = false
      timer.sleep = true
      timer.start(minutes: m, label: "Сон")
    }
    komoriLog("sleep timer: \(m == 0 ? "until the end of the track" : "\(m) min")")
  }

  func off() {
    trackEnd = false
    if timed { timer.cancel() }
  }

  /// Every tick: "end of track": the track changed, so pause. The timed pause is handled by the timer itself.
  func tick() {
    let np = NowPlaying.shared
    if trackEnd && np.title + "\u{1}" + np.artist != trackKey { trackEnd = false; SleepAction.fire("track end") }
  }

  var label: String {
    if trackEnd {
      switch NowPlaying.shared.kind { case .track: return L("Трек"); case .video: return L("Видео"); case .stream: return L("Стрим") }
    }
    // Always "mm:ss" (60:00, not 1:00:00): the pill must not go under the camera.
    guard timed else { return "" }
    let t = Int(timer.left().rounded(.up))
    return String(format: "%d:%02d", t / 60, t % 60)
  }
}

/// Player's right ear: moon 26×24; when set, a "moon 28:41 ×" or "moon Track ×" pill (Figma 172:23285).
/// Tapping the pill opens the sheet, the cross turns the sleep timer off.
struct SleepHeadButton: View {
  @Bindable var model: IslandModel
  @State private var hover = false
  @State private var xHover = false
  @State private var now = Date()
  var body: some View {
    let st = SleepTimer.shared
    let on = model.s.sleepOpen
    // The whole pill is pressable (Alex, Dec 17): padding inside the buttons, not around them, so the moon with the timer
    // takes the left part of the background and the cross the right part.
    HStack(spacing: 0) {
      Button { model.toggleSleep() } label: {
        HStack(spacing: 3) {
          Solar(st.active ? "moon-sleep-bold" : "moon-sleep-linear", size: st.active ? 13 : T.headIcon)
          if st.active {
            Text(st.label)
              .font(.system(size: 12, weight: .semibold).monospacedDigit())
              .contentTransition(.numericText(countsDown: true))
              .lineLimit(1)
              .fixedSize()
              .id(now)
          }
        }
        .opacity(on || st.active ? 1 : hover ? T.headIconHover : T.headIconDim)
        .padding(.leading, st.active ? 6 : 5)
        .padding(.trailing, st.active ? 3 : 5)
        .frame(minWidth: st.active ? nil : 26, minHeight: 24)
        .contentShape(Rectangle())
      }
      .buttonStyle(PressStyle(scale: 0.9))
      .onHover { h in withAnimation(DS.Motion.hover) { hover = h } }
      .islandTip(L("Таймер сна"))
      if st.active {
        Button { withAnimation(T.spring(T.press)) { st.off() }; model.syncTimer() } label: {
          Solar("close-linear", size: 12).opacity(xHover ? 1 : 0.55).frame(width: 12, height: 14)
            .padding(.trailing, 6).frame(height: 24).contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.8))
        .onHover { h in withAnimation(DS.Motion.hover) { xHover = h } }
        .islandTip(L("Выключить таймер сна"))
        .transition(.opacity.combined(with: .scale(scale: 0.6)))
      }
    }
    // The ear to the right of the camera is 85 pt: the "moon 29:59 ×" pill fits with room to spare.
    .fixedSize()
    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.white.opacity(on ? 0.14 : st.active ? 0.08 : hover ? 0.07 : 0)))
    .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { d in if st.active { now = d } }
    .animation(T.spring(T.press), value: st.active)
  }
}

/// Sheet under the player (Figma 172:23285): panel 356×114, white 8%, padding 12. At the top "Stop after",
/// a row of 15/30/45 min and 1 h, below on its own row "End of track": tabs 32, r8, white 14%, text 12.
struct SleepSheet: View {
  static let h: CGFloat = 8 + 114
  @Bindable var model: IslandModel
  var body: some View {
    let st = SleepTimer.shared
    VStack(alignment: .leading, spacing: 8) {
      // "off" was removed (Alex, Dec 17): the cross in the pill turns it off. The selected option is highlighted.
      Text(L("Остановить через"))
        .font(DS.Typo.labelStrong)
        .foregroundStyle(.white.opacity(0.55))
        .frame(height: 14)
      HStack(spacing: 6) {
        ForEach([(15, L("15 мин")), (30, L("30 мин")), (45, L("45 мин")), (60, L("1 ч"))], id: \.0) { m, t in chip(m, t) }
      }
      chip(0, { switch NowPlaying.shared.kind {
        case .track: L("До конца трека"); case .video: L("До конца видео"); case .stream: L("До конца стрима") } }())
    }
    .padding(12)
    .frame(width: T.expandedWidth - 2 * T.pad, height: 114, alignment: .top)
    .background(UnevenRoundedRectangle(topLeadingRadius: 12, bottomLeadingRadius: T.rInner, bottomTrailingRadius: T.rInner, topTrailingRadius: 12, style: .continuous)
      .fill(DS.Fill.chip))
    .padding(.horizontal, T.pad)
  }

  private func chip(_ m: Int, _ t: String) -> some View {
    let st = SleepTimer.shared
    let on = st.choice == m // the selected (active) option is highlighted
    return Button {
      if !on { st.set(m); model.syncTimer() }
      model.toggleSleep()
    } label: {
      Text(t)
        .font(DS.Typo.labelStrong)
        .foregroundStyle(on ? Color.black : Color.white.opacity(0.8))
        .frame(maxWidth: .infinity, minHeight: 32)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
          .fill(Color.white.opacity(on ? 1 : 0.14).shadow(.inner(color: .white.opacity(0.1), radius: 0, x: 0, y: 1))))
        .contentShape(Rectangle())
    }
    .buttonStyle(PressStyle(scale: 0.95))
  }
}

/// Track change as in the sandbox: the artwork is a stack of cards.
/// Forward: the current card leaves to the back left (x −70, rotation −14°, 0.86), the new one comes out from behind it (from x +8, 0.9).
/// Backward is the opposite. Everything runs on the trackSwap spring; the change is triggered explicitly, so it never "just disappears".
struct Cover: View {
  let image: NSImage?
  let id: String?
  let size: CGFloat
  var width: CGFloat? = nil
  let radius: CGFloat
  let dir: Int

  private struct Card: Identifiable, Equatable {
    let id: String
    let image: NSImage?
    // Compare the image too: otherwise SwiftUI considered the card unchanged and didn't redraw artwork that loaded late.
    static func == (a: Card, b: Card) -> Bool { a.id == b.id && a.image === b.image }
  }

  @State private var cards: [Card] = []
  @State private var swapDir = 1
  /// The freshest image. The card swap happens on the next frame and the image often arrives in between:
  /// previously the new card took the stale (empty) one and stayed with the placeholder.
  @State private var latest: NSImage?
  @State private var pendingKey = ""

  var body: some View {
    let big = size > 40
    ZStack {
      ForEach(cards) { c in
        face(c.image)
          .zIndex(c.id == cards.last?.id ? 10 : 0)
          .transition(big ? stackTransition(swapDir) : .opacity)
      }
    }
    .frame(width: width ?? size, height: size)
    .onAppear { latest = image; cards = [Card(id: key, image: image)] }
    .onChange(of: key) { _, k in
      pendingKey = k
      latest = image
      swapDir = dir
      // Fix the direction first, swap the card on the next frame, so the leaving card takes the right transition.
      DispatchQueue.main.async {
        guard pendingKey == k else { return }
        withAnimation(T.spring(T.trackSwap)) { cards = [Card(id: k, image: latest)] }
      }
    }
    .onChange(of: image) { _, img in
      latest = img
      // Same song, the image finished loading: swap without the flight.
      if let i = cards.indices.last, cards[i].id == key {
        withAnimation(T.spring(T.contentIn)) { cards[i] = Card(id: key, image: img) }
      }
    }
  }

  private var key: String { id ?? "none" }

  private func face(_ img: NSImage?) -> some View {
    ZStack {
      RoundedRectangle(cornerRadius: radius, style: .continuous)
        .fill(DS.Solid.mid)
      if let img {
        Image(nsImage: img)
          .resizable()
          .interpolation(.high)
          .aspectRatio(contentMode: .fill)
      } else {
        Solar("music-note-bold", size: size * 0.42, color: .white.opacity(0.5))
      }
    }
    .frame(width: width ?? size, height: size)
    .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    // Soft inner stroke: black artwork doesn't merge with the black island (like artwork in iOS).
    .overlay(
      RoundedRectangle(cornerRadius: radius, style: .continuous)
        .strokeBorder(Color.white.opacity(0.1), lineWidth: size > 40 ? 1 : 0.5)
    )
  }

  private func stackTransition(_ d: Int) -> AnyTransition {
    let aside = AnyTransition.modifier(active: CardFX(x: -70, y: 6, rot: -14, scale: 0.86, on: false), identity: CardFX.identity)
    let behind = AnyTransition.modifier(active: CardFX(x: 8, y: 0, rot: 0, scale: 0.9, on: false), identity: CardFX.identity)
    return d >= 0 ? .asymmetric(insertion: behind, removal: aside) : .asymmetric(insertion: aside, removal: behind)
  }
}

/// "Skip": the icon slides towards the track direction, the new one slides in after it.
struct SkipIcon: View {
  let name: String
  let dir: Int
  let taps: Int

  var body: some View {
    ZStack {
      Solar(name, size: 20)
        .id(taps)
        .transition(.asymmetric(
          insertion: .modifier(active: SlideFX(dx: CGFloat(-dir) * 14), identity: SlideFX(dx: 0)),
          removal: .modifier(active: SlideFX(dx: CGFloat(dir) * 14), identity: SlideFX(dx: 0))
        ))
    }
    .frame(width: 20, height: 20)
    .clipped()
    .animation(T.spring(T.trackSwap), value: taps)
  }
}

struct CardFX: ViewModifier {
  let x: CGFloat, y: CGFloat, rot: Double, scale: CGFloat, on: Bool
  static let identity = CardFX(x: 0, y: 0, rot: 0, scale: 1, on: true)
  func body(content: Content) -> some View {
    let rm = T.reducedMotion
    return content
      .scaleEffect(rm ? 1 : scale)
      .rotationEffect(.degrees(rm ? 0 : rot))
      .offset(x: rm ? 0 : x, y: rm ? 0 : y)
      .opacity(on ? 1 : 0)
  }
}

struct Meta: View {
  let title: String
  let artist: String
  let dir: Int
  var live = false

  private struct Line: Identifiable, Equatable {
    let id: String
    let title: String
    let artist: String
  }

  @State private var lines: [Line] = []
  @State private var swapDir = 1

  var body: some View {
    ZStack(alignment: .leading) {
      ForEach(lines) { l in
        VStack(alignment: .leading, spacing: 4) {
          Marquee {
            Text(l.title)
              .font(DS.Typo.headline)
              .kerning(-0.3)
              .foregroundStyle(.white)
          }
          if live {
            // Live: badge to the right of the streamer, centred on the row (Alex, Dec 16).
            HStack(spacing: 8) {
              Text(l.artist)
                .font(DS.Typo.row)
                .foregroundStyle(.white.opacity(0.58))
                .lineLimit(1)
                .truncationMode(.tail)
              LiveBadge()
                .offset(y: 0.5)
              Spacer(minLength: 0)
            }
          } else if Prefs.shared.lyrics && !Lyrics.shared.lines.isEmpty {
            // Synced lyrics available: the current lyric line goes under the title.
            LyricOrArtist(artist: l.artist)
          } else {
            Marquee {
              Text(l.artist)
                .font(DS.Typo.row)
                .foregroundStyle(.white.opacity(0.58))
            }
          }
        }
        .lineLimit(1)
        .truncationMode(.tail)
        .transition(.asymmetric(
          insertion: .modifier(active: SlideFX(dx: CGFloat(swapDir) * 40), identity: SlideFX(dx: 0)),
          removal: .modifier(active: SlideFX(dx: CGFloat(-swapDir) * 40), identity: SlideFX(dx: 0))
        ))
      }
    }
    .onAppear { lines = [Line(id: key, title: title, artist: artist)] }
    .onChange(of: key) { _, k in
      swapDir = dir
      DispatchQueue.main.async {
        withAnimation(T.spring(T.trackSwap)) { lines = [Line(id: k, title: title, artist: artist)] }
      }
    }
  }

  private var key: String { title + "\u{1}" + artist }
}


/// Marquee: if the text doesn't fit, it stays for 2 s, then drifts left (30 pt/s) and seamlessly
/// loops around. Edges are covered by a 14 pt fade: on the right whenever it overflows, on the left while the text is moving.
struct Marquee<Content: View>: View {
  let content: () -> Content
  /// How long it stays before the first pass.
  var pause: Double = 2
  /// Fade on both sides always (instead of on the left only while moving).
  var bothEdges = false
  /// How the text sits when it fits.
  var alignment: Alignment = .leading
  /// One pass to the end and stop (track caption in the compact view): no repeat that would be cut off by closing.
  var once = false
  @State private var textW: CGFloat = 0
  @State private var boxW: CGFloat = 0
  @State private var start = Date()
  @Environment(\.still) private var still

  private let gap: CGFloat = 20
  private let speed: CGFloat = 30
  private let fade: CGFloat = 14

  init(pause: Double = 2, bothEdges: Bool = false, alignment: Alignment = .leading, once: Bool = false, @ViewBuilder content: @escaping () -> Content) {
    self.content = content
    self.pause = pause
    self.bothEdges = bothEdges
    self.alignment = alignment
    self.once = once
  }

  /// One marquee loop, like the continuous type in MarqueeLabel and Apple Music: no delay,
  /// a soft 0.35 s ramp-up, exactly 35 pt/s, after the end and a gap the start comes again. The loop ends when
  /// the start is back in place: the caption closes readable, not on its tail. A loop takes at most 7 s.
  static func oncePlan(textW: CGFloat, gap: CGFloat = 20) -> (dist: CGFloat, speed: CGFloat, duration: Double) {
    let dist = textW + gap
    let speed = max(35, dist / 6.8)
    return (dist, speed, Double(dist / speed) + ramp / 2)
  }
  static var ramp: Double { 0.35 }

  /// Distance travelled with ramp-up: for the first 0.35 s the speed rises from 0 (smoothstep), then stays constant.
  private static func travelled(_ t: Double, speed: CGFloat) -> CGFloat {
    guard t > 0 else { return 0 }
    let r = ramp
    if t >= r { return speed * CGFloat(t - r / 2) }
    let u = t / r
    // ∫ smoothstep(u) du · r = r · (u³ − u⁴/2)
    return speed * CGFloat(r * (u * u * u - u * u * u * u / 2))
  }

  var body: some View {
    let overflow = textW > boxW + 1 && boxW > 0
    // Frame: the truncated text takes exactly the allotted width (that's what we measure), the full text is measured separately.
    content()
      .lineLimit(1)
      .hidden()
      .frame(maxWidth: .infinity, alignment: .leading)
      .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { boxW = $0 }
      .background(alignment: .leading) {
        content()
          .fixedSize()
          .hidden()
          .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { textW = $0 }
      }
      .overlay(alignment: .leading) {
        if overflow && !T.reducedMotion {
          TimelineView(.animation(paused: still)) { ctx in
            let x: CGFloat = {
              if once {
                let plan = Self.oncePlan(textW: textW, gap: gap)
                let t = ctx.date.timeIntervalSince(start)
                return -min(plan.dist, Self.travelled(t, speed: plan.speed))
              }
              let cycle = pause + Double(textW + gap) / Double(speed)
              let t = ctx.date.timeIntervalSince(start).truncatingRemainder(dividingBy: cycle)
              return t < pause ? 0 : -CGFloat(t - pause) * speed
            }()
            HStack(spacing: gap) {
              content().fixedSize()
              content().fixedSize()
            }
            .offset(x: x)
            .frame(width: boxW, alignment: .leading)
            .clipped()
            // The "once" loop: the left fade exists only while moving; at the start and when the title is back,
            // the first letter is fully visible.
            .mask(edgeMask(left: once ? min(1, min(-x, Self.oncePlan(textW: textW, gap: gap).dist + x) / fade)
                                       : (bothEdges ? 1 : min(1, -x / fade))))
          }
        } else {
          content()
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(width: max(0, boxW), alignment: alignment)
        }
      }
      .onChange(of: textW) { start = Date() }
      // Back in view: from the beginning, not from the middle of a line nobody saw.
      .onChange(of: still) { _, now in if !now { start = Date() } }
  }

  private func edgeMask(left: CGFloat) -> some View {
    HStack(spacing: 0) {
      LinearGradient(colors: [.black.opacity(1 - left), .black], startPoint: .leading, endPoint: .trailing)
        .frame(width: fade)
      Color.black
      LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
        .frame(width: fade)
    }
  }
}

/// Progress bar: 4 pt, 12 pt on hover, hit zone the whole row; rubber-bands past the edge (≤ 6 pt).
/// Live badge: a red dot and "LIVE", placed before the artist.
struct LiveBadge: View {
  var body: some View {
    HStack(spacing: 4) {
      Circle().fill(DS.Palette.red).frame(width: 6, height: 6)
      Text("LIVE").font(.system(size: 11, weight: .bold)).kerning(0.3).foregroundStyle(.white)
    }
    .fixedSize()
  }
}

struct Scrubber: View {
  let np: NowPlaying
  @State private var hover = false
  @State private var drag: Double?
  @State private var stretch: CGFloat = 0
  @Environment(\.still) private var still

  var body: some View {
    TimelineView(.animation(minimumInterval: 0.25, paused: still)) { ctx in
      let dur = max(np.duration, 1)
      let pos = drag.map { $0 * dur } ?? np.position(at: ctx.date)
      let frac = CGFloat(min(1, max(0, pos / dur)))
      HStack(spacing: 8) {
        // Label width fits the longest form for this duration (1:00:00 or 00:00),
        // the same on the left and right: digits change, the bar doesn't jump.
        Text(fmt(pos))
          .fixedSize()
          .frame(width: labelW(dur), alignment: .leading)
        GeometryReader { g in
          let w = g.size.width
          let thick = hover || drag != nil
          let h: CGFloat = thick ? 12 : 4
          ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: h / 2, style: .continuous)
              .fill(Color.white.opacity(0.24))
            RoundedRectangle(cornerRadius: h / 2, style: .continuous)
              .fill(Color.white)
              .frame(width: max(h, w * frac))
          }
          .frame(width: w + abs(stretch), height: h)
          .offset(x: stretch < 0 ? stretch : 0)
          .frame(maxHeight: .infinity)
          .animation(T.spring(T.press), value: thick)
          .contentShape(Rectangle())
          .onHover { hover = $0 }
          .gesture(
            DragGesture(minimumDistance: 0)
              .onChanged { v in
                let x = v.location.x
                drag = Double(min(1, max(0, x / w)))
                let over = x < 0 ? x : x > w ? x - w : 0
                stretch = (over < 0 ? -1 : 1) * 6 * (1 - exp(-abs(over) / 60))
              }
              .onEnded { _ in
                if let d = drag { np.seek(to: d * dur) }
                drag = nil
                withAnimation(T.spring(T.released)) { stretch = 0 }
              }
          )
        }
        Text(fmt(dur))
          .fixedSize()
          .frame(width: labelW(dur), alignment: .trailing)
      }
      .font(.system(size: 12, weight: .medium).monospacedDigit())
      .foregroundStyle(DS.Ink.secondary)
      .frame(height: 26)
    }
  }

  private func labelW(_ dur: Double) -> CGFloat {
    let sample = dur >= 36000 ? "00:00:00" : dur >= 3600 ? "0:00:00" : dur >= 600 ? "00:00" : "0:00"
    let f = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
    return ceil((sample as NSString).size(withAttributes: [.font: f]).width) + 1
  }

  private func fmt(_ t: Double) -> String {
    let s = t.isFinite ? Int(max(0, min(t, 359_999)).rounded(.down)) : 0
    if s >= 3600 { return "\(s / 3600):" + String(format: "%02d:%02d", s / 60 % 60, s % 60) }
    return "\(s / 60):" + String(format: "%02d", s % 60)
  }
}

/// Button row: shuffle · ⏮ · ⏯ · ⏭ · playing on. The outer buttons have concentric 20 corners.
struct Controls: View {
  @Bindable var model: IslandModel
  @State private var prevTaps = 0
  @State private var nextTaps = 0

  var body: some View {
    let np = model.np
    HStack(spacing: 0) {
      // As in the sandbox: on = the same Linear icon, just white, with a dot under it. No fill and no plate.
      IslandButton(edge: model.routeOpen || model.s.sleepOpen || IslandModel.stripShown(model.s) ? .none : .left, tint: false, active: false, tip: np.shuffle ? L("Перемешивание включено") : L("Перемешать")) {
        np.setShuffle(!np.shuffle)
      } label: {
        VStack(spacing: 2) {
          Solar("shuffle-linear", size: 20)
            .opacity(np.shuffle ? 1 : 0.55)
        }
        .overlay(alignment: .bottom) {
          // The dot is 2 pt under the icon (was 4).
          Circle().fill(.white).frame(width: 4, height: 4)
            .offset(y: 6)
            .opacity(np.shuffle ? 1 : 0)
            .scaleEffect(np.shuffle ? 1 : 0.2)
        }
      }
      .disabled(np.isBrowserTab).opacity(np.isBrowserTab ? 0.35 : 1)
      Spacer(minLength: 0)
      IslandButton(tint: false, tip: L("Назад")) { prevTaps += 1; model.prev() } label: {
        SkipIcon(name: "rewind-back-bold-duotone", dir: -1, taps: prevTaps)
      }
      .disabled(np.isBrowserTab).opacity(np.isBrowserTab ? 0.35 : 1)
      Spacer(minLength: 0)
      let tip = np.loadingPlayback ? L("Загрузка…")
        : np.needsAccessibility ? L("Универсальный доступ")
        : (np.focusOnly ? L("Открыть вкладку") : np.playing ? L("Пауза") : L("Играть"))
      IslandButton(tint: true, tip: tip) {
        guard !np.loadingPlayback else { return }
        if np.needsAccessibility { Permissions.shared.request(.accessibility) }
        else if np.focusOnly { np.openSource() }
        else { np.toggle() }
      } label: {
        ZStack {
          if np.loadingPlayback {
            ProgressView().controlSize(.small).frame(width: 20, height: 20).accessibilityLabel(Text(tip))
          } else if np.needsAccessibility {
            Image(systemName: "lock.fill").font(.system(size: 18))
          } else if np.focusOnly { Image(systemName: "arrow.up.forward.app.fill").font(.system(size: 18)) } else if np.playing {
            Solar("pause-bold", size: 20).transition(.spin)
          } else {
            Solar("play-bold", size: 20).transition(.spin)
          }
        }
        .animation(T.spring(T.press), value: np.playing)
      }
      .disabled(np.loadingPlayback)
      Spacer(minLength: 0)
      IslandButton(tint: false, tip: L("Дальше")) { nextTaps += 1; model.next() } label: {
        SkipIcon(name: "rewind-forward-bold-duotone", dir: 1, taps: nextTaps)
      }
      .disabled(np.isBrowserTab).opacity(np.isBrowserTab ? 0.35 : 1)
      Spacer(minLength: 0)
      IslandButton(edge: model.routeOpen || model.s.sleepOpen || IslandModel.stripShown(model.s) ? .none : .right, tint: true, active: model.routeOpen, tip: L("Где играет")) {
        model.toggleRoute()
      } label: {
        Solar(outputIcon(model.audio.devices.first { $0.id == model.audio.current }?.kind) + "-bold-duotone", size: 20)
      }
    }
  }
}

func outputIcon(_ kind: AudioOutputs.Device.Kind?) -> String {
  switch kind {
  case .airpods, .headphones: "airbuds"
  case .speaker, .display: "speaker-minimalistic"
  default: "laptop-minimalistic"
  }
}

/// ▶ and ❚❚ swap with a 90° rotation.
struct SpinFX: ViewModifier {
  let angle: Double
  func body(content: Content) -> some View {
    content
      .rotationEffect(.degrees(T.reducedMotion ? 0 : angle))
      .scaleEffect(angle == 0 ? 1 : 0.4)
      .opacity(angle == 0 ? 1 : 0)
  }
}

extension AnyTransition {
  static var spin: AnyTransition {
    .asymmetric(
      insertion: .modifier(active: SpinFX(angle: -90), identity: SpinFX(angle: 0)),
      removal: .modifier(active: SpinFX(angle: 90), identity: SpinFX(angle: 0))
    )
  }
}

/// Island button: 48×40, radius 12; the one pressed against the bottom corner gets 20.
/// Tonal: white 14% with an inner shadow (white 10%, y 1); regular: background only on hover.
struct IslandButton<Label: View>: View {
  enum Edge { case none, left, right }
  var edge: Edge = .none
  var tint: Bool
  var active = false
  var width: CGFloat = 48
  var tip: String? = nil
  let action: () -> Void
  @ViewBuilder let label: () -> Label
  @State private var hover = false

  var body: some View {
    let shape = UnevenRoundedRectangle(
      topLeadingRadius: 12,
      bottomLeadingRadius: edge == .left ? T.rInner : 12,
      bottomTrailingRadius: edge == .right ? T.rInner : 12,
      topTrailingRadius: 12,
      style: .continuous
    )
    // Background only when it means something: hover, press or an active state (e.g. "playing on" is open).
    Button(action: action) {
      label()
        .frame(width: width, height: 40)
        .contentShape(shape)
    }
    .buttonStyle(IslandButtonStyle(shape: shape, hover: hover, active: active))
    .onHover { hover = $0 }
    .islandTip(tip ?? "")
    .animation(DS.Motion.hover, value: hover)
  }
}

struct IslandButtonStyle: ButtonStyle {
  let shape: UnevenRoundedRectangle
  let hover: Bool
  let active: Bool

  func makeBody(configuration: Configuration) -> some View {
    let pressed = configuration.isPressed
    configuration.label
      .background {
        shape
          .fill(Color.white.opacity(pressed ? 0.2 : 0.14).shadow(.inner(color: .white.opacity(0.1), radius: 0, x: 0, y: 1)))
          .opacity(pressed || active ? 1 : hover ? 0.7 : 0)
      }
      .scaleEffect(pressed && !T.reducedMotion ? 0.84 : 1)
      .animation(T.spring(T.press), value: pressed)
      .animation(T.spring(T.press), value: active)
  }
}

/// The player stays in place while the island is closed, only invisible. What moves in it stands still then:
/// a long title kept scrolling behind a closed island and took a fifth of a CPU core for as long as anything played.
private struct StillKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
  var still: Bool {
    get { self[StillKey.self] }
    set { self[StillKey.self] = newValue }
  }
}

// MARK: - Equalizer

enum EqMode { case eq, pause, play }

/// 5 thin white capsules grow from the centre. Each has its own "music", a sum of two sines,
/// so the motion isn't synchronised. On pause the bars drop to dots.
/// mode = pause: the middle bars become a pause sign, the outer ones fade; play: the bars fade and ▶ grows.
struct Equalizer: View {
  let playing: Bool
  let mode: EqMode
  let barW: CGFloat
  let gap: CGFloat
  let height: CGFloat

  var body: some View {
    ZStack {
      // On hover the capsules shrink to the centre and Solar pause-bold / play-bold appears in their place.
      EqBars(playing: playing, mode: mode, barW: barW, gap: gap)
        .frame(width: barW * 5 + gap * 4, height: height)
        .scaleEffect(x: mode == .eq ? 1 : 0.2)
        .opacity(mode == .eq ? 1 : 0)
      Solar("pause-bold", size: 15)
        .opacity(mode == .pause ? 1 : 0)
        .scaleEffect(mode == .pause ? 1 : 0.4)
      Solar("play-bold", size: 15)
        .opacity(mode == .play ? 1 : 0)
        .scaleEffect(mode == .play ? 1 : 0.4)
    }
    .animation(T.spring(T.press), value: mode)
  }
}

/// The bars are plain layers moved by a display link. As SwiftUI views they made the whole island
/// go through layout on every frame, for as long as anything played.
private struct EqBars: NSViewRepresentable {
  let playing: Bool
  let mode: EqMode
  let barW: CGFloat
  let gap: CGFloat

  func makeNSView(context: Context) -> EqBarsView { EqBarsView() }
  func updateNSView(_ v: EqBarsView, context: Context) { v.set(playing: playing, mode: mode, barW: barW, gap: gap) }
}

final class EqBarsView: NSView {
  private let sim = EqSim()
  private let bars = (0..<5).map { _ in CALayer() }
  private var playing = false
  private var mode = EqMode.eq
  private var barW: CGFloat = 3
  private var gap: CGFloat = 2
  private var link: CADisplayLink?
  /// Paused: the bars settle into dots, then the link stops.
  private var stopAt: Date?

  init() {
    super.init(frame: .zero)
    wantsLayer = true
    for b in bars {
      b.backgroundColor = .white
      b.actions = ["bounds": NSNull(), "position": NSNull(), "cornerRadius": NSNull()]
      layer?.addSublayer(b)
    }
  }
  required init?(coder: NSCoder) { fatalError() }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  func set(playing: Bool, mode: EqMode, barW: CGFloat, gap: CGFloat) {
    let was = self.playing
    self.playing = playing
    self.mode = mode
    self.barW = barW
    self.gap = gap
    if playing { stopAt = nil } else if was || link == nil { stopAt = Date().addingTimeInterval(0.9) }
    run()
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    link?.invalidate()
    link = nil
    run()
  }

  override func layout() {
    super.layout()
    draw(sim.now)
  }

  private func run() {
    guard window != nil else { return }
    if link == nil {
      // The view is held by the link until it leaves the window (viewDidMoveToWindow).
      let l = displayLink(target: self, selector: #selector(frame(_:)))
      // Bars this small look the same at 60.
      l.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
      l.add(to: .main, forMode: .common)
      link = l
    }
    link?.isPaused = false
  }

  @objc private func frame(_ l: CADisplayLink) {
    draw(sim.step(Date(), playing: playing, mode: mode))
    if let s = stopAt, Date() > s { l.isPaused = true }
  }

  private func draw(_ n: [CGFloat]) {
    // The frame grows smoothly when the island opens; the bars take their width from it instead of jumping to the new one.
    let k = bounds.width / max(1, barW * 5 + gap * 4)
    let h = bounds.height, w = barW * k
    for (i, b) in bars.enumerated() {
      let bh = w + max(0, h - w) * n[i]
      b.frame = CGRect(x: CGFloat(i) * (w + gap * k), y: (h - bh) / 2, width: w, height: bh)
      b.cornerRadius = w / 2
    }
  }
}

final class EqSim {
  private var cur = [CGFloat](repeating: 0, count: 5)
  /// The heights as they are, without a step.
  var now: [CGFloat] { cur }
  private var last: Date?
  private var t: Double = 0
  private let ph: [[Double]] = (0..<5).map { i in [Double(i) * 1.7 + 0.3, Double(i) * 2.9 + 1.1] }
  private let fr: [[Double]] = (0..<5).map { (i: Int) -> [Double] in
    let d = Double(i)
    let a: Double = 5.1 + (d * 1.3).truncatingRemainder(dividingBy: 2.2)
    let b: Double = 8.3 + (d * 2.1).truncatingRemainder(dividingBy: 3.1)
    return [a, b]
  }

  /// Normalised heights 0…1.
  func step(_ date: Date, playing: Bool, mode: EqMode) -> [CGFloat] {
    let dt = min(0.05, last.map { date.timeIntervalSince($0) } ?? 0.016)
    last = date
    t += dt
    let rm = T.reducedMotion
    let live = playing && !rm && Prefs.shared.liveEq ? AudioLevels.shared.bands : nil
    // Up fast, down slower: this way the wave "hits" the beat instead of trembling.
    for i in 0..<5 {
      var target: CGFloat
      if mode == .pause {
        target = (i == 1 || i == 3) ? 0.72 : 0
      } else if !playing {
        target = 0
      } else if rm {
        target = 0.45 + 0.15 * CGFloat(cos(Double(i)))
      } else if let live {
        // Real audio: the capsules follow the spectrum bands.
        target = CGFloat(live[i])
      } else {
        let n = 0.5 + 0.5 * (0.62 * sin(fr[i][0] * t + ph[i][0]) + 0.38 * sin(fr[i][1] * t + ph[i][1]))
        let center = 1 - abs(Double(i) - 2) / 3 * 0.35
        target = CGFloat(pow(n, 1.3) * center)
      }
      let k: Double = live == nil ? 18 : (target > cur[i] ? 30 : 10)
      cur[i] += (target - cur[i]) * CGFloat(1 - exp(-dt * k))
    }
    return cur
  }
}

// MARK: - Playing on

struct RoutePanel: View {
  @Bindable var model: IslandModel

  var body: some View {
    let audio = model.audio
    let devices = Array(audio.devices.prefix(4))
    VStack(spacing: 2) {
      VolumeSlider(audio: audio)
      ForEach(Array(devices.enumerated()), id: \.element.id) { idx, d in
        RouteRow(device: d, on: d.id == audio.current, last: idx == devices.count - 1) {
          audio.select(d.id)
        }
      }
    }
    .padding(.horizontal, T.pad)
    .padding(.top, 8)
    .padding(.bottom, T.pad)
    .background(
      UnevenRoundedRectangle(topLeadingRadius: 12, bottomLeadingRadius: 0, bottomTrailingRadius: 0, topTrailingRadius: 12, style: .continuous)
        .fill(DS.Fill.chip)
        .padding(.bottom, -40)
    )
  }
}

/// List rows are always Medium 14: neither size nor weight changes with selection.
struct RouteRow: View {
  let device: AudioOutputs.Device
  let on: Bool
  let last: Bool
  let action: () -> Void
  @State private var hover = false

  var body: some View {
    let shape = UnevenRoundedRectangle(
      topLeadingRadius: 12,
      bottomLeadingRadius: last ? T.rInner : 12,
      bottomTrailingRadius: last ? T.rInner : 12,
      topTrailingRadius: 12,
      style: .continuous
    )
    Button(action: action) {
      HStack(spacing: 10) {
        ZStack {
          Circle().fill(on ? Color.white : Color.white.opacity(0.1))
          Solar(outputIcon(device.kind) + (on ? "-bold-duotone" : "-linear"), size: 18, color: on ? .black : .white)
            .opacity(on ? 1 : 0.7)
        }
        .frame(width: 30, height: 30)
        Text(device.name)
          .font(DS.Typo.row)
          .foregroundStyle(.white.opacity(on ? 1 : 0.7))
          .lineLimit(1)
        Spacer(minLength: 0)
        if on {
          Solar("check-circle-bold", size: 20)
            .transition(.scale(scale: 0).combined(with: .opacity).animation(T.spring(T.press)))
        }
      }
      .padding(.leading, 8)
      .padding(.trailing, 12)
      .frame(height: 44)
      .background(shape.fill(Color.white.opacity(on ? 0.08 : hover ? 0.05 : 0)))
      .contentShape(shape)
    }
    .buttonStyle(PressStyle(scale: 0.97))
    .onHover { hover = $0 }
  }
}

/// Volume: dragged with the mouse; the hit zone is the whole 36 row, the bar grows 4 → 12 on hover.
struct VolumeSlider: View {
  let audio: AudioOutputs
  @State private var hover = false
  @State private var dragging = false

  var body: some View {
    HStack(spacing: 10) {
      Solar("volume-cross-linear", size: 18).opacity(0.6)
      GeometryReader { g in
        let w = g.size.width
        let thick = hover || dragging
        let h: CGFloat = thick ? 12 : 4
        ZStack(alignment: .leading) {
          RoundedRectangle(cornerRadius: h / 2, style: .continuous).fill(Color.white.opacity(0.24))
          RoundedRectangle(cornerRadius: h / 2, style: .continuous).fill(Color.white)
            .frame(width: max(h, w * CGFloat(audio.muted ? 0 : audio.volume)))
            .animation(DS.Motion.roll, value: audio.volume)
        }
        .frame(height: h)
        .frame(maxHeight: .infinity)
        .animation(T.spring(T.press), value: thick)
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .gesture(
          DragGesture(minimumDistance: 0)
            .onChanged { v in
              dragging = true
              audio.setVolume(Double(v.location.x / w))
            }
            .onEnded { _ in dragging = false }
        )
      }
      Solar("volume-loud-linear", size: 18).opacity(0.6)
    }
    .padding(.horizontal, 12)
    .frame(height: 36)
  }
}

// MARK: - Nothing playing

struct EmptyMusicPage: View {
  @Bindable var model: IslandModel

  var body: some View {
    ZStack(alignment: .topLeading) {
      HStack(spacing: 12) {
        ZStack {
          UnevenRoundedRectangle(topLeadingRadius: 12, bottomLeadingRadius: T.rInner, bottomTrailingRadius: 12, topTrailingRadius: 12, style: .continuous)
            .fill(DS.Fill.chip)
          Solar("music-note-linear", size: 22, color: .white.opacity(0.5))
        }
        .frame(width: 48, height: 48)
        VStack(alignment: .leading, spacing: 2) {
          Text(L("Ничего не играет"))
            .font(DS.Typo.title)
            .kerning(-0.2)
          Text(model.np.bridgeFailed ? L("Нет доступа к «Сейчас играет»") : L("Включи музыку в любом плеере"))
            .font(DS.Typo.label)
            .foregroundStyle(DS.Ink.secondary)
        }
        .lineLimit(1)
        Spacer(minLength: 0)
        Button { model.np.play() } label: {
          Solar("play-bold", size: 20, color: .black)
            .frame(width: 56, height: 48)
            .background(
              UnevenRoundedRectangle(topLeadingRadius: 12, bottomLeadingRadius: 12, bottomTrailingRadius: T.rInner, topTrailingRadius: 12, style: .continuous)
                .fill(Color.white.shadow(.inner(color: .white.opacity(0.1), radius: 0, x: 0, y: 1)))
            )
        }
        .buttonStyle(PressStyle())
      }
      .foregroundStyle(.white)
      .padding(.horizontal, T.pad)
      .frame(width: T.expandedWidth)
      .offset(y: 40 + T.tabBarH)
    }
    .frame(width: T.expandedWidth, height: T.emptyMusicHeight + T.tabBarH, alignment: .topLeading)
  }
}
