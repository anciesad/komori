import SwiftUI
import AppKit
import EventKit

// MARK: - Sleep timer: pause and Mac sleep

/// The sleep timer fired (player or a Sleep timer): pause, then after 2 s Mac sleep (Alex, Dec 17).
/// `pmset sleepnow` works without admin rights; the pause before it gives the player time to stop.
enum SleepAction {
  static var dryRun = false
  /// Falling asleep is quiet (Alex, Dec 17): no timer sound, the volume fades smoothly to zero over 3 s, pause,
  /// the volume returns to what it was (already paused, so nothing is heard), and after 2 s the Mac sleeps.
  static func fire(_ from: String) {
    let out = AudioOutputs.shared
    let start = out.volume
    let steps = 30, fade = 3.0
    let playing = NowPlaying.shared.playing && start > 0
    komoriLog("sleep timer (\(from)): fade \(playing ? "3 s" : "—"), pause, Mac sleep in 2 s\(dryRun ? " [dry run, no sleep]" : "")")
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
      if Prefs.shared.sleepMac { sleepMac() } else { komoriLog("sleep timer: Mac sleep is off in Settings") }
    }
  }

  private static func sleepMac() {
    let dry = dryRun
    dryRun = false // the check is one-shot only
    DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
      guard !dry else { return }
      let p = Process()
      p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
      p.arguments = ["sleepnow"]
      p.terminationHandler = { pr in
        komoriLog("pmset sleepnow: code \(pr.terminationStatus)")
        // Fallback if pmset refused: System Events "sleep".
        if pr.terminationStatus != 0 {
          DispatchQueue.main.async {
            var err: NSDictionary?
            NSAppleScript(source: "tell application \"System Events\" to sleep")?.executeAndReturnError(&err)
            komoriLog("System Events sleep: \(err == nil ? "ok" : "\(err!)")")
          }
        }
      }
      do { try p.run() } catch { komoriLog("Mac sleep failed: \(error.localizedDescription)") }
    }
  }
}

// MARK: - Timer (Figma, flow 5, Dec 17)

/// What the timer shows the island. It's part of IslandState, so simple values only.
struct TimerPhase: Equatable {
  enum State: Equatable { case running, paused, done }
  var state: State
  /// Compact view right-ear text: "13:12", "Done".
  var compact: String?
  /// Elapsed fraction 0…1 (the ring in the compact view and the panel outline).
  var progress: Double
}

let timerOrange = DS.Palette.orange // orange is for the timer only

@Observable
final class TimerStore {
  static let shared = TimerStore()

  private(set) var total: TimeInterval = 0
  private(set) var end: Date?
  private(set) var pausedLeft: TimeInterval?
  private(set) var label = ""
  /// Label under the time: "5 min" grows with "+1 min"; "Focus" after adding becomes "Focus · 26 min".
  var caption: String {
    let m = Int((total / 60).rounded())
    if label == "Фокус" || label == L("Фокус") { return m == 25 ? L("Фокус") : L("Фокус · %d мин", m) }
    if sleep { return L("Сон · %d мин", m) }
    return L("%d мин", m)
  }
  private(set) var doneAt: Date?
  /// "Custom": a minute picker instead of presets (old variant, not shown).
  var editing = false
  var customMin = 10
  /// Half dial on the empty page: the selected minutes 1…60 (Figma 172:22302).
  var dialMin = Prefs.shared.timerMinutes
  /// The knob is dragged along the outline: while dragging, the gesture also works over the middle of the panel.
  var dialDragging = false
  /// "Sleep timer": when the timer reaches zero, pause the music (Alex, Dec 17).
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
    komoriLog("timer: \(minutes) min \"\(label)\"")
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

  /// Cancel stops the timer (and the player's sleep timer, which is the same one), but doesn't touch the Sleep switch:
  /// otherwise after × and a new ▶ Sleep silently turned off and the Mac didn't sleep (Alex, Dec 17).
  func cancel() {
    end = nil; pausedLeft = nil; doneAt = nil
  }

  func addMinute() {
    if let e = end { end = e.addingTimeInterval(60) } else if let p = pausedLeft { pausedLeft = p + 60 }
    total += 60
  }

  /// Every tick: the timer reached zero: sound and "Done" for 10 s.
  func tick() {
    if let e = end, e.timeIntervalSinceNow <= 0 {
      end = nil
      // The Mac was asleep when it ran out: opening the lid must not pause the music and send it back to sleep.
      if sleep, e.timeIntervalSinceNow < -60 {
        komoriLog("timer: a sleep timer ran out while the Mac slept, skipped")
        return
      }
      doneAt = Date()
      // A Sleep timer has no sound: a quiet fade and sleep (Alex, Dec 17).
      if !sleep, !Prefs.shared.timerSound.isEmpty { NSSound(named: Prefs.shared.timerSound)?.play() }
      komoriLog("timer: done")
      if sleep { SleepAction.fire("timer") }
    }
    if let d = doneAt, Date().timeIntervalSince(d) > 10 { doneAt = nil }
  }

  var phase: TimerPhase? {
    if doneAt != nil { return TimerPhase(state: .done, compact: L("Готово"), progress: 1) }
    guard active else { return nil }
    let l = left()
    let p = total > 0 ? 1 - l / total : 0
    // Progress in steps of 1/400, so the island state doesn't change every frame.
    return TimerPhase(state: paused ? .paused : .running, compact: Self.fmt(l), progress: (p * 400).rounded() / 400)
  }

