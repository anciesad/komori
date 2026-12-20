import AppKit
import SwiftUI

let green = Color(red: 0x34 / 255, green: 0xC7 / 255, blue: 0x59 / 255)
let red = Color(red: 0xFF / 255, green: 0x45 / 255, blue: 0x3A / 255)

/// Фото устройств (PNG из littlebyteorg/apple-device-images).
struct DeviceImage: View {
  let name: String
  let size: CGFloat
  var body: some View {
    Group {
      if let url = Res.url("Devices/\(name).png"), let img = NSImage(contentsOf: url) {
        Image(nsImage: img).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
      } else {
        Color.clear
      }
    }
    .frame(width: size, height: size)
  }
}

/// Кольцо заряда.
struct Ring: View {
  let value: Double
  var size: CGFloat = 18
  var stroke: CGFloat = 2.6
  var color: Color = green

  var body: some View {
    ZStack {
      Circle().stroke(Color.white.opacity(0.18), lineWidth: stroke)
      Circle()
        .trim(from: 0, to: max(0.001, value))
        .stroke(color, style: StrokeStyle(lineWidth: stroke, lineCap: .round))
        .rotationEffect(.degrees(-90))
    }
    .padding(stroke / 2)
    .frame(width: size, height: size)
  }
}

// MARK: - HUD громкости и яркости (320×58)

struct HudView: View {
  let hud: HudState

  var body: some View {
    let v = hud.muted ? 0 : hud.value
    VStack(spacing: 3) {
      // Верхняя строка — только в «ушах»: слева живая иконка, справа число.
      HStack {
        Group {
          switch hud.kind {
          case .volume: SpeakerIcon(v: v)
          case .brightness: SunIcon(v: v)
          case .keyboard: KeyboardLightIcon(v: v)
          }
        }
        .frame(width: 20, height: 20)
        Spacer()
        Text("\(Int((v * 100).rounded()))")
          .font(.system(size: 13, weight: .bold).monospacedDigit())
          .contentTransition(.numericText(value: v))
          .animation(.spring(response: 0.3, dampingFraction: 0.9), value: v)
      }
      .frame(height: 32)
      HudBar(value: v)
    }
    .foregroundStyle(.white)
    .padding(.horizontal, 14)
    .frame(width: T.hud.width, height: T.hud.height, alignment: .top)
  }
}

/// Полоса 8 pt с 15 делениями.
struct HudBar: View {
  let value: Double
  var body: some View {
    GeometryReader { g in
      ZStack(alignment: .leading) {
        RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color.white.opacity(0.16))
        RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color.white)
          .frame(width: g.size.width * value)
          .animation(T.spring(T.contentIn), value: value)
        HStack(spacing: 0) {
          ForEach(0..<16, id: \.self) { i in
            if i > 0 { Rectangle().fill(Color.black.opacity(0.25)).frame(width: 1) }
            Spacer(minLength: 0)
          }
        }
      }
      .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
    }
    .frame(height: 8)
  }
}

/// Динамик: выкл → одна волна → две волны.
struct SpeakerIcon: View {
  let v: Double
  var body: some View {
    let n = v == 0 ? "volume-cross-bold" : v < 0.5 ? "volume-small-bold" : "volume-loud-bold"
    ZStack {
      Solar(n, size: 20)
        .id(n)
        .transition(.scale(scale: 0.7).combined(with: .opacity))
    }
    .animation(T.spring(T.press), value: n)
  }
}

/// Подсветка клавиатуры: Linear, когда выключена, Bold и ярче с уровнем.
struct KeyboardLightIcon: View {
  let v: Double
  var body: some View {
    let n = v == 0 ? "keyboard-linear" : "keyboard-bold"
    ZStack {
      Solar(n, size: 20)
        .opacity(v == 0 ? 0.55 : 0.6 + v * 0.4)
        .id(n)
        .transition(.scale(scale: 0.7).combined(with: .opacity))
    }
    .animation(T.spring(T.press), value: n)
  }
}

/// Солнце: лучи растут и ярче, иконка поворачивается на уровень × 90°.
struct SunIcon: View {
  let v: Double
  var body: some View {
    Solar("sun-bold", size: 20)
      .rotationEffect(.degrees(T.reducedMotion ? 0 : v * 90))
      .scaleEffect(0.8 + v * 0.25)
      .opacity(0.55 + v * 0.45)
      .animation(T.spring(T.press), value: v)
  }
}

