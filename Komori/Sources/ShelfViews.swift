import AppKit
import Quartz
import QuickLookThumbnailing
import SwiftUI

private let purple = DS.Palette.figma

func ageLabel(_ d: Date, now: Date = Date()) -> String {
  let s = now.timeIntervalSince(d)
  if s < 60 { return L("только что") }
  if s < 3600 { return L("%d мин", Int(s / 60)) }
  return L("%d ч", Int(s / 3600))
}

// MARK: - Preview

/// Checkerboard under a transparent PNG.
struct Checker: View {
  var body: some View {
    Canvas { ctx, size in
      ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white))
      let c = 5.0
      for y in stride(from: 0.0, to: size.height, by: c) {
        for x in stride(from: 0.0, to: size.width, by: c) where (Int(x / c) + Int(y / c)) % 2 == 0 {
          ctx.fill(Path(CGRect(x: x, y: y, width: c, height: c)), with: .color(Color(white: 0.85)))
        }
      }
    }
  }
}

struct ShelfThumb: View {
  let item: ShelfItem
  var w: CGFloat
  var h: CGFloat
  var r = RectangleCornerRadii(topLeading: 6, bottomLeading: 6, bottomTrailing: 6, topTrailing: 6)
  var alwaysFill = false

  var body: some View {
    let shape = UnevenRoundedRectangle(cornerRadii: r, style: .continuous)
    ZStack {
      DS.Solid.low
      if item.transparentBG { Checker() }
      if let c = item.color {
        Color(nsColor: c)
      } else if let img = item.thumbnail, item.kind != .file && item.kind != .pdf || item.thumbnail?.size.width ?? 0 > 40 {
        framed(img)
      } else if item.source == .figma, let t = item.tint.flatMap(NSColor.init(hex:)) {
        // A Figma copy without an image: a placeholder in the layer's main colour, with the type icon on top (Alex, Dec 17).
        let light = (t.usingColorSpace(.sRGB)?.brightnessComponent ?? 0) > 0.75 && (t.usingColorSpace(.sRGB)?.saturationComponent ?? 0) < 0.25
        Color(nsColor: t)
        if item.kind == .component {
          Solar("component-figma", size: min(w, h) * 0.42, color: light ? .black.opacity(0.55) : .white.opacity(0.9))
        } else {
          Solar(item.label == L("Текст") ? "text-selection-linear" : "figma-linear", size: min(w, h) * 0.42, color: light ? .black.opacity(0.55) : .white.opacity(0.9))
        }
      } else if item.kind == .text {
        Text("Aa")
          .font(.system(size: (h * 0.42).rounded(), weight: .semibold))
          .foregroundStyle(DS.Ink.strong)
      } else if item.kind == .component {
        RoundedRectangle(cornerRadius: max(2, h * 0.1), style: .continuous)
          .fill(purple)
          .frame(width: w * 0.56, height: h * 0.34)
      } else {
        Solar(item.kind.icon, size: min(w, h) * 0.5, color: .white.opacity(0.7))
      }
    }
    .frame(width: w, height: h)
    .clipShape(shape)
    .overlay(shape.strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5))
  }

  @ViewBuilder private func framed(_ img: NSImage) -> some View {
    FittedThumb(image: img, w: w, h: h, focus: item.focus,
                fitOnly: item.transparentBG || [.svg, .pdf, .file].contains(item.kind),
                plain: item.transparentBG, alwaysFill: alwaysFill && !item.transparentBG && ![.svg, .pdf, .file].contains(item.kind))
  }
}

/// An image in the preview slot. The slot is the same for everyone. If the proportion is close to the slot (×0.6…×1.6: for a 52×40 row that's ≈ 3:4…2:1),
/// fill and crop around the focus point; extreme ones (a banner, a long screenshot), cut-outs, SVG and PDF
/// are fitted whole on a flat backing.
struct FittedThumb: View {
  let image: NSImage
  let w: CGFloat
  let h: CGFloat
  var focus: CGPoint?
  var fitOnly = false
  var plain = false
  /// A tiny slot (compact 22×22): a fitted image there is a strip that looks like a placeholder. Always fill.
  var alwaysFill = false

  var body: some View {
    let iw0 = max(image.size.width, 1), ih0 = max(image.size.height, 1)
    let r = (iw0 / ih0) / (w / h)
    if alwaysFill || !fitOnly && r >= 0.6 && r <= 1.6 {
      let k = max(w / iw0, h / ih0)
      let iw = iw0 * k, ih = ih0 * k
      let f = focus ?? CGPoint(x: 0.5, y: 0.5)
      Image(nsImage: image)
        .resizable()
        .interpolation(.high)
        .frame(width: iw, height: ih)
        .offset(x: min(0, max(w - iw, w / 2 - f.x * iw)), y: min(0, max(h - ih, h / 2 - f.y * ih)))
        .frame(width: w, height: h, alignment: .topLeading)
    } else {
      Image(nsImage: image)
        .resizable()
        .interpolation(.high)
        .aspectRatio(contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: plain ? 0 : 2, style: .continuous))
        .padding(min(w, h) > 30 ? 4 : 2)
    }
  }
}

/// "type icon · Type · details · source", 12 pt white 45%.
struct KindLine: View {
  let item: ShelfItem
  /// Where it came from isn't shown in the row (Alex, Dec 17).
  var withSource = false

  var body: some View {
    HStack(spacing: 4) {
      KindIcon(kind: item.kind, size: 12)
      // Quick action result: "WEBP · 1.2 MB → 286 KB · −77%": the format instead of "Image", no source.
      let result = item.source == .komori && item.detail.contains("→")
      let ext = item.fileURL?.pathExtension.uppercased() ?? ""
      let title = item.label ?? (item.kind == .image && !ext.isEmpty ? (ext == "WEBP" ? "WebP" : ext) : item.kind.title)
      Text([title, item.detail, withSource && !result ? item.source.long : ""].filter { !$0.isEmpty }.joined(separator: " · "))
        .lineLimit(1)
        .truncationMode(.tail)
    }
    .font(.system(size: 12))
    .foregroundStyle(DS.Ink.tertiary)
  }
}

struct KindIcon: View {
  let kind: ShelfItem.Kind
  var size: CGFloat = 12
  var bright = false

  var body: some View {
    if kind == .component {
      Solar("component-figma", size: size, color: purple)
    } else {
      Solar(kind.icon, size: size, color: .white.opacity(bright ? 1 : 0.55))
    }
  }
}

