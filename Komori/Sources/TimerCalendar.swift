import SwiftUI
import AppKit
import EventKit

// MARK: - Таймер сна: пауза и сон Mac

/// Сработал таймер сна (плеер или таймер с «Сон»): пауза, через 2 с — сон Mac (Alex, 17.12).
/// `pmset sleepnow` работает без прав администратора; пауза перед ним — чтобы плеер успел остановиться.
enum SleepAction {
  static var dryRun = false
  /// Засыпание тихое (Alex, 17.12): без звука таймера — громкость плавно уходит в ноль за 3 с, пауза,
  /// громкость возвращается как была (уже на паузе — ничего не слышно), через 2 с Mac засыпает.
  static func fire(_ from: String) {
    let out = AudioOutputs.shared
    let start = out.volume
    let steps = 30, fade = 3.0
    let playing = NowPlaying.shared.playing && start > 0
    komoriLog("таймер сна (\(from)): затухание \(playing ? "3 с" : "—"), пауза, через 2 с — сон Mac\(dryRun ? " [проверка, без сна]" : "")")
    if playing {
      for i in 1...steps {
        DispatchQueue.main.asyncAfter(deadline: .now() + fade * Double(i) / Double(steps)) {
          let t = Double(i) / Double(steps)
          out.setVolume(start * (1 - t * t * (3 - 2 * t)))
        }
      }
    }
    let wait = playing ? fade + 0.1 : 0
    DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
      NowPlaying.shared.pause()
      if playing { DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { out.setVolume(start) } }
      sleepMac()
    }
  }

  private static func sleepMac() {
    let dry = dryRun
    dryRun = false // проверка — только на один раз
    DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
      guard !dry else { return }
      let p = Process()
      p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
      p.arguments = ["sleepnow"]
      p.terminationHandler = { pr in
        komoriLog("pmset sleepnow: код \(pr.terminationStatus)")
        // Запасной путь, если pmset отказал: System Events «sleep».
        if pr.terminationStatus != 0 {
          DispatchQueue.main.async {
            var err: NSDictionary?
            NSAppleScript(source: "tell application \"System Events\" to sleep")?.executeAndReturnError(&err)
            komoriLog("System Events sleep: \(err == nil ? "ок" : "\(err!)")")
          }
        }
      }
      do { try p.run() } catch { komoriLog("сон Mac не удался: \(error.localizedDescription)") }
    }
  }
}

// MARK: - Таймер (Figma, флоу 5, 17.12)

/// Что таймер показывает острову. Входит в IslandState, поэтому только простые значения.
struct TimerPhase: Equatable {
  enum State: Equatable { case running, paused, done }
  var state: State
  /// Текст правого уха компакта: «13:12», «Готово».
  var compact: String?
  /// Доля прошедшего времени 0…1 (кольцо в компакте и контур панели).
  var progress: Double
}

let timerOrange = Color(red: 1, green: 0.624, blue: 0.039) // #ff9f0a — оранжевый только у таймера

@Observable
final class TimerStore {
  static let shared = TimerStore()

  private(set) var total: TimeInterval = 0
  private(set) var end: Date?
  private(set) var pausedLeft: TimeInterval?
  private(set) var label = ""
  /// Подпись под временем: «5 мин» растёт вместе с «+1 мин»; «Фокус» после добавления — «Фокус · 26 мин».
  var caption: String {
    let m = Int((total / 60).rounded())
    if label == "Фокус" { return m == 25 ? L("Фокус") : L("Фокус · %d мин", m) }
    if sleep { return L("Сон · %d мин", m) }
    return L("%d мин", m)
  }
  private(set) var doneAt: Date?
  /// «Свой»: вместо пресетов — выбор минут (старый вариант, не показывается).
  var editing = false
  var customMin = 10
  /// Полукруг на пустой странице: выбранные минуты 1…60 (Figma 172:22302).
  var dialMin = 30
  /// Тянут ручку по контуру: пока тянут, жест работает и над серединой панели.
  var dialDragging = false
  /// «Таймер сна»: когда таймер дойдёт до нуля — пауза музыки (Alex, 17.12).
  var sleep = false

  var active: Bool { end != nil || pausedLeft != nil }
  var paused: Bool { pausedLeft != nil }

  func left(_ now: Date = .now) -> TimeInterval {
    if let p = pausedLeft { return p }
    if let e = end { return max(0, e.timeIntervalSince(now)) }
    return 0
  }

  func start(minutes: Int, label: String) {
    total = TimeInterval(minutes * 60)
    end = Date().addingTimeInterval(total)
    pausedLeft = nil
    doneAt = nil
    editing = false
    self.label = label
    komoriLog("таймер: \(minutes) мин «\(label)»")
  }

  func pause() {
    guard let e = end else { return }
    pausedLeft = max(0, e.timeIntervalSinceNow)
    end = nil
  }

  func resume() {
    guard let p = pausedLeft else { return }
    end = Date().addingTimeInterval(p)
    pausedLeft = nil
  }

  /// Отмена останавливает таймер (и таймер сна в плеере — это он же), но переключатель «Сон» не трогает:
  /// иначе после × и нового ▶ «Сон» молча выключался и Mac не засыпал (Alex, 17.12).
  func cancel() {
    end = nil; pausedLeft = nil; doneAt = nil
  }

  func addMinute() {
    if let e = end { end = e.addingTimeInterval(60) } else if let p = pausedLeft { pausedLeft = p + 60 }
    total += 60
  }

  /// Раз в тик: таймер дошёл до нуля — звук и «Готово» на 10 с.
  func tick() {
    if let e = end, e.timeIntervalSinceNow <= 0 {
      end = nil
      doneAt = Date()
      // У таймера со «Сном» звука нет — тихое затухание и сон (Alex, 17.12).
      if !sleep { NSSound(named: "Glass")?.play() }
      komoriLog("таймер: готово")
      if sleep { SleepAction.fire("таймер") }
    }
    if let d = doneAt, Date().timeIntervalSince(d) > 10 { doneAt = nil }
  }

  var phase: TimerPhase? {
    if doneAt != nil { return TimerPhase(state: .done, compact: L("Готово"), progress: 1) }
    guard active else { return nil }
    let l = left()
    let p = total > 0 ? 1 - l / total : 0
    // Прогресс шагами по 1/400 — чтобы состояние острова не менялось каждый кадр.
    return TimerPhase(state: paused ? .paused : .running, compact: Self.fmt(l), progress: (p * 400).rounded() / 400)
  }

  static func fmt(_ t: TimeInterval) -> String {
    let s = Int(t.rounded(.up))
    return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
  }

  var endTime: String {
    let f = DateFormatter(); f.dateFormat = "HH:mm"
    return f.string(from: end ?? Date().addingTimeInterval(left()))
  }
}

/// Контур прогресса (Figma 172:11965, 17.12): прямоугольник r32 внутри панели, сверху разрыв под зоной камеры —
/// линия начинается справа от разрыва и идёт по часовой до левого края разрыва.
struct ContourShape: Shape {
  /// Концентрично острову: 32 − 12 (поле) − 2 (середина линии) = 18 (Alex, 17.12).
  var r: CGFloat = 18
  var inset: CGFloat = 2
  /// Полуширина разрыва сверху (зона камеры 185 → 92,5).
  var gapHalf: CGFloat = T.notch.width / 2
  func path(in full: CGRect) -> Path {
    let rect = full.insetBy(dx: inset, dy: inset)
    // Суперэллипс: касание начинается в 1,28·r от угла, кубики как у continuous.
    let k = min(r * 1.528, rect.height / 2), c = k * 0.3
    var p = Path()
    p.move(to: CGPoint(x: rect.midX + gapHalf, y: rect.minY))
    p.addLine(to: CGPoint(x: rect.maxX - k, y: rect.minY))
    p.addCurve(to: CGPoint(x: rect.maxX, y: rect.minY + k), control1: CGPoint(x: rect.maxX - c, y: rect.minY), control2: CGPoint(x: rect.maxX, y: rect.minY + c))
    p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - k))
    p.addCurve(to: CGPoint(x: rect.maxX - k, y: rect.maxY), control1: CGPoint(x: rect.maxX, y: rect.maxY - c), control2: CGPoint(x: rect.maxX - c, y: rect.maxY))
    p.addLine(to: CGPoint(x: rect.minX + k, y: rect.maxY))
    p.addCurve(to: CGPoint(x: rect.minX, y: rect.maxY - k), control1: CGPoint(x: rect.minX + c, y: rect.maxY), control2: CGPoint(x: rect.minX, y: rect.maxY - c))
    p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + k))
    p.addCurve(to: CGPoint(x: rect.minX + k, y: rect.minY), control1: CGPoint(x: rect.minX, y: rect.minY + c), control2: CGPoint(x: rect.minX + c, y: rect.minY))
    p.addLine(to: CGPoint(x: rect.midX - gapHalf, y: rect.minY))
    return p
  }
}