// MARK: - Баннер устройства: одна строка, как зарядка в Dynamic Island (400×40)
// Слева иконка устройства, справа «55 %» и батарейка того же цвета. Камера в центре свободна.

struct DeviceBannerView: View {
  let event: DeviceEvent
  let power: PowerMonitor
  let pods: AirPodsMonitor
  @State private var shown = false

  var body: some View {
    HStack(spacing: 0) {
      if event.kind == .airdrop {
        // AirDrop отправлен: слева ✓, справа системный значок AirDrop.
        Image(systemName: "checkmark.circle.fill").font(.system(size: 20)).foregroundStyle(.white)
          .scaleEffect(shown || T.reducedMotion ? 1 : 0.5).opacity(shown ? 1 : 0)
          .animation(T.spring(T.released), value: shown)
        Spacer(minLength: 0)
        AirDropIcon(size: 22).stagger(shown, 1)
      } else {
      DeviceImage(name: event.kind == .airpods ? "airpods-pair" : "macbook", size: 22)
        .scaleEffect(shown || T.reducedMotion ? 1 : 0.5)
        .opacity(shown ? 1 : 0)
        .animation(T.spring(T.released), value: shown)
      Spacer(minLength: 0)
      // Процент — только внутри батарейки (Figma, 17.12): 32×15, без «%».
      PillBattery(level: level, color: tint, fill: shown, w: 32, h: 15, radius: 4.5,
                  number: Int((level * 100).rounded()))
        .stagger(shown, 1)
      }
    }
    .padding(.horizontal, T.compactInset)
    .frame(width: IslandModel.lineBanner.width, height: IslandModel.lineBanner.height)
    .onAppear { withAnimation(T.spring(T.released)) { shown = true } }
  }

  private var level: Double {
    switch event.kind {
    case .charging, .unplugged, .airdrop: power.level
    case .airpods: [pods.left, pods.right].compactMap { $0 }.min() ?? pods.caseLevel ?? 1
    }
  }

  /// Зелёный — заряжается или всё хорошо; белый приглушённый — от батареи; красный — меньше 20 %.
  private var tint: Color {
    if level < 0.2 && event.kind != .charging { return red }
    return event.kind == .unplugged ? .white.opacity(0.6) : green
  }
}

/// Батарейка как в iOS: светлая заливка уровня, остаток — та же краска приглушённо, носик справа.
struct PillBattery: View {
  let level: Double
  let color: Color
  let fill: Bool
  var w: CGFloat = 32
  var h: CGFloat = 17
  var radius: CGFloat = 5
  /// Число процента внутри корпуса (Figma, раздел 03, 17.12): чёрное, SF Pro Bold 10, по центру.
  var number: Int? = nil

  var body: some View {
    HStack(spacing: max(1, h / 8)) {
      ZStack(alignment: .leading) {
        RoundedRectangle(cornerRadius: radius, style: .continuous).fill(color.opacity(0.35))
        Rectangle().fill(color)
          .frame(width: w * (fill || T.reducedMotion ? max(0.04, level) : 0))
          .animation(T.spring(T.released).delay(0.1), value: fill)
        if let number {
          Text("\(number)")
            .font(.system(size: h >= 15 ? 11 : 10, weight: .bold).monospacedDigit())
            .foregroundStyle(.black)
            .frame(width: w, height: h)
            .contentTransition(.numericText())
        }
      }
      .frame(width: w, height: h)
      .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
      RoundedRectangle(cornerRadius: 1, style: .continuous)
        .fill(color.opacity(0.35))
        .frame(width: max(1.5, h / 8), height: h * 0.36)
    }
  }
}

/// Строки баннера появляются каскадом (y 6 → 0).
extension View {
  func stagger(_ shown: Bool, _ i: Int) -> some View {
    self
      .opacity(shown ? 1 : 0)
      .offset(y: shown || T.reducedMotion ? 0 : 6)
      .animation(T.spring(T.released).delay(0.06 + Double(i) * 0.05), value: shown)
  }
}

/// Батарея: заполняется от 0 до уровня, молния влетает пружиной и центрируется по зелёному уровню.
struct BatteryGlyph: View {
  let level: Double
  let charging: Bool
  let fill: Bool