/// Item name; if it was generated from the content, ✦ next to it; name changes animate smoothly.
struct AiName: View {
  let item: ShelfItem
  var size: CGFloat = 14
  var weight: Font.Weight = .medium

  var body: some View {
    HStack(spacing: 5) {
      Text(item.name)
        .font(.system(size: size, weight: weight))
        .lineLimit(1)
        .truncationMode(.middle)
      if item.autoNamed {
        Solar("stars-linear", size: size - 2, color: purple)
          .transition(.scale(scale: 0.4).combined(with: .opacity))
      }
    }
    .id(item.name)
    .transition(.asymmetric(
      insertion: .modifier(active: NameFX(on: false, dy: 6), identity: NameFX(on: true, dy: 0)),
      removal: .modifier(active: NameFX(on: false, dy: -6), identity: NameFX(on: true, dy: 0))
    ))
    .animation(T.spring(T.contentIn), value: item.name)
  }
}

struct NameFX: ViewModifier {
  let on: Bool
  let dy: CGFloat
  func body(content: Content) -> some View {
    content.opacity(on ? 1 : 0).offset(y: T.reducedMotion ? 0 : dy).blur(radius: on ? 0 : 3)
  }
}

// MARK: - Arrival banner and compact view

struct ShelfBannerView: View {
  let item: ShelfItem
  var count = 1
  @State private var shown = false

  /// Batch: the top shelf items, i.e. what arrived at once.
  private var batch: [ShelfItem] { Array(ShelfStore.shared.items.prefix(count)) }

  var body: some View {
    VStack(spacing: 0) {
      // The top row lives only in the "ears": nothing is drawn under the camera.
      HStack {
        HStack(spacing: 5) {
          Solar(item.source.icon, size: 14, color: .white.opacity(0.55))
          Text(item.source.short)
        }
        Spacer()
      }
      .font(DS.Typo.labelStrong)
      .foregroundStyle(.white.opacity(0.55))
      .frame(height: 32)

      HStack(spacing: 12) {
        ZStack {
          // Batch as a fan: another rotated preview under the top one.
          if count > 1, batch.count > 1 {
            ShelfThumb(item: batch[1], w: 64, h: 40, r: .init(topLeading: 12, bottomLeading: 12, bottomTrailing: 12, topTrailing: 12))
              .rotationEffect(.degrees(shown ? 8 : 0)).offset(x: shown ? 6 : 0, y: -2).opacity(0.7)
          }
          ShelfThumb(item: item, w: 64, h: 40, r: .init(topLeading: 12, bottomLeading: T.rInner, bottomTrailing: 12, topTrailing: 12))
        }
          .scaleEffect(shown || T.reducedMotion ? 1 : 0.5)
          .offset(y: shown || T.reducedMotion ? 0 : -18)
          .opacity(shown ? 1 : 0)
        VStack(alignment: .leading, spacing: 1) {
          if count > 1 {
            Text(ShelfDropView.noun(count, images: batch.allSatisfy { $0.kind.isImage }))
              .font(DS.Typo.title).lineLimit(1)
            Text(Array(NSOrderedSet(array: batch.map { $0.label ?? $0.kind.title })).compactMap { $0 as? String }.joined(separator: ", "))
              .font(.system(size: 12)).foregroundStyle(DS.Ink.tertiary).lineLimit(1)
          } else {
            // A long name scrolls with faded edges, no "…".
            Marquee(pause: 0.8) { AiName(item: item, size: 15, weight: .bold) }
            Marquee(pause: 0.8) { KindLine(item: item) }
          }
        }
        .stagger(shown, 0)
        Spacer(minLength: 0)
      }
      .frame(height: 40)
    }
    .foregroundStyle(.white)
    .padding(.horizontal, T.pad)
    .frame(width: T.shelfBannerSize.width, height: T.shelfBannerSize.height, alignment: .top)
    .onAppear { withAnimation(T.spring(T.released)) { shown = true } }
  }
}

struct ShelfCompactView: View {
  let item: ShelfItem
  let width: CGFloat
  var count = 1

  var body: some View {
    HStack(spacing: 0) {
      ZStack {
        if count > 1 {
          ForEach(Array(ShelfStore.shared.items.prefix(min(count, 3)).filter { $0.id != item.id }.prefix(2).reversed())) { other in
            ShelfThumb(item: other, w: T.compactSlot - 3, h: T.compactSlot - 3,
                       r: .init(topLeading: 5, bottomLeading: 5, bottomTrailing: 5, topTrailing: 5), alwaysFill: true)
              .rotationEffect(.degrees(other.id == ShelfStore.shared.items.dropFirst().first?.id ? 10 : -10))
              .offset(x: 4, y: -1)
          }
        }
        ShelfThumb(item: item, w: T.compactSlot, h: T.compactSlot, r: .init(topLeading: 7, bottomLeading: 7, bottomTrailing: 7, topTrailing: 7), alwaysFill: true)
          .scaleEffect(count > 1 ? 0.88 : 1)
          .offset(x: count > 1 ? -2 : 0)
      }
      Spacer(minLength: 0)
      // Batch: a counter on the right instead of the type icon.
      if count > 1 {
        Text("\(count)")
          .font(.system(size: 14, weight: .semibold).monospacedDigit())
          .foregroundStyle(.white)
          .frame(minWidth: T.compactSlot, minHeight: T.compactSlot)
      } else {
        KindIcon(kind: item.kind, size: 18, bright: true)
          .frame(width: T.compactSlot, height: T.compactSlot)
      }
    }
    .padding(.horizontal, T.compactInset)
    .frame(width: width, height: T.notch.height)
  }
}

/// "Eyedropper" compact view: while the system colour picking is running.
struct PickerCompactView: View {
  let width: CGFloat
  /// The colour under the loupe; nil while the pointer isn't over the screen yet.
  let live: NSColor?

  var body: some View {
    HStack(spacing: 0) {
      Solar("pipette-linear", size: 16)
        .frame(width: T.compactSlot, height: T.compactSlot)
      Spacer(minLength: 0)
      // A live swatch on the right: HEX and a colour dot under the pointer, changing along with the loupe.
      HStack(spacing: 8) {
        Text(live?.hexString ?? "#······")
          .font(.system(size: 13, weight: .semibold).monospacedDigit())
          .foregroundStyle(.white.opacity(live == nil ? 0.35 : 0.85))
          .fixedSize()
        Circle()
          .fill(Color(nsColor: live ?? NSColor(white: 1, alpha: 0.12)))
          .overlay(Circle().strokeBorder(Color.white.opacity(0.25), lineWidth: 1))
          .frame(width: 18, height: 18)
          .frame(width: T.compactSlot, height: T.compactSlot)
      }
    }
    .padding(.horizontal, T.compactInset)
    .frame(width: width, height: T.notch.height)
  }
}