/// Крестик отмены (Figma: 12×12, линия 3, круглые концы).
struct CrossMark: Shape {
  func path(in r: CGRect) -> Path {
    var p = Path()
    p.move(to: CGPoint(x: r.minX, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
    p.move(to: CGPoint(x: r.maxX, y: r.minY)); p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
    return p
  }
}

/// Кнопка правого уха шапки: 26×24, иконка 16, наведение — плашка 7%.
struct HeadButton: View {
  let icon: String
  let tip: String
  let action: () -> Void
  @State private var hover = false
  var body: some View {
    Button(action: action) {
      Solar(icon, size: T.headIcon)
        .opacity(hover ? T.headIconHover : T.headIconDim)
        .frame(width: 26, height: 24)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.white.opacity(hover ? 0.07 : 0)))
        .contentShape(Rectangle())
    }
    .buttonStyle(PressStyle(scale: 0.86))
    .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
    .islandTip(tip)
  }
}

/// «+1 мин» в правом ухе: подписанная кнопка вместо голого плюса (Alex, 17.12). 24 высотой, текст 12 Semibold.
struct AddMinuteButton: View {
  let action: () -> Void
  @State private var hover = false
  var body: some View {
    Button(action: action) {
      Text(L("+1 мин"))
        .font(.system(size: 12, weight: .semibold).monospacedDigit())
        .foregroundStyle(.white.opacity(hover ? 1 : 0.7))
        .padding(.horizontal, 8)
        .frame(height: 24)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.white.opacity(hover ? 0.14 : 0.08)))
        .contentShape(Rectangle())
    }
    .buttonStyle(PressStyle(scale: 0.9))
    .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
  }
}

struct TimerPage: View {
  @Bindable var model: IslandModel
  private var store: TimerStore { TimerStore.shared }

  static func height(_ t: TimerPhase?) -> CGFloat {
    // Пустой и идущий таймер — одна панель 132 (Figma «Таймер · не запущен · компактно», 184 всего):
    // после «Старт» высота не меняется, кнопка остаётся под курсором.
    32 + T.tabBarH + 8 + 132 + T.pad
  }

  var body: some View {
    let t = model.s.timer
    VStack(spacing: 0) {
      HStack {
        Spacer()
        if t?.state == .running || t?.state == .paused {
          AddMinuteButton { store.addMinute(); model.syncTimer() }
            .transition(.opacity)
        }
      }
      .padding(.trailing, T.pad)
      .padding(.top, 4)
      .frame(height: 32, alignment: .top)
      Color.clear.frame(height: T.tabBarH)

      ZStack {
        if let t, t.state != .done {
          RunningPanel(model: model, phase: t)
            .transition(.opacity.combined(with: .scale(scale: 0.97)))
        } else {
          ContourSetup(model: model)
            .transition(.opacity)
        }
      }
      .padding(.horizontal, T.pad)
      .padding(.top, 8)
      Spacer(minLength: 0)
    }
    .foregroundStyle(.white)
    .frame(width: T.expandedWidth, height: Self.height(t), alignment: .top)
    .animation(T.spring(T.contentIn), value: t?.state)
    .animation(T.spring(T.contentIn), value: store.editing)
  }
}

/// «Таймер сна» на странице таймера: включён — по окончании таймера музыка встаёт на паузу.
/// Место в шапке временное — Figma ещё рисует точное расположение.
struct SleepToggle: View {
  @State private var hover = false
  var body: some View {
    let st = TimerStore.shared
    Button { withAnimation(T.spring(T.press)) { st.sleep.toggle() } } label: {
      HStack(spacing: 4) {
        Solar(st.sleep ? "moon-sleep-bold" : "moon-sleep-linear", size: 14)
        Text(L("Сон")).font(.system(size: 12, weight: .semibold))
      }
      .foregroundStyle(.white)
      .opacity(st.sleep || hover ? 1 : 0.6)
      .padding(.horizontal, 8)
      .frame(height: 24)
      .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.white.opacity(st.sleep ? 0.14 : hover ? 0.07 : 0)))
      .contentShape(Rectangle())
    }
    .buttonStyle(PressStyle(scale: 0.9))
    .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
    .islandTip(st.sleep ? L("Таймер сна включён: в конце пауза музыки") : L("Таймер сна: поставить музыку на паузу в конце"))
  }
}

/// Пустой таймер: полукруг, пресеты, «Старт».
private struct DialSetup: View {
  @Bindable var model: IslandModel
  var body: some View {
    let st = TimerStore.shared
    VStack(spacing: 8) {
      DialPicker(minutes: Binding(get: { st.dialMin }, set: { st.dialMin = $0 }))
      HStack(spacing: 8) {
        ForEach([1, 5, 15, 25, 45], id: \.self) { m in
          Button { withAnimation(T.spring(T.page)) { st.dialMin = m } } label: {
            Text(L("%d мин", m))
              .font(.system(size: 15, weight: .medium))
              .foregroundStyle(.white.opacity(st.dialMin == m ? 1 : 0.8))
              .frame(maxWidth: .infinity, minHeight: 36)
              .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.white.opacity(st.dialMin == m ? 0.2 : 0.14).shadow(.inner(color: .white.opacity(0.1), radius: 0, x: 0, y: 1))))
              .contentShape(Rectangle())
          }
          .buttonStyle(PressStyle(scale: 0.94))
        }
      }
      Button {
        st.start(minutes: st.dialMin, label: st.dialMin == 25 ? L("Фокус") : "\(st.dialMin) мин")
        model.syncTimer()
      } label: {
        HStack(spacing: 6) {
          Solar("play-bold", size: 16, color: .black)
          Text(L("Старт")).font(.system(size: 15, weight: .semibold)).foregroundStyle(.black)
        }
        .frame(maxWidth: .infinity, minHeight: 44)
        .background(UnevenRoundedRectangle(topLeadingRadius: 12, bottomLeadingRadius: T.rInner, bottomTrailingRadius: T.rInner, topTrailingRadius: 12, style: .continuous)
          .fill(Color.white.shadow(.inner(color: .white.opacity(0.1), radius: 0, x: 0, y: 1))))
        .contentShape(Rectangle())
      }
      .buttonStyle(PressStyle(scale: 0.97))
      .keyboardShortcut(.defaultAction)
    }
  }
}

