import AppKit
import Quartz
import QuickLookThumbnailing
import SwiftUI

private let purple = Color(red: 0xC4 / 255, green: 0xA0 / 255, blue: 0xFF / 255)

func ageLabel(_ d: Date, now: Date = Date()) -> String {
  let s = now.timeIntervalSince(d)
  if s < 60 { return L("только что") }
  if s < 3600 { return L("%d мин", Int(s / 60)) }
  return L("%d ч", Int(s / 3600))
}

// MARK: - Превью

/// Шахматка под прозрачным PNG.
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
      Color(white: 0.115)
      if item.transparentBG { Checker() }
      if let c = item.color {
        Color(nsColor: c)
      } else if let img = item.thumbnail, item.kind != .file && item.kind != .pdf || item.thumbnail?.size.width ?? 0 > 40 {
        framed(img)
      } else if item.source == .figma, let t = item.tint.flatMap(NSColor.init(hex:)) {
        // Копия из Figma без картинки: заглушка в главный цвет слоя, поверх — значок типа (Alex, 17.12).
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
          .foregroundStyle(.white.opacity(0.85))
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

/// Картинка в слоте превью. Слот у всех один. Пропорция близка к слоту (×0,6…×1,6: для строки 52×40 это ≈ 3:4…2:1) —
/// заполняем и режем по точке фокуса; экстремальная (баннер, длинный скрин), без фона, SVG и PDF —
/// вписываем целиком на ровную подложку.
struct FittedThumb: View {
  let image: NSImage
  let w: CGFloat
  let h: CGFloat
  var focus: CGPoint?
  var fitOnly = false
  var plain = false
  /// Крошечный слот (compact 22×22): вписанная картинка там — полоска, похожая на заглушку. Всегда заполняем.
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

/// «иконка типа · Тип · подробности · источник», 12 pt белым 45%.
struct KindLine: View {
  let item: ShelfItem
  /// Откуда пришло, в строке не показываем (Alex, 17.12).
  var withSource = false

  var body: some View {
    HStack(spacing: 4) {
      KindIcon(kind: item.kind, size: 12)
      // Результат быстрого действия: «WEBP · 1,2 МБ → 286 КБ · −77%» — формат вместо «Картинка», без источника.
      let result = item.source == .komori && item.detail.contains("→")
      let ext = item.fileURL?.pathExtension.uppercased() ?? ""
      let title = item.label ?? (item.kind == .image && !ext.isEmpty ? (ext == "WEBP" ? "WebP" : ext) : item.kind.title)
      Text([title, item.detail, withSource && !result ? item.source.long : ""].filter { !$0.isEmpty }.joined(separator: " · "))
        .lineLimit(1)
        .truncationMode(.tail)
    }
    .font(.system(size: 12))
    .foregroundStyle(.white.opacity(0.45))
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

/// Имя элемента; если придумано по содержимому — рядом ✦, смена имени плавная.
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
    .animation(.spring(response: 0.42, dampingFraction: 0.86), value: item.name)
  }
}

struct NameFX: ViewModifier {
  let on: Bool
  let dy: CGFloat
  func body(content: Content) -> some View {
    content.opacity(on ? 1 : 0).offset(y: T.reducedMotion ? 0 : dy).blur(radius: on ? 0 : 3)
  }
}

// MARK: - Баннер прилёта и compact

struct ShelfBannerView: View {
  let item: ShelfItem
  var count = 1
  @State private var shown = false

  /// Пачка: верхние элементы полки — то, что пришло разом.
  private var batch: [ShelfItem] { Array(ShelfStore.shared.items.prefix(count)) }

  var body: some View {
    VStack(spacing: 0) {
      // Верхняя строка — только в «ушах»: под камерой ничего не рисуем.
      HStack {
        HStack(spacing: 5) {
          Solar(item.source.icon, size: 14, color: .white.opacity(0.55))
          Text(item.source.short)
        }
        Spacer()
      }
      .font(.system(size: 12, weight: .semibold))
      .foregroundStyle(.white.opacity(0.55))
      .frame(height: 32)

      HStack(spacing: 12) {
        ZStack {
          // Пачка — веер: под верхним превью ещё одно, повёрнутое.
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
              .font(.system(size: 15, weight: .bold)).lineLimit(1)
            Text(Array(NSOrderedSet(array: batch.map { $0.label ?? $0.kind.title })).compactMap { $0 as? String }.joined(separator: ", "))
              .font(.system(size: 12)).foregroundStyle(.white.opacity(0.45)).lineLimit(1)
          } else {
            // Длинное имя бежит с затуханием краёв, без «…».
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
      ShelfThumb(item: item, w: T.compactSlot, h: T.compactSlot, r: .init(topLeading: 7, bottomLeading: 7, bottomTrailing: 7, topTrailing: 7), alwaysFill: true)
      Spacer(minLength: 0)
      // Пачка — счётчик справа вместо значка типа.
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

/// Compact «Пипетка»: пока идёт системный выбор цвета.
struct PickerCompactView: View {
  let width: CGFloat
  /// Цвет под лупой; пока курсор ещё не над экраном — нет.
  let live: NSColor?

  var body: some View {
    HStack(spacing: 0) {
      Solar("pipette-linear", size: 16)
        .frame(width: T.compactSlot, height: T.compactSlot)
      Spacer(minLength: 0)
      // Справа живой образец: HEX и кружок цвета под курсором, меняются вместе с лупой.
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

// MARK: - Зона приёма

struct ShelfDropView: View {
  let drop: DropState

  static func looksLikeScreenshot(_ url: URL?) -> Bool {
    guard let n = url?.lastPathComponent.lowercased() else { return false }
    return n.hasPrefix("снимок экрана") || n.hasPrefix("screenshot") || n.hasPrefix("cleanshot")
  }

  /// «1 файл», «3 файла», «5 файлов»; для картинок — «картинка/картинки/картинок».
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
      .font(.system(size: 12, weight: .semibold))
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
            .font(.system(size: 14, weight: .medium))
            .lineLimit(1).minimumScaleFactor(0.85)
            .contentTransition(.opacity)
          HStack(spacing: 4) {
            if many { Solar(drop.allImages ? "gallery-linear" : "file-linear", size: 12).opacity(0.45) } else { KindIcon(kind: drop.kind, size: 12) }
            Text(many ? drop.detail : [drop.kind.title, drop.detail].filter { !$0.isEmpty }.joined(separator: " · ")).lineLimit(1)
          }
          .font(.system(size: 12))
          .foregroundStyle(.white.opacity(0.45))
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
        // Карман AirDrop — только для файлов (Figma, флоу 11).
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

/// Превью одного файла 80×50 (r8): Quick Look; картинки — как в строке полки (скриншот от левого верхнего угла),
/// SVG/PDF/прочее — вписаны целиком, без искажения пропорций.
private struct DropThumb: View {
  let url: URL?
  let kind: ShelfItem.Kind
  @State private var thumb: NSImage?
  var body: some View {
    ZStack {
      Color(white: 0.115)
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

/// Веер (Figma 172:23933): до трёх превью 80×50, задняя +7°, средняя −7°, передняя 0°, тень 6/2;
/// белый счётчик 20 справа сверху. Разные пропорции и типы — у каждого превью свои правила вписывания.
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

// MARK: - Страница «Полка»

struct ShelfPage: View {
  @Bindable var model: IslandModel
  let controller: IslandController
  @State private var bar: (top: CGFloat, h: CGFloat)?
  @State private var scrolling = false
  @State private var idle: DispatchWorkItem?

  static let rowH: CGFloat = 52
  static let gap: CGFloat = 2
  /// Пустая полка — как панель таймера: 132, остров 184 (Alex, 17.12). Заглушка по центру.
  static let emptyH: CGFloat = 132
  /// Видно 4,5 строки — половинка снизу сама говорит «тут есть ещё».
  static let viewport: CGFloat = 4 * (rowH + gap) + 30

  static func listHeight(_ n: Int) -> CGFloat {
    n == 0 ? emptyH : min(CGFloat(n) * rowH + CGFloat(n - 1) * gap, viewport)
  }

  static func height(count n: Int, selected: Int = 0) -> CGFloat {
    // Шапка 32 + капсула вкладок 32 + 8 + список + низ 12 (без отступа у картинок) + панель пачки.
    32 + T.tabBarH + 8 + listHeight(n) + T.pad + (selected > 0 ? 8 + BatchBar.h : 0)
  }

  var body: some View {
    let items = model.store.items
    let listH = Self.listHeight(items.count)
    VStack(spacing: 0) {
      HStack(spacing: 0) {
        Spacer()
        if model.selecting {
          // Пачка: вместо кнопок — счётчик (Figma, раздел 09).
          Text(L("Выбрано %d", model.shelfSelection.count))
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.white.opacity(0.6))
            .contentTransition(.numericText())
            .frame(height: 24)
            .padding(.trailing, 4)
            .transition(.opacity)
        } else {
        // Очистить всю полку: без подтверждения, 6 с можно вернуть.
        // После очистки эта же кнопка — «Вернуть», висит, пока на полку не ляжет новое.
        // Удалили строку, пачку или всю полку — эта же кнопка становится «Вернуть» (Alex, 16.12):
        // своё место в шапке, ничего не перекрывает. Строку и пачку можно вернуть 6 с, полку — пока не легло новое.
        if let u = model.store.undo {
          IconTileButton(icon: "undo-left-linear", size: 15, help: u.all ? L("Вернуть полку") : L("Вернуть: %@", u.label), keys: "⌘Z") {
            model.holdOpen(); model.store.restoreRemoved()
          }
            .transition(.opacity)
        } else if !items.isEmpty {
          IconTileButton(icon: "trash-bin-minimalistic-linear", size: 15, help: L("Очистить полку")) { model.holdOpen(); model.store.removeAll() }
            .transition(.opacity)
        }
        // Камера iPhone рядом с пипеткой (Figma, флоу 13).
        IPhoneCameraButton(controller: controller)
        PipetteButton { controller.pickColor() }
        }
      }
      .animation(.easeOut(duration: 0.15), value: model.selecting)
      // Зеркально вкладкам слева: тот же отступ от края и сверху.
      .padding(.trailing, T.pad)
      .padding(.top, 4)
      .frame(height: 32, alignment: .top)
      .frame(height: 32)

      ZStack(alignment: .topTrailing) {
        if items.isEmpty {
          VStack(alignment: .center, spacing: 4) {
            Text(L("Полка пустая")).font(.system(size: 14, weight: .medium))
            Text(L("Скриншоты, экспорт из Figma и скопированное лягут сюда сами. Или перетащи файл к камере."))
              .font(.system(size: 12))
              .foregroundStyle(.white.opacity(0.45))
              .fixedSize(horizontal: false, vertical: true)
          }
          // Поля как у остального контента: слева по краю вкладок (T.pad от края острова), снизу T.pad.
          .multilineTextAlignment(.center)
          .padding(.horizontal, T.pad + 8)
          .frame(maxWidth: .infinity, minHeight: Self.emptyH, maxHeight: Self.emptyH, alignment: .center)
          .onAppear { bar = nil }
          // Пустая полка проявляется мягко, вместе с посадкой острова, а не вспышкой.
          .transition(.asymmetric(
            insertion: .opacity.combined(with: .offset(y: 4)).animation(.easeOut(duration: 0.3).delay(0.1)),
            removal: .opacity.animation(.easeOut(duration: 0.12))))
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
                    // Растаявшие при очистке строки уже невидимы — убираем без своей анимации.
                    removal: model.store.vanish[it.id] != nil
                      ? .identity
                      : .modifier(active: LeaveFX(on: false), identity: LeaveFX(on: true))
                  ))
                  .modifier(VanishFX(order: model.store.vanish[it.id] ?? model.store.appear[it.id], inOrder: model.store.appearOrder[it.id]))

              }
            }
          }
          .scrollIndicators(.never)
          // Список доходит до самого низа острова: снизу его режет край острова, а не своя рамка с отступом.
          // В покое последняя строка стоит над краем на привычные 12 pt — это поле внутри прокрутки.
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
      // С кнопками пачки список обрезается над ними, между — 8 pt пустоты, как в Figma (раздел 09, Alex 17.12).
      .frame(height: listH + (model.selecting ? 0 : T.pad), alignment: .top)
      .padding(.bottom, model.selecting ? 8 : 0)
      .padding(.horizontal, T.pad)
      .padding(.top, 8 + T.tabBarH)
      .overlay(alignment: .topTrailing) {
        // Ползунок в правом поле острова: 2.5 pt, в 4 pt от края, строки не сдвигает.
        if let bar, !items.isEmpty {
          Capsule()
            .fill(Color.white.opacity(scrolling ? 0.28 : 0.16))
            .frame(width: 2.5, height: bar.h)
            .offset(x: -4, y: 8 + T.tabBarH + bar.top)
            .animation(.easeOut(duration: 0.25), value: scrolling)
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

/// «Удалено · Вернуть»: внизу полки 6 с после удаления.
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
          .background(Capsule().fill(Color.white.opacity(0.14)))
          .contentShape(Capsule())
      }
      .buttonStyle(PressStyle(scale: 0.92))
    }
    .font(.system(size: 12, weight: .medium))
    .padding(.leading, 12).padding(.trailing, 4)
    .frame(height: 32)
    .background(Capsule().fill(Color(white: 0.11)).overlay(Capsule().strokeBorder(Color.white.opacity(0.1), lineWidth: 1)).shadow(color: .black.opacity(0.5), radius: 10, y: 4))
    .fixedSize()
  }
}

/// Одна строка — как раньше, системным onDrag. Выбранная в пачке — AppKit-сессией сразу на все файлы
/// (у NSItemProvider один файл), с превью-стопкой и счётчиком.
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
        // Наружу — как настоящий файл, текст или HEX: в Figma, Telegram, Slack, на рабочий стол.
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

  /// Стопка до трёх превью со сдвигом и синий счётчик в углу (Figma, «Пачка · тащу наружу»).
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
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(.white)
        .frame(minWidth: 20, minHeight: 20)
        .background(Circle().fill(Color(red: 0.04, green: 0.52, blue: 1)))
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

/// Отметка пачки на углу превью: у выбранной — синий круг с галочкой, у прочих — пустое кольцо.
struct SelectMark: View {
  let on: Bool
  var body: some View {
    ZStack {
      Circle().fill(on ? Color(red: 0.04, green: 0.52, blue: 1) : Color.black.opacity(0.5))
      Circle().strokeBorder(on ? Color.white : Color.white.opacity(0.6), lineWidth: 1.5)
      if on {
        Image(systemName: "checkmark").font(.system(size: 8, weight: .bold)).foregroundStyle(.white)
          .transition(.scale(scale: 0.5).combined(with: .opacity))
      }
    }
    .frame(width: 16, height: 16)
    .animation(T.spring(T.press), value: on)
  }
}

/// Панель пачки внизу острова: три иконки на всю ширину, подписи — тултипом с числом.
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
      .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
      .islandTip(tip)
    }
  }
}

/// Очистка полки: строка тает по очереди сверху вниз.
struct VanishFX: ViewModifier {
  let order: Int?
  /// Возврат: очередь проявления (строка становится видимой с задержкой по порядку сверху вниз).
  var inOrder: Int? = nil
  func body(content: Content) -> some View {
    let on = order != nil
    content
      // Строка тает: прозрачность, лёгкое размытие, чуть уменьшается и всплывает. Рывок был не отсюда:
      // список вспыхивал заново, когда флаг очистки снимался раньше, чем строки уходили из раскладки.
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

/// «Без фона» выезжает из исходной строки и встаёт над ней.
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

/// Кнопка-плитка: фон 10% при наведении, пружинит при нажатии.
struct HoverTileStyle: ButtonStyle {
  var radius: CGFloat = 8
  var on = false
  @State private var hover = false

  func makeBody(configuration: Configuration) -> some View {
    // В покое фона нет; наведение — 10%, нажатие и активная — 14%.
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
          // Идёт обработка: кольцо над превью.
          RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(Color.white, lineWidth: 1.5)
            .frame(width: 56, height: 44)
            .phaseAnimator([1.0, 0.5]) { v, p in v.opacity(p) } animation: { _ in .easeInOut(duration: 0.3) }
        }
      }
      VStack(alignment: .leading, spacing: 2) {
        AiName(item: item)
        if let p = item.progress {
          // Быстрое действие: «Сжимаю · 62%» и тонкая полоска (Figma, флоу 11).
          VStack(alignment: .leading, spacing: 4) {
            Text("\(item.progressLabel ?? "") · \(Int(p * 100))%")
              .font(.system(size: 12).monospacedDigit()).foregroundStyle(.white.opacity(0.55))
            GeometryReader { g in
              ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.14))
                Capsule().fill(Color.white).frame(width: g.size.width * p)
              }
            }
            .frame(height: 2)
          }
          .transition(.opacity)
        } else if let f = item.flash {
          Text(f).font(.system(size: 12)).foregroundStyle(.white.opacity(0.75)).transition(.opacity)
        } else {
          KindLine(item: item)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      // Действия сразу на строке, без поповера (Alex, 16.12): 2–3 кнопки под тип элемента.
      // Без наведения их нет совсем, и текст занимает всю ширину строки (Alex, 17.12).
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
    .animation(.easeOut(duration: 0.18), value: hover)
    .padding(.leading, 6)
    .padding(.trailing, 10)
    .frame(height: ShelfPage.rowH)
    .background(shape.fill(selected
      ? Color(red: 0.04, green: 0.52, blue: 1).opacity(hover ? 0.32 : 0.24)
      : Color.white.opacity(hover || model.shelfFocus == item.id ? 0.1 : 0)))
    .animation(.easeOut(duration: 0.2), value: model.shelfFocus)
    .animation(.easeOut(duration: 0.15), value: selected)
    .animation(T.spring(T.press), value: model.selecting)
    .opacity(model.batchDragging && selected ? 0.4 : 1)
    .contentShape(shape)
    // Пачка: ⌘-клик добавляет, ⇧-клик — диапазон; в режиме пачки обычный клик тоже отмечает.
    // Двойной клик по медиа — быстрый просмотр, как Space (Alex, 17.12).
    .onTapGesture(count: 2) {
      // Остров не держим: просмотр — отдельное окно, остров закрывается как обычно, когда курсор ушёл (Alex, 17.12).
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
    // Свайп влево (двумя пальцами): строка уезжает, за ней красная «Удалить».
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
        .background(shape.fill(Color(red: 1, green: 0.27, blue: 0.23)))
        .frame(width: max(0, -swipe - 6), alignment: .trailing)
        .animation(.easeOut(duration: 0.15), value: full)
      }
    }
    .animation(model.shelfSwipe?.tracking == true ? nil : T.spring(T.contentIn), value: swipe)
    .contextMenu { ShelfMenuItems(item: item, controller: controller) }
    .modifier(RowDrag(item: item, model: model, controller: controller, batch: selected && model.shelfSelection.count > 1))
  }

  private var selected: Bool { model.shelfSelection.contains(item.id) }

  private var swipe: CGFloat { model.shelfSwipe?.id == item.id ? model.shelfSwipe!.dx : 0 }

  private struct RowAction { let icon: String; let size: CGFloat; let help: String; let run: () -> Void }

  /// На строке — то, что нужно почти всегда: «Скопировать» первым, у картинок с объектом «Удалить фон»,
  /// у ссылок «Открыть», у файлов «Показать в Finder». «Скопировать текст» и прочее — в правом клике
  /// (Alex, 16.12: у скриншота с текстом копирование текста не главное).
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

/// Системное меню строки: одинаковое всегда, недоступное — серым.
struct ShelfMenuItems: View {
  let item: ShelfItem
  let controller: IslandController

  var body: some View {
    let store = ShelfStore.shared
    let hasText = !(item.lines ?? []).isEmpty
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
      Menu(L("Быстрые действия")) {
        ForEach(Array(quick.enumerated()), id: \.offset) { i, q in
          // Группы как в Figma: сжатие · формат · размер.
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

// MARK: - Быстрый просмотр и «Поделиться»

final class ShelfActions: NSObject, QLPreviewPanelDataSource {
  static let shared = ShelfActions()
  private var urls: [URL] = []

  /// Файл для элемента без файла (текст, цвет) — во временной папке.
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


/// Пипетка в шапке полки — как вкладки слева (26×24, плашка 7% по наведению, иконка Linear 16,
/// 50% → 85%), но это кнопка: без выбранного состояния, по нажатию проседает.
struct PipetteButton: View {
  let action: () -> Void
  var body: some View {
    // Диагональная пипетка заполняет квадрат до углов — на 16 она оптически крупнее вкладок; 14 — вровень.
    IconTileButton(icon: "pipette-linear", size: 14, help: L("Пипетка: взять цвет с экрана"), action: action)
  }
}

/// Кнопка-иконка в стиле вкладок: 26×24, плашка 7% по наведению, иконка 50% → 85%, проседает по нажатию.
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
          .fill(Color.white.opacity(0.07))
          .opacity(hover ? 1 : 0)
        Solar(icon, size: T.headIcon)
          .opacity(hover ? T.headIconHover : T.headIconDim)
      }
      .frame(width: 26, height: 24)
      .contentShape(Rectangle())
      .onHover { h in withAnimation(.easeOut(duration: h ? 0.12 : 0.2)) { hover = h } }
    }
    .buttonStyle(PressStyle(scale: 0.86))
    .islandTip(help, keys: keys)
  }
}
