import AppKit
import SwiftUI

/// «Сейчас играет» — ОДИН слой для compact и раскрытой страницы.
/// Обложка и эквалайзер перелетают на пружине контейнера (меняются их рамки и позиции),
/// название выезжает из обложки, нижний блок проявляется.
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

    // Эквалайзер: compact — 5 капсул 2 pt, зазор 2, высота 16 в слоте 22; раскрытый — тоже 2 pt, зазор 2,
    // высота 22 (макет Alex в Figma, 16.12: 18×22).
    let eqW: CGFloat = 2
    let eqGap: CGFloat = 2
    let eqH: CGFloat = ex ? 22 : 16
    let eqTotal = 5 * eqW + 4 * eqGap
    let eqX = ex ? W - pad - eqTotal : cl + Wc - ci - slot / 2 - eqTotal / 2
    let cap = ex ? T.tabBarH : 0 // капсула вкладок под шапкой сдвигает плеер вниз
    let eqY = ex ? cap + 40 + C / 2 - eqH / 2 : (model.notch.height - eqH) / 2

    // Обложка видео встаёт в своих пропорциях (16:9 → 104×58): шире и ниже квадрата, по центру строки 68.
    // Квадратная — как раньше, 68×68. В compact всегда квадрат 22.
    let aspect: CGFloat = np.artwork.map { $0.size.height > 0 ? $0.size.width / $0.size.height : 1 } ?? 1
    // Широкая обложка — только у видео. Музыке Spotify иногда отдаёт 144×129: всё равно квадрат, обрезкой (Alex, 18.12).
    let wide = aspect > 1.1 && np.kind == .video
    let coverW: CGFloat = ex ? (wide ? 104 : C) : slot
    let coverSize: CGFloat = ex ? (wide ? max(48, (104 / aspect).rounded()) : C) : slot
    let coverX = ex ? pad : cl + ci
    let coverY = ex ? cap + 40 + (C - coverSize) / 2 : ci
    let metaX: CGFloat = pad + coverW + 12

    ZStack(alignment: .topLeading) {
      // Правое ухо — таймер сна: луна, а когда заведён — отсчёт (Figma «Флоу 2», 17.12).
      SleepHeadButton(model: model)
        .frame(width: (W - model.notch.width) / 2 - pad, height: 32, alignment: .trailing)
        .animation(fade) { $0.blur(radius: ex || T.reducedMotion ? 0 : 6).opacity(ex ? 1 : 0) }
        .offset(x: W - pad - ((W - model.notch.width) / 2 - pad))
        .allowsHitTesting(ex)

      // Обложка
      Cover(image: np.artwork, id: np.title + "\u{1}" + np.artist, size: coverSize, width: coverW, radius: ex ? 14 : 7, dir: model.trackDir)
        // Нажатие — проседает от своего центра (до сдвигов, иначе якорь уезжает в центр острова) и пружинит обратно.
        // Наведение — чуть приподнимается (×1,04) от своего центра; нажатие — проседает (×0,94).
        .scaleEffect(T.reducedMotion || !ex ? 1 : coverPressed ? 0.94 : coverHover ? 1.04 : 1, anchor: .center)
        .brightness(coverPressed ? -0.06 : 0)
        .animation(coverPressed ? .spring(response: 0.18, dampingFraction: 0.9) : .spring(response: 0.34, dampingFraction: 0.6), value: coverPressed)
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: coverHover)
        .contentShape(Rectangle())
        // Курсор везде стрелка, как в системных приложениях macOS: «рука» была только здесь и на плитках виджетов (Alex, 20.12).
        .shadow(color: .black.opacity(ex ? 0.45 : 0), radius: 15, y: 10)
        // Обложку тянут пальцем: она идёт за курсором с резинкой и наклоняется (±10° на 160 pt).
        .offset(x: dragX)
        .rotationEffect(.degrees(Double(max(-160, min(160, dragX))) / 16), anchor: .bottom)
        .offset(x: coverX, y: coverY)
        .gesture(ex ? coverGesture : nil)

      // Смена трека в компакте (хоткей, сам доиграл): остров вытягивается вниз, под нотчем — название.
      // Длинное бежит, края затухают с обеих сторон.
      // Наведение держит название — тогда бежит по кругу, пока курсор не уйдёт.
      Marquee(pause: 0, bothEdges: true, alignment: .center, once: !model.s.toastHold) {
        // «Трек · Исполнитель»: трек белым, исполнитель — 55%.
        (Text(np.title).foregroundStyle(.white)
          + Text(np.artist.isEmpty ? "" : "  " + np.artist).foregroundStyle(.white.opacity(0.55)))
          .font(.system(size: 13, weight: .semibold))
      }
      .id(np.title + np.artist + (model.s.toastHold ? "·hover" : ""))
      .frame(width: Wc - 2 * 12, height: T.trackToastH - 6)
      .offset(x: cl + 12, y: model.notch.height)
      .opacity(model.trackToast && !ex ? 1 : 0)
      .blur(radius: model.trackToast && !ex || T.reducedMotion ? 0 : 4)
      .animation(T.spring(model.trackToast ? T.contentIn : T.contentOut), value: model.trackToast)
      .allowsHitTesting(false)

      // Название и исполнитель
      // Название и вторая строка (исполнитель или строка песни) всегда в одну строку — по центру обложки.
      Meta(title: np.title, artist: np.artist, dir: model.trackDir, live: model.s.live)
        .frame(width: W - metaX - pad - eqTotal - 12, alignment: .leading)
        .scaleEffect(ex || T.reducedMotion ? 1 : 0.45, anchor: .topLeading)
        .animation(fade) { $0.blur(radius: ex || T.reducedMotion ? 0 : 6).opacity(ex ? 1 : 0) }
        .offset(x: ex ? metaX : cl + 34, y: ex ? 53 + cap : 6)
        .allowsHitTesting(ex)

      // Эквалайзер (в compact по наведению — кнопка паузы)
      Equalizer(playing: np.playing, mode: !ex && model.eqHover ? (np.playing ? .pause : .play) : .eq, barW: eqW, gap: eqGap, height: eqH)
        .frame(width: eqTotal, height: eqH)
        .offset(x: eqX, y: eqY)
        .allowsHitTesting(false)

      if !ex {
        // Зона 44×32 справа: наведение — пауза, клик — пауза без раскрытия.
        Color.clear
          .frame(width: 44, height: model.notch.height)
          .contentShape(Rectangle())
          .onHover { h in model.eqHover = h }
          .onTapGesture { np.toggle() }
          .offset(x: cl + Wc - 44)
      }

      // Нижний блок: полоса песни и кнопки
      VStack(spacing: 8) {
        if !model.s.live { Scrubber(np: np) }
        Controls(model: model)
      }
      .frame(width: W - 2 * pad)
      .scaleEffect(ex || T.reducedMotion ? 1 : 0.94, anchor: .top)
      .animation(fade) { $0.blur(radius: ex || T.reducedMotion ? 0 : 6).opacity(ex ? 1 : 0) }
      .offset(x: pad, y: (ex || T.reducedMotion ? 116 : 98) + T.tabBarH)
      .allowsHitTesting(ex)

      // Значок приложения-источника на обложке справа снизу: круг 20, выступает на 4 (Figma 172:10932).
      SourceBadge(np: np)
        .onTapGesture { if ex { openSource() } }
        .animation(fade) { $0.scaleEffect(ex || T.reducedMotion ? 1 : 0.5).opacity(ex ? 1 : 0) }
        .offset(x: coverX + coverW - 16, y: coverY + coverSize - 16)
        .allowsHitTesting(ex)

      // Полоса виджетов: чипы под кнопками плеера, под открытым чипом — лист (Figma, флоу 15).
      if ex && IslandModel.stripShown(model.s) {
        WidgetStrip(model: model)
          .offset(x: pad, y: 202 + T.tabBarH - (model.s.live ? IslandModel.liveCut : 0))
          .transition(.asymmetric(
            insertion: .modifier(active: ContentFX(on: false), identity: ContentFX(on: true)).animation(T.spring(T.contentIn).delay(0.05)),
            removal: .modifier(active: ContentFX(on: false), identity: ContentFX(on: true)).animation(T.spring(T.contentOut))))
      }

      // Таймер сна: лист под плеером
      SleepSheet(model: model)
        .frame(width: W)
        .animation(T.spring(ex && model.s.sleepOpen ? T.contentIn : T.contentOut)) {
          $0.blur(radius: ex && model.s.sleepOpen || T.reducedMotion ? 0 : 4).opacity(ex && model.s.sleepOpen ? 1 : 0)
        }
        .offset(y: (ex && model.s.sleepOpen || T.reducedMotion ? 198 : 184) + T.tabBarH - (model.s.live ? IslandModel.liveCut : 0))
        .allowsHitTesting(ex && model.s.sleepOpen)

      // Где играет + громкость: остров вытягивается вниз
      RoutePanel(model: model)
        .frame(width: W)
        .animation(T.spring(ex && model.routeOpen ? T.contentIn : T.contentOut)) {
          $0.blur(radius: ex && model.routeOpen || T.reducedMotion ? 0 : 4).opacity(ex && model.routeOpen ? 1 : 0)
        }
        .offset(y: (ex && model.routeOpen || T.reducedMotion ? 198 : 184) + T.tabBarH - (model.s.live ? IslandModel.liveCut : 0))
        .allowsHitTesting(ex && model.routeOpen)
    }
    .frame(width: W, height: max(T.musicRouteHeight, model.routeHeight), alignment: .topLeading)
    // Наведение на обложку считаем по её прямоугольнику на всём слое: .onHover на самой обложке
    // срабатывал не по всей площади (часть событий забирали соседние слои). Небольшой запас 4 pt.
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

  /// Нажатие на обложку или на значок приложения — открыть, откуда играет, и свернуть остров.
  private func openSource() {
    model.collapse()
    np.openSource()
  }

  /// Обложку можно схватить и бросить: наклон ±10° на 160 pt, бросок за 40 pt или 400 pt/с — следующий трек.
  /// Один жест на обложку: нажали — проседает; отпустили на месте — открываем источник;
  /// повели дальше 4 pt — это бросок карточки (следующий / предыдущий трек).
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