/// Пустой таймер, компактно (Figma 172:24107, вариант B): длительность тянется ручкой по контуру панели —
/// той же линии, что потом сокращается как прогресс. 0 — правый край разрыва у камеры, 60 — левый, по часовой.
/// Риски каждые 5 мин (без подписей), ручка к ним прилипает. ▶ стоит там, где после старта пауза, «Сон» — где ×.
private struct ContourSetup: View {
  @Bindable var model: IslandModel
  @State private var samples: [CGPoint] = []
  @State private var size: CGSize = .zero
  var body: some View {
    let st = TimerStore.shared
    let f = CGFloat(st.dialMin) / 60
    GeometryReader { g in
      let shape = ContourShape()
      let rect = CGRect(origin: .zero, size: g.size)
      ZStack {
        shape.stroke(Color.white.opacity(0.12), style: StrokeStyle(lineWidth: 4, lineCap: .round))
        shape.trim(from: 0, to: f)
          .stroke(timerOrange, style: StrokeStyle(lineWidth: 4, lineCap: .round))
        // Риски: 5…55 мин, на 15/30/45 — длиннее и ярче.
        Path { p in
          for m in stride(from: 5, through: 55, by: 5) where m % 15 != 0 { Self.tick(&p, shape, rect, CGFloat(m) / 60, 3) }
        }.stroke(Color.white.opacity(0.22), style: StrokeStyle(lineWidth: 1, lineCap: .round))
        Path { p in
          for m in [15, 30, 45] { Self.tick(&p, shape, rect, CGFloat(m) / 60, 6) }
        }.stroke(Color.white.opacity(0.55), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
        // Ручка 16 с чёрной обводкой 2 — поверх контура, не обрезается (поля панели 12 вокруг).
        Circle().fill(.white)
          .overlay(Circle().stroke(.black, lineWidth: 2))
          .frame(width: 16, height: 16)
          .position(Self.point(shape, rect, f))
          .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
          .allowsHitTesting(false)
        // Ручку тянут по полосе ±20 pt вокруг контура (Alex, 17.12): жест на отдельном слое под кнопками,
        // иначе он перехватывал нажатие на ▶ и «Сон».
        Color.clear
          .contentShape(shape.stroke(style: StrokeStyle(lineWidth: 40, lineCap: .round)))
          .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("contour"))
            .onChanged { v in drag(v.location, shape, rect) })
        content
      }
      .coordinateSpace(name: "contour")
      .onAppear { samples = Self.sample(shape, rect); size = g.size }
      .onChange(of: g.size) { _, n in samples = Self.sample(shape, CGRect(origin: .zero, size: n)); size = n }
    }
    .frame(height: 132)
    .animation(.spring(response: 0.25, dampingFraction: 0.9), value: st.dialMin)
  }

  private var content: some View {
    let st = TimerStore.shared
    let end: String = {
      let d = DateFormatter(); d.dateFormat = "HH:mm"
      return d.string(from: Date().addingTimeInterval(TimeInterval(st.dialMin * 60)))
    }()
    return HStack(spacing: 0) {
      StartButton {
        st.start(minutes: st.dialMin, label: st.sleep ? L("Сон") : st.dialMin == 25 ? L("Фокус") : "\(st.dialMin) мин")
        model.syncTimer()
      }
      Spacer(minLength: 0)
      VStack(spacing: 2) {
        HStack(spacing: 4) {
          Solar("bell-bold", size: 13).opacity(0.45)
          Text(end).font(.system(size: 13, weight: .semibold).monospacedDigit()).foregroundStyle(.white.opacity(0.45))
        }
        Text(String(format: "%d:00", st.dialMin))
          .font(.system(size: 40, weight: .bold).monospacedDigit())
          .kerning(-0.5)
          .contentTransition(.numericText())
        Text(st.sleep ? L("Mac уснёт в %@", end) : L("закончится в %@", end))
          .font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.45))
          .contentTransition(.opacity)
      }
      .allowsHitTesting(false)
      Spacer(minLength: 0)
      SleepRound()
    }
    .padding(.horizontal, 32)
  }

  private func drag(_ loc: CGPoint, _ shape: ContourShape, _ rect: CGRect) {
    guard !samples.isEmpty else { return }
    var best = 0, bd = CGFloat.infinity
    for (i, p) in samples.enumerated() {
      let d = (p.x - loc.x) * (p.x - loc.x) + (p.y - loc.y) * (p.y - loc.y)
      if d < bd { bd = d; best = i }
    }
    let raw = CGFloat(best) / CGFloat(samples.count - 1) * 60
    var m = Int(raw.rounded())
    let snap = (raw / 5).rounded() * 5
    if abs(raw - snap) < 1.2 { m = Int(snap) } // прилипание к рискам
    m = min(60, max(1, m))
    let st = TimerStore.shared
    if m != st.dialMin {
      st.dialMin = m
      NSHapticFeedbackManager.defaultPerformer.perform(m % 5 == 0 ? .alignment : .generic, performanceTime: .now)
    }
  }

  static func sample(_ shape: ContourShape, _ rect: CGRect) -> [CGPoint] {
    let path = shape.path(in: rect)
    return (0...240).map { i in path.trimmedPath(from: 0, to: max(0.0005, CGFloat(i) / 240)).currentPoint ?? .zero }
  }

  static func point(_ shape: ContourShape, _ rect: CGRect, _ f: CGFloat) -> CGPoint {
    shape.path(in: rect).trimmedPath(from: 0, to: max(0.0005, min(1, f))).currentPoint ?? .zero
  }

  /// Риска внутрь панели: от 5 до 5 + len pt от середины линии контура.
  static func tick(_ p: inout Path, _ shape: ContourShape, _ rect: CGRect, _ f: CGFloat, _ len: CGFloat) {
    let a = point(shape, rect, f - 0.003), b = point(shape, rect, f + 0.003), c = point(shape, rect, f)
    var tx = b.x - a.x, ty = b.y - a.y
    let l = max(0.001, (tx * tx + ty * ty).squareRoot()); tx /= l; ty /= l
    let nx = -ty, ny = tx // по часовой в экранных координатах — нормаль внутрь
    p.move(to: CGPoint(x: c.x + nx * 5, y: c.y + ny * 5))
    p.addLine(to: CGPoint(x: c.x + nx * (5 + len), y: c.y + ny * (5 + len)))
  }
}

/// Белая ▶ 56 — на месте будущей паузы.
private struct StartButton: View {
  let action: () -> Void
  @State private var hover = false
  var body: some View {
    Button(action: action) {
      Solar("play-bold", size: 22, color: .black)
        .offset(x: 1.5)
        .frame(width: 56, height: 56)
        .background(Circle().fill(Color.white))
        .brightness(hover ? -0.06 : 0)
        .contentShape(Circle())
    }
    .buttonStyle(PressStyle(scale: 0.9))
    .keyboardShortcut(.defaultAction)
    .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
    .islandTip(L("Старт"))
  }
}

/// «Сон» 56 на месте будущего ×. Выкл — контурная луна 50%; вкл — полная оранжевая луна (Alex, 17.12).
private struct SleepRound: View {
  @State private var hover = false
  var body: some View {
    let st = TimerStore.shared
    Button { withAnimation(T.spring(T.press)) { st.sleep.toggle() } } label: {
      ZStack {
        if st.sleep {
          Solar("moon-sleep-bold", size: 22, color: timerOrange)
            .transition(.scale(scale: 0.7).combined(with: .opacity))
        } else {
          Solar("moon-sleep-linear", size: 22)
            .opacity(hover ? 0.8 : 0.5)
            .transition(.opacity)
        }
      }
      .frame(width: 56, height: 56)
      .background(Circle().fill(Color.white.opacity(hover ? 0.1 : 0.06)))
      .contentShape(Circle())
    }
    .buttonStyle(PressStyle(scale: 0.9))
    .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
    .islandTip(st.sleep ? L("Сон включён: в конце пауза и сон Mac") : L("Сон: в конце пауза и сон Mac"))
  }
}

/// Полукруг выбора длительности 0…60 мин (Figma 172:22302): дуга r160, оранжевый прогресс от левого края до ручки,
/// риски каждые 5 мин (на 15/30/45 длиннее и с подписью), белая ручка 22. Тянется мышью, шаг — минута.
struct DialPicker: View {
  static let h: CGFloat = 182
  @Binding var minutes: Int
  private let R: CGFloat = 160

  var body: some View {
    GeometryReader { g in
      let c = CGPoint(x: g.size.width / 2, y: 174)
      let a = angle(minutes)
      ZStack {
        // Дорожка и прогресс
        arc(from: .pi, to: 0, c).stroke(Color.white.opacity(0.12), style: StrokeStyle(lineWidth: 6, lineCap: .round))
        arc(from: .pi, to: a, c).stroke(timerOrange, style: StrokeStyle(lineWidth: 6, lineCap: .round))
        // Риски
        ForEach(0...12, id: \.self) { i in
          let v = i * 5
          let major = v % 15 == 0
          let t = angle(v)
          let r1 = R - (major ? 22 : 18), r2 = R - 12
          Path { p in p.move(to: pt(t, r1, c)); p.addLine(to: pt(t, r2, c)) }
            .stroke(Color.white.opacity(major ? 0.6 : 0.3), style: StrokeStyle(lineWidth: major ? 2 : 1.5, lineCap: .round))
          if major && v > 0 && v < 60 {
            Text("\(v)").font(.system(size: 12, weight: .medium).monospacedDigit()).foregroundStyle(.white.opacity(0.4))
              .position(pt(t, R + 12, c))
          }
        }
        // Ручка
        Circle().fill(Color.white).frame(width: 22, height: 22)
          .shadow(color: .black.opacity(0.3), radius: 3, y: 1)
          .position(pt(a, R, c))
        // Время в центре
        VStack(spacing: 2) {
          HStack(spacing: 4) {
            Solar("bell-bold", size: 13).opacity(0.45)
            Text(endTime).font(.system(size: 14, weight: .semibold).monospacedDigit()).foregroundStyle(.white.opacity(0.45))
          }
          Text(String(format: "%d:00", minutes))
            .font(.system(size: 48, weight: .bold).monospacedDigit())
            .kerning(-0.5)
            .contentTransition(.numericText(value: Double(minutes)))
        }
        .position(x: c.x, y: 120)
      }
      .contentShape(Rectangle())
      .gesture(DragGesture(minimumDistance: 0).onChanged { v in
        var t = atan2(c.y - v.location.y, v.location.x - c.x)
        if t < 0 { t = v.location.x < c.x ? .pi : 0 }
        let m = Int(((.pi - t) / .pi * 60).rounded())
        let nm = min(60, max(1, m))
        if nm != minutes { minutes = nm; NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
      })
      .animation(T.spring(T.press), value: minutes)
    }
    .frame(height: Self.h)
  }

  private func angle(_ v: Int) -> Double { .pi - Double(v) / 60 * .pi }
  private func pt(_ t: Double, _ r: CGFloat, _ c: CGPoint) -> CGPoint { CGPoint(x: c.x + r * cos(t), y: c.y - r * sin(t)) }
  private func arc(from a: Double, to b: Double, _ c: CGPoint) -> Path {
    Path { p in p.addArc(center: c, radius: R, startAngle: .radians(-a), endAngle: .radians(-b), clockwise: false) }
  }
  private var endTime: String {
    let f = DateFormatter(); f.dateFormat = "HH:mm"
    return f.string(from: Date().addingTimeInterval(TimeInterval(minutes * 60)))
  }
}

private struct Tile<L: View>: View {
  var dim = false
  /// У нижнего угла острова — угол 20 (концентрично 32 − 12).
  var edge: HorizontalEdge? = nil
  let action: () -> Void
  @ViewBuilder let label: () -> L
  @State private var hover = false
  var body: some View {
    Button(action: action) {
      label()
        .frame(maxWidth: .infinity, minHeight: 64, maxHeight: 64)
        .background(
          UnevenRoundedRectangle(topLeadingRadius: 12, bottomLeadingRadius: edge == .leading ? T.rInner : 12,
                                 bottomTrailingRadius: edge == .trailing ? T.rInner : 12, topTrailingRadius: 12, style: .continuous)
            .fill(Color.white.opacity((dim ? 0.05 : 0.1) + (hover ? 0.05 : 0)).shadow(.inner(color: .white.opacity(0.1), radius: 0, x: 0, y: 1)))
        )
        .contentShape(Rectangle())
    }
    .buttonStyle(PressStyle(scale: 0.94))
    .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
  }
}

private struct Presets: View {
  @Bindable var model: IslandModel
  var body: some View {
    HStack(spacing: 8) {
      ForEach([(1, L("мин"), "1 мин"), (5, L("мин"), "5 мин"), (15, L("мин"), "15 мин"), (25, L("фокус"), "Фокус")], id: \.0) { m, cap, label in
        Tile(edge: m == 1 ? .leading : nil, action: { TimerStore.shared.start(minutes: m, label: label); model.syncTimer() }) {
          VStack(spacing: 2) {
            Text("\(m)").font(.system(size: 20, weight: .semibold).monospacedDigit())
            Text(cap).font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.45))
          }
        }
      }
      Tile(dim: true, edge: .trailing, action: { TimerStore.shared.editing = true }) {
        VStack(spacing: 2) {
          Solar("add-linear", size: 20)
          Text(L("свой")).font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.45))
        }
      }
    }
  }
}