  static func fmt(_ t: TimeInterval) -> String {
    let s = Int(t.rounded(.up))
    return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
  }

  var endTime: String {
    let f = DateFormatter(); f.dateFormat = Lang.hm
    return f.string(from: end ?? Date().addingTimeInterval(left()))
  }
}

/// Progress outline (Figma 172:11965, Dec 17): an r32 rectangle inside the panel with a gap at the top under the camera zone:
/// the line starts to the right of the gap and runs clockwise to the gap's left edge.
struct ContourShape: Shape {
  /// Concentric with the island: 32 − 12 (margin) − 2 (line centre) = 18 (Alex, Dec 17).
  var r: CGFloat = 18
  var inset: CGFloat = 2
  /// Half-width of the gap at the top (camera zone 185 → 92.5).
  var gapHalf: CGFloat = T.notch.width / 2
  func path(in full: CGRect) -> Path {
    let rect = full.insetBy(dx: inset, dy: inset)
    // Superellipse: the tangent starts at 1.28·r from the corner, curves as in continuous corners.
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

/// Cancel cross (Figma: 12×12, line 3, round caps).
struct CrossMark: Shape {
  func path(in r: CGRect) -> Path {
    var p = Path()
    p.move(to: CGPoint(x: r.minX, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
    p.move(to: CGPoint(x: r.maxX, y: r.minY)); p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
    return p
  }
}

/// Header right-ear button: 26×24, icon 16, 7% plate on hover.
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
    .onHover { h in withAnimation(DS.Motion.hover) { hover = h } }
    .islandTip(tip)
  }
}

/// "+1 min" in the right ear: a labelled button instead of a bare plus (Alex, Dec 17). 24 high, text 12 Semibold.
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
    .onHover { h in withAnimation(DS.Motion.hover) { hover = h } }
  }
}

struct TimerPage: View {
  @Bindable var model: IslandModel
  private var store: TimerStore { TimerStore.shared }

  static func height(_ t: TimerPhase?) -> CGFloat {
    // An empty and a running timer share one 132 panel (Figma "Timer · not running · compact", 184 in total):
    // after Start the height doesn't change and the button stays under the pointer.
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

/// "Sleep timer" on the timer page: when on, music pauses at the end of the timer.
/// Its place in the header is temporary: Figma is still working out the exact layout.
struct SleepToggle: View {
  @State private var hover = false
  var body: some View {
    let st = TimerStore.shared
    Button { withAnimation(T.spring(T.press)) { st.sleep.toggle() } } label: {
      HStack(spacing: 4) {
        Solar(st.sleep ? "moon-sleep-bold" : "moon-sleep-linear", size: 14)
        Text(L("Сон")).font(DS.Typo.labelStrong)
      }
      .foregroundStyle(.white)
      .opacity(st.sleep || hover ? 1 : 0.6)
      .padding(.horizontal, 8)
      .frame(height: 24)
      .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.white.opacity(st.sleep ? 0.14 : hover ? 0.07 : 0)))
      .contentShape(Rectangle())
    }
    .buttonStyle(PressStyle(scale: 0.9))
    .onHover { h in withAnimation(DS.Motion.hover) { hover = h } }
    .islandTip(st.sleep ? L("Таймер сна включён: в конце пауза музыки") : L("Таймер сна: поставить музыку на паузу в конце"))
  }
}

/// Empty timer: half dial, presets, Start.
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

/// Empty timer, compact (Figma 172:24107, option B): the duration is dragged with a knob along the panel outline,
/// the same line that later shrinks as progress. 0 is the right edge of the camera gap, 60 the left, clockwise.
/// Ticks every 5 min (no labels), the knob snaps to them. ▶ sits where pause will be after starting, Sleep where × will be.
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
        // Ticks: 5…55 min, longer and brighter at 15/30/45.
        Path { p in
          for m in stride(from: 5, through: 55, by: 5) where m % 15 != 0 { Self.tick(&p, shape, rect, CGFloat(m) / 60, 3) }
        }.stroke(Color.white.opacity(0.22), style: StrokeStyle(lineWidth: 1, lineCap: .round))
        Path { p in
          for m in [15, 30, 45] { Self.tick(&p, shape, rect, CGFloat(m) / 60, 6) }
        }.stroke(Color.white.opacity(0.55), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
        // A 16 knob with a black 2 outline, over the outline, not clipped (the panel has 12 margins around it).
        Circle().fill(.white)
          .overlay(Circle().stroke(.black, lineWidth: 2))
          .frame(width: 16, height: 16)
          .position(Self.point(shape, rect, f))
          .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
          .allowsHitTesting(false)
        // The knob is dragged within a ±20 pt band around the outline (Alex, Dec 17): the gesture is on a separate layer under the buttons,
        // otherwise it intercepted taps on ▶ and Sleep.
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
    .animation(DS.Motion.roll, value: st.dialMin)
  }

  private var content: some View {
    let st = TimerStore.shared
    let end: String = {
      let d = DateFormatter(); d.dateFormat = Lang.hm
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
          Text(end).font(.system(size: 13, weight: .semibold).monospacedDigit()).foregroundStyle(DS.Ink.tertiary)
        }
        Text(String(format: "%d:00", st.dialMin))
          .font(.system(size: 40, weight: .bold).monospacedDigit())
          .kerning(-0.5)
          .contentTransition(.numericText())
        Text(st.sleep ? L("Mac уснёт в %@", end) : L("закончится в %@", end))
          .font(DS.Typo.body).foregroundStyle(DS.Ink.tertiary)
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
    if abs(raw - snap) < 1.2 { m = Int(snap) } // snapping to ticks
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

  /// A tick pointing into the panel: from 5 to 5 + len pt from the outline's centre line.
  static func tick(_ p: inout Path, _ shape: ContourShape, _ rect: CGRect, _ f: CGFloat, _ len: CGFloat) {
    let a = point(shape, rect, f - 0.003), b = point(shape, rect, f + 0.003), c = point(shape, rect, f)
    var tx = b.x - a.x, ty = b.y - a.y
    let l = max(0.001, (tx * tx + ty * ty).squareRoot()); tx /= l; ty /= l
    let nx = -ty, ny = tx // clockwise in screen coordinates: the normal points inwards
    p.move(to: CGPoint(x: c.x + nx * 5, y: c.y + ny * 5))
    p.addLine(to: CGPoint(x: c.x + nx * (5 + len), y: c.y + ny * (5 + len)))
  }
}

