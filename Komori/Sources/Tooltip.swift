import SwiftUI

/// Тултип острова — компонент из Figma (раздел 11, 16.12):
/// плашка 24, поля 8, радиус 7 (суперэллипс), #2C2C2E + обводка белая 12 % 0,5;
/// SF Pro Medium 12, сочетание клавиш — 45 %. Появляется через 600 мс наведения, соседние — сразу
/// (окно 1,5 с). Вход: opacity + y 4→0 пружиной contentIn, уход 120 мс. Только у кнопок без текста.
/// Под кнопкой с зазором 6, прижат к краю острова с отступом 8.
@Observable
final class TooltipCenter {
  static let shared = TooltipCenter()
  struct Tip: Equatable { let text: String; let keys: String?; let rect: CGRect; let id: UUID }
  var tip: Tip?
  @ObservationIgnored private var pending: DispatchWorkItem?
  @ObservationIgnored private var lastHidden = Date.distantPast

  static let delay: Double = 0.6
  static let warmWindow: Double = 1.5
  static let space = "komori.panel"

  func hover(_ on: Bool, id: UUID, text: String, keys: String?, rect: CGRect) {
    if text.isEmpty { return }
    pending?.cancel()
    if on {
      let warm = tip != nil || Date().timeIntervalSince(lastHidden) < Self.warmWindow
      let w = DispatchWorkItem { [weak self] in self?.tip = Tip(text: text, keys: keys, rect: rect, id: id) }
      pending = w
      DispatchQueue.main.asyncAfter(deadline: .now() + (warm ? 0 : Self.delay), execute: w)
    } else if tip?.id == id {
      tip = nil
      lastHidden = Date()
    }
  }

  func hideAll() {
    pending?.cancel()
    if tip != nil { lastHidden = .distantPast }
    tip = nil
  }
}

struct TooltipPlate: View {
  let text: String
  var keys: String? = nil
  var body: some View {
    HStack(spacing: 6) {
      Text(text).foregroundStyle(.white)
      if let keys { Text(keys).foregroundStyle(.white.opacity(0.45)) }
    }
    .font(.system(size: 12, weight: .medium))
    .padding(.horizontal, 8)
    .frame(height: 24)
    .background(
      RoundedRectangle(cornerRadius: 7, style: .continuous)
        .fill(Color(red: 0x2C/255, green: 0x2C/255, blue: 0x2E/255))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5))
    )
    .fixedSize()
  }
}

struct TooltipLayer: View {
  let center = TooltipCenter.shared
  /// Ширина острова сейчас — тултип не выходит за его края дальше чем на 8 внутрь.
  var islandWidth: CGFloat
  var panelWidth: CGFloat
  @State private var w: CGFloat = 0

  var body: some View {
    ZStack(alignment: .topLeading) {
      Color.clear
      if let t = center.tip {
        let lo = (panelWidth - islandWidth) / 2 + 8 + w / 2
        let hi = (panelWidth + islandWidth) / 2 - 8 - w / 2
        TooltipPlate(text: t.text, keys: t.keys)
          .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w = $0 }
          .position(x: w == 0 ? t.rect.midX : min(max(t.rect.midX, lo), max(lo, hi)), y: t.rect.maxY + 6 + 12)
          .transition(.asymmetric(
            insertion: .opacity.combined(with: .offset(y: 4)).animation(T.spring(T.contentIn)),
            removal: .opacity.animation(.easeOut(duration: 0.12))
          ))
          .id(t.id)
      }
    }
    .allowsHitTesting(false)
  }
}

struct IslandTip: ViewModifier {
  let text: String
  var keys: String? = nil
  @State private var id = UUID()
  @State private var rect: CGRect = .zero

  func body(content: Content) -> some View {
    content
      .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(TooltipCenter.space)) } action: { rect = $0 }
      .onHover { TooltipCenter.shared.hover($0, id: id, text: text, keys: keys, rect: rect) }
      .simultaneousGesture(TapGesture().onEnded { TooltipCenter.shared.hideAll() })
      .onDisappear { TooltipCenter.shared.hover(false, id: id, text: text, keys: keys, rect: rect) }
  }
}

extension View {
  func islandTip(_ text: String, keys: String? = nil) -> some View { modifier(IslandTip(text: text, keys: keys)) }
}