/// «Свой»: − минуты + и «Старт». Колёсико мыши над числом тоже крутит минуты.
private struct CustomRow: View {
  @Bindable var model: IslandModel
  var body: some View {
    let st = TimerStore.shared
    HStack(spacing: 8) {
      Tile(dim: true, edge: .leading, action: { st.editing = false }) { Solar("close-linear", size: 18).opacity(0.6) }
        .frame(width: 56)
        .islandTip(L("Назад"))
      Tile(action: { st.customMin = max(1, st.customMin - (st.customMin > 10 ? 5 : 1)) }) { Solar("minus-linear", size: 18) }
        .frame(width: 56)
      VStack(spacing: 2) {
        Text("\(st.customMin)").font(.system(size: 20, weight: .semibold).monospacedDigit())
          .contentTransition(.numericText(value: Double(st.customMin)))
          .animation(T.spring(T.press), value: st.customMin)
        Text(L("мин")).font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.45))
      }
      .frame(maxWidth: .infinity)
      Tile(action: { st.customMin = min(180, st.customMin + (st.customMin >= 10 ? 5 : 1)) }) { Solar("add-linear", size: 18) }
        .frame(width: 56)
      Button {
        st.start(minutes: st.customMin, label: "\(st.customMin) мин"); model.syncTimer()
      } label: {
        Text(L("Старт")).font(.system(size: 13, weight: .semibold)).foregroundStyle(.black)
          .frame(width: 72, height: 64)
          .background(UnevenRoundedRectangle(topLeadingRadius: 12, bottomLeadingRadius: 12, bottomTrailingRadius: T.rInner, topTrailingRadius: 12, style: .continuous).fill(Color.white.shadow(.inner(color: .white.opacity(0.1), radius: 0, x: 0, y: 1))))
      }
      .buttonStyle(PressStyle(scale: 0.94))
    }
  }
}

private struct RunningPanel: View {
  @Bindable var model: IslandModel
  let phase: TimerPhase
  var body: some View {
    let st = TimerStore.shared
    let paused = phase.state == .paused
    ZStack {
      // Плашки под таймером нет (Alex, 17.12) — только контур прогресса.
      // Дорожка и прогресс по контуру панели: 4 pt, круглые концы, по часовой от центра сверху.
      ContourShape().stroke(Color.white.opacity(0.12), style: StrokeStyle(lineWidth: 4, lineCap: .round))
      ContourShape()
        .trim(from: 0, to: max(0.002, phase.progress))
        .stroke(timerOrange.opacity(paused ? 0.5 : 1), style: StrokeStyle(lineWidth: 4, lineCap: .round))
        .animation(.linear(duration: 0.3), value: phase.progress)

      HStack(spacing: 0) {
        RoundButton(icon: paused ? "play-bold" : "pause-bold", fill: .white.opacity(0.14), tint: .white, tip: paused ? L("Продолжить") : L("Пауза")) {
          paused ? st.resume() : st.pause(); model.syncTimer()
        }
        Spacer(minLength: 0)
        VStack(spacing: 2) {
          HStack(spacing: 4) {
            Solar("bell-bold", size: 13).opacity(0.45)
            Text(st.endTime).font(.system(size: 13, weight: .semibold).monospacedDigit()).foregroundStyle(.white.opacity(0.45))
          }
          .opacity(paused ? 0.5 : 1)
          Text(phase.compact ?? "")
            .font(.system(size: 40, weight: .bold).monospacedDigit())
            .kerning(-0.5)
            .contentTransition(.numericText(countsDown: true))
            .animation(.easeOut(duration: 0.2), value: phase.compact)
          Text(paused ? L("Пауза") : st.caption).font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.45))
        }
        Spacer(minLength: 0)
        RoundButton(icon: "cross", fill: Color(red: 1, green: 0.27, blue: 0.23).opacity(0.22), tint: Color(red: 1, green: 0.27, blue: 0.23), tip: L("Отменить")) {
          st.cancel(); model.syncTimer()
        }
      }
      .padding(.horizontal, 32)
    }
    .frame(height: 132)
  }
}

private struct RoundButton: View {
  let icon: String
  let fill: Color
  let tint: Color
  let tip: String
  let action: () -> Void
  @State private var hover = false
  var body: some View {
    Button(action: action) {
      Group {
        if icon == "cross" {
          CrossMark().stroke(tint, style: StrokeStyle(lineWidth: 3, lineCap: .round)).frame(width: 12, height: 12)
        } else {
          Solar(icon, size: 22, color: tint)
        }
      }
        .frame(width: 56, height: 56)
        .background(Circle().fill(fill.shadow(.inner(color: .white.opacity(0.1), radius: 0, x: 0, y: 1))))
        .brightness(hover ? 0.06 : 0)
        .contentShape(Circle())
    }
    .buttonStyle(PressStyle(scale: 0.9))
    .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
    .islandTip(tip)
  }
}

/// Компакт таймера: слева кольцо прогресса, справа время оранжевым.
struct TimerCompactView: View {
  let progress: Double
  let text: String
  let width: CGFloat
  var body: some View {
    HStack(spacing: 0) {
      Ring(value: progress, size: 18, stroke: 2.6, color: timerOrange)
        .frame(width: T.compactSlot, height: T.compactSlot)
      Spacer(minLength: 0)
      Text(text)
        .font(.system(size: 13, weight: .semibold).monospacedDigit())
        .foregroundStyle(timerOrange)
        .contentTransition(.numericText(countsDown: true))
        .animation(.easeOut(duration: 0.2), value: text)
        .padding(.horizontal, 3)
    }
    .padding(.horizontal, T.compactInset)
    .frame(width: width, height: T.notch.height)
  }
}

// MARK: - Календарь (Figma, флоу 6, 17.12)

@Observable
final class CalendarStore {
  static let shared = CalendarStore()
  private var ek = EKEventStore()
  private var storeMadeAt = Date()
  private(set) var access: Bool = EKEventStore.authorizationStatus(for: .event) == .fullAccess
  private(set) var denied: Bool = [.denied, .restricted].contains(EKEventStore.authorizationStatus(for: .event))
  /// Сдвиг месяца от текущего.
  var monthOffset = 0
  /// Выбранный день (nil — сегодня): карточка внизу показывает его события.
  var selected: Date?

  // MARK: Напоминания (подход подсмотрен у Boring Notch, реализация своя)
  /// Напоминания с датой в видимой сетке, по ключу дня. Невыполненные просроченные показываем в «сегодня».
  private(set) var reminders: [Int: [EKReminder]] = [:]
  private(set) var remindersAccess: Bool = EKEventStore.authorizationStatus(for: .reminder) == .fullAccess
  @ObservationIgnored private var remindersAsked = false
  @ObservationIgnored private var remindersLogged = false
  @ObservationIgnored private var reminderFetch: Any?