  var body: some View {
    let w: CGFloat = 46, h: CGFloat = 24, inset: CGFloat = 3
    let inner = (w - 2 * inset) * (fill || T.reducedMotion ? level : 0)
    ZStack(alignment: .leading) {
      RoundedRectangle(cornerRadius: 7, style: .continuous)
        .strokeBorder(Color.white.opacity(0.4), lineWidth: 1.5)
      RoundedRectangle(cornerRadius: 4, style: .continuous)
        .fill(charging ? green : Color.white.opacity(0.75))
        .frame(width: max(0, inner), height: h - 2 * inset)
        .padding(.leading, inset)
        .animation(T.spring(T.released).delay(0.1), value: fill)
      if charging {
        Solar("bolt-bold", size: 16)
          .frame(width: max(16, inner))
          .padding(.leading, inset)
          .scaleEffect(fill || T.reducedMotion ? 1 : 0)
          .rotationEffect(.degrees(fill || T.reducedMotion ? 0 : -30))
          .animation(.interpolatingSpring(stiffness: 500, damping: 15).delay(0.25), value: fill)
      }
    }
    .frame(width: w, height: h)
    .overlay(alignment: .trailing) {
      UnevenRoundedRectangle(topLeadingRadius: 0, bottomLeadingRadius: 0, bottomTrailingRadius: 2, topTrailingRadius: 2)
        .fill(Color.white.opacity(0.4))
        .frame(width: 2.5, height: 8)
        .offset(x: 4)
    }
  }
}

// MARK: - Compact устройства

struct DeviceCompactView: View {
  let event: DeviceEvent
  let power: PowerMonitor
  let pods: AirPodsMonitor
  let width: CGFloat
  @State private var filled = false

  var body: some View {
    HStack(spacing: 0) {
      left.frame(width: T.compactSlot, height: T.compactSlot)
      Spacer(minLength: 0)
      right.frame(minWidth: T.compactSlot, minHeight: T.compactSlot)
    }
    .padding(.horizontal, T.compactInset)
    .frame(width: width, height: T.notch.height)
  }

  @ViewBuilder private var left: some View {
    switch event.kind {
    case .airpods: DeviceImage(name: "airpods-pair", size: 16)
    case .charging: Solar("bolt-bold", size: 18, color: green)
    case .unplugged: Solar("battery-low-linear", size: 18, color: .white.opacity(0.5))
    case .airdrop: AirDropIcon(size: 18)
    }
  }

  @ViewBuilder private var right: some View {
    switch event.kind {
    case .airdrop:
      Image(systemName: "checkmark.circle.fill").font(.system(size: 17)).foregroundStyle(green)
    case .airpods:
      let avg = ((pods.left ?? 1) + (pods.right ?? 1)) / 2
      Ring(value: avg, size: 18, color: avg < 0.2 ? red : green)
    case .charging, .unplugged:
      // Процент и батарейка, которая заливается до уровня при появлении (как в референсе с iOS).
      let tint: Color = power.level < 0.2 && event.kind != .charging ? red : (event.kind == .charging ? green : .white.opacity(0.6))
      // Без «%»: число внутри батарейки 27×13 (Figma, раздел 03, Alex 17.12).
      PillBattery(level: power.level, color: tint, fill: filled, w: 27, h: 13, radius: 4,
                  number: Int((power.level * 100).rounded()))
        .padding(.horizontal, 3)
      .onAppear { withAnimation(T.spring(T.released)) { filled = true } }
    }
  }
}

// MARK: - Страница «Зарядка»

struct DevicesPage: View {
  static let height: CGFloat = 32 + 8 + 124 + T.pad
  @Bindable var model: IslandModel
  // Плитки появляются вместе со страницей тем же переходом, что плеер и полка, — без своей лесенки.
  private let shown = true