// MARK: - Drop zone

struct ShelfDropView: View {
  let drop: DropState

  static func looksLikeScreenshot(_ url: URL?) -> Bool {
    guard let n = url?.lastPathComponent.lowercased() else { return false }
    return n.hasPrefix("снимок экрана") || n.hasPrefix("screenshot") || n.hasPrefix("cleanshot")
  }

  /// "1 file", "3 files", "5 files"; for images, "image/images".
  static func noun(_ n: Int, images: Bool) -> String {
    if !Lang.ru { return "\(n) " + (images ? (n == 1 ? "image" : "images") : (n == 1 ? "file" : "files")) }
    let m10 = n % 10, m100 = n % 100
    let f = m10 == 1 && m100 != 11 ? 0 : (2...4).contains(m10) && !(12...14).contains(m100) ? 1 : 2
    return "\(n) " + (images ? [L("картинку"), L("картинки"), L("картинок")] : [L("файл"), L("файла"), L("файлов")])[f]
  }

  private var onShelf: Bool { drop.over && !drop.airdrop }

  var body: some View {
    let shape = UnevenRoundedRectangle(cornerRadii: .init(topLeading: 12, bottomLeading: T.rInner, bottomTrailing: T.rInner, topTrailing: 12), style: .continuous)
    let many = drop.count > 1
    VStack(spacing: 0) {
      HStack {
        Text(L("Полка"))
        Spacer()
        Text(Self.noun(drop.count, images: false))
      }
      .font(DS.Typo.labelStrong)
      .foregroundStyle(.white.opacity(0.55))
      .frame(height: 32)

      HStack(spacing: 8) {
      HStack(spacing: 12) {
        if many {
          Fan(urls: drop.urls, count: drop.count)
        } else {
          DropThumb(url: drop.url, kind: drop.kind)
        }
        VStack(alignment: .leading, spacing: 2) {
          Text(many
               ? (onShelf ? L("Отпусти, чтобы положить ") : L("Неси сюда, чтобы положить ")) + Self.noun(drop.count, images: drop.allImages)
               : (onShelf ? L("Отпусти — положу на полку") : L("Неси сюда, чтобы положить")))
            .font(DS.Typo.row)
            .lineLimit(1).minimumScaleFactor(0.85)
            .contentTransition(.opacity)
          HStack(spacing: 4) {
            if many { Solar(drop.allImages ? "gallery-linear" : "file-linear", size: 12).opacity(0.45) } else { KindIcon(kind: drop.kind, size: 12) }
            Text(many ? drop.detail : [drop.kind.title, drop.detail].filter { !$0.isEmpty }.joined(separator: " · ")).lineLimit(1)
          }
          .font(.system(size: 12))
          .foregroundStyle(DS.Ink.tertiary)
        }
        Spacer(minLength: 0)
      }
      .padding(.horizontal, 12)
      .padding(.leading, many ? 2 : 0)
      .frame(height: 74)
      .background(shape.fill(Color.white.opacity(onShelf ? 0.1 : 0.06)))
      .overlay(
        shape.strokeBorder(Color.white.opacity(onShelf ? 0.4 : 0.22), style: StrokeStyle(lineWidth: 1.5, dash: onShelf ? [] : [5, 4]))
      )
      .scaleEffect(onShelf && !T.reducedMotion ? 1.015 : 1)
        // AirDrop pocket: files only (Figma, flow 11).
        if drop.url != nil || !drop.urls.isEmpty {
          AirDropPocket(over: drop.over && drop.airdrop)
        }
      }
      .padding(.top, 8)
    }
    .foregroundStyle(.white)
    .padding(.horizontal, T.pad)
    .frame(width: T.drop.width, height: T.drop.height, alignment: .top)
  }
}

/// Single-file preview 80×50 (r8): Quick Look; images as in the shelf row (screenshots from the top left corner),
/// SVG/PDF/other fitted whole, without distorting the proportions.
private struct DropThumb: View {
  let url: URL?
  let kind: ShelfItem.Kind
  @State private var thumb: NSImage?
  var body: some View {
    ZStack {
      DS.Solid.low
      if let thumb {
        FittedThumb(image: thumb, w: 80, h: 50,
                    focus: ShelfDropView.looksLikeScreenshot(url) ? .zero : nil,
                    fitOnly: [.svg, .pdf, .file].contains(kind))
      } else {
        Solar(kind.icon, size: 22, color: .white.opacity(0.7))
      }
    }
    .frame(width: 80, height: 50)
    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5))
    .task(id: url) {
      guard let url else { return }
      let req = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 160, height: 160), scale: 2, representationTypes: .thumbnail)
      thumb = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: req).nsImage
    }
  }
}

/// Fan (Figma 172:23933): up to three 80×50 previews, back +7°, middle −7°, front 0°, shadow 6/2;
/// a white 20 counter at the top right. Different proportions and types each have their own fitting rules.
private struct Fan: View {
  let urls: [URL]
  let count: Int
  var body: some View {
    let rot: [Double] = [0, -7, 7]
    let off: [CGSize] = [CGSize(width: 0, height: -2), CGSize(width: -6, height: 2), CGSize(width: 2, height: 6)]
    ZStack(alignment: .topTrailing) {
      ZStack {
        ForEach(Array(urls.prefix(3).enumerated().reversed()), id: \.offset) { i, u in
          DropThumb(url: u, kind: ShelfStore.kind(of: u))
            .shadow(color: .black.opacity(0.4), radius: 3, y: 2)
            .rotationEffect(.degrees(rot[i]))
            .offset(off[i])
        }
      }
      .frame(width: 96, height: 56)
      Text("\(count)")
        .font(.system(size: 12, weight: .bold).monospacedDigit())
        .foregroundStyle(.black)
        .padding(.horizontal, 6)
        .frame(minWidth: 20, minHeight: 20)
        .background(Capsule().fill(Color.white))
        .offset(x: 6, y: -8)
    }
    .frame(width: 96, height: 56)
  }
}

// MARK: - Shelf page

struct ShelfPage: View {
  @Bindable var model: IslandModel
  let controller: IslandController
  @State private var bar: (top: CGFloat, h: CGFloat)?
  @State private var scrolling = false
  @State private var idle: DispatchWorkItem?