  /// Отладка: три несохранённых напоминания на сегодня (в Напоминания ничего не пишется).
  func fakeReminders() {
    guard let cal0 = ek.defaultCalendarForNewReminders() else { komoriLog("напоминания: нет списка"); return }
    let c = Calendar.current
    let items: [(String, Int?, Bool, Int)] = [("Send the deck to Masha", 11, false, 0), ("Renew domain", nil, false, -2), ("Buy oat milk", 9, true, 0)]
    reminders[key(Date())] = items.map { t, h, done, dayShift in
      let r = EKReminder(eventStore: ek)
      r.title = t
      r.calendar = cal0
      var dc = c.dateComponents([.year, .month, .day], from: c.date(byAdding: .day, value: dayShift, to: Date())!)
      dc.hour = h
      r.dueDateComponents = dc
      r.isCompleted = done
      return r
    }
    onRemindersChange?()
  }

  /// Точки дня: события, затем невыполненные напоминания (цвет списка), всего до трёх.
  func dayDots(_ d: Date) -> [Color] {
    let ev = dots[key(d)] ?? []
    let rem = reminders(on: d).filter { !$0.isCompleted }.map { Color(nsColor: $0.calendar.color ?? .white) }
    return Array((ev + rem).prefix(3))
  }

  func reminders(on d: Date) -> [EKReminder] {
    reminders[key(d)] ?? []
  }

  func requestRemindersIfNeeded() {
    let st = EKEventStore.authorizationStatus(for: .reminder)
    remindersAccess = st == .fullAccess
    if !remindersLogged { remindersLogged = true; komoriLog("напоминания: статус \(st.rawValue)") }
    guard st == .notDetermined, !remindersAsked else { return }
    remindersAsked = true
    komoriLog("напоминания: прошу доступ")
    ek.requestFullAccessToReminders { ok, _ in
      komoriLog("напоминания: доступ \(ok)")
      DispatchQueue.main.async { self.remindersAccess = ok; if ok { self.refreshReminders() } }
    }
  }

  func refreshReminders() {
    guard remindersAccess, let a = grid.first, let b = cal.date(byAdding: .day, value: 1, to: grid.last!) else { reminders = [:]; return }
    let c = cal
    let today = c.startOfDay(for: Date())
    // Невыполненные в сетке и все просроченные + выполненные сегодня (чтобы галочка не исчезала сразу).
    let open = ek.predicateForIncompleteReminders(withDueDateStarting: nil, ending: max(b, c.date(byAdding: .day, value: 1, to: today)!), calendars: nil)
    let done = ek.predicateForCompletedReminders(withCompletionDateStarting: today, ending: c.date(byAdding: .day, value: 1, to: today)!, calendars: nil)
    if let f = reminderFetch { ek.cancelFetchRequest(f) }
    reminderFetch = ek.fetchReminders(matching: open) { [weak self] items in
      guard let self else { return }
      self.ek.fetchReminders(matching: done) { doneItems in
        var m: [Int: [EKReminder]] = [:]
        for r in (items ?? []) + (doneItems ?? []) {
          guard let due = r.dueDateComponents.flatMap({ c.date(from: $0) }) else { continue }
          var day = c.startOfDay(for: due)
          // Просроченное и не выполненное — в «сегодня».
          if day < today && !r.isCompleted { day = today }
          guard day >= a || day == today else { continue }
          m[self.key(day), default: []].append(r)
        }
        for k in m.keys {
          m[k]!.sort { ($0.isCompleted ? 1 : 0, Self.dueDate($0) ?? .distantFuture) < ($1.isCompleted ? 1 : 0, Self.dueDate($1) ?? .distantFuture) }
        }
        DispatchQueue.main.async {
          let n = m.values.reduce(0) { $0 + $1.count }
          if n != self.reminders.values.reduce(0, { $0 + $1.count }) { komoriLog("напоминания: \(n)") }
          self.reminders = m
          self.onRemindersChange?()
        }
      }
    }
  }
  @ObservationIgnored var onRemindersChange: (() -> Void)?

  static func dueDate(_ r: EKReminder) -> Date? {
    r.dueDateComponents.flatMap { Calendar.current.date(from: $0) }
  }

  /// Время напоминания: «09:30», «весь день» без часа, «просрочено» — если срок в прошлом дне.
  func reminderTime(_ r: EKReminder) -> String {
    guard let d = Self.dueDate(r) else { return "" }
    if !r.isCompleted, cal.startOfDay(for: d) < cal.startOfDay(for: Date()) { return L("просрочено") }
    guard r.dueDateComponents?.hour != nil else { return L("без времени") }
    let f = DateFormatter(); f.dateFormat = "HH:mm"
    return f.string(from: d)
  }

  /// Галочка: выполнить или вернуть. Список обновится по EKEventStoreChanged.
  func toggle(_ r: EKReminder) {
    r.isCompleted.toggle()
    do { try ek.save(r, commit: true) } catch { komoriLog("напоминание: не сохранилось \(error.localizedDescription)") }
    refreshReminders()
  }