  var body: some View {
    let power = model.power
    let pods = model.pods
    VStack(spacing: 0) {
      HStack {
        Spacer()
        PageHead(title: L("Зарядка"))
      }
      .padding(.horizontal, T.pad)
      .frame(height: 32)

      HStack(spacing: 8) {
        DeviceTile(image: "macbook", imageSize: 30, value: power.level, label: "MacBook", charging: power.charging, edge: .left)
          .stagger(shown, 0)
        if pods.connected {
          if let l = pods.left { DeviceTile(image: "airpod-left", imageSize: 22, value: l, label: L("Левый")).stagger(shown, 1) }
          if let r = pods.right { DeviceTile(image: "airpod-right", imageSize: 22, value: r, label: L("Правый")).stagger(shown, 2) }
          if let c = pods.caseLevel { DeviceTile(image: "airpods-case", imageSize: 24, value: c, label: L("Кейс"), edge: .right).stagger(shown, 3) }
        } else {
          Button { pods.connect() } label: {
            VStack(spacing: 8) {
              Solar("airbuds-linear", size: 24)
                .opacity(pods.connecting ? 0.5 : 1)
                .frame(width: 52, height: 52)
                .background(Circle().fill(Color.white.opacity(0.08)))
              Text(pods.connecting ? L("Подключаю…") : L("Подключить AirPods"))
                .contentTransition(.opacity)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.7))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
              UnevenRoundedRectangle(topLeadingRadius: 16, bottomLeadingRadius: 16, bottomTrailingRadius: T.rInner, topTrailingRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
            )
            .contentShape(Rectangle())
          }
          .buttonStyle(PressStyle(scale: 0.97))
          .stagger(shown, 1)
        }
      }
      .frame(height: 124)
      .padding(.top, 8)
      .padding(.horizontal, T.pad)
    }
    .foregroundStyle(.white)
    .frame(width: T.expandedWidth, height: Self.height, alignment: .top)
    .onAppear {
      pods.refreshBattery()
      power.read()
    }
  }
}

struct DeviceTile: View {
  enum Edge { case none, left, right }
  let image: String
  let imageSize: CGFloat
  let value: Double
  let label: String
  var charging = false
  var edge: Edge = .none
  @State private var pulse = false

  var body: some View {
    VStack(spacing: 0) {
      ZStack {
        Ring(value: value, size: 52, stroke: 4, color: value < 0.2 && !charging ? red : green)
        DeviceImage(name: image, size: imageSize)
        if charging {
          Solar("bolt-bold", size: 12, color: .white)
            .frame(width: 18, height: 18)
            .background(Circle().fill(green))
            .scaleEffect(pulse ? 1.15 : 1)
            .offset(x: 19, y: -19)
            .onAppear {
              guard !T.reducedMotion else { return }
              withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) { pulse = true }
            }
        }
      }
      .frame(width: 52, height: 52)
      Text("\(Int((value * 100).rounded()))%")
        .font(.system(size: 15, weight: .bold).monospacedDigit())
        .padding(.top, 6)
      Text(label)
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(.white.opacity(0.55))
        .padding(.top, 1)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(
      UnevenRoundedRectangle(
        topLeadingRadius: 16,
        bottomLeadingRadius: edge == .left ? T.rInner : 16,
        bottomTrailingRadius: edge == .right ? T.rInner : 16,
        topTrailingRadius: 16,
        style: .continuous
      )
      .fill(Color.white.opacity(0.06))
    )
  }
}

// MARK: - Круг split

/// Вторая активность — круг ⌀32 справа, «отпочковывается» от острова.
struct SplitBubble: View {
  let np: NowPlaying
  var body: some View {
    ZStack {
      Circle().fill(Color.black)
      if let a = np.artwork {
        Image(nsImage: a).resizable().aspectRatio(contentMode: .fill)
          .frame(width: 20, height: 20)
          .clipShape(Circle())
      } else {
        Solar("music-note-bold", size: 14)
      }
    }
    .frame(width: 32, height: 32)
  }
}

/// Compact смены раскладки: слева системная иконка раскладки (как в строке меню), справа код языка.
struct LayoutCompactView: View {
  let code: String
  let icon: NSImage?
  let width: CGFloat

  var body: some View {
    let caps = code.hasPrefix("caps:")
    let on = code == "caps:1"
    HStack(spacing: 0) {
      Group {
        if caps {
          // Caps Lock: вкл — capslock.fill и «ABC» белым, выкл — capslock и «abc» на 55%.
          Image(systemName: on ? "capslock.fill" : "capslock").font(.system(size: 15, weight: .semibold))
        } else if let icon {
          Image(nsImage: icon).renderingMode(.template).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
        } else {
          Image(systemName: "keyboard").font(.system(size: 14, weight: .semibold))
        }
      }
      .foregroundStyle(.white.opacity(caps && !on ? 0.55 : 1))
      .frame(width: 18, height: 18)
      .frame(minWidth: T.compactSlot, minHeight: T.compactSlot)
      Spacer(minLength: 0)
      Text(caps ? (on ? "ABC" : "abc") : code)
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(.white.opacity(caps && !on ? 0.55 : 1))
        .contentTransition(.opacity)
        .frame(minWidth: T.compactSlot, minHeight: T.compactSlot)
    }
    .padding(.horizontal, T.compactInset)
    .frame(width: width, height: T.notch.height)
  }
}