// MARK: - Части плеера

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
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(.white.opacity(0.7))
        .lineLimit(1)
    }
  }
}

/// Значок источника на обложке. Круглые значки (Spotify) — сам значок 16 в чёрном круге 20.
/// Иконки приложений macOS квадратные со скруглением — тогда значок 16 в чёрном суперэллипсе 20 (r6), без обрезки в круг.
struct SourceBadge: View {
  let np: NowPlaying
  var body: some View {
    if let icon = np.appIcon {
      let round = (np.bundleID ?? "").lowercased().contains("spotify")
      ZStack {
        if round { Circle().fill(Color.black) } else { RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.black) }
        Image(nsImage: icon).resizable().interpolation(.high)
          .frame(width: round ? 19 : 18, height: round ? 19 : 18) // у Spotify в иконке есть поля — компенсируем
          .clipShape(round ? AnyShape(Circle().inset(by: 1.5)) : AnyShape(RoundedRectangle(cornerRadius: 4.5, style: .continuous)))
      }
      .frame(width: 20, height: 20)
      .contentShape(Rectangle())
      .help(np.appName)
    }
  }
}

// MARK: - Таймер сна (Figma «Флоу 2», вариант A, 17.12)

/// Таймер сна плеера — это обычный таймер с «Сон» (одно общее состояние, Alex 17.12): 15/30/45/60 мин в листе
/// запускают таймер на странице «Таймер» с подписью «Сон», а таймер с «Сон» виден в плеере отсчётом.
/// Отмена с любой стороны гасит оба. «До конца трека» — без длительности, живёт только в плеере.
@Observable
final class SleepTimer {
  static let shared = SleepTimer()
  private(set) var trackEnd = false
  private var trackKey = ""
  private var timer: TimerStore { TimerStore.shared }