  func events(on d: Date) -> [EKEvent] {
    guard access, let e = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: d)) else { return [] }
    let s = cal.startOfDay(for: d)
    // Сверху — всё, что занимает день целиком (весь день или середина многодневного), дальше по времени.
    return ek.events(matching: ek.predicateForEvents(withStart: s, end: e, calendars: nil))
      .sorted { (whole($0, s) ? 0 : 1, $0.startDate) < (whole($1, s) ? 0 : 1, $1.startDate) }
  }

  /// Для виджета «Календарь»: всё, что ещё не кончилось, от начала сегодняшнего дня на `days` дней вперёд.
  /// Сначала сегодняшние события на весь день, дальше по времени начала.
  func upcoming(days: Int = 7) -> [EKEvent] {
    recheck()
    let now = Date()
    let s = cal.startOfDay(for: now)
    guard access, let e = cal.date(byAdding: .day, value: days, to: s) else { return [] }
    return ek.events(matching: ek.predicateForEvents(withStart: s, end: e, calendars: nil))
      .filter { $0.endDate > now }
      .sorted { (max($0.startDate, s), $0.isAllDay ? 0 : 1) < (max($1.startDate, s), $1.isAllDay ? 0 : 1) }
  }

  private func whole(_ e: EKEvent, _ dayStart: Date) -> Bool {
    guard let end = cal.date(byAdding: .day, value: 1, to: dayStart) else { return e.isAllDay }
    return e.isAllDay || (e.startDate <= dayStart && e.endDate >= end)
  }

  /// Вторая строка события в списке дня (Alex, 17.12). Многодневное: в первый день «17:20 → 18 дек, 09:10»,
  /// в середине «весь день», в последний «до 09:10». Многодневное «весь день» — «весь день · 2 из 3».
  func timeLabel(_ e: EKEvent, on day: Date) -> String {
    let hm = DateFormatter(); hm.dateFormat = "HH:mm"
    let dm = DateFormatter(); dm.locale = Lang.locale; dm.dateFormat = Lang.ru ? "d MMM" : "MMM d"
    let s = cal.startOfDay(for: day)
    let firstDay = cal.startOfDay(for: e.startDate)
    // Конец «включительно»: событие до 00:00 следующего дня заканчивается в этот день.
    let lastDay = cal.startOfDay(for: e.endDate.addingTimeInterval(-1))
    let span = (cal.dateComponents([.day], from: firstDay, to: lastDay).day ?? 0) + 1
    if e.isAllDay {
      guard span > 1 else { return L("весь день") }
      let i = (cal.dateComponents([.day], from: firstDay, to: s).day ?? 0) + 1
      return L("весь день · %d из %d", i, span)
    }
    if span == 1 { return "\(hm.string(from: e.startDate))–\(hm.string(from: e.endDate))" }
    if s == firstDay { return "\(hm.string(from: e.startDate)) → \(dm.string(from: e.endDate).replacingOccurrences(of: ".", with: "")), \(hm.string(from: e.endDate))" }
    if s == lastDay { return L("до %@", hm.string(from: e.endDate)) }
    return L("весь день")
  }

  func dayTitle(_ d: Date) -> String {
    let f = DateFormatter(); f.locale = Lang.locale; f.dateFormat = Lang.ru ? "d MMMM, EEEE" : "EEEE, MMMM d"
    return f.string(from: d)
  }
  private(set) var dots: [Int: [Color]] = [:]
  private(set) var next: EKEvent?
  private(set) var refreshedAt = Date.distantPast
  /// Есть ли аккаунт кроме iCloud/«На Mac» (Google, Exchange/Outlook и др.).
  private(set) var hasExternal = true
  private var lastSrcLog = ""

  private var changeObs: NSObjectProtocol?
  init() { observe() }
  /// Вернулись из «Интернет-аккаунтов» с новым аккаунтом — события подтягиваются сами.
  private func observe() {
    if let o = changeObs { NotificationCenter.default.removeObserver(o) }
    changeObs = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: ek, queue: .main) { [weak self] _ in
      self?.refresh()
    }
  }

  /// Шаг баннера подключения (Figma «Календарь · подключение»): нет доступа → «Разрешить»;
  /// доступ есть, но только iCloud и нет ближайшего события → «Добавить» (Интернет-аккаунты). Иначе nil.
  enum Connect { case allow, addAccount }
  var connect: Connect? {
    if !access { return .allow }
    if !hasExternal && next == nil { return .addAccount }
    return nil
  }

  /// «Разрешить»: системный запрос; если доступ уже запрещён — открываем Конфиденциальность → Календари.
  func allow() {
    if denied {
      NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!)
      return
    }
    ek.requestFullAccessToEvents { ok, _ in
      DispatchQueue.main.async {
        self.access = ok
        self.denied = !ok
        if ok { self.refresh() }
      }
    }
  }

  /// Пересчитать статус доступа (после возврата из Настроек).
  func recheck() {
    let st = EKEventStore.authorizationStatus(for: .event)
    access = st == .fullAccess
    denied = [.denied, .restricted].contains(st)
  }

  private var cal: Calendar { var c = Calendar(identifier: .gregorian); c.locale = Lang.locale; c.firstWeekday = 2; return c }

  var monthStart: Date {
    let c = cal
    let now = c.date(from: c.dateComponents([.year, .month], from: Date()))!
    return c.date(byAdding: .month, value: monthOffset, to: now)!
  }

  var monthTitle: String {
    let f = DateFormatter(); f.locale = Lang.locale; f.dateFormat = "LLLL"
    let y = cal.component(.year, from: monthStart) != cal.component(.year, from: Date()) ? " \(cal.component(.year, from: monthStart))" : ""
    return f.string(from: monthStart).capitalized + y
  }

  /// Дни сетки (пн…вс), с хвостами соседних месяцев.
  var grid: [Date] {
    let c = cal
    let first = monthStart
    let wd = (c.component(.weekday, from: first) + 5) % 7 // пн = 0
    let start = c.date(byAdding: .day, value: -wd, to: first)!
    let days = c.range(of: .day, in: .month, for: first)!.count
    let rows = Int(ceil(Double(wd + days) / 7))
    return (0..<(rows * 7)).map { c.date(byAdding: .day, value: $0, to: start)! }
  }
  var rows: Int { grid.count / 7 }

  func isThisMonth(_ d: Date) -> Bool { cal.isDate(d, equalTo: monthStart, toGranularity: .month) }
  func isToday(_ d: Date) -> Bool { cal.isDateInToday(d) }
  func day(_ d: Date) -> Int { cal.component(.day, from: d) }
  func key(_ d: Date) -> Int { let c = cal.dateComponents([.year, .month, .day], from: d); return c.year! * 10000 + c.month! * 100 + c.day! }

  func requestIfNeeded() {
    guard !access, !denied else { return }
    ek.requestFullAccessToEvents { ok, _ in
      DispatchQueue.main.async {
        self.access = ok
        self.denied = !ok
        if ok { self.refresh() }
      }
    }
  }

  func refresh() {
    refreshedAt = Date()
    recheck()
    guard access else { dots = [:]; next = nil; return }
    // Долгоживущий EKEventStore не всегда видит аккаунт, добавленный в «Интернет-аккаунтах» (Alex, 17.12):
    // пока ждём аккаунт — обновляем источники, а раз в 10 с пересоздаём хранилище.
    if !hasExternal {
      if Date().timeIntervalSince(storeMadeAt) > 10 { ek = EKEventStore(); storeMadeAt = Date(); observe() }
      else { ek.refreshSourcesIfNecessary() }
    }
    let srcLog = ek.sources.map { "\($0.title)[\($0.sourceType.rawValue)]:\($0.calendars(for: .event).count)" }.joined(separator: ", ")
    if srcLog != lastSrcLog { lastSrcLog = srcLog; komoriLog("календарь: источники \(srcLog)") }
    hasExternal = ek.calendars(for: .event).contains { c in
      let t = c.source.title.lowercased()
      switch c.source.sourceType {
      case .exchange: return true
      case .calDAV: return !t.contains("icloud")
      default: return false
      }
    }
    let g = grid
    guard let a = g.first, let b = cal.date(byAdding: .day, value: 1, to: g.last!) else { return }
    var d: [Int: [Color]] = [:]
    for e in ek.events(matching: ek.predicateForEvents(withStart: a, end: b, calendars: nil)) {
      let col = Color(nsColor: e.calendar.color ?? .white)
      // Многодневное — точка на каждом дне, который оно занимает.
      var day = max(cal.startOfDay(for: e.startDate), a)
      let last = min(cal.startOfDay(for: e.endDate.addingTimeInterval(-1)), g.last!)
      while day <= last {
        let k = key(day)
        if (d[k]?.count ?? 0) < 3 { d[k, default: []].append(col) }
        guard let n = cal.date(byAdding: .day, value: 1, to: day) else { break }
        day = n
      }
    }
    dots = d
    refreshReminders()
    let now = Date()
    next = ek.events(matching: ek.predicateForEvents(withStart: now.addingTimeInterval(-15 * 60), end: now.addingTimeInterval(24 * 3600), calendars: nil))
      .filter { !$0.isAllDay && $0.endDate > now }
      .sorted { $0.startDate < $1.startDate }
      .first
  }

  /// Ссылка на созвон: URL события или первая ссылка Meet/Zoom/Teams в заметках и месте.
  func joinURL(_ e: EKEvent) -> URL? {
    // Только ссылки на созвоны (Alex, 17.12): поле URL тоже проверяем — там бывает просто сайт.
    var text = [e.location, e.notes].compactMap { $0 }.joined(separator: " ")
    if let u = e.url { text = u.absoluteString + " " + text }
    let det = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
    var links = det?.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap(\.url) ?? []
    // Схемы приложений (zoommtg://, msteams:) детектор ссылок не берёт — ищем их отдельно.
    if let rx = try? NSRegularExpression(pattern: #"(zoommtg|zoomus|msteams|webex|facetime|slack|discord)://[^\s<>"]+"#) {
      links += rx.matches(in: text, range: NSRange(text.startIndex..., in: text))
        .compactMap { Range($0.range, in: text).flatMap { URL(string: String(text[$0])) } }
    }
    return links.first(where: Self.isMeeting)
  }

  static func isMeeting(_ u: URL) -> Bool {
    let scheme = u.scheme?.lowercased() ?? ""
    if ["zoommtg", "zoomus", "msteams", "webex", "facetime", "discord"].contains(scheme) { return true }
    if scheme == "slack" { return u.absoluteString.contains("huddle") }
    let host = u.host?.lowercased() ?? ""
    let path = u.path.lowercased()
    func on(_ d: String) -> Bool { host == d || host.hasSuffix("." + d) }
    if on("meet.google.com") { return true }
    if on("zoom.us") || on("zoom.com") || on("zoomgov.com") { return path.contains("/j/") || path.contains("/my/") || path.contains("/w/") || path.contains("/s/") }
    if on("teams.microsoft.com") || on("teams.live.com") { return path.contains("meet") || path.contains("l/") }
    if on("webex.com") { return true }
    if on("telemost.yandex.ru") || on("telemost.360.yandex.ru") || on("telemost.yandex.com") { return true }
    if on("whereby.com") { return true }
    if on("facetime.apple.com") { return true }
    if on("slack.com") { return path.contains("huddle") }
    if on("discord.gg") || on("discord.com") { return true }
    if on("meet.jit.si") || host.hasPrefix("jitsi.") || host.hasPrefix("meet.jit") { return true }
    if on("join.skype.com") { return true }
    return false
  }

  /// «через 40 мин», «идёт», «через 2 ч».
  func until(_ e: EKEvent) -> String {
    let m = Int((e.startDate.timeIntervalSinceNow / 60).rounded(.up))
    if m <= 0 { return L("идёт") }
    if m < 60 { return L("через %d мин", m) }
    let h = m / 60, r = m % 60
    return r == 0 ? L("через %d ч", h) : L("через %d ч %d мин", h, r)
  }

  /// Компакт: до события ≤ 15 мин — «10 мин»; началось — пропадает.
  var soon: String? {
    guard let e = next else { return nil }
    let m = Int((e.startDate.timeIntervalSinceNow / 60).rounded(.up))
    return (1...15).contains(m) ? L("%d мин", m) : nil
  }
}

struct CalendarPage: View {
  @Bindable var model: IslandModel
  private var store: CalendarStore { CalendarStore.shared }

  static let tileH: CGFloat = 36
  static let gap: CGFloat = 4