  static let rowH: CGFloat = 52
  static let gap: CGFloat = 2
  /// Empty shelf matches the timer panel: 132, island 184 (Alex, Dec 17). Placeholder in the centre.
  static let emptyH: CGFloat = 132
  /// 4.5 rows are visible: the half row at the bottom says "there's more".
  static let viewport: CGFloat = 4 * (rowH + gap) + 30

  static func listHeight(_ n: Int) -> CGFloat {
    n == 0 ? emptyH : min(CGFloat(n) * rowH + CGFloat(n - 1) * gap, viewport)
  }

  static func height(count n: Int, selected: Int = 0) -> CGFloat {
    // Header 32 + tabs capsule 32 + 8 + list + bottom 12 (no padding for images) + batch bar.
    32 + T.tabBarH + 8 + listHeight(n) + T.pad + (selected > 0 ? 8 + BatchBar.h : 0)
  }

  var body: some View {
    let items = model.store.items
    let listH = Self.listHeight(items.count)
    VStack(spacing: 0) {
      HStack(spacing: 0) {
        Spacer()
        if model.selecting {
          // Batch: a counter instead of the buttons (Figma, section 09).
          Text(L("Выбрано %d", model.shelfSelection.count))
            .font(DS.Typo.label)
            .foregroundStyle(.white.opacity(0.6))
            .contentTransition(.numericText())
            .frame(height: 24)
            .padding(.trailing, 4)
            .transition(.opacity)
        } else {
        // Clear the whole shelf: no confirmation, undo available for 6 s.
        // After clearing, the same button becomes "Undo" and stays until something new lands on the shelf.
        // A row, a batch or the whole shelf was deleted: this same button becomes "Undo" (Alex, Dec 16):
        // it keeps its place in the header and covers nothing. A row or batch can be restored for 6 s, the shelf until something new lands.
        if let u = model.store.undo {
          IconTileButton(icon: "undo-left-linear", size: 15, help: u.all ? L("Вернуть полку") : L("Вернуть: %@", u.label), keys: "⌘Z") {
            model.holdOpen(); model.store.restoreRemoved()
          }
            .transition(.opacity)
        } else if items.contains(where: { !$0.pinned }) {
          IconTileButton(icon: "trash-bin-minimalistic-linear", size: 15, help: L("Очистить полку")) { model.holdOpen(); model.store.removeAll() }
            .transition(.opacity)
        }
        // iPhone camera next to the eyedropper (Figma, flow 13).
        IPhoneCameraButton(controller: controller)
        PipetteButton { controller.pickColor() }
        }
      }
      .animation(DS.Motion.hover, value: model.selecting)
      // Mirrors the tabs on the left: the same padding from the edge and the top.
      .padding(.trailing, T.pad)
      .padding(.top, 4)
      .frame(height: 32, alignment: .top)
      .frame(height: 32)

      ZStack(alignment: .topTrailing) {
        if items.isEmpty {
          VStack(alignment: .center, spacing: 4) {
            Text(model.store.storageUnavailable ? L("Не удалось загрузить полку") : L("Полка пустая")).font(DS.Typo.row)
            Text(model.store.storageUnavailable
                 ? L("Файлы сохранены на Mac. Новые элементы доступны до перезапуска Komori.")
                 : L("Перетащи файл на панель Komori. Автоматическое добавление можно включить в настройках полки."))
              .font(.system(size: 12))
              .foregroundStyle(DS.Ink.tertiary)
              .fixedSize(horizontal: false, vertical: true)
          }
          // Margins like the rest of the content: on the left aligned with the tabs (T.pad from the island edge), T.pad at the bottom.
          .multilineTextAlignment(.center)
          .padding(.horizontal, T.pad + 8)
          .frame(maxWidth: .infinity, minHeight: Self.emptyH, maxHeight: Self.emptyH, alignment: .center)
          .onAppear { bar = nil }
          // The empty shelf fades in softly together with the island settling, not as a flash.
          .transition(.asymmetric(
            insertion: .opacity.combined(with: .offset(y: 4)).animation(T.spring(T.contentIn).delay(0.1)),
            removal: .opacity.animation(DS.Motion.fadeOut)))
        } else {
          ScrollViewReader { proxy in
          ScrollView(.vertical) {
            LazyVStack(spacing: Self.gap) {
              ForEach(items) { it in
                ShelfRow(item: it, last: it.id == items.last?.id && !model.selecting, model: model, controller: controller)
                  .transition(.asymmetric(
                    insertion: model.store.appearOrder[it.id] != nil ? .identity : it.source == .komori
                      ? .modifier(active: LiftFX(on: false), identity: LiftFX(on: true))
                      : .modifier(active: ArriveFX(on: false), identity: ArriveFX(on: true)),
                    // Rows that melted during clearing are already invisible: remove them without their own animation.
                    removal: model.store.vanish[it.id] != nil
                      ? .identity
                      : .modifier(active: LeaveFX(on: false), identity: LeaveFX(on: true))
                  ))
                  .modifier(VanishFX(order: model.store.vanish[it.id] ?? model.store.appear[it.id], inOrder: model.store.appearOrder[it.id]))

              }
            }
          }
          .scrollIndicators(.never)
          // The list reaches the very bottom of the island: it's clipped by the island edge, not by its own padded frame.
          // At rest the last row sits the usual 12 pt above the edge: that's padding inside the scroll view.
          .contentMargins(.bottom, T.pad, for: .scrollContent)
          .clipShape(UnevenRoundedRectangle(cornerRadii: .init(topLeading: 12, bottomLeading: 0, bottomTrailing: 0, topTrailing: 12), style: .continuous))
          .onScrollGeometryChange(for: CGRect.self) { g in
            CGRect(x: g.contentOffset.y, y: g.contentSize.height, width: g.containerSize.height, height: 0)
          } action: { _, g in
            updateBar(offset: g.minX, content: g.minY, visible: g.width)
          }
          .onAppear {
            if let f = model.shelfFocus { proxy.scrollTo(f, anchor: .center) }
          }
          }
        }
      }
      // With the batch buttons, the list is clipped above them with 8 pt of empty space in between, as in Figma (section 09, Alex Dec 17).
      .frame(height: listH + (model.selecting ? 0 : T.pad), alignment: .top)
      .padding(.bottom, model.selecting ? 8 : 0)
      .padding(.horizontal, T.pad)
      .padding(.top, 8 + T.tabBarH)
      .overlay(alignment: .topTrailing) {
        // Scroll indicator in the island's right margin: 2.5 pt, 4 pt from the edge, doesn't shift the rows.
        if let bar, !items.isEmpty {
          Capsule()
            .fill(Color.white.opacity(scrolling ? 0.28 : 0.16))
            .frame(width: 2.5, height: bar.h)
            .offset(x: -4, y: 8 + T.tabBarH + bar.top)
            .animation(DS.Motion.state, value: scrolling)
            .allowsHitTesting(false)
        }
      }
      if model.selecting {
        BatchBar(model: model, controller: controller)
          .padding(.horizontal, T.pad)
          .padding(.bottom, T.pad)
          .transition(.opacity.combined(with: .offset(y: 6)))
      }
    }
    .foregroundStyle(.white)
    .frame(width: T.expandedWidth, height: Self.height(count: items.count, selected: model.shelfSelection.count), alignment: .top)
    .clipped()
  }