/// White ▶ 56, where pause will be.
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
    .onHover { h in withAnimation(DS.Motion.hover) { hover = h } }
    .islandTip(L("Старт"))
  }
}

/// Sleep 56 where × will be. Off: outlined moon at 50%; on: a full orange moon (Alex, Dec 17).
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
    .onHover { h in withAnimation(DS.Motion.hover) { hover = h } }
    .islandTip(st.sleep ? L("Сон включён: в конце пауза и сон Mac") : L("Сон: в конце пауза и сон Mac"))
  }
}

/// Half dial for picking a duration of 0…60 min (Figma 172:22302): arc r160, orange progress from the left edge to the knob,
/// ticks every 5 min (longer and labelled at 15/30/45), a white 22 knob. Dragged with the mouse in one-minute steps.
struct DialPicker: View {
  static let h: CGFloat = 182
  @Binding var minutes: Int
  private let R: CGFloat = 160

  var body: some View {
    GeometryReader { g in
      let c = CGPoint(x: g.size.width / 2, y: 174)
      let a = angle(minutes)
      ZStack {
        // Track and progress
        arc(from: .pi, to: 0, c).stroke(Color.white.opacity(0.12), style: StrokeStyle(lineWidth: 6, lineCap: .round))
        arc(from: .pi, to: a, c).stroke(timerOrange, style: StrokeStyle(lineWidth: 6, lineCap: .round))
        // Ticks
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
        // Knob
        Circle().fill(Color.white).frame(width: 22, height: 22)
          .shadow(color: .black.opacity(0.3), radius: 3, y: 1)
          .position(pt(a, R, c))
        // Time in the centre
        VStack(spacing: 2) {
          HStack(spacing: 4) {
            Solar("bell-bold", size: 13).opacity(0.45)
            Text(endTime).font(.system(size: 14, weight: .semibold).monospacedDigit()).foregroundStyle(DS.Ink.tertiary)
          }
          Text(String(format: "%d:00", minutes))
            .font(DS.Typo.timer)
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
    let f = DateFormatter(); f.dateFormat = Lang.hm
    return f.string(from: Date().addingTimeInterval(TimeInterval(minutes * 60)))
  }
}

private struct Tile<L: View>: View {
  var dim = false
  /// At the island's bottom corner the corner is 20 (concentric: 32 − 12).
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
    .onHover { h in withAnimation(DS.Motion.hover) { hover = h } }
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
            Text(cap).font(DS.Typo.meta).foregroundStyle(DS.Ink.tertiary)
          }
        }
      }
      Tile(dim: true, edge: .trailing, action: { TimerStore.shared.editing = true }) {
        VStack(spacing: 2) {
          Solar("add-linear", size: 20)
          Text(L("свой")).font(DS.Typo.meta).foregroundStyle(DS.Ink.tertiary)
        }
      }
    }
  }
}