  static func height(rows: Int, card: Bool, banner: Bool = false, list: Int = 0) -> CGFloat {
    32 + T.tabBarH + 4 + 20 + CGFloat(rows) * tileH + CGFloat(rows - 1) * gap + (card ? 8 + (banner ? ConnectBanner.h : DayList.height(list)) : 0) + T.pad
  }

  var body: some View {
    let st = store
    VStack(spacing: 0) {
      HStack(spacing: 2) {
        Spacer()
        HeadButton(icon: "alt-arrow-left-linear", tip: L("Назад")) { shift(-1) }
        HeadButton(icon: "alt-arrow-right-linear", tip: L("Вперёд")) { shift(1) }
      }
      .padding(.trailing, T.pad)
      .padding(.top, 4)
      .frame(height: 32, alignment: .top)
      Color.clear.frame(height: T.tabBarH)

      if !st.access {
        // Без доступа — сетка всё равно видна, а вместо события — просьба открыть доступ.
        EmptyView()
      }
      Weekdays().padding(.horizontal, T.pad).padding(.top, 4)
      Grid(model: model).padding(.horizontal, T.pad)
      if model.s.calCard {
        Group {
          if let step = st.connect {
            ConnectBanner(step: step, model: model).transition(.opacity)
          } else {
            DayList(model: model).transition(.opacity)
          }
        }
        .padding(.horizontal, T.pad).padding(.top, 8)
      }
      Spacer(minLength: 0)
    }
    .foregroundStyle(.white)
    .frame(width: T.expandedWidth, height: Self.height(rows: model.s.calRows, card: model.s.calCard), alignment: .top)
    .onAppear { st.requestIfNeeded(); st.requestRemindersIfNeeded(); st.refresh(); model.syncCalendar() }
  }

  private func shift(_ d: Int) {
    withAnimation(T.spring(T.page)) { store.monthOffset += d; store.selected = nil }
    model.syncCalendar()
    store.refresh()
    model.syncCalendar()
  }
}

private struct Weekdays: View {
  var body: some View {
    HStack(spacing: CalendarPage.gap) {
      ForEach([L("пн"), L("вт"), L("ср"), L("чт"), L("пт"), L("сб"), L("вс")], id: \.self) {
        Text($0).font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.45)).frame(maxWidth: .infinity)
      }
    }
    .frame(height: 20)
  }
}

private struct Grid: View {
  @Bindable var model: IslandModel
  var body: some View {
    let st = CalendarStore.shared
    let days = st.grid
    VStack(spacing: CalendarPage.gap) {
      ForEach(0..<(days.count / 7), id: \.self) { r in
        HStack(spacing: CalendarPage.gap) {
          ForEach(0..<7, id: \.self) { c in
            DayTile(date: days[r * 7 + c]) { d in
              withAnimation(T.spring(T.press)) {
                // Повторное нажатие или «сегодня» — снова ближайшее событие.
                st.selected = (st.isToday(d) || st.selected.map { st.key($0) == st.key(d) } == true) ? nil : d
              }
              model.syncCalendar()
            }
          }
        }
      }
    }
    .id(st.monthOffset)
    .transition(.opacity)
  }
}

private struct DayTile: View {
  let date: Date
  let pick: (Date) -> Void
  @State private var hover = false
  var body: some View {
    let st = CalendarStore.shared
    let mine = st.isThisMonth(date)
    let today = st.isToday(date)
    // Выбранный день — белая плитка с чёрной цифрой, как выбранный вариант в листе сна.
    let sel = st.selected.map { st.key($0) == st.key(date) } ?? false
    let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
    VStack(spacing: 3) {
      Text("\(st.day(date))")
        .font(.system(size: 13, weight: .medium).monospacedDigit())
        .foregroundStyle(sel ? Color.black : Color.white.opacity(mine ? 1 : 0.3))
      HStack(spacing: 2) {
        ForEach(Array((mine ? st.dayDots(date) : []).enumerated()), id: \.offset) { _, c in
          Circle().fill(sel ? .black : today ? .white : c).frame(width: 4, height: 4)
        }
      }
      .frame(height: 4)
    }
    .padding(.top, 3)
    .frame(maxWidth: .infinity, minHeight: CalendarPage.tileH, maxHeight: CalendarPage.tileH)
    .background(shape.fill(Color.white.opacity(sel ? 1 : today ? 0.16 : mine ? (hover ? 0.12 : 0.07) : 0)))
    // Сегодня — обводка белым (оранжевого в календаре нет).
    .overlay(shape.strokeBorder(Color.white.opacity(today ? 0.9 : 0), lineWidth: 1.5))
    .contentShape(shape)
    .onTapGesture { if mine { pick(date) } }
    .onHover { h in if mine { withAnimation(.easeOut(duration: 0.12)) { hover = h } } }
  }
}

/// Баннер подключения календаря (Figma 172:24617): white 6%, 356×55, низ r20. Слева логотипы-плитки 28 (белые, r7,
/// чёрная обводка 2, внахлёст 5), текст 13/11, справа белая кнопка 28 r8.
struct ConnectBanner: View {
  static let h: CGFloat = 55
  let step: CalendarStore.Connect
  @Bindable var model: IslandModel
  @State private var hover = false
  var body: some View {
    let allow = step == .allow
    HStack(spacing: 10) {
      HStack(spacing: -5) {
        ForEach(allow ? ["icloud", "gcal", "outlook"] : ["gcal", "outlook"], id: \.self) { n in
          Image(nsImage: SolarCache.image("logo-" + n))
            .renderingMode(.original).resizable().interpolation(.high)
            .scaledToFit()
            .frame(width: 17, height: 17)
            .frame(width: 28, height: 28)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(.white))
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(.black).padding(-2))
        }
      }
      VStack(alignment: .leading, spacing: 2) {
        Text(allow ? L("Покажи свои встречи") : L("Добавь аккаунт")).font(.system(size: 13, weight: .semibold))
        Text(allow ? "iCloud, Google, Outlook" : L("Google или Outlook")).font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.45))
      }
      .lineLimit(1)
      Spacer(minLength: 0)
      Button {
        if allow {
          CalendarStore.shared.allow()
        } else {
          NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Internet-Accounts-Settings.extension")!)
        }
      } label: {
        Text(allow ? L("Разрешить") : L("Добавить"))
          .font(.system(size: 12, weight: .semibold))
          .foregroundStyle(.black)
          .padding(.horizontal, 12)
          .frame(height: 28)
          .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white))
          .brightness(hover ? -0.06 : 0)
          .contentShape(Rectangle())
      }
      .buttonStyle(PressStyle(scale: 0.94))
      .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
    }
    .padding(.horizontal, 12)
    .frame(height: Self.h)
    .background(UnevenRoundedRectangle(topLeadingRadius: 12, bottomLeadingRadius: T.rInner, bottomTrailingRadius: T.rInner, topTrailingRadius: 12, style: .continuous).fill(Color.white.opacity(0.06)))
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
      CalendarStore.shared.refresh(); model.syncCalendar()
    }
  }
}

/// Список событий выбранного дня (Figma 173:25224, E1): строки 36 (r12, зазор 2), видно до трёх, остальное листается.
/// Ближайшее — светлее (10%), с «через N мин» и белой «Войти»; прошедшие приглушены; список открывается на ближайшем.
struct DayList: View {
  @Bindable var model: IslandModel
  static let rowH: CGFloat = 48
  static func height(_ n: Int) -> CGFloat {
    let k = CGFloat(min(max(n, 1), 3))
    return k * rowH + (k - 1) * 2
  }

  var body: some View {
    let st = CalendarStore.shared
    let day = st.selected ?? Date()
    let evs = st.events(on: day)
    let rems = st.reminders(on: day)
    let total = evs.count + rems.count
    let now = Date()
    let today = st.isToday(day)
    let nearest = today ? evs.first { !$0.isAllDay && $0.endDate > now } : nil
    Group {
      if total == 0 {
        HStack(spacing: 8) {
          Text(today ? L("Сегодня больше ничего") : L("Нет событий")).foregroundStyle(.white.opacity(0.45))
          if !today { Text(st.dayTitle(day)).foregroundStyle(.white.opacity(0.3)) }
          Spacer(minLength: 0)
        }
        .font(.system(size: 13, weight: .medium))
        .padding(.horizontal, 12)
        .frame(height: Self.rowH)
        .background(rowShape(last: true).fill(Color.white.opacity(0.06)))
      } else {
        ScrollViewReader { proxy in
          ScrollView(.vertical) {
            VStack(spacing: 2) {
              ForEach(Array(evs.enumerated()), id: \.element.eventIdentifier) { i, e in
                row(e, day: day, near: e.eventIdentifier == nearest?.eventIdentifier,
                    past: today && !e.isAllDay && e.endDate <= now, last: i == total - 1)
                  .id(e.eventIdentifier)
              }
              // Напоминания — под событиями дня, с кружком-галочкой.
              ForEach(Array(rems.enumerated()), id: \.element.calendarItemIdentifier) { i, r in
                ReminderRow(r: r, last: evs.count + i == total - 1, shape: rowShape(last: evs.count + i == total - 1))
                  .id(r.calendarItemIdentifier)
              }
            }
          }
          .scrollIndicators(total > 3 ? .automatic : .never)
          .frame(height: Self.height(total))
          .onAppear { if let n = nearest { proxy.scrollTo(n.eventIdentifier, anchor: .top) } }
          .onChange(of: st.selected) { _, _ in
            if let n = nearest { proxy.scrollTo(n.eventIdentifier, anchor: .top) } else if let f = evs.first { proxy.scrollTo(f.eventIdentifier, anchor: .top) }
          }
        }
      }
    }
  }