  private var timed: Bool { timer.active && timer.sleep }
  var active: Bool { trackEnd || timed }
  /// Что выбрано в листе: минуты, 0 — «До конца трека».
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
    komoriLog("таймер сна: \(m == 0 ? "до конца трека" : "\(m) мин")")
  }

  func off() {
    trackEnd = false
    if timed { timer.cancel() }
  }

  /// Раз в тик: «до конца трека» — трек сменился, пауза. Пауза по времени — у самого таймера.
  func tick() {
    let np = NowPlaying.shared
    if trackEnd && np.title + "\u{1}" + np.artist != trackKey { trackEnd = false; SleepAction.fire("конец трека") }
  }

  var label: String {
    if trackEnd {
      switch NowPlaying.shared.kind { case .track: return L("Трек"); case .video: return L("Видео"); case .stream: return L("Стрим") }
    }
    // Всегда «мм:сс» (60:00, а не 1:00:00) — плашка не должна залезать под камеру.
    guard timed else { return "" }
    let t = Int(timer.left().rounded(.up))
    return String(format: "%d:%02d", t / 60, t % 60)
  }
}

/// Правое ухо плеера: луна 26×24; заведён — плашка «луна 28:41 ×» или «луна Трек ×» (Figma 172:23285).
/// Нажатие на плашку открывает лист, на крестик — выключает таймер сна.
struct SleepHeadButton: View {
  @Bindable var model: IslandModel
  @State private var hover = false
  @State private var xHover = false
  @State private var now = Date()
  var body: some View {
    let st = SleepTimer.shared
    let on = model.s.sleepOpen
    // Нажимается вся плашка (Alex, 17.12): отступы внутри кнопок, а не вокруг — луна с таймером
    // берёт левую часть фона, крестик — правую.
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
      .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
      .islandTip(L("Таймер сна"))
      if st.active {
        Button { withAnimation(T.spring(T.press)) { st.off() }; model.syncTimer() } label: {
          Solar("close-linear", size: 12).opacity(xHover ? 1 : 0.55).frame(width: 12, height: 14)
            .padding(.trailing, 6).frame(height: 24).contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.8))
        .onHover { h in withAnimation(.easeOut(duration: 0.15)) { xHover = h } }
        .islandTip(L("Выключить таймер сна"))
        .transition(.opacity.combined(with: .scale(scale: 0.6)))
      }
    }
    // Ухо справа от камеры — 85 pt: плашка «луна 29:59 ×» укладывается в него с запасом.
    .fixedSize()
    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.white.opacity(on ? 0.14 : st.active ? 0.08 : hover ? 0.07 : 0)))
    .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { d in if st.active { now = d } }
    .animation(T.spring(T.press), value: st.active)
  }
}