/// "Custom": − minutes + and Start. The mouse wheel over the number also changes the minutes.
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
        Text(L("мин")).font(DS.Typo.meta).foregroundStyle(DS.Ink.tertiary)
      }
      .frame(maxWidth: .infinity)
      Tile(action: { st.customMin = min(180, st.customMin + (st.customMin >= 10 ? 5 : 1)) }) { Solar("add-linear", size: 18) }
        .frame(width: 56)
      Button {
        st.start(minutes: st.customMin, label: "\(st.customMin) мин"); model.syncTimer()
      } label: {
        Text(L("Старт")).font(DS.Typo.bodyStrong).foregroundStyle(.black)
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
      // No plate under the timer (Alex, Dec 17), only the progress outline.
      // Track and progress along the panel outline: 4 pt, round caps, clockwise from the top centre.
      ContourShape().stroke(Color.white.opacity(0.12), style: StrokeStyle(lineWidth: 4, lineCap: .round))
      ContourShape()
        .trim(from: 0, to: max(0.002, phase.progress))
        .stroke(timerOrange.opacity(paused ? 0.5 : 1), style: StrokeStyle(lineWidth: 4, lineCap: .round))
        .animation(DS.Motion.progress, value: phase.progress)

      HStack(spacing: 0) {
        RoundButton(icon: paused ? "play-bold" : "pause-bold", fill: .white.opacity(0.14), tint: .white, tip: paused ? L("Продолжить") : L("Пауза")) {
          paused ? st.resume() : st.pause(); model.syncTimer()
        }
        Spacer(minLength: 0)
        VStack(spacing: 2) {
          HStack(spacing: 4) {
            Solar("bell-bold", size: 13).opacity(0.45)
            Text(st.endTime).font(.system(size: 13, weight: .semibold).monospacedDigit()).foregroundStyle(DS.Ink.tertiary)
          }
          .opacity(paused ? 0.5 : 1)
          Text(phase.compact ?? "")
            .font(.system(size: 40, weight: .bold).monospacedDigit())
            .kerning(-0.5)
            .contentTransition(.numericText(countsDown: true))
            .animation(DS.Motion.state, value: phase.compact)
          Text(paused ? L("Пауза") : st.caption).font(DS.Typo.body).foregroundStyle(DS.Ink.tertiary)
        }
        Spacer(minLength: 0)
        RoundButton(icon: "cross", fill: DS.Palette.red.opacity(0.22), tint: DS.Palette.red, tip: L("Отменить")) {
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
    .onHover { h in withAnimation(DS.Motion.hover) { hover = h } }
    .islandTip(tip)
  }
}

/// Timer compact view: a progress ring on the left, the time in orange on the right.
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
        .animation(DS.Motion.state, value: text)
        .padding(.horizontal, 3)
    }
    .padding(.horizontal, T.compactInset)
    .frame(width: width, height: T.notch.height)
  }
}

// MARK: - Calendar (Figma, flow 6, Dec 17)

@Observable
final class CalendarStore {
  static let shared = CalendarStore()
  private var ek = EKEventStore()
  private var storeMadeAt = Date()
  private(set) var access: Bool = EKEventStore.authorizationStatus(for: .event) == .fullAccess
  private(set) var denied: Bool = [.denied, .restricted].contains(EKEventStore.authorizationStatus(for: .event))
  /// Month offset from the current one.
  var monthOffset = 0
  /// The selected day (nil = today): the card at the bottom shows its events.
  var selected: Date?

  // MARK: Reminders (approach seen in Boring Notch, own implementation)
  /// Reminders with a date in the visible grid, keyed by day. Overdue incomplete ones are shown under today.
  private(set) var reminders: [Int: [EKReminder]] = [:]
  private(set) var remindersAccess: Bool = EKEventStore.authorizationStatus(for: .reminder) == .fullAccess
  @ObservationIgnored private var reminderFetch: Any?

  /// Debug: three unsaved reminders for today (nothing is written to Reminders).
  func fakeReminders() {
    guard let cal0 = ek.defaultCalendarForNewReminders() else { komoriLog("reminders: no list"); return }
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

  /// Day dots: events, then incomplete reminders (list colour), up to three in total.
  func dayDots(_ d: Date) -> [Color] {
    let ev = dots[key(d)] ?? []
    let rem = reminders(on: d).filter { !$0.isCompleted }.map { Color(nsColor: $0.calendar.color ?? .white) }
    return Array((ev + rem).prefix(3))
  }

  func reminders(on d: Date) -> [EKReminder] {
    reminders[key(d)] ?? []
  }

  func refreshReminders() {
    guard remindersAccess, Prefs.shared.reminders, let a = grid.first, let b = cal.date(byAdding: .day, value: 1, to: grid.last!) else { reminders = [:]; return }
    let c = cal
    let today = c.startOfDay(for: Date())
    // Incomplete ones in the grid, plus all overdue ones and those completed today (so the checkmark doesn't vanish at once).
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
          // Overdue and incomplete go under today.
          if day < today && !r.isCompleted { day = today }
          guard day >= a || day == today else { continue }
          m[self.key(day), default: []].append(r)
        }
        for k in m.keys {
          m[k]!.sort { ($0.isCompleted ? 1 : 0, Self.dueDate($0) ?? .distantFuture) < ($1.isCompleted ? 1 : 0, Self.dueDate($1) ?? .distantFuture) }
        }
        DispatchQueue.main.async {
          let n = m.values.reduce(0) { $0 + $1.count }
          if n != self.reminders.values.reduce(0, { $0 + $1.count }) { komoriLog("reminders: \(n)") }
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

  /// Reminder time: "09:30", "all day" without an hour, "overdue" if the due date is on a past day.
  func reminderTime(_ r: EKReminder) -> String {
    guard let d = Self.dueDate(r) else { return "" }
    if !r.isCompleted, cal.startOfDay(for: d) < cal.startOfDay(for: Date()) { return L("просрочено") }
    guard r.dueDateComponents?.hour != nil else { return L("без времени") }
    let f = DateFormatter(); f.dateFormat = Lang.hm
    return f.string(from: d)
  }

  /// Checkmark: complete or undo. The list refreshes on EKEventStoreChanged.
  func toggle(_ r: EKReminder) {
    r.isCompleted.toggle()
    do { try ek.save(r, commit: true) } catch { komoriLog("reminder: not saved \(error.localizedDescription)") }
    refreshReminders()
  }

  /// How many events a day has, for the island height. The island asks on every frame (120 times a second),
  /// and each EventKit query is a synchronous call to calaccessd, so the answer is kept until the store changes.
  @ObservationIgnored private var countCache: (day: Int, at: Date, n: Int)?
  /// A one-hour event from a copied time (hints after ⌘C). False without calendar access.
  func addEvent(title: String, start: Date) -> Bool {
    guard access, let cal = ek.defaultCalendarForNewEvents else { return false }
    let e = EKEvent(eventStore: ek)
    e.title = title
    e.startDate = start
    e.endDate = start.addingTimeInterval(3600)
    e.calendar = cal
    do { try ek.save(e, span: .thisEvent); return true } catch { komoriLog("calendar: event not saved, \(error.localizedDescription)"); return false }
  }

  func eventCount(on d: Date) -> Int {
    let k = key(d)
    if let c = countCache, c.day == k, Date().timeIntervalSince(c.at) < 30 { return c.n }
    let n = events(on: d).count
    countCache = (k, Date(), n)
    return n
  }

  func events(on d: Date) -> [EKEvent] {
    guard access, let e = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: d)) else { return [] }
    let s = cal.startOfDay(for: d)
    // Things that take the whole day (all-day or the middle of a multi-day event) go first, then by time.
    return shownEvents(s, e)
      .sorted { (whole($0, s) ? 0 : 1, $0.startDate) < (whole($1, s) ? 0 : 1, $1.startDate) }
  }