  private func rowShape(last: Bool) -> UnevenRoundedRectangle {
    UnevenRoundedRectangle(topLeadingRadius: 12, bottomLeadingRadius: last ? T.rInner : 12, bottomTrailingRadius: last ? T.rInner : 12, topTrailingRadius: 12, style: .continuous)
  }

  /// col — ширина колонки времени: одна на весь список, чтобы названия стояли ровно; время не обрезается никогда.
  /// Строка в две строки, как в Notion Calendar (Alex, 17.12): сверху название, снизу серым время
  /// («15:00–15:30» / «весь день»), у ближайшего — «через 40 мин · 15:00–15:30» и «Войти» справа.
  private func row(_ e: EKEvent, day: Date, near: Bool, past: Bool, last: Bool) -> some View {
    let st = CalendarStore.shared
    let f = DateFormatter(); f.dateFormat = "HH:mm"
    let time = st.timeLabel(e, on: day)
    let join = near ? st.joinURL(e) : nil
    return HStack(spacing: 10) {
      RoundedRectangle(cornerRadius: 1.5).fill(Color(nsColor: e.calendar.color ?? .white)).frame(width: 3, height: 28)
      VStack(alignment: .leading, spacing: 2) {
        Text(e.title ?? L("Событие"))
          .font(.system(size: 13, weight: .medium))
          .lineLimit(1)
        Text(near ? "\(st.until(e)) · \(time)" : time)
          .font(.system(size: 12, weight: .medium).monospacedDigit())
          .foregroundStyle(.white.opacity(0.5))
          .lineLimit(1)
      }
      Spacer(minLength: 0)
      if let join { JoinButton(url: join) }
    }
    .padding(.leading, 10)
    .padding(.trailing, join != nil ? 12 : 10)
    .frame(height: Self.rowH)
    .background(rowShape(last: last).fill(Color.white.opacity(near ? 0.1 : 0.06)))
    .opacity(past ? 0.4 : 1)
  }
}

/// Строка напоминания: кружок слева (клик — выполнено), название, срок серым. Выполненное приглушено и зачёркнуто.
private struct ReminderRow: View {
  let r: EKReminder
  let last: Bool
  let shape: UnevenRoundedRectangle
  @State private var hover = false
  @State private var done: Bool?

  var body: some View {
    let st = CalendarStore.shared
    let isDone = done ?? r.isCompleted
    let late = st.reminderTime(r) == L("просрочено")
    HStack(spacing: 10) {
      Button {
        withAnimation(T.spring(T.press)) { done = !isDone }
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        // Даём галочке проиграться, потом сохраняем.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { st.toggle(r); done = nil }
      } label: {
        ZStack {
          Circle().strokeBorder(Color(nsColor: r.calendar.color ?? .white), lineWidth: 1.5)
            .opacity(isDone ? 0 : 1)
          Solar("check-circle-bold", size: 18, color: Color(nsColor: r.calendar.color ?? .white))
            .scaleEffect(isDone ? 1 : 0.4)
            .opacity(isDone ? 1 : 0)
        }
        .frame(width: 18, height: 18)
        .frame(width: 22, height: 28)
        .contentShape(Rectangle())
      }
      .buttonStyle(PressStyle(scale: 0.85))
      .islandTip(isDone ? L("Вернуть") : L("Выполнено"))
      VStack(alignment: .leading, spacing: 2) {
        Text(r.title ?? L("Напоминание"))
          .font(.system(size: 13, weight: .medium))
          .strikethrough(isDone, color: .white.opacity(0.5))
          .lineLimit(1)
        Text(st.reminderTime(r))
          .font(.system(size: 12, weight: .medium).monospacedDigit())
          .foregroundStyle(late && !isDone ? LimitsStore.red : .white.opacity(0.5))
          .lineLimit(1)
      }
      Spacer(minLength: 0)
    }
    .padding(.leading, 6)
    .padding(.trailing, 10)
    .frame(height: DayList.rowH)
    .background(shape.fill(Color.white.opacity(0.06)))
    .opacity(isDone ? 0.45 : 1)
  }
}

private struct JoinButton: View {
  let url: URL
  @State private var hover = false
  var body: some View {
    Button { NSWorkspace.shared.open(url) } label: {
      Text(L("Войти")).font(.system(size: 12, weight: .semibold)).foregroundStyle(.black)
        .padding(.horizontal, 10).frame(height: 24)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white))
        .brightness(hover ? -0.06 : 0)
    }
    .buttonStyle(PressStyle(scale: 0.94))
    .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
  }
}

private struct EventCard: View {
  @State private var hover = false
  var body: some View {
    let st = CalendarStore.shared
    HStack(spacing: 10) {
      if let d = st.selected {
        let evs = st.events(on: d)
        if let e = evs.first {
          Capsule().fill(Color(nsColor: e.calendar.color ?? .white)).frame(width: 3, height: 28)
          VStack(alignment: .leading, spacing: 2) {
            Text(e.title ?? L("Событие")).font(.system(size: 14, weight: .medium)).lineLimit(1)
            Text([e.isAllDay ? L("весь день") : time(e), st.dayTitle(d)].joined(separator: " · "))
              .font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.45)).lineLimit(1)
          }
          Spacer(minLength: 0)
          if evs.count > 1 {
            Text(L("ещё %d", evs.count - 1)).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.55))
          }
        } else {
          Text(L("Нет событий")).font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.45))
          Text(st.dayTitle(d)).font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.3))
          Spacer(minLength: 0)
        }
      } else if let e = st.next {
        Capsule().fill(Color(nsColor: e.calendar.color ?? .white)).frame(width: 3, height: 28)
        VStack(alignment: .leading, spacing: 2) {
          Text(e.title ?? L("Событие")).font(.system(size: 14, weight: .medium)).lineLimit(1)
          Text("\(time(e)) · \(st.until(e))").font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.45)).lineLimit(1)
        }
        Spacer(minLength: 0)
        if let u = st.joinURL(e) {
          Button { NSWorkspace.shared.open(u) } label: {
            Text(L("Войти")).font(.system(size: 13, weight: .semibold))
              .padding(.horizontal, 12).frame(height: 28)
              .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.white.opacity(hover ? 0.2 : 0.14).shadow(.inner(color: .white.opacity(0.1), radius: 0, x: 0, y: 1))))
          }
          .buttonStyle(PressStyle(scale: 0.94))
          .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
        }
      } else if !st.access {
        Solar("calendar-linear", size: 18).opacity(0.5)
        Text(st.denied ? L("Нет доступа к календарю") : L("Разреши доступ к календарю")).font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.6))
        Spacer(minLength: 0)
        if st.denied {
          Button { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!) } label: {
            Text(L("Открыть")).font(.system(size: 13, weight: .semibold)).padding(.horizontal, 12).frame(height: 28)
              .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.14)))
          }
          .buttonStyle(PressStyle(scale: 0.94))
        }
      } else {
        Text(L("Сегодня больше ничего")).font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.45))
        Spacer(minLength: 0)
      }
    }
    .padding(.horizontal, 12)
    .frame(height: 52)
    .background(UnevenRoundedRectangle(topLeadingRadius: 12, bottomLeadingRadius: T.rInner, bottomTrailingRadius: T.rInner, topTrailingRadius: 12, style: .continuous).fill(Color.white.opacity(0.07)))
  }

  private func time(_ e: EKEvent) -> String {
    let f = DateFormatter(); f.dateFormat = "HH:mm"
    return "\(f.string(from: e.startDate))–\(f.string(from: e.endDate))"
  }
}

/// Компакт календаря: слева иконка calendar-bold белая, справа «10 мин» белым.
struct CalendarCompactView: View {
  let text: String
  let width: CGFloat
  var body: some View {
    HStack(spacing: 0) {
      Solar("calendar-bold", size: 18)
        .frame(width: T.compactSlot, height: T.compactSlot)
      Spacer(minLength: 0)
      Text(text)
        .font(.system(size: 13, weight: .semibold).monospacedDigit())
        .foregroundStyle(.white)
        .padding(.horizontal, 3)
    }
    .padding(.horizontal, T.compactInset)
    .frame(width: width, height: T.notch.height)
  }
}