/// Лист под плеером (Figma 172:23285): панель 356×114, white 8%, отступ 12. Сверху «Остановить через»,
/// ряд 15/30/45 мин и 1 ч, ниже отдельной строкой «До конца трека» — вкладки 32, r8, white 14%, текст 12.
struct SleepSheet: View {
  static let h: CGFloat = 8 + 114
  @Bindable var model: IslandModel
  var body: some View {
    let st = SleepTimer.shared
    VStack(alignment: .leading, spacing: 8) {
      // «выкл» убрали (Alex, 17.12): выключает крестик в плашке. Выбранный вариант подсвечен.
      Text(L("Остановить через"))
        .font(.system(size: 12, weight: .semibold))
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
      .fill(Color.white.opacity(0.08)))
    .padding(.horizontal, T.pad)
  }

  private func chip(_ m: Int, _ t: String) -> some View {
    let st = SleepTimer.shared
    let on = st.choice == m // выбранный (активный) вариант подсвечен
    return Button {
      if !on { st.set(m); model.syncTimer() }
      model.toggleSleep()
    } label: {
      Text(t)
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(on ? Color.black : Color.white.opacity(0.8))
        .frame(maxWidth: .infinity, minHeight: 32)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
          .fill(Color.white.opacity(on ? 1 : 0.14).shadow(.inner(color: .white.opacity(0.1), radius: 0, x: 0, y: 1))))
        .contentShape(Rectangle())
    }
    .buttonStyle(PressStyle(scale: 0.95))
  }
}

