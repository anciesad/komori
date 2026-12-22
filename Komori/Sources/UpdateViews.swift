import AppKit
import SwiftUI

/// The update in the island (Figma flow 19, variant C, Alex, Dec 22).
/// The card: "Update | 0.1.1 → 0.1.2", what's new, Later and Update. After Update every step is a compact view
/// with the Komori bat on the left: download ring, Installing, Restarting, then "Updated to 0.1.2".
enum UpdateLook {
  static let green = NSColor(srgbRed: 0x30 / 255.0, green: 0xD1 / 255.0, blue: 0x58 / 255.0, alpha: 1)
  static let red = NSColor(srgbRed: 0xFF / 255.0, green: 0x69 / 255.0, blue: 0x61 / 255.0, alpha: 1)
  static let font = NSFont.systemFont(ofSize: 12, weight: .semibold)
  /// "Обновить" is already "Refresh" elsewhere in the strings table; here it means installing the update.
  static var updateWord: String { Lang.ru ? "Обновить" : "Update" }

  /// The right ear's text for a compact step.
  static func text(_ stage: UpdateCenter.Stage, version: String, hover: Bool) -> String {
    switch stage {
    case .downloading: hover ? L("Отменить") : "100%"
    case .installing: L("Установка")
    case .restarting: L("Перезапуск")
    case .afterTimer: L("После таймера")
    case .failed: hover ? L("Повторить") : L("Не удалось")
    case .done: L("Обновлено до %@", version)
    case .none, .offer: ""
    }
  }

  /// Ear width: the bat on the left (22) or icon + gap + text on the right, whichever is wider; the same on both sides.
  static func ear(_ stage: UpdateCenter.Stage, version: String) -> CGFloat {
    let words = [text(stage, version: version, hover: false), text(stage, version: version, hover: true)]
    let w = words.map { ceil(($0 as NSString).size(withAttributes: [.font: font]).width) }.max() ?? 0
    return max(22, 16 + 5 + w)
  }

  static func cardHeight(lines: Int) -> CGFloat {
    let plate = 12 + 16 + CGFloat(lines) * (6 + 15) + 12
    return 32 + 8 + plate + 8 + 40 + 12
  }
}

/// The Komori bat, white, 14 high.
struct KomoriBat: View {
  var height: CGFloat = 14
  var body: some View {
    if let u = Res.url("Brand/menubar-template.svg"), let img = NSImage(contentsOf: u) {
      Image(nsImage: img).renderingMode(.template).resizable().interpolation(.high)
        .foregroundStyle(.white)
        .frame(width: height * 28 / 18, height: height)
    }
  }
}

/// Download ring: track white 20%, progress white, stroke 2, round ends. Without progress it spins.
struct UpdateRing: View {
  let progress: Double?
  @State private var spin = false
  var body: some View {
    ZStack {
      Circle().stroke(Color.white.opacity(0.2), lineWidth: 2)
      Circle().trim(from: 0, to: progress ?? 0.28)
        .stroke(Color.white, style: StrokeStyle(lineWidth: 2, lineCap: .round))
        .rotationEffect(.degrees(-90 + (progress == nil && spin ? 360 : 0)))
        .animation(progress == nil ? .linear(duration: 1).repeatForever(autoreverses: false) : DS.Motion.hover, value: spin)
        .animation(DS.Motion.hover, value: progress)
    }
    .frame(width: 14, height: 14)
    .frame(width: 16, height: 16)
    .onAppear { spin = true }
  }
}

struct UpdateCompactView: View {
  let stage: UpdateCenter.Stage
  let model: IslandModel
  let width: CGFloat
  var body: some View {
    let c = UpdateCenter.shared
    let hover = model.updateHover
    HStack(spacing: 0) {
      KomoriBat().frame(width: T.compactSlot, height: T.compactSlot)
      Spacer(minLength: 0)
      HStack(spacing: 5) {
        icon(hover: hover)
        Text(stage == .downloading && !hover ? "\(Int((c.progress * 100).rounded()))%" : UpdateLook.text(stage, version: c.version, hover: hover))
          .font(.system(size: 12, weight: .semibold).monospacedDigit())
          .foregroundStyle(.white.opacity(0.95))
          .lineLimit(1)
          .contentTransition(.numericText())
      }
      .padding(.trailing, 2)
    }
    .padding(.horizontal, T.compactInset)
    .frame(width: width, height: T.notch.height)
    .contextMenu {
      if stage == .failed { Button(L("Открыть страницу релиза")) { NSWorkspace.shared.open(URL(string: "https://github.com/anciesad/komori/releases/latest")!) } }
    }
  }

  @ViewBuilder private func icon(hover: Bool) -> some View {
    switch stage {
    case .downloading:
      if hover { Solar("close-circle-linear", size: 16, color: .white.opacity(0.9)) } else { UpdateRing(progress: UpdateCenter.shared.progress) }
    case .installing: UpdateRing(progress: nil)
    case .restarting: Solar("restart-linear", size: 14, color: .white.opacity(0.9)).frame(width: 16, height: 16)
    case .afterTimer: Solar("clock-circle-linear", size: 14, color: .white.opacity(0.9)).frame(width: 16, height: 16)
    case .failed: Solar(hover ? "restart-linear" : "danger-circle-linear", size: 16, color: hover ? .white.opacity(0.9) : Color(nsColor: UpdateLook.red))
    case .done: Solar("check-circle-bold", size: 16, color: Color(nsColor: UpdateLook.green))
    case .none, .offer: EmptyView()
    }
  }
}

/// The card (page 380): the header by the page rules, "What's new" in a plate, Later and Update as in onboarding.
struct UpdateCard: View {
  var body: some View {
    let c = UpdateCenter.shared
    VStack(spacing: 0) {
      HStack(spacing: 0) {
        Text(L("Обновление")).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
        Spacer(minLength: 0)
        Text("\(Updater.shortVersion) → \(c.version)").font(.system(size: 12, weight: .semibold).monospacedDigit())
          .foregroundStyle(.white.opacity(0.55))
      }
      .padding(.horizontal, T.pad)
      .frame(height: 32)
      VStack(spacing: 8) {
        VStack(alignment: .leading, spacing: 6) {
          Text(L("Что нового в %@", c.version)).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
            .frame(height: 16)
          ForEach(Array(c.notes.enumerated()), id: \.offset) { _, n in
            HStack(alignment: .firstTextBaseline, spacing: 6) {
              Text("•").font(.system(size: 12)).foregroundStyle(.white.opacity(0.4))
              Text(n).font(.system(size: 12)).foregroundStyle(.white.opacity(0.7)).lineLimit(1).truncationMode(.tail)
            }
            .frame(height: 15)
          }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.06)))
        HStack(spacing: 8) {
          WideButton(L("Позже"), primary: false) { c.later() }
          WideButton(UpdateLook.updateWord, primary: true) { c.update() }
        }
      }
      .padding(EdgeInsets(top: 8, leading: 12, bottom: 12, trailing: 12))
    }
    .frame(width: T.expandedWidth, height: UpdateLook.cardHeight(lines: c.notes.count), alignment: .top)
    .contextMenu { Button(L("Пропустить эту версию")) { c.skip() } }
  }
}