  private func updateBar(offset: CGFloat, content: CGFloat, visible: CGFloat) {
    guard content > visible + 1 else { bar = nil; return }
    let h = max(24, visible * visible / content)
    let t = min(max(offset / (content - visible), 0), 1) * (visible - h)
    let first = bar == nil
    bar = (t, h)
    guard !first else { return }
    scrolling = true
    idle?.cancel()
    let w = DispatchWorkItem { scrolling = false }
    idle = w
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.7, execute: w)
  }
}

/// "Deleted · Undo": at the bottom of the shelf for 6 s after deleting.
struct UndoPill: View {
  let name: String
  let action: () -> Void
  var body: some View {
    HStack(spacing: 10) {
      Text(L("Удалено")).foregroundStyle(.white.opacity(0.6))
      Text(name).foregroundStyle(.white.opacity(0.9)).lineLimit(1).truncationMode(.middle).frame(maxWidth: 160)
      Button(action: action) {
        Text(L("Вернуть")).fontWeight(.semibold).foregroundStyle(.white)
          .padding(.horizontal, 10).frame(height: 24)
          .background(Capsule().fill(DS.Fill.tonal))
          .contentShape(Capsule())
      }
      .buttonStyle(PressStyle(scale: 0.92))
    }
    .font(DS.Typo.label)
    .padding(.leading, 12).padding(.trailing, 4)
    .frame(height: 32)
    .background(Capsule().fill(DS.Solid.low).overlay(Capsule().strokeBorder(Color.white.opacity(0.1), lineWidth: 1)).shadow(color: .black.opacity(0.5), radius: 10, y: 4))
    .fixedSize()
  }
}

/// A single row works as before, with the system onDrag. A row selected in a batch starts an AppKit session for all files at once
/// (NSItemProvider holds only one file), with a stacked preview and a counter.
struct RowDrag: ViewModifier {
  let item: ShelfItem
  @Bindable var model: IslandModel
  let controller: IslandController
  let batch: Bool
  @State private var started = false

  func body(content: Content) -> some View {
    if batch {
      content.gesture(DragGesture(minimumDistance: 4).onChanged { _ in
        guard !started else { return }
        started = true
        BatchDrag.start(model: model, controller: controller)
      }.onEnded { _ in started = false })
    } else {
      content.onDrag {
        // Out as a real file, text or HEX: into Figma, Telegram, Slack, onto the desktop.
        model.store.draggingOut = true
        return model.store.provider(for: item)
      } preview: {
        ShelfThumb(item: item, w: 52, h: 40)
      }
    }
  }
}

final class BatchDrag: NSObject, NSDraggingSource {
  static let shared = BatchDrag()
  weak var model: IslandModel?

  @MainActor static func start(model: IslandModel, controller: IslandController) {
    guard let view = controller.panel.contentView, let ev = NSApp.currentEvent else { return }
    let items = model.selectedItems
    guard !items.isEmpty else { return }
    shared.model = model
    let stack = stackImage(items)
    let p = view.convert(ev.locationInWindow, from: nil)
    var drags: [NSDraggingItem] = []
    for (i, it) in items.enumerated() {
      let w: NSPasteboardWriting
      if let u = ShelfActions.fileURL(for: it) { w = u as NSURL } else { w = (it.hex ?? it.text ?? it.name) as NSString }
      let d = NSDraggingItem(pasteboardWriter: w)
      if i == 0 {
        d.setDraggingFrame(NSRect(x: p.x - 20, y: p.y - stack.size.height + 16, width: stack.size.width, height: stack.size.height), contents: stack)
      } else {
        d.setDraggingFrame(NSRect(x: p.x, y: p.y, width: 1, height: 1), contents: NSImage(size: NSSize(width: 1, height: 1)))
      }
      drags.append(d)
    }
    model.store.draggingOut = true
    model.batchDragging = true
    let s = view.beginDraggingSession(with: drags, event: ev, source: shared)
    s.draggingFormation = .none
    s.animatesToStartingPositionsOnCancelOrFail = true
  }

  /// A stack of up to three offset previews and a blue counter in the corner (Figma, "Batch · dragging out").
  @MainActor static func stackImage(_ items: [ShelfItem]) -> NSImage {
    let view = ZStack(alignment: .topTrailing) {
      ZStack {
        ForEach(Array(items.prefix(3).enumerated().reversed()), id: \.offset) { i, it in
          ShelfThumb(item: it, w: 64, h: 48)
            .shadow(color: .black.opacity(0.35), radius: 6, y: 3)
            .rotationEffect(.degrees(Double(i) * -4))
            .offset(x: CGFloat(i) * -5, y: CGFloat(i) * 5)
        }
      }
      .padding(14)
      Text("\(items.count)")
        .font(DS.Typo.labelStrong)
        .foregroundStyle(.white)
        .frame(minWidth: 20, minHeight: 20)
        .background(Circle().fill(DS.Palette.blue))
        .padding(4)
    }
    .environment(\.colorScheme, .dark)
    let r = ImageRenderer(content: view)
    r.scale = NSScreen.main?.backingScaleFactor ?? 2
    return r.nsImage ?? NSImage(size: NSSize(width: 92, height: 76))
  }

  func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
    context == .outsideApplication ? .copy : []
  }

  func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
    model?.batchDragging = false
    model?.store.draggingOut = false
  }
}