  /// For the Calendar widget: everything that hasn't ended yet, from the start of today for `days` days ahead.
  /// Today's all-day events first, then by start time.
  func upcoming(days: Int = 7) -> [EKEvent] {
    recheck()
    let now = Date()
    let s = cal.startOfDay(for: now)
    guard access, let e = cal.date(byAdding: .day, value: days, to: s) else { return [] }
    return shownEvents(s, e)
      .filter { $0.endDate > now }
      .sorted { (max($0.startDate, s), $0.isAllDay ? 0 : 1) < (max($1.startDate, s), $1.isAllDay ? 0 : 1) }
  }

  private func whole(_ e: EKEvent, _ dayStart: Date) -> Bool {
    guard let end = cal.date(byAdding: .day, value: 1, to: dayStart) else { return e.isAllDay }
    return e.isAllDay || (e.startDate <= dayStart && e.endDate >= end)
  }

  /// The event's second line in the day list (Alex, Dec 17). Multi-day: on the first day "17:20 → Dec 18, 09:10",
  /// in the middle "all day", on the last day "until 09:10". A multi-day all-day event: "all day · 2 of 3".
  func timeLabel(_ e: EKEvent, on day: Date) -> String {
    let hm = DateFormatter(); hm.dateFormat = Lang.hm
    let dm = DateFormatter(); dm.locale = Lang.locale; dm.dateFormat = Lang.ru ? "d MMM" : "MMM d"
    let s = cal.startOfDay(for: day)
    let firstDay = cal.startOfDay(for: e.startDate)
    // Inclusive end: an event until 00:00 of the next day ends on this day.
    // An event with no length at midnight still belongs to its own day.
    let lastDay = max(firstDay, cal.startOfDay(for: e.endDate.addingTimeInterval(-1)))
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
  /// Whether there's an account besides iCloud/On My Mac (Google, Exchange/Outlook etc.).
  private(set) var hasExternal = true
  private var lastSrcLog = ""

  private var changeObs: NSObjectProtocol?
  private var dayObs: NSObjectProtocol?
  init() {
    observe()
    // At midnight (and after waking up on another day) "today", the month grid and its dots move on.
    dayObs = NotificationCenter.default.addObserver(forName: .NSCalendarDayChanged, object: nil, queue: .main) { [weak self] _ in
      komoriLog("calendar: new day")
      self?.refresh()
    }
  }
  /// Back from Internet Accounts with a new account: events come in by themselves.
  private func observe() {
    if let o = changeObs { NotificationCenter.default.removeObserver(o) }
    changeObs = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: ek, queue: .main) { [weak self] _ in
      self?.refresh()
    }
  }

  /// Connect banner step (Figma "Calendar · connect"): no access → "Allow";
  /// access granted but only iCloud and no upcoming event → "Add" (Internet Accounts). Otherwise nil.
  enum Connect { case allow, addAccount }
  var connect: Connect? {
    if !access { return .allow }
    if !hasExternal && next == nil { return .addAccount }
    return nil
  }