/// Смена трека как в песочнице: обложки — стопка карточек.
/// Вперёд: текущая уходит влево назад (x −70, поворот −14°, 0.86), новая выходит из-за неё (из x +8, 0.9).
/// Назад — наоборот. Всё на пружине trackSwap; смена запускается явно, поэтому никогда не «просто исчезает».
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
    // Картинку сравниваем тоже: иначе SwiftUI считал карточку прежней и не перерисовывал догрузившуюся обложку.
    static func == (a: Card, b: Card) -> Bool { a.id == b.id && a.image === b.image }
  }

  @State private var cards: [Card] = []
  @State private var swapDir = 1
  /// Самая свежая картинка. Смена карточки идёт следующим кадром, и картинка часто приходит между —
  /// раньше новая карточка брала устаревшую (пустую) и так и оставалась с заглушкой.
  @State private var latest: NSImage?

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
      swapDir = dir
      // Сначала фиксируем направление, следующим кадром меняем карточку — уходящая берёт верный переход.
      DispatchQueue.main.async {
        withAnimation(T.spring(T.trackSwap)) { cards = [Card(id: k, image: latest)] }
      }
    }
    .onChange(of: image) { _, img in
      latest = img
      // Та же песня, картинка догрузилась — меняем без полёта.
      if let i = cards.indices.last, cards[i].id == key {
        withAnimation(T.spring(T.contentIn)) { cards[i] = Card(id: key, image: img) }
      }
    }
  }

  private var key: String { id ?? "none" }

  private func face(_ img: NSImage?) -> some View {
    ZStack {
      RoundedRectangle(cornerRadius: radius, style: .continuous)
        .fill(Color(white: 0.16))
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
    // Мягкая внутренняя обводка: чёрная обложка не сливается с чёрным островом (как у обложек в iOS).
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

/// «Перемотка»: иконка уезжает в сторону трека, новая выезжает следом.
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
              .font(.system(size: 18, weight: .bold))
              .kerning(-0.3)
              .foregroundStyle(.white)
          }
          if live {
            // Эфир: бейдж справа от стримера, по центру строки (Alex, 16.12).
            HStack(spacing: 8) {
              Text(l.artist)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.white.opacity(0.58))
                .lineLimit(1)
                .truncationMode(.tail)
              LiveBadge()
                .offset(y: 0.5)
              Spacer(minLength: 0)
            }
          } else if Prefs.shared.lyrics && !Lyrics.shared.lines.isEmpty {
            // Есть синхронный текст — под названием текущая строка песни.
            LyricOrArtist(artist: l.artist)
          } else {
            Marquee {
              Text(l.artist)
                .font(.system(size: 14, weight: .medium))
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


/// Бегущая строка: если текст не помещается, он стоит 2 с, потом плывёт влево (30 pt/с) и бесшовно
/// возвращается по кругу. Края закрываются затуханием 14 pt: справа — всегда при переполнении, слева — пока текст в движении.
struct Marquee<Content: View>: View {
  let content: () -> Content
  /// Сколько стоит перед первым проездом.
  var pause: Double = 2
  /// Затухание с обеих сторон всегда (а не слева — только в движении).
  var bothEdges = false
  /// Как стоит текст, когда помещается.
  var alignment: Alignment = .leading
  /// Один проезд до конца и стоп (подпись трека в компакте): без повтора, который обрывался закрытием.
  var once = false
  @State private var textW: CGFloat = 0
  @State private var boxW: CGFloat = 0
  @State private var start = Date()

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

  /// Один круг бегущей строки, как continuous-тип у MarqueeLabel и в Apple Music: без задержки,
  /// мягкий разгон 0,35 с, ровно 35 pt/с, за концом через зазор — снова начало. Круг кончается, когда
  /// начало вернулось на место: подпись закрывается в читаемом виде, а не на хвосте. Круг не дольше 7 с.
  static func oncePlan(textW: CGFloat, gap: CGFloat = 20) -> (dist: CGFloat, speed: CGFloat, duration: Double) {
    let dist = textW + gap
    let speed = max(35, dist / 6.8)
    return (dist, speed, Double(dist / speed) + ramp / 2)
  }
  static var ramp: Double { 0.35 }

  /// Пройденный путь с разгоном: первые 0,35 с скорость растёт от 0 (smoothstep), дальше постоянная.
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
    // Каркас: усечённый текст занимает ровно отведённую ширину (её и меряем), полный — меряем отдельно.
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
          TimelineView(.animation) { ctx in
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
            // Круг «один раз»: левое затухание есть только в пути — на старте и когда название вернулось,
            // первая буква открыта целиком.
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

/// Полоса песни: 4 pt, при наведении 12 pt, зона захвата во всю строку; за краем тянется резинкой (≤ 6 pt).
/// Бейдж эфира: красная точка и «LIVE», ставится перед исполнителем.
struct LiveBadge: View {
  var body: some View {
    HStack(spacing: 4) {
      Circle().fill(Color(red: 1, green: 0.27, blue: 0.23)).frame(width: 6, height: 6)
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

  var body: some View {
    TimelineView(.periodic(from: .now, by: 0.25)) { ctx in
      let dur = max(np.duration, 1)
      let pos = drag.map { $0 * dur } ?? np.position(at: ctx.date)
      let frac = CGFloat(min(1, max(0, pos / dur)))
      HStack(spacing: 8) {
        // Ширина подписи — под самый длинный вид для этой длительности (1:00:00 или 00:00),
        // одинаковая слева и справа: цифры меняются, полоса не дёргается.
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
          .animation(.spring(response: 0.28, dampingFraction: 0.62), value: thick)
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
                withAnimation(.spring(response: 0.36, dampingFraction: 0.6)) { stretch = 0 }
              }
          )
        }
        Text(fmt(dur))
          .fixedSize()
          .frame(width: labelW(dur), alignment: .trailing)
      }
      .font(.system(size: 12, weight: .medium).monospacedDigit())
      .foregroundStyle(.white.opacity(0.5))
      .frame(height: 26)
    }
  }

  private func labelW(_ dur: Double) -> CGFloat {
    let sample = dur >= 36000 ? "00:00:00" : dur >= 3600 ? "0:00:00" : dur >= 600 ? "00:00" : "0:00"
    let f = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
    return ceil((sample as NSString).size(withAttributes: [.font: f]).width) + 1
  }

  private func fmt(_ t: Double) -> String {
    let s = Int(t.rounded(.down))
    if s >= 3600 { return "\(s / 3600):" + String(format: "%02d:%02d", s / 60 % 60, s % 60) }
    return "\(s / 60):" + String(format: "%02d", s % 60)
  }
}

/// Ряд кнопок: перемешать · ⏮ · ⏯ · ⏭ · где играет. Крайние кнопки — концентричные углы 20.
struct Controls: View {
  @Bindable var model: IslandModel
  @State private var prevTaps = 0
  @State private var nextTaps = 0

  var body: some View {
    let np = model.np
    HStack(spacing: 0) {
      // Как в песочнице: включено — та же Linear-иконка, только белая, и точка под ней. Без заливки и без плашки.
      IslandButton(edge: model.routeOpen || model.s.sleepOpen || IslandModel.stripShown(model.s) ? .none : .left, tint: false, active: false, tip: np.shuffle ? L("Перемешивание включено") : L("Перемешать")) {
        np.setShuffle(!np.shuffle)
      } label: {
        VStack(spacing: 2) {
          Solar("shuffle-linear", size: 20)
            .opacity(np.shuffle ? 1 : 0.55)
        }
        .overlay(alignment: .bottom) {
          // Точка в 2 pt под иконкой (было 4).
          Circle().fill(.white).frame(width: 4, height: 4)
            .offset(y: 6)
            .opacity(np.shuffle ? 1 : 0)
            .scaleEffect(np.shuffle ? 1 : 0.2)
        }
      }
      Spacer(minLength: 0)
      IslandButton(tint: false, tip: L("Назад")) { prevTaps += 1; model.prev() } label: {
        SkipIcon(name: "rewind-back-bold-duotone", dir: -1, taps: prevTaps)
      }
      Spacer(minLength: 0)
      IslandButton(tint: true, tip: np.playing ? L("Пауза") : L("Играть")) { np.toggle() } label: {
        ZStack {
          if np.playing {
            Solar("pause-bold", size: 20).transition(.spin)
          } else {
            Solar("play-bold", size: 20).transition(.spin)
          }
        }
        .animation(T.spring(T.press), value: np.playing)
      }
      Spacer(minLength: 0)
      IslandButton(tint: false, tip: L("Дальше")) { nextTaps += 1; model.next() } label: {
        SkipIcon(name: "rewind-forward-bold-duotone", dir: 1, taps: nextTaps)
      }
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

/// ▶ и ❚❚ сменяются поворотом на 90°.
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

/// Кнопка острова: 48×40, радиус 12, у прижатой к нижнему углу — 20.
/// Тональная — белый 14% с внутренней тенью (белый 10%, y 1); обычная — фон только по наведению.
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
    // Фон только по делу: наведение, нажатие или активное состояние (например, открыт «где играет»).
    Button(action: action) {
      label()
        .frame(width: width, height: 40)
        .contentShape(shape)
    }
    .buttonStyle(IslandButtonStyle(shape: shape, hover: hover, active: active))
    .onHover { hover = $0 }
    .islandTip(tip ?? "")
    .animation(.easeOut(duration: 0.15), value: hover)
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

// MARK: - Эквалайзер

enum EqMode { case eq, pause, play }

/// 5 тонких белых капсул растут от центра. У каждой своя «музыка» — сумма двух синусов,
/// поэтому движение несинхронное. На паузе полосы опускаются в точки.
/// mode = pause: средние полосы становятся знаком паузы, крайние гаснут; play — полосы гаснут, вырастает ▶.
struct Equalizer: View {
  let playing: Bool
  let mode: EqMode
  let barW: CGFloat
  let gap: CGFloat
  let height: CGFloat

  @State private var sim = EqSim()
  @State private var idle = false

  var body: some View {
    TimelineView(.animation(minimumInterval: nil, paused: idle && mode == .eq)) { ctx in
      let n = sim.step(ctx.date, playing: playing, mode: mode)
      ZStack {
        HStack(spacing: gap) {
          ForEach(0..<5, id: \.self) { i in
            let inner = i == 1 || i == 3
            let m = morph(i, inner: inner)
            Capsule()
              .fill(Color.white)
              .frame(width: m.w, height: barW + (height - barW) * n[i])
              .offset(x: m.x)
              .opacity(m.o)
              .frame(width: barW)
          }
        }
        // По наведению капсулы сжимаются к центру, на их месте — Solar pause-bold / play-bold.
        Solar("pause-bold", size: 15)
          .opacity(mode == .pause ? 1 : 0)
          .scaleEffect(mode == .pause ? 1 : 0.4)
        Solar("play-bold", size: 15)
          .opacity(mode == .play ? 1 : 0)
          .scaleEffect(mode == .play ? 1 : 0.4)
      }
      .animation(T.spring(T.press), value: mode)
    }
    .task(id: playing) {
      idle = false
      if !playing {
        try? await Task.sleep(for: .milliseconds(900))
        if !Task.isCancelled { idle = true }
      }
    }
  }

  private func morph(_ i: Int, inner: Bool) -> (w: CGFloat, x: CGFloat, o: Double) {
    switch mode {
    case .pause, .play:
      return (barW, CGFloat(2 - i) * (barW + gap), 0)
    case .eq:
      return (barW, 0, 1)
    }
  }
}

final class EqSim {
  private var cur = [CGFloat](repeating: 0, count: 5)
  private var last: Date?
  private var t: Double = 0
  private let ph: [[Double]] = (0..<5).map { i in [Double(i) * 1.7 + 0.3, Double(i) * 2.9 + 1.1] }
  private let fr: [[Double]] = (0..<5).map { (i: Int) -> [Double] in
    let d = Double(i)
    let a: Double = 5.1 + (d * 1.3).truncatingRemainder(dividingBy: 2.2)
    let b: Double = 8.3 + (d * 2.1).truncatingRemainder(dividingBy: 3.1)
    return [a, b]
  }

  /// Нормированные высоты 0…1.
  func step(_ date: Date, playing: Bool, mode: EqMode) -> [CGFloat] {
    let dt = min(0.05, last.map { date.timeIntervalSince($0) } ?? 0.016)
    last = date
    t += dt
    let rm = T.reducedMotion
    let live = playing ? AudioLevels.shared.bands : nil
    // Вверх — резко, вниз — плавнее: так волна «бьёт» в долю, а не дрожит.
    for i in 0..<5 {
      var target: CGFloat
      if mode == .pause {
        target = (i == 1 || i == 3) ? 0.72 : 0
      } else if !playing {
        target = 0
      } else if rm {
        target = 0.45 + 0.15 * CGFloat(cos(Double(i)))
      } else if let live {
        // Настоящий звук: капсулы идут за полосами спектра.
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

// MARK: - Где играет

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
        .fill(Color.white.opacity(0.08))
        .padding(.bottom, -40)
    )
  }
}

/// Строки списков всегда Medium 14: ни размер, ни начертание от выбора не меняются.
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
          .font(.system(size: 14, weight: .medium))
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

/// Громкость: тянется мышью; зона захвата — вся строка 36, полоса 4 → 12 при наведении.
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
            .animation(.spring(response: 0.2, dampingFraction: 0.9), value: audio.volume)
        }
        .frame(height: h)
        .frame(maxHeight: .infinity)
        .animation(.spring(response: 0.28, dampingFraction: 0.62), value: thick)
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

// MARK: - Ничего не играет

struct EmptyMusicPage: View {
  @Bindable var model: IslandModel

  var body: some View {
    ZStack(alignment: .topLeading) {
      HStack(spacing: 12) {
        ZStack {
          UnevenRoundedRectangle(topLeadingRadius: 12, bottomLeadingRadius: T.rInner, bottomTrailingRadius: 12, topTrailingRadius: 12, style: .continuous)
            .fill(Color.white.opacity(0.08))
          Solar("music-note-linear", size: 22, color: .white.opacity(0.5))
        }
        .frame(width: 48, height: 48)
        VStack(alignment: .leading, spacing: 2) {
          Text(L("Ничего не играет"))
            .font(.system(size: 15, weight: .bold))
            .kerning(-0.2)
          Text(model.np.bridgeFailed ? L("Нет доступа к «Сейчас играет»") : L("Включи музыку в любом плеере"))
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.white.opacity(0.5))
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