/// Batch mark on the preview corner: a blue circle with a checkmark when selected, an empty ring otherwise.
struct SelectMark: View {
  let on: Bool
  var body: some View {
    ZStack {
      Circle().fill(on ? DS.Palette.blue : Color.black.opacity(0.5))
      Circle().strokeBorder(on ? Color.white : Color.white.opacity(0.6), lineWidth: 1.5)
      if on {
        CheckMark().stroke(.white, style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round)).frame(width: 9, height: 9)
          .transition(.scale(scale: 0.5).combined(with: .opacity))
      }
    }
    .frame(width: 16, height: 16)
    .animation(T.spring(T.press), value: on)
  }
}

/// Batch bar at the bottom of the island: three full-width icons, labels as a tooltip with the count.
struct BatchBar: View {
  static let h: CGFloat = 40
  @Bindable var model: IslandModel
  let controller: IslandController

  var body: some View {
    let n = model.shelfSelection.count
    HStack(spacing: 8) {
      BarButton(icon: "copy-linear", tip: L("Скопировать (%d)", n), edge: .left) {
        model.store.copy(model.selectedItems)
        model.holdOpen()
        model.clearSelection()
      }
      BarButton(icon: "share-mac", tip: L("Поделиться (%d)", n), edge: .none) {
        ShelfActions.share(model.selectedItems, controller: controller)
      }
      BarButton(icon: "trash-bin-minimalistic-linear", tip: L("Удалить (%d)", n), edge: .right) {
        let it = model.selectedItems
        model.holdOpen()
        model.clearSelection()
        model.store.remove(it)
      }
    }
    .frame(height: Self.h)
  }

  struct BarButton: View {
    enum Edge { case none, left, right }
    let icon: String
    let tip: String
    let edge: Edge
    let action: () -> Void
    @State private var hover = false
    var body: some View {
      let shape = UnevenRoundedRectangle(
        topLeadingRadius: 12, bottomLeadingRadius: edge == .left ? T.rInner : 12,
        bottomTrailingRadius: edge == .right ? T.rInner : 12, topTrailingRadius: 12, style: .continuous)
      Button(action: action) {
        Solar(icon, size: 18)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .background(shape.fill(Color.white.opacity(hover ? 0.16 : 0.1)))
          .contentShape(shape)
      }
      .buttonStyle(PressStyle(scale: 0.94))
      .onHover { h in withAnimation(DS.Motion.hover) { hover = h } }
      .islandTip(tip)
    }
  }
}

/// Clearing the shelf: rows melt one by one from top to bottom.
struct VanishFX: ViewModifier {
  let order: Int?
  /// Restore: the reveal order (a row becomes visible with a delay, in order from top to bottom).
  var inOrder: Int? = nil
  func body(content: Content) -> some View {
    let on = order != nil
    content
      // A row melts: transparency, a light blur, slightly smaller and floating up. The jerk didn't come from here:
      // the list flashed again when the clear flag was reset before the rows left the layout.
      .opacity(on ? 0 : 1)
      .blur(radius: on && !T.reducedMotion ? 4 : 0)
      .scaleEffect(on && !T.reducedMotion ? 0.94 : 1)
      .offset(y: on && !T.reducedMotion ? -10 : 0)
      .animation(on
        ? .timingCurve(0.4, 0, 0.7, 0.2, duration: ShelfStore.vanishDur).delay(Double(order ?? 0) * ShelfStore.vanishStep)
        : inOrder.map { .timingCurve(0.2, 0.7, 0.3, 1, duration: ShelfStore.vanishDur + 0.06).delay(Double($0) * ShelfStore.vanishStep) },
        value: on)
  }
}

struct ArriveFX: ViewModifier {
  let on: Bool
  func body(content: Content) -> some View {
    content.opacity(on ? 1 : 0).offset(y: on || T.reducedMotion ? 0 : -10).scaleEffect(on ? 1 : 0.98)
  }
}

/// "Background removed" slides out of the source row and settles above it.
struct LiftFX: ViewModifier {
  let on: Bool
  func body(content: Content) -> some View {
    content.opacity(on ? 1 : 0).offset(y: on || T.reducedMotion ? 0 : 54).scaleEffect(on || T.reducedMotion ? 1 : 0.9)
  }
}

struct LeaveFX: ViewModifier {
  let on: Bool
  func body(content: Content) -> some View {
    content.opacity(on ? 1 : 0).offset(x: on || T.reducedMotion ? 0 : 24)
  }
}

/// Tile button: 10% background on hover, springs when pressed.
struct HoverTileStyle: ButtonStyle {
  var radius: CGFloat = 8
  var on = false
  @State private var hover = false

  func makeBody(configuration: Configuration) -> some View {
    // No background at rest; hover 10%, pressed and active 14%.
    configuration.label
      .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Color.white.opacity(on || configuration.isPressed ? 0.14 : hover ? 0.1 : 0)))
      .scaleEffect(configuration.isPressed && !T.reducedMotion ? 0.86 : 1)
      .animation(T.spring(T.press), value: configuration.isPressed)
      .onHover { hover = $0 }
  }
}

struct ShelfRow: View {
  let item: ShelfItem
  let last: Bool
  @Bindable var model: IslandModel
  let controller: IslandController
  @State private var hover = false