  /// "Allow": the system prompt; if access is already denied, open Privacy → Calendars.
  /// The calendar tab also wants reminders, the calendar widget doesn't.
  func allow(reminders: Bool = false) {
    if denied {
      NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!)
      return
    }
    Permissions.shared.willPrompt?()
    ek.requestFullAccessToEvents { ok, _ in
      DispatchQueue.main.async {
        self.access = ok
        self.denied = !ok
        if ok { self.refresh() }
        if ok, reminders, EKEventStore.authorizationStatus(for: .reminder) == .notDetermined { self.allowReminders() }
      }
    }
  }

  /// Reminders: the system prompt, or Privacy → Reminders once macOS no longer asks.
  func allowReminders() {
    let st = EKEventStore.authorizationStatus(for: .reminder)
    guard st != .fullAccess else { remindersAccess = true; return }
    guard st == .notDetermined else {
      NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders")!)
      return
    }
    komoriLog("reminders: requesting access")
    Permissions.shared.willPrompt?()
    ek.requestFullAccessToReminders { ok, _ in
      komoriLog("reminders: access \(ok)")
      DispatchQueue.main.async { self.remindersAccess = ok; if ok { self.refreshReminders() } }
    }
  }

  /// Recompute the access status (after returning from System Settings).
  func recheck() {
    let st = EKEventStore.authorizationStatus(for: .event)
    access = st == .fullAccess
    denied = [.denied, .restricted].contains(st)
    let rem = EKEventStore.authorizationStatus(for: .reminder) == .fullAccess
    if rem != remindersAccess { remindersAccess = rem; if rem { refreshReminders() } }
  }

  private var cal: Calendar {
    var c = Calendar(identifier: .gregorian); c.locale = Lang.locale
    let w = Prefs.shared.weekStart
    c.firstWeekday = w == 0 ? Calendar.current.firstWeekday : w
    return c
  }
  var firstWeekday: Int { cal.firstWeekday }

  /// Event calendars for Settings: every one, with its colour.
  func eventCalendars() -> [EKCalendar] {
    guard access else { return [] }
    return ek.calendars(for: .event).sorted { ($0.source.title, $0.title) < ($1.source.title, $1.title) }
  }

  /// Events from the calendars shown in Settings. All hidden: none (EventKit reads an empty list as "all").
  private func shownEvents(_ s: Date, _ e: Date) -> [EKEvent] {
    let hidden = Prefs.shared.calendarsHidden
    let cals: [EKCalendar]? = hidden.isEmpty ? nil : ek.calendars(for: .event).filter { !hidden.contains($0.calendarIdentifier) }
    if cals?.isEmpty == true { return [] }
    return ek.events(matching: ek.predicateForEvents(withStart: s, end: e, calendars: cals))
  }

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

  /// Grid days (from the first weekday in Settings), with the tails of the neighbouring months.
  var grid: [Date] {
    let c = cal
    let first = monthStart
    let wd = (c.component(.weekday, from: first) - c.firstWeekday + 7) % 7 // first column = 0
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

  func refresh() {
    refreshedAt = Date()
    countCache = nil
    recheck()
    guard access else { dots = [:]; next = nil; return }
    // A long-lived EKEventStore doesn't always see an account added in Internet Accounts (Alex, Dec 17):
    // while waiting for the account, refresh the sources, and recreate the store every 10 s.
    if !hasExternal {
      if Date().timeIntervalSince(storeMadeAt) > 10 { ek = EKEventStore(); storeMadeAt = Date(); observe() }
      else { ek.refreshSourcesIfNecessary() }
    }
    let srcLog = ek.sources.map { "\($0.title)[\($0.sourceType.rawValue)]:\($0.calendars(for: .event).count)" }.joined(separator: ", ")
    if srcLog != lastSrcLog { lastSrcLog = srcLog; komoriLog("calendar: sources \(srcLog)") }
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
    for e in shownEvents(a, b) {
      let col = Color(nsColor: e.calendar.color ?? .white)
      // Multi-day events: a dot on every day they span.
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
    next = shownEvents(now.addingTimeInterval(-15 * 60), now.addingTimeInterval(24 * 3600))
      .filter { !$0.isAllDay && $0.endDate > now }
      .sorted { $0.startDate < $1.startDate }
      .first
  }

  /// Call link: the event URL or the first Meet/Zoom/Teams link in the notes and location.
  func joinURL(_ e: EKEvent) -> URL? {
    // Call links only (Alex, Dec 17): the URL field is checked too, since it sometimes holds just a website.
    var text = [e.location, e.notes].compactMap { $0 }.joined(separator: " ")
    if let u = e.url { text = u.absoluteString + " " + text }
    let det = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
    var links = det?.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap(\.url) ?? []
    // The link detector doesn't pick up app schemes (zoommtg://, msteams:), so they're searched separately.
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

  /// "in 40 min", "now", "in 2 h".
  func until(_ e: EKEvent) -> String {
    let m = Int((e.startDate.timeIntervalSinceNow / 60).rounded(.up))
    if m <= 0 { return L("идёт") }
    if m < 60 { return L("через %d мин", m) }
    let h = m / 60, r = m % 60
    return r == 0 ? L("через %d ч", h) : L("через %d ч %d мин", h, r)
  }

  /// Compact view: ≤ 15 min to the event shows "10 min"; once it starts, it disappears.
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
        // Without access the grid is still visible, and a request to grant access replaces the event.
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
    // Opening the tab doesn't ask for anything: the connect banner and the reminders button do (Alex, 20.12).
    .onAppear { st.recheck(); st.refresh(); model.syncCalendar() }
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
      // Sunday-first order, rotated to the first weekday from Settings.
      let names = [L("вс"), L("пн"), L("вт"), L("ср"), L("чт"), L("пт"), L("сб")]
      let f = CalendarStore.shared.firstWeekday - 1
      ForEach(Array(names[f...] + names[..<f]), id: \.self) {
        Text($0).font(DS.Typo.meta).foregroundStyle(DS.Ink.tertiary).frame(maxWidth: .infinity)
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
                // A second tap or "today" goes back to the next event.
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
    // The selected day is a white tile with a black number, like the selected option in the sleep sheet.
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
    // Today has a white outline (the calendar has no orange).
    .overlay(shape.strokeBorder(Color.white.opacity(today ? 0.9 : 0), lineWidth: 1.5))
    .contentShape(shape)
    .onTapGesture { if mine { pick(date) } }
    .onHover { h in if mine { withAnimation(DS.Motion.fadeOut) { hover = h } } }
  }
}

/// Calendar connect banner (Figma 172:24617): white 6%, 356×55, bottom r20. Logo tiles 28 on the left (white, r7,
/// black 2 outline, overlapping by 5), text 13/11, a white 28 r8 button on the right.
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
        Text(allow ? L("Твои встречи") : L("Добавь аккаунт")).font(DS.Typo.bodyStrong)
        Text(allow ? "iCloud, Google, Outlook" : L("Google или Outlook")).font(DS.Typo.meta).foregroundStyle(DS.Ink.tertiary)
      }
      .lineLimit(1)
      Spacer(minLength: 0)
      Button {
        if allow {
          CalendarStore.shared.allow(reminders: true)
        } else {
          NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Internet-Accounts-Settings.extension")!)
        }
      } label: {
        Text(allow ? L("Разрешить") : L("Добавить"))
          .font(DS.Typo.labelStrong)
          .foregroundStyle(.black)
          .padding(.horizontal, 12)
          .frame(height: 28)
          .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white))
          .brightness(hover ? -0.06 : 0)
          .contentShape(Rectangle())
      }
      .buttonStyle(PressStyle(scale: 0.94))
      .onHover { h in withAnimation(DS.Motion.hover) { hover = h } }
    }
    .padding(.horizontal, 12)
    .frame(height: Self.h)
    .background(UnevenRoundedRectangle(topLeadingRadius: 12, bottomLeadingRadius: T.rInner, bottomTrailingRadius: T.rInner, topTrailingRadius: 12, style: .continuous).fill(DS.Fill.card))
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
      CalendarStore.shared.refresh(); model.syncCalendar()
    }
  }
}

/// Event list for the selected day (Figma 173:25224, E1): rows of 36 (r12, gap 2), up to three visible, the rest scrolls.
/// The next one is lighter (10%), with "in N min" and a white "Join"; past ones are dimmed; the list opens at the next event.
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
          Text(today ? L("Сегодня больше ничего") : L("Нет событий")).foregroundStyle(DS.Ink.tertiary)
          if !today { Text(st.dayTitle(day)).foregroundStyle(.white.opacity(0.3)) }
          Spacer(minLength: 0)
          // Reminders are a separate macOS permission: offer them here, where they would be listed.
          if st.access, !st.remindersAccess, Prefs.shared.reminders {
            Button { model.holdOpen(); st.allowReminders() } label: {
              Text(L("Напоминания")).font(DS.Typo.labelStrong).padding(.horizontal, 10).frame(height: 26)
                .background(RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous).fill(DS.Fill.tonal))
            }
            .buttonStyle(PressStyle(scale: 0.94))
            .help(L("Показывать напоминания дня"))
          }
        }
        .font(DS.Typo.body)
        .padding(.horizontal, 12)
        .frame(height: Self.rowH)
        .background(rowShape(last: true).fill(DS.Fill.card))
      } else {
        ScrollViewReader { proxy in
          ScrollView(.vertical) {
            VStack(spacing: 2) {
              ForEach(Array(evs.enumerated()), id: \.element.dayKey) { i, e in
                row(e, day: day, near: e.dayKey == nearest?.dayKey,
                    past: today && !e.isAllDay && e.endDate <= now, last: i == total - 1)
                  .id(e.dayKey)
              }
              // Reminders go under the day's events, with a checkmark circle.
              ForEach(Array(rems.enumerated()), id: \.element.calendarItemIdentifier) { i, r in
                ReminderRow(r: r, last: evs.count + i == total - 1, shape: rowShape(last: evs.count + i == total - 1))
                  .id(r.calendarItemIdentifier)
              }
            }
          }
          .scrollIndicators(total > 3 ? .automatic : .never)
          .frame(height: Self.height(total))
          .onAppear { if let n = nearest { proxy.scrollTo(n.dayKey, anchor: .top) } }
          .onChange(of: st.selected) { _, _ in
            if let n = nearest { proxy.scrollTo(n.dayKey, anchor: .top) } else if let f = evs.first { proxy.scrollTo(f.dayKey, anchor: .top) }
          }
        }
      }
    }
  }

  private func rowShape(last: Bool) -> UnevenRoundedRectangle {
    UnevenRoundedRectangle(topLeadingRadius: 12, bottomLeadingRadius: last ? T.rInner : 12, bottomTrailingRadius: last ? T.rInner : 12, topTrailingRadius: 12, style: .continuous)
  }

  /// col is the time column width: one for the whole list so the titles line up; the time is never truncated.
  /// A two-line row, like in Notion Calendar (Alex, Dec 17): the title on top, the time in grey below
  /// ("15:00–15:30" / "all day"); the next event shows "in 40 min · 15:00–15:30" and "Join" on the right.
  private func row(_ e: EKEvent, day: Date, near: Bool, past: Bool, last: Bool) -> some View {
    let st = CalendarStore.shared
    let f = DateFormatter(); f.dateFormat = Lang.hm
    let time = st.timeLabel(e, on: day)
    let join = near ? st.joinURL(e) : nil
    return HStack(spacing: 10) {
      RoundedRectangle(cornerRadius: 1.5, style: .continuous).fill(Color(nsColor: e.calendar.color ?? .white)).frame(width: 3, height: 28)
      VStack(alignment: .leading, spacing: 2) {
        Text(e.title ?? L("Событие"))
          .font(DS.Typo.body)
          .lineLimit(1)
        Text(near ? "\(st.until(e)) · \(time)" : time)
          .font(.system(size: 12, weight: .medium).monospacedDigit())
          .foregroundStyle(DS.Ink.secondary)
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

/// Reminder row: a circle on the left (click marks it done), the title, the due date in grey. Done items are dimmed and struck through.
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
        // Let the checkmark animation play, then save.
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
          .font(DS.Typo.body)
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
    .background(shape.fill(DS.Fill.card))
    .opacity(isDone ? 0.45 : 1)
  }
}

private struct JoinButton: View {
  let url: URL
  @State private var hover = false
  var body: some View {
    Button { NSWorkspace.shared.open(url) } label: {
      Text(L("Войти")).font(DS.Typo.labelStrong).foregroundStyle(.black)
        .padding(.horizontal, 10).frame(height: 24)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white))
        .brightness(hover ? -0.06 : 0)
    }
    .buttonStyle(PressStyle(scale: 0.94))
    .onHover { h in withAnimation(DS.Motion.hover) { hover = h } }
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
            Text(e.title ?? L("Событие")).font(DS.Typo.row).lineLimit(1)
            Text([e.isAllDay ? L("весь день") : time(e), st.dayTitle(d)].joined(separator: " · "))
              .font(DS.Typo.label).foregroundStyle(DS.Ink.tertiary).lineLimit(1)
          }
          Spacer(minLength: 0)
          if evs.count > 1 {
            Text(L("ещё %d", evs.count - 1)).font(DS.Typo.labelStrong).foregroundStyle(.white.opacity(0.55))
          }
        } else {
          Text(L("Нет событий")).font(DS.Typo.body).foregroundStyle(DS.Ink.tertiary)
          Text(st.dayTitle(d)).font(DS.Typo.body).foregroundStyle(.white.opacity(0.3))
          Spacer(minLength: 0)
        }
      } else if let e = st.next {
        Capsule().fill(Color(nsColor: e.calendar.color ?? .white)).frame(width: 3, height: 28)
        VStack(alignment: .leading, spacing: 2) {
          Text(e.title ?? L("Событие")).font(DS.Typo.row).lineLimit(1)
          Text("\(time(e)) · \(st.until(e))").font(DS.Typo.label).foregroundStyle(DS.Ink.tertiary).lineLimit(1)
        }
        Spacer(minLength: 0)
        if let u = st.joinURL(e) {
          Button { NSWorkspace.shared.open(u) } label: {
            Text(L("Войти")).font(DS.Typo.bodyStrong)
              .padding(.horizontal, 12).frame(height: 28)
              .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.white.opacity(hover ? 0.2 : 0.14).shadow(.inner(color: .white.opacity(0.1), radius: 0, x: 0, y: 1))))
          }
          .buttonStyle(PressStyle(scale: 0.94))
          .onHover { h in withAnimation(DS.Motion.hover) { hover = h } }
        }
      } else if !st.access {
        Solar("calendar-linear", size: 18).opacity(0.5)
        Text(st.denied ? L("Нет доступа к календарю") : L("Разреши доступ к календарю")).font(DS.Typo.body).foregroundStyle(.white.opacity(0.6))
        Spacer(minLength: 0)
        if st.denied {
          Button { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!) } label: {
            Text(L("Открыть")).font(DS.Typo.bodyStrong).padding(.horizontal, 12).frame(height: 28)
              .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(DS.Fill.tonal))
          }
          .buttonStyle(PressStyle(scale: 0.94))
        }
      } else {
        Text(L("Сегодня больше ничего")).font(DS.Typo.body).foregroundStyle(DS.Ink.tertiary)
        Spacer(minLength: 0)
      }
    }
    .padding(.horizontal, 12)
    .frame(height: 52)
    .background(UnevenRoundedRectangle(topLeadingRadius: 12, bottomLeadingRadius: T.rInner, bottomTrailingRadius: T.rInner, topTrailingRadius: 12, style: .continuous).fill(DS.Fill.plateHover))
  }

  private func time(_ e: EKEvent) -> String {
    let f = DateFormatter(); f.dateFormat = Lang.hm
    return "\(f.string(from: e.startDate))–\(f.string(from: e.endDate))"
  }
}

/// Calendar compact view: a white calendar-bold icon on the left, "10 min" in white on the right.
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

extension EKEvent {
  /// Occurrences of one repeating event share an identifier, and two can fall on the same day.
  var dayKey: String { "\(eventIdentifier ?? title ?? "")@\(startDate.timeIntervalSince1970)" }
}