  var body: some View {
    let bottom: CGFloat = last ? T.rInner : 12
    let shape = UnevenRoundedRectangle(cornerRadii: .init(topLeading: 12, bottomLeading: bottom, bottomTrailing: bottom, topTrailing: 12), style: .continuous)
    HStack(spacing: 10) {
      ZStack(alignment: .topLeading) {
        ShelfThumb(item: item, w: 52, h: 40, r: .init(topLeading: 6, bottomLeading: last ? 14 : 6, bottomTrailing: 6, topTrailing: 6))
        if model.selecting { SelectMark(on: selected).offset(x: -5, y: -5).transition(.scale(scale: 0.6).combined(with: .opacity)) }
        if item.busy {
          // Processing: a ring over the preview.
          RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(Color.white, lineWidth: 1.5)
            .frame(width: 56, height: 44)
            .phaseAnimator([1.0, 0.5]) { v, p in v.opacity(p) } animation: { _ in DS.Motion.pulse }
        }
      }
      VStack(alignment: .leading, spacing: 2) {
        AiName(item: item)
        if let p = item.progress {
          // Quick action: "Compressing · 62%" and a thin progress bar (Figma, flow 11).
          VStack(alignment: .leading, spacing: 4) {
            Text("\(item.progressLabel ?? "") · \(Int(p * 100))%")
              .font(.system(size: 12).monospacedDigit()).foregroundStyle(.white.opacity(0.55))
            GeometryReader { g in
              ZStack(alignment: .leading) {
                Capsule().fill(DS.Fill.tonal)
                Capsule().fill(Color.white).frame(width: g.size.width * p)
              }
            }
            .frame(height: 2)
          }
          .transition(.opacity)
        } else if let f = item.flash {
          HStack(spacing: 4) {
            if f == L("Скопировано") { Solar("check-circle-bold", size: 13, color: DS.Palette.green) }
            Text(f).font(.system(size: 12)).foregroundStyle(.white.opacity(0.75))
          }
          .transition(.opacity)
        } else {
          HStack(spacing: 6) {
            KindLine(item: item)
            if item.pinned {
              Image(systemName: "pin.fill").font(.system(size: 10)).accessibilityLabel(L("Закреплено"))
            } else {
              TimelineView(.periodic(from: .now, by: 60)) { context in
                let minutes = max(1, Int(ceil((Double(Prefs.shared.keepHours) * 3600 - context.date.timeIntervalSince(item.created)) / 60)))
                Text(minutes >= 60 ? L("Осталось %d ч", minutes / 60) : L("Осталось %d мин", minutes))
                  .font(.system(size: 11).monospacedDigit()).foregroundStyle(DS.Ink.tertiary)
              }.fixedSize()
            }
          }
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      // Actions right on the row, no popover (Alex, Dec 16): 2–3 buttons depending on the item type.
      // Without hover they're not there at all, and the text takes the full row width (Alex, Dec 17).
      if hover {
        HStack(spacing: 2) {
          ForEach(actions, id: \.icon) { a in
            IconTileButton(icon: a.icon, size: a.size, help: a.help, action: a.run)
          }
        }
        .fixedSize()
        .transition(.opacity)
      }
    }
    .animation(DS.Motion.hover, value: hover)
    .padding(.leading, 6)
    .padding(.trailing, 10)
    .frame(height: ShelfPage.rowH)
    .background(shape.fill(selected
      ? DS.Palette.blue.opacity(hover ? 0.32 : 0.24)
      : Color.white.opacity(hover || model.shelfFocus == item.id ? 0.1 : 0)))
    .animation(DS.Motion.state, value: model.shelfFocus)
    .animation(DS.Motion.hover, value: selected)
    .animation(T.spring(T.press), value: model.selecting)
    .opacity(model.batchDragging && selected ? 0.4 : 1)
    .contentShape(shape)
    // Batch: ⌘-click adds, ⇧-click selects a range; in batch mode a regular click also selects.
    // Double-click on media opens Quick Look, like Space (Alex, Dec 17).
    .onTapGesture(count: 2) {
      // Don't hold the island: Quick Look is a separate window, the island closes as usual when the pointer leaves (Alex, Dec 17).
      guard !model.selecting, ShelfActions.fileURL(for: item) != nil else { return }
      ShelfActions.quickLook(item)
    }
    .onTapGesture {
      let f = NSEvent.modifierFlags
      model.shelfClick(item.id, cmd: f.contains(.command), shift: f.contains(.shift))
    }
    .onHover { h in
      hover = h
      if h && model.shelfFocus != item.id { model.shelfFocus = nil }
      if h { model.shelfHover = item.id } else if model.shelfHover == item.id { model.shelfHover = nil }
    }
    // Swipe left (two fingers): the row slides away, a red "Delete" behind it.
    .offset(x: swipe)
    .background(alignment: .trailing) {
      if swipe < 0 {
        let full = -swipe > ShelfSwipe.deleteAt
        Button { model.holdOpen(); model.store.remove(item); model.shelfSwipe = nil } label: {
          Solar("trash-bin-minimalistic-linear", size: 18)
            .frame(width: max(0, -swipe - 6), height: ShelfPage.rowH)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(shape.fill(DS.Palette.red))
        .frame(width: max(0, -swipe - 6), alignment: .trailing)
        .animation(DS.Motion.hover, value: full)
      }
    }
    .animation(model.shelfSwipe?.tracking == true ? nil : T.spring(T.contentIn), value: swipe)
    .contextMenu { ShelfMenuItems(item: item, controller: controller) }
    .modifier(RowDrag(item: item, model: model, controller: controller, batch: selected && model.shelfSelection.count > 1))
  }

  private var selected: Bool { model.shelfSelection.contains(item.id) }

  private var swipe: CGFloat { model.shelfSwipe?.id == item.id ? model.shelfSwipe!.dx : 0 }

  private struct RowAction { let icon: String; let size: CGFloat; let help: String; let run: () -> Void }

  /// The row shows what's needed almost always: "Copy" first, "Remove background" for images with an object,
  /// "Open" for links, "Show in Finder" for files. "Copy text" and the rest are in the right-click menu
  /// (Alex, Dec 16: for a screenshot with text, copying the text isn't the main thing).
  private var actions: [RowAction] {
    let store = ShelfStore.shared
    let it = item
    var a: [RowAction] = []
    a.append(RowAction(icon: "copy-linear", size: 15, help: L("Скопировать")) { store.copy(it); store.flash(it, L("Скопировано")) })
    if it.hasSubject && !it.busy { a.append(RowAction(icon: "remove-bg", size: 15, help: L("Удалить фон")) { store.removeBackground(it) }) }
    if let u = it.qr { a.append(RowAction(icon: "qr-code-linear", size: 15, help: L("Открыть ссылку из QR")) { NSWorkspace.shared.open(u) }) }
    if let t = it.text?.trimmingCharacters(in: .whitespacesAndNewlines), !t.contains(" "), t.hasPrefix("http"), let u = URL(string: t) {
      a.append(RowAction(icon: "arrow-right-up-linear", size: 15, help: L("Открыть ссылку")) { NSWorkspace.shared.open(u) })
    }
    if let u = it.fileURL { a.append(RowAction(icon: "folder-open-linear", size: 15, help: L("Показать в Finder")) { NSWorkspace.shared.activateFileViewerSelecting([u]) }) }
    return Array(a.prefix(3))
  }

  private var hints: [String] {
    var h: [String] = []
    if item.hasSubject { h.append("remove-bg") }
    if item.qr != nil { h.append("qr-code-linear") }
    if !(item.lines ?? []).isEmpty { h.append("text-selection-linear") }
    return h
  }
}

/// The row's system menu: always the same, unavailable items greyed out.
struct ShelfMenuItems: View {
  let item: ShelfItem
  let controller: IslandController

  var body: some View {
    let store = ShelfStore.shared
    let hasText = !(item.lines ?? []).isEmpty
    Button(item.pinned ? L("Открепить") : L("Закрепить на полке")) {
      item.pinned.toggle()
      store.save()
    }
    Button(L("Быстрый просмотр")) { ShelfActions.quickLook(item) }
      .keyboardShortcut(.space, modifiers: [])
    Button(L("Скопировать")) {
      store.copy(item)
      store.flash(item, L("Скопировано"))
    }
    .keyboardShortcut("c")
    Button(L("Скопировать текст")) { store.copyText(item) }
      .keyboardShortcut("c", modifiers: [.command, .shift])
      .disabled(!hasText)
    Button(L("Открыть ссылку из QR")) { if let u = item.qr { NSWorkspace.shared.open(u) } }
      .disabled(item.qr == nil)
    Divider()
    let quick = ShelfStore.quickActions(for: item)
    if !quick.isEmpty {
      Menu(L("Формат изображения")) {
        ForEach([QuickAction.toPNG, .toJPG, .toWebP], id: \.self) { action in
          Button(action.title) { controller.model.holdOpen(); store.run(action, on: item) }
            .disabled(item.progress != nil || !quick.contains { $0.0 == action && $0.1 })
        }
      }
      Menu(L("Быстрые действия")) {
        ForEach(Array(quick.filter { ![QuickAction.toPNG, .toJPG, .toWebP].contains($0.0) }.enumerated()), id: \.offset) { i, q in
          // Groups as in Figma: compression · format · size.
          if i > 0, [QuickAction.toWebP, .half].contains(q.0) { Divider() }
          Button(q.0.title) { controller.model.holdOpen(); store.run(q.0, on: item) }
            .disabled(!q.1 || item.progress != nil)
        }
      }
    }
    Button(L("Удалить фон")) { store.removeBackground(item) }
      .disabled(!item.hasSubject || item.busy)
    Button(L("Переименовать по содержимому")) { Task { await store.rename(item) } }
      .disabled(!hasText)
    Divider()
    Button(L("Показать в Finder")) { if let u = item.fileURL { NSWorkspace.shared.activateFileViewerSelecting([u]) } }
      .keyboardShortcut("r")
      .disabled(item.fileURL == nil)
    ShareMenuItems(items: ShelfActions.fileURL(for: item).map { [$0] } ?? [item.text ?? item.hex ?? item.name], controller: controller)
    Divider()
    Button(L("Убрать с полки")) { controller.model.holdOpen(); store.remove(item) }
      .keyboardShortcut(.delete, modifiers: [])
  }
}

// MARK: - Quick Look and Share

final class ShelfActions: NSObject, QLPreviewPanelDataSource {
  static let shared = ShelfActions()
  private var urls: [URL] = []

  /// A file for an item without one (text, colour), in a temporary folder.
  static func fileURL(for item: ShelfItem) -> URL? {
    if let u = item.fileURL { return u }
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("Komori", isDirectory: true)
    try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    if let t = item.text {
      let u = tmp.appendingPathComponent("\(item.id.uuidString.prefix(6)).txt")
      try? t.write(to: u, atomically: true, encoding: .utf8)
      return u
    }
    if let c = item.color {
      let img = NSImage(size: NSSize(width: 512, height: 512), flipped: false) { r in
        c.setFill()
        r.fill()
        return true
      }
      if let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) {
        let u = tmp.appendingPathComponent("\(item.name.replacingOccurrences(of: "#", with: "")).png")
        try? png.write(to: u)
        return u
      }
    }
    return nil
  }

  static func quickLookURL(_ u: URL) {
    guard let p = QLPreviewPanel.shared() else { return }
    shared.urls = [u]
    p.dataSource = shared
    p.reloadData()
    NSApp.activate()
    p.makeKeyAndOrderFront(nil)
  }

  static func quickLook(_ item: ShelfItem) {
    guard let u = fileURL(for: item), let p = QLPreviewPanel.shared() else { return }
    shared.urls = [u]
    p.dataSource = shared
    p.reloadData()
    NSApp.activate()
    p.makeKeyAndOrderFront(nil)
  }

  static func share(_ item: ShelfItem, controller: IslandController) { share([item], controller: controller) }

  static func share(_ items: [ShelfItem], controller: IslandController) {
    guard let view = controller.panel.contentView else { return }
    var objs: [Any] = []
    for item in items {
      if let u = fileURL(for: item) { objs.append(u) }
      else if let t = item.text ?? item.hex { objs.append(t) }
    }
    let picker = NSSharingServicePicker(items: objs)
    let m = controller.panel.mouseLocationOutsideOfEventStream
    let pt = view.convert(m, from: nil)
    picker.show(relativeTo: NSRect(x: pt.x - 1, y: pt.y - 1, width: 2, height: 2), of: view, preferredEdge: .minY)
  }

  func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { urls.count }
  func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! { urls[index] as NSURL }
}


/// The eyedropper in the shelf header looks like the tabs on the left (26×24, 7% plate on hover, Linear icon 16,
/// 50% → 85%), but it's a button: no selected state, it sinks when pressed.
struct PipetteButton: View {
  let action: () -> Void
  var body: some View {
    // The diagonal eyedropper fills the square to the corners, so at 16 it looks bigger than the tabs; 14 matches them.
    let ok = Permissions.shared.state(.screen) == .granted
    IconTileButton(icon: "pipette-linear", size: 14, help: ok ? L("Пипетка: взять цвет с экрана") : L("Пипетка: нужен доступ к записи экрана"), action: action)
  }
}

/// Icon button in the tab style: 26×24, 7% plate on hover, icon 50% → 85%, sinks when pressed.
struct IconTileButton: View {
  let icon: String
  var size: CGFloat = 16
  let help: String
  var keys: String? = nil
  let action: () -> Void
  @State private var hover = false

  var body: some View {
    Button(action: action) {
      ZStack {
        RoundedRectangle(cornerRadius: 7, style: .continuous)
          .fill(DS.Fill.plateHover)
          .opacity(hover ? 1 : 0)
        Solar(icon, size: T.headIcon)
          .opacity(hover ? T.headIconHover : T.headIconDim)
      }
      .frame(width: 26, height: 24)
      .contentShape(Rectangle())
      .onHover { h in withAnimation(DS.Motion.hover(entering: h)) { hover = h } }
    }
    .buttonStyle(PressStyle(scale: 0.86))
    .islandTip(help, keys: keys)
  }
}
