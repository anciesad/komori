import AppKit
import KomoriCore
import SwiftUI

/// Widgets tab (Figma, flow 15): half-width and full-width tiles, edit mode via the pencil
/// (gear and minus on tiles, "Add widget"), the gallery, the widget page, searchable lists and details.
struct WidgetsPage: View {
  @Bindable var model: IslandModel
  var store = WidgetStore.shared

  static let top: CGFloat = 32 + 8

  /// Height of the content under the header and the limit past which it scrolls.
  static func content(_ s: WidgetStore) -> (h: CGFloat, cap: CGFloat) {
    switch s.mode {
    case .view:
      if s.items.isEmpty && s.removed == nil { return (WidgetEmpty.h, 400) }
      return (list(s) + undo(s), 332)
    case .edit:
      return (list(s) + undo(s), 416)
    case .gallery: return (WidgetGallery.height, 400)
    case .settings: return (s.draft.map { WidgetSettings.height($0) } ?? 100, 416)
    case .picker:
      return (34 + 8 + WidgetPickerView.listHeight(s.picker?.rows ?? []), 400)
    case .detail: return (s.detailItem.map { WidgetDetail.height($0) } ?? 100, 400)
    }
  }

  /// The scrollable part: in edit mode tiles and "Add widget"; on the tab, tiles only.
  static func list(_ s: WidgetStore) -> CGFloat {
    let g = WidgetLayout(s.items, roundLast: false).height
    return s.mode == .edit ? g + (g > 0 ? 8 : 0) + 44 : g
  }

  /// The Undo bar is pinned to the bottom under the list and doesn't cover it: 40 and an 8 gap.
  static func undo(_ s: WidgetStore) -> CGFloat {
    s.removed == nil ? 0 : 40 + (list(s) > 0 ? 8 : 0)
  }

  static func height(_ s: WidgetStore) -> CGFloat {
    let c = content(s)
    return top + min(c.h, c.cap) + T.pad
  }

  var body: some View {
    let c = Self.content(store)
    let h = min(c.h, c.cap)
    VStack(spacing: 0) {
      head
      ZStack(alignment: .top) {
        switch store.mode {
        case .view, .edit:
          tiles(scroll: c.h > c.cap, h: h)
        case .gallery:
          WidgetGallery(store: store).transition(.islandContent)
        case .settings:
          WidgetSettings(store: store, model: model, scroll: c.h > c.cap, h: h).transition(.islandContent)
        case .picker:
          WidgetPickerView(store: store).transition(.islandContent)
        case .detail:
          WidgetDetail(store: store, model: model).transition(.islandContent)
        }
      }
      .frame(width: T.expandedWidth, height: h, alignment: .top)
      .padding(.top, 8)
      Spacer(minLength: 0)
    }
    .foregroundStyle(.white)
    .frame(width: T.expandedWidth, height: Self.height(store), alignment: .top)
    .onAppear { store.show("page", true) }
    .onDisappear { store.show("page", false) }
  }

  /// Right ear: the pencil, "Done" in edit mode, the gear on the details page.
  private var head: some View {
    HStack(spacing: 0) {
      Spacer()
      switch store.mode {
      case .view:
        if !store.items.isEmpty {
          IconTileButton(icon: "pen-linear", size: 14, help: L("Изменить виджеты")) { model.holdOpen(); store.startEdit() }
            .transition(.opacity.combined(with: .scale(scale: 0.8)))
        }
      case .edit:
        Button { model.holdOpen(); store.done() } label: {
          Text(L("Готово")).font(DS.Typo.labelStrong)
            .padding(.horizontal, 12)
            .frame(height: 24)
            .background(Capsule(style: .continuous).fill(DS.Fill.tonal))
            .contentShape(Capsule())
        }
        .buttonStyle(PressStyle(scale: 0.94))
        .transition(.opacity.combined(with: .scale(scale: 0.8)))
      case .detail:
        IconTileButton(icon: "settings-linear", size: 14, help: L("Настроить")) { if let id = store.detail { model.holdOpen(); store.configure(id) } }
          .transition(.opacity.combined(with: .scale(scale: 0.8)))
      default:
        EmptyView()
      }
    }
    .padding(.trailing, T.pad)
    .padding(.top, 4)
    .frame(height: 32, alignment: .top)
  }

  @ViewBuilder
  private func tiles(scroll: Bool, h: CGFloat) -> some View {
    let edit = store.mode == .edit
    if store.items.isEmpty && !edit && store.removed == nil {
      WidgetEmpty(store: store).transition(.islandContent)
    } else {
      let layout = WidgetLayout(store.items, roundLast: !edit && store.removed == nil)
      // The Undo bar sits under the list, outside the scroll view: the list just gets shorter.
      let undo = Self.undo(store)
      let listH = max(0, h - undo)
      // Without the Undo bar the list reaches the very bottom of the island, like the shelf: when scrolling, the tiles
      // go under the island edge, not under a 12 pt black margin. The margin itself is inside the scroll view.
      let open = store.removed == nil
      VStack(spacing: 0) {
      ScrollView(.vertical) {
        VStack(spacing: 0) {
          WidgetGrid(layout: layout, edit: edit, store: store, model: model)
          if edit {
            WidgetAddTile(last: store.removed == nil) { model.holdOpen(); store.openGallery() }
              .padding(.top, layout.height > 0 ? 8 : 0)
              .transition(.opacity.combined(with: .scale(scale: 0.96)))
          }
        }
        .padding(.horizontal, T.pad)
      }
      .scrollIndicators(.never)
      .contentMargins(.bottom, open ? T.pad : 0, for: .scrollContent)
      .scrollClipDisabled()
      .scrollDisabled(!scroll)
      .mask(WScrollMask(open: open))
      .frame(width: T.expandedWidth, height: listH + (open ? T.pad : 0))
      if let r = store.removed {
        WidgetUndoBar(removed: r, store: store)
          .padding(.top, undo - 40)
          .transition(.opacity.combined(with: .offset(y: 12)))
      }
      }
      .frame(width: T.expandedWidth, height: h, alignment: .top)
      .transition(.islandContent)
    }
  }
}

/// Scroll mask: across the full island width (the tiles' minus buttons stick out past the edge).
/// open: the list goes to the bottom of the island and the island clips it; otherwise the bottom is rounded above the Undo bar.
struct WScrollMask: Shape {
  var open = true
  var radius: CGFloat = 12
  func path(in r: CGRect) -> Path {
    if open { return Path(CGRect(x: 0, y: -8, width: r.width, height: r.height + 8)) }
    var p = Path(CGRect(x: 0, y: -8, width: r.width, height: max(0, r.height - 20) + 8))
    let low = CGRect(x: T.pad, y: max(0, r.height - 44), width: max(0, r.width - 2 * T.pad), height: min(44, r.height))
    p.addPath(UnevenRoundedRectangle(cornerRadii: .init(topLeading: 0, bottomLeading: radius, bottomTrailing: radius, topTrailing: 0), style: .continuous).path(in: low))
    return p
  }
}

// MARK: - Empty state

struct WidgetEmpty: View {
  static let h: CGFloat = 110 + 8 + 34
  var store: WidgetStore
  @State private var hover = false

  var body: some View {
    VStack(spacing: 8) {
      VStack(spacing: 4) {
        Solar("widget-add-linear", size: 28).opacity(0.35).padding(.bottom, 6)
        Text(L("Здесь будут твои виджеты")).font(DS.Typo.body).foregroundStyle(DS.Ink.strong)
        Text(L("курсы, погода, нагрузка Mac или своя Быстрая команда")).font(DS.Typo.label).foregroundStyle(DS.Ink.tertiary)
          .multilineTextAlignment(.center).lineLimit(2)
      }
      .padding(.horizontal, 18)
      .frame(width: WidgetLayout.width, height: 110)
      Button { store.openGallery() } label: {
        HStack(spacing: 6) {
          Solar("add-circle-linear", size: 14).opacity(0.6)
          Text(L("Добавить виджет")).font(DS.Typo.labelStrong)
        }
        .frame(width: WidgetLayout.width, height: 34)
        .background(UnevenRoundedRectangle(cornerRadii: .init(topLeading: 12, bottomLeading: T.rInner, bottomTrailing: T.rInner, topTrailing: 12), style: .continuous)
          .fill(Color.white.opacity(hover ? 0.1 : 0.06)))
        .contentShape(Rectangle())
      }
      .buttonStyle(PressStyle(scale: 0.97))
      .onHover { h in withAnimation(DS.Motion.hover) { hover = h } }
    }
  }
}

// MARK: - Tile grid

struct WidgetGrid: View {
  let layout: WidgetLayout
  let edit: Bool
  var store: WidgetStore
  let model: IslandModel

  var body: some View {
    ZStack(alignment: .topLeading) {
      // Where the tile was picked up from: a dashed outline.
      if let d = store.drag, let cell = layout.cells.first(where: { $0.id == d.id }) {
        WidgetCell.shape(cell).strokeBorder(Color.white.opacity(0.3), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
          .frame(width: cell.rect.width, height: cell.rect.height)
          .offset(x: cell.rect.minX, y: cell.rect.minY)
      }
      ForEach(layout.cells) { cell in
        if let cfg = store.items.first(where: { $0.id == cell.id }) {
          let drag = store.drag?.id == cell.id ? store.drag : nil
          WidgetCell(cfg: cfg, cell: cell, edit: edit, cells: layout.cells, store: store, model: model)
            .frame(width: cell.rect.width, height: cell.rect.height)
            .offset(x: drag.map { $0.at.x - $0.grab.width } ?? cell.rect.minX, y: drag.map { $0.at.y - $0.grab.height } ?? cell.rect.minY)
            .zIndex(drag != nil ? 10 : 0)
            .transition(.scale(scale: 0.9).combined(with: .opacity))
        }
      }
    }
    .frame(width: WidgetLayout.width, height: layout.height, alignment: .topLeading)
    .coordinateSpace(.named("wgrid"))
  }
}

struct WidgetCell: View {
  let cfg: WidgetConfig
  let cell: WidgetLayout.Cell
  let edit: Bool
  let cells: [WidgetLayout.Cell]
  var store: WidgetStore
  let model: IslandModel
  @State private var hover = false

  static func shape(_ c: WidgetLayout.Cell) -> UnevenRoundedRectangle {
    UnevenRoundedRectangle(cornerRadii: .init(topLeading: 12, bottomLeading: c.bl, bottomTrailing: c.br, topTrailing: 12), style: .continuous)
  }

  var body: some View {
    let shape = Self.shape(cell)
    let dragging = store.drag?.id == cfg.id
    let flash = store.flash == cfg.id
    // In edit mode tiles are only dragged; settings open with one button, the gear (Alex, Dec 20).
    let tappable = !edit && [.crypto, .weather, .load, .pr, .custom, .calendar].contains(cfg.kind)
    WidgetTile(cfg: cfg)
      .environment(\.widgetEdit, edit)
      .background {
        if dragging {
          shape.fill(DS.Solid.low)
        } else {
          shape.fill(Color.white.opacity(hover && tappable ? 0.1 : 0.06))
        }
      }
      .overlay {
        shape.strokeBorder(Color.white.opacity(dragging ? 0.08 : flash ? 0.5 : 0), lineWidth: flash ? 1.5 : 1)
      }
      .overlay(alignment: .topTrailing) {
        if edit && !dragging {
          WidgetGear { model.holdOpen(); store.configure(cfg.id) }
            .padding(8)
            .transition(.scale(scale: 0.5).combined(with: .opacity))
        }
      }
      .overlay(alignment: .topLeading) {
        if edit && !dragging {
          WidgetMinus { model.holdOpen(); store.remove(cfg.id) }
          .offset(x: -6, y: -6)
          .transition(.scale(scale: 0.5).combined(with: .opacity))
        }
      }
      .contentShape(shape)
      .rotationEffect(.degrees(dragging ? -2 : 0))
      .shadow(color: .black.opacity(dragging ? 0.5 : 0), radius: 14, y: 8)
      .onHover { h in withAnimation(DS.Motion.hover) { hover = h } }
      .onTapGesture { tap() }
      .gesture(edit ? reorder : nil)
      .contextMenu { WidgetMenu(cfg: cfg, store: store, model: model) }
  }

  private var reorder: some Gesture {
    DragGesture(minimumDistance: 5, coordinateSpace: .named("wgrid"))
      .onChanged { v in
        // Remember the grab point once: after that the tile's cell moves while the finger keeps the same spot.
        let grab = store.drag?.id == cfg.id ? store.drag!.grab
          : CGSize(width: v.startLocation.x - cell.rect.minX, height: v.startLocation.y - cell.rect.minY)
        if store.drag == nil { model.holdOpen(30) }
        store.dragMoved(cfg.id, at: v.location, grab: grab, cells: cells)
      }
      .onEnded { _ in
        model.holdOpen()
        store.dragEnded()
      }
  }

  private func tap() {
    if edit { return }
    model.holdOpen()
    switch cfg.kind {
    case .crypto, .weather, .load: store.openDetail(cfg.id)
    case .pr:
      if let k = GitHubFeed.key(cfg), let u = GitHubFeed.shared.prs[k]?.url { NSWorkspace.shared.open(u) }
    case .custom: ShortcutFeed.shared.run(cfg)
    case .calendar:
      // No access: ask for it; access granted: open the calendar tab.
      if CalendarStore.shared.access { model.setPage(.calendar) } else { CalendarStore.shared.allow(); CalendarFeed.shared.load() }
    default: break
    }
  }
}

/// Gear on a tile in edit mode: a 24×22 r7 plate, like the header buttons. The only way into widget settings.
struct WidgetGear: View {
  let action: () -> Void
  @State private var hover = false
  var body: some View {
    let hover = hover || WidgetStore.shared.debugHover
    Button(action: action) {
      RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.white.opacity(hover ? 0.18 : 0.08))
        .frame(width: 24, height: 22)
        .overlay { Solar("settings-linear", size: 13).opacity(hover ? 1 : T.headIconDim) }
        .contentShape(Rectangle().inset(by: -4))
    }
    .buttonStyle(PressStyle(scale: 0.86))
    .onHover { h in withAnimation(DS.Motion.hover(entering: h)) { self.hover = h } }
    .islandTip(L("Настроить"))
  }
}

/// Minus on a tile in edit mode: a dark grey 20 circle with a black outline (separates it from the tile), red under the pointer.
struct WidgetMinus: View {
  let action: () -> Void
  @State private var hover = false
  var body: some View {
    let hover = hover || WidgetStore.shared.debugHover
    Button(action: action) {
      Circle().fill(hover ? WFmt.red : DS.Solid.high)
        .frame(width: 18, height: 18)
        .overlay { Capsule().fill(Color.white.opacity(hover ? 1 : 0.85)).frame(width: 8, height: 1.75) }
        .padding(2)
        .background(Circle().fill(Color.black))
        .contentShape(Circle().inset(by: -3))
    }
    .buttonStyle(PressStyle(scale: 0.85))
    .onHover { h in withAnimation(DS.Motion.hover(entering: h)) { self.hover = h } }
    .islandTip(L("Убрать"))
  }
}

/// Right-click on a tile: the same as in edit mode, without entering it.
struct WidgetMenu: View {
  let cfg: WidgetConfig
  var store: WidgetStore
  let model: IslandModel

  var body: some View {
    Button(L("Настроить…")) { model.holdOpen(); store.configure(cfg.id) }
    if !(cfg.kind == .custom && cfg["type"] == "image") {
      Menu(L("Размер")) {
        Toggle(L("Половина"), isOn: Binding(get: { cfg.size == .half }, set: { _ in model.holdOpen(); store.setSize(cfg.id, .half) }))
        Toggle(L("Во всю ширину"), isOn: Binding(get: { cfg.size == .full }, set: { _ in model.holdOpen(); store.setSize(cfg.id, .full) }))
      }
    }
    Toggle(L("В полосе плеера"), isOn: Binding(get: { cfg.strip }, set: { _ in store.toggleStrip(cfg.id) }))
      .disabled(!cfg.strip && store.stripFull)
    Divider()
    Button(store.mode == .edit ? L("Закончить правку") : L("Изменить виджеты")) {
      model.holdOpen()
      if store.mode == .edit { store.done() } else { store.startEdit() }
    }
    Button(L("Удалить"), role: .destructive) { model.holdOpen(); store.remove(cfg.id) }
  }
}

/// "Add widget": a dashed tile under the grid in edit mode.
struct WidgetAddTile: View {
  /// The last one on the page has island bottom corners (20); above the Undo bar the usual 12.
  var last = true
  let action: () -> Void
  @State private var hover = false
  var body: some View {
    let low = last ? T.rInner : 12
    let shape = UnevenRoundedRectangle(cornerRadii: .init(topLeading: 12, bottomLeading: low, bottomTrailing: low, topTrailing: 12), style: .continuous)
    Button(action: action) {
      HStack(spacing: 6) {
        Solar("add-circle-linear", size: 16)
        Text(L("Добавить виджет")).font(DS.Typo.bodyStrong)
      }
      .opacity(hover ? 1 : 0.7)
      .frame(width: WidgetLayout.width, height: 44)
      .background(shape.fill(Color.white.opacity(hover ? 0.06 : 0)))
      .overlay(shape.strokeBorder(Color.white.opacity(hover ? 0.35 : 0.22), style: StrokeStyle(lineWidth: 1, dash: [4, 4])))
      .contentShape(Rectangle())
    }
    .buttonStyle(PressStyle(scale: 0.97))
    .onHover { h in withAnimation(DS.Motion.hover) { hover = h } }
  }
}

/// The "Removed: … Undo" bar: 5 seconds after the minus.
struct WidgetUndoBar: View {
  let removed: WidgetStore.Removed
  var store: WidgetStore
  var body: some View {
    HStack(spacing: 8) {
      WKindIcon(cfg: removed.cfg, size: 22)
      Text(L("Убрано: %@", removed.cfg.kind.title)).font(DS.Typo.bodyStrong).lineLimit(1)
      Spacer(minLength: 4)
      Button { store.undoRemove() } label: {
        Text(L("Вернуть")).font(DS.Typo.labelStrong).foregroundStyle(.black)
          .padding(.horizontal, 12)
          .frame(height: 28)
          .background(UnevenRoundedRectangle(cornerRadii: .init(topLeading: 6, bottomLeading: 6, bottomTrailing: 14, topTrailing: 6), style: .continuous).fill(Color.white))
      }
      .buttonStyle(PressStyle(scale: 0.94))
    }
    .padding(.leading, 9)
    .padding(.trailing, 6)
    .frame(width: WidgetLayout.width, height: 40)
    .background(UnevenRoundedRectangle(cornerRadii: .init(topLeading: 12, bottomLeading: T.rInner, bottomTrailing: T.rInner, topTrailing: 12), style: .continuous).fill(DS.Fill.hover))
  }
}

// MARK: - Gallery

struct WidgetGallery: View {
  var store: WidgetStore
  @State private var hover: WidgetKind?

  var body: some View {
    let kinds = WidgetKind.gallery
    let w = (WidgetLayout.width - 12) / 3
    let rows = Self.rows
    VStack(spacing: 6) {
      ForEach(0..<rows, id: \.self) { r in
        HStack(spacing: 6) {
          ForEach(0..<3, id: \.self) { c in
            let i = r * 3 + c
            if i < kinds.count {
              let k = kinds[i]
              // Island bottom corners: the left tile of the last row and the right one, if the row is full.
              let shape = UnevenRoundedRectangle(cornerRadii: .init(topLeading: 12, bottomLeading: r == rows - 1 && c == 0 ? T.rInner : 12,
                                                                    bottomTrailing: r == rows - 1 && c == 2 ? T.rInner : 12, topTrailing: 12), style: .continuous)
              Button { store.pick(k) } label: {
                VStack(alignment: .leading, spacing: 0) {
                  icon(k)
                  Text(k.title).font(DS.Typo.labelStrong).lineLimit(1).minimumScaleFactor(0.8).padding(.top, 8)
                  Text(k.source).font(DS.Typo.caption).foregroundStyle(DS.Ink.tertiary).lineLimit(1).padding(.top, 2)
                }
                .padding(10)
                .frame(width: w, height: 84, alignment: .topLeading)
                .background(shape.fill(Color.white.opacity(hover == k ? 0.14 : 0.06)))
                .contentShape(Rectangle())
              }
              .buttonStyle(PressStyle(scale: 0.95))
              .onHover { h in withAnimation(DS.Motion.hover) { hover = h ? k : (hover == k ? nil : hover) } }
            }
          }
        }
        .frame(width: WidgetLayout.width, alignment: .leading)
      }
    }
    .frame(width: WidgetLayout.width)
  }

  static var rows: Int { (WidgetKind.gallery.count + 2) / 3 }
  static var height: CGFloat { CGFloat(rows) * 84 + CGFloat(rows - 1) * 6 }

  @ViewBuilder private func icon(_ k: WidgetKind) -> some View {
    switch k {
    case .crypto: WLogo(name: "logos-bitcoin", size: 26)
    case .rate:
      // A pair of flags: the dollar over the euro.
      ZStack(alignment: .leading) {
        WLogo(name: WCurrencies.flag("EUR"), size: 22).offset(x: 14)
        WLogo(name: "circle-flags-us", size: 22).overlay(Circle().stroke(Color.black, lineWidth: 2))
      }
      .frame(width: 36, height: 26, alignment: .leading)
    default: WBadge(icon: k.icon, size: 26)
    }
  }
}

// MARK: - Widget page

/// A system menu for short lists (coin, currency, interval), like the language menu in Translate.
final class WMenuTarget: NSObject {
  static let shared = WMenuTarget()
  private var actions: [() -> Void] = []

  func pop(_ items: [(title: String, on: Bool, action: () -> Void)]) {
    guard let e = NSApp.currentEvent, let v = e.window?.contentView else { return }
    let menu = NSMenu()
    actions = items.map(\.action)
    for (i, it) in items.enumerated() {
      let m = NSMenuItem(title: it.title, action: #selector(pick(_:)), keyEquivalent: "")
      m.target = self
      m.tag = i
      m.state = it.on ? .on : .off
      menu.addItem(m)
    }
    menu.popUp(positioning: nil, at: v.convert(e.locationInWindow, from: nil), in: v)
  }

  @objc private func pick(_ s: NSMenuItem) {
    guard actions.indices.contains(s.tag) else { return }
    actions[s.tag]()
  }
}

/// Setting row: title 13 Semibold, value 13 Regular 50%, chevron.
struct WRow: View {
  let title: String
  let value: String
  let action: () -> Void
  @State private var hover = false
  var body: some View {
    Button(action: action) {
      HStack(spacing: 6) {
        Text(title).font(DS.Typo.bodyStrong)
        Spacer(minLength: 8)
        Text(value).font(.system(size: 13)).foregroundStyle(.white.opacity(hover ? 0.8 : 0.5)).lineLimit(1)
        Solar("alt-arrow-right-linear", size: 12).opacity(0.4)
      }
      .frame(height: 36)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .onHover { h in withAnimation(DS.Motion.fadeOut) { hover = h } }
  }
}

/// A row with an input field: the value on the right.
struct WFieldRow: View {
  let title: String
  let prompt: String
  @Binding var text: String
  var bad = false
  var body: some View {
    HStack(spacing: 8) {
      Text(title).font(DS.Typo.bodyStrong).fixedSize()
      TextField("", text: $text, prompt: Text(prompt).foregroundStyle(.white.opacity(0.3)))
        .textFieldStyle(.plain)
        .font(.system(size: 13))
        .foregroundStyle(bad ? WFmt.red : .white.opacity(0.9))
        .tint(.white)
        .multilineTextAlignment(.trailing)
    }
    .frame(height: 36)
  }
}

/// A date in the field: 25.01.2027. Until it parses it's red and the value isn't touched.
struct WDateRow: View {
  let title: String
  let iso: String
  let onPick: (String) -> Void
  @State private var text = ""
  var body: some View {
    WFieldRow(title: title, prompt: "25.01.2027", text: $text, bad: !text.isEmpty && WFmt.parseDate(text) == nil)
      .onAppear { text = WFmt.fieldDate(iso) }
      .onChange(of: text) { _, t in if let d = WFmt.parseDate(t) { onPick(WFmt.iso.string(from: d)) } }
  }
}

struct WSwitch: View {
  let on: Bool
  var body: some View {
    Capsule().fill(on ? WFmt.green : Color.white.opacity(0.14))
      .frame(width: 32, height: 20)
      .overlay(alignment: on ? .trailing : .leading) { Circle().fill(Color.white).frame(width: 16, height: 16).padding(2) }
      .animation(T.spring(T.press), value: on)
  }
}

struct WToggleRow: View {
  let title: String
  var sub: String? = nil
  let on: Bool
  var disabled = false
  var height: CGFloat = 40
  let action: () -> Void
  var body: some View {
    Button(action: action) {
      HStack(spacing: 8) {
        Text(title).font(DS.Typo.bodyStrong)
        Spacer(minLength: 8)
        if let sub { Text(sub).font(.system(size: 11)).foregroundStyle(.white.opacity(0.4)) }
        WSwitch(on: on)
      }
      .frame(height: height)
      .contentShape(Rectangle())
      .opacity(disabled ? 0.5 : 1)
    }
    .buttonStyle(.plain)
    .disabled(disabled)
  }
}

/// Segments: background white 6% r12, padding 2; segment h28 r10, the selected one white 14%.
struct WSegment: View {
  let options: [(id: String, title: String)]
  let selected: String
  var bottom: CGFloat = 12
  let pick: (String) -> Void
  @Namespace private var ns
  var body: some View {
    HStack(spacing: 2) {
      ForEach(options, id: \.id) { o in
        let on = o.id == selected
        Button { pick(o.id) } label: {
          Text(o.title).font(DS.Typo.labelStrong).foregroundStyle(.white.opacity(on ? 1 : 0.55)).lineLimit(1)
            .frame(maxWidth: .infinity, minHeight: 28, maxHeight: 28)
            .background {
              if on {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                  .fill(Color.white.opacity(0.14).shadow(.inner(color: .white.opacity(0.1), radius: 0, x: 0, y: 1)))
                  .matchedGeometryEffect(id: "seg", in: ns)
              }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
      }
    }
    .padding(2)
    .background(UnevenRoundedRectangle(cornerRadii: .init(topLeading: 12, bottomLeading: bottom, bottomTrailing: bottom, topTrailing: 12), style: .continuous).fill(DS.Fill.card))
    .animation(T.spring(T.page), value: selected)
  }
}

/// A card with rows and dividers between them.
struct WCard: View {
  let rows: [AnyView]
  var bottom: CGFloat = 12
  var body: some View {
    VStack(spacing: 0) {
      ForEach(Array(rows.enumerated()), id: \.offset) { i, r in
        if i > 0 { Rectangle().fill(DS.Fill.chip).frame(height: 1) }
        r
      }
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 2)
    .background(UnevenRoundedRectangle(cornerRadii: .init(topLeading: 12, bottomLeading: bottom, bottomTrailing: bottom, topTrailing: 12), style: .continuous).fill(DS.Fill.card))
  }
}

struct WidgetSettings: View {
  var store: WidgetStore
  let model: IslandModel
  let scroll: Bool
  let h: CGFloat

  static func rowCount(_ c: WidgetConfig) -> Int {
    switch c.kind {
    case .crypto: 2
    case .rate: 4
    case .weather: c.size == .full ? 2 : 1
    case .load: 0
    case .custom: c["type"] == "number" && c.size == .full ? 4 : 3
    case .clocks: 3
    case .sun: 1
    case .countdown: 3
    case .pr: 2
    case .calendar: 0
    }
  }

  static func sizeChoice(_ c: WidgetConfig) -> Bool { !(c.kind == .custom && c["type"] == "image") }
  static func card(_ n: Int) -> CGFloat { n == 0 ? 0 : 4 + CGFloat(n) * 36 + CGFloat(n - 1) }
  static func options(_ c: WidgetConfig) -> CGFloat { 4 + (sizeChoice(c) ? 48 + 1 : 0) + 40 }

  static func height(_ c: WidgetConfig) -> CGFloat {
    let n = rowCount(c)
    return WidgetLayout.tileHeight(c) + 8 + (n > 0 ? card(n) + 8 : 0) + (c.kind == .custom ? 32 + 8 : 0) + options(c) + 8 + 36
  }

  var body: some View {
    if let c = store.draft {
      VStack(spacing: 8) {
        ScrollView(.vertical) { form(c) }
          .scrollIndicators(.never)
          .scrollDisabled(!scroll)
          .frame(height: max(0, h - 44))
          .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        buttons(c)
      }
      .frame(width: WidgetLayout.width, height: h, alignment: .top)
    }
  }

  private func form(_ c: WidgetConfig) -> some View {
    let full = c.effectiveSize == .full
    let rows = params(c)
    return VStack(spacing: 8) {
      // Live preview: the same tile that will go on the tab.
      WidgetTile(cfg: c)
        .frame(width: full ? WidgetLayout.width : WidgetLayout.halfW, height: WidgetLayout.tileHeight(c))
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(DS.Fill.card))
        .frame(maxWidth: .infinity)
      if !rows.isEmpty { WCard(rows: rows) }
      if c.kind == .custom {
        WSegment(options: [("number", L("Число")), ("text", L("Текст")), ("image", L("Картинка"))], selected: c["type"].isEmpty ? "number" : c["type"]) { t in
          model.holdOpen()
          store.edit { $0["type"] = t }
          if let d = store.draft { ShortcutFeed.shared.run(d) }
        }
        .frame(height: 32)
      }
      WCard(rows: optionRows(c))
    }
  }

  private func set(_ k: String, _ v: String) { model.holdOpen(); store.edit { $0[k] = v } }

  private func field(_ k: String) -> Binding<String> {
    Binding(get: { store.draft?[k] ?? "" }, set: { v in store.edit { $0[k] = v } })
  }

  private func params(_ c: WidgetConfig) -> [AnyView] {
    var rows: [AnyView] = []
    switch c.kind {
    case .crypto:
      // There are hundreds of coins, so a searchable list; a coin has two or three currencies, so a system menu.
      rows.append(AnyView(WRow(title: L("Монета"), value: WCoins.name(c["coin"])) { model.holdOpen(); store.openPicker(.coin) }))
      rows.append(AnyView(WRow(title: L("Валюта"), value: c["cur"]) {
        WMenuTarget.shared.pop(WCoins.quotes(c["coin"]).map { cur in (cur, cur == c["cur"], { set("cur", cur) }) })
      }))
    case .rate:
      // Any currency against any: up to three currencies and one to convert into.
      // Always three currencies: a half tile shows the first, a wide tile and the player chip show all.
      let keys = ["cur", "cur2", "cur3"]
      let names = [L("Валюта"), L("Вторая"), L("Третья")]
      for (i, k) in keys.enumerated() {
        rows.append(AnyView(WRow(title: names[i], value: WCurrencies.name(c[k])) { model.holdOpen(); store.openPicker(.currency(k)) }))
      }
      rows.append(AnyView(WRow(title: L("Цена в"), value: WCurrencies.name(WRate.to(c))) { model.holdOpen(); store.openPicker(.currency("to")) }))
    case .weather:
      rows.append(AnyView(WRow(title: L("Город"), value: WWeather.city(c)) { model.holdOpen(); store.openPicker(.city) }))
      if c.size == .full {
        rows.append(AnyView(WToggleRow(title: L("Прогноз по часам"), on: c["hours"] == "1", height: 36) { set("hours", c["hours"] == "1" ? "" : "1") }))
      }
    case .load: break
    case .custom:
      rows.append(AnyView(WRow(title: L("Команда"), value: c["cmd"].isEmpty ? L("выбрать") : c["cmd"]) { model.holdOpen(); store.openPicker(.shortcut) }))
      rows.append(AnyView(WFieldRow(title: L("Подпись"), prompt: L("как назвать"), text: field("label"))))
      let every = Int(c["every"]) ?? 15
      rows.append(AnyView(WRow(title: L("Запускать"), value: Self.every(every)) {
        WMenuTarget.shared.pop([5, 15, 30, 60, 180].map { m in (Self.every(m), m == every, { set("every", "\(m)") }) })
      }))
      if c["type"] == "number" && c.size == .full {
        rows.append(AnyView(WFieldRow(title: L("Цель"), prompt: L("необязательно"), text: field("goal"))))
      }
    case .clocks:
      // Always three cities: a half tile shows the first, a wide tile and the player chip show all.
      let keys = ["tz1", "tz2", "tz3"]
      let names = [L("Город"), L("Второй"), L("Третий")]
      for (i, k) in keys.enumerated() {
        rows.append(AnyView(WRow(title: names[i], value: WFmt.city(c[k])) { model.holdOpen(); store.openPicker(.zone(k)) }))
      }
    case .sun:
      rows.append(AnyView(WRow(title: L("Город"), value: WWeather.city(c)) { model.holdOpen(); store.openPicker(.city) }))
    case .countdown:
      rows.append(AnyView(WFieldRow(title: L("Название"), prompt: L("чего ждём"), text: field("title"))))
      rows.append(AnyView(WDateRow(title: L("Дата"), iso: c["date"]) { v in store.edit { $0["date"] = v } }))
      rows.append(AnyView(WDateRow(title: L("Считать с"), iso: c["from"]) { v in store.edit { $0["from"] = v } }))
    case .pr:
      rows.append(AnyView(WFieldRow(title: L("Репозиторий"), prompt: L("owner/repo или ссылка на PR"), text: field("repo"))))
      rows.append(AnyView(WFieldRow(title: L("Номер"), prompt: "42", text: field("num"))))
    case .calendar: break
    }
    return rows
  }

  static func every(_ m: Int) -> String {
    switch m {
    case 60: L("каждый час")
    case 180: L("каждые 3 часа")
    default: L("каждые %d минут", m)
    }
  }

  private func optionRows(_ c: WidgetConfig) -> [AnyView] {
    var rows: [AnyView] = []
    if Self.sizeChoice(c) {
      rows.append(AnyView(
        HStack(spacing: 8) {
          Text(L("Размер")).font(DS.Typo.bodyStrong)
          Spacer(minLength: 8)
          WSegment(options: [("half", L("Половина")), ("full", L("Вся ширина"))], selected: c.size.rawValue) { v in
            model.holdOpen()
            store.edit { $0.size = v == "full" ? .full : .half }
          }
          .frame(width: 190, height: 32)
        }
        .frame(height: 48)
      ))
    }
    // Up to three widgets in the strip: a fourth can't be turned on.
    let saved = store.items.first { $0.id == c.id }?.strip ?? false
    let busy = !c.strip && !saved && store.stripFull
    rows.append(AnyView(WToggleRow(title: L("В полосе плеера"), sub: busy ? L("занято 3 из 3") : nil, on: c.strip, disabled: busy) {
      store.edit { $0.strip.toggle() }
    }))
    return rows
  }

  private func buttons(_ c: WidgetConfig) -> some View {
    HStack(spacing: 8) {
      if store.draftNew {
        WBigButton(title: L("Добавить"), primary: true, radii: .init(topLeading: 12, bottomLeading: T.rInner, bottomTrailing: T.rInner, topTrailing: 12)) {
          model.holdOpen(); store.saveDraft()
        }
      } else {
        WBigButton(title: L("Удалить"), primary: false, radii: .init(topLeading: 12, bottomLeading: T.rInner, bottomTrailing: 12, topTrailing: 12)) {
          model.holdOpen(); store.remove(c.id)
        }
        WBigButton(title: L("Сохранить"), primary: true, radii: .init(topLeading: 12, bottomLeading: 12, bottomTrailing: T.rInner, topTrailing: 12)) {
          model.holdOpen(); store.saveDraft()
        }
      }
    }
    .frame(height: 36)
  }
}

struct WBigButton: View {
  let title: String
  let primary: Bool
  let radii: RectangleCornerRadii
  let action: () -> Void
  @State private var hover = false
  var body: some View {
    Button(action: action) {
      Text(title).font(DS.Typo.bodyStrong)
        .foregroundStyle(primary ? Color.black : WFmt.red)
        .frame(maxWidth: .infinity, minHeight: 36, maxHeight: 36)
        .background(UnevenRoundedRectangle(cornerRadii: radii, style: .continuous).fill(primary ? Color.white.opacity(hover ? 0.9 : 1) : Color.white.opacity(hover ? 0.1 : 0.06)))
        .contentShape(Rectangle())
    }
    .buttonStyle(PressStyle(scale: 0.97))
    .onHover { h in withAnimation(DS.Motion.hover) { hover = h } }
  }
}

// MARK: - Searchable list

struct WidgetPickerView: View {
  var store: WidgetStore
  @State private var text = ""
  @FocusState private var focused: Bool

  var body: some View {
    let p = store.picker
    let rows = p?.rows ?? []
    let scroll = Self.total(rows) > 5 * 47
    VStack(spacing: 8) {
      HStack(spacing: 8) {
        Solar("magnifer-linear", size: 16).opacity(0.5)
        TextField("", text: $text, prompt: Text(p?.prompt ?? "").foregroundStyle(.white.opacity(0.3)))
          .textFieldStyle(.plain)
          .font(.system(size: 13))
          .foregroundStyle(.white.opacity(0.9))
          .tint(.white)
          .focused($focused)
      }
      .padding(.horizontal, 12)
      .frame(height: 34)
      .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(DS.Fill.chip))

      Group {
        if rows.isEmpty {
          Text(emptyText(p)).font(DS.Typo.label).foregroundStyle(DS.Ink.tertiary)
            .multilineTextAlignment(.center).padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 47, maxHeight: 47)
        } else {
          ScrollView(.vertical) {
            LazyVStack(spacing: 0) {
              ForEach(rows) { r in
                if r.header {
                  Text(r.title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.4))
                    .padding(.horizontal, 12).padding(.top, 6)
                    .frame(maxWidth: .infinity, minHeight: Self.headerH, maxHeight: Self.headerH, alignment: .leading)
                } else {
                  WPickRow(row: r, icon: icon(p)) { store.choose(r) }
                }
              }
            }
          }
          .scrollIndicators(.never)
          .scrollDisabled(!scroll)
          .contentMargins(.bottom, scroll ? T.pad : 0, for: .scrollContent)
          // A new query: the list starts from the top again.
          .id(p?.query ?? "")
        }
      }
      // A long list goes to the very bottom of the island (like the shelf): it's clipped by the island edge, not by a black margin.
      .frame(height: Self.listHeight(rows) + (scroll ? T.pad : 0))
      .background(Color.white.opacity(0.06))
      .clipShape(UnevenRoundedRectangle(cornerRadii: .init(topLeading: 12, bottomLeading: scroll ? 0 : T.rInner, bottomTrailing: scroll ? 0 : T.rInner, topTrailing: 12), style: .continuous))
    }
    .frame(width: WidgetLayout.width, height: 34 + 8 + Self.listHeight(rows), alignment: .top)
    .onChange(of: text) { _, t in store.search(t) }
    .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { focused = true } }
  }

  static let headerH: CGFloat = 30
  private static func total(_ rows: [WidgetPicker.Row]) -> CGFloat { rows.reduce(0) { $0 + ($1.header ? headerH : 47) } }
  /// List height: by rows, but no more than five; after that it scrolls.
  static func listHeight(_ rows: [WidgetPicker.Row]) -> CGFloat { max(47, min(5 * 47, total(rows))) }

  private func icon(_ p: WidgetPicker?) -> String {
    switch p?.kind {
    case .shortcut: "layers-minimalistic-bold"
    case .zone: "clock-circle-bold"
    default: "map-point-bold"
    }
  }

  private func emptyText(_ p: WidgetPicker?) -> String {
    if p?.loading == true { return p?.kind == .shortcut ? L("Читаю список команд") : L("Ищу") }
    if p?.kind == .coin { return L("Такой монеты на Coinbase нет") }
    if p?.kind == .shortcut { return ShortcutFeed.shared.names.isEmpty ? L("Команд нет. Собери её в приложении «Команды».") : L("Ничего не найдено") }
    return L("Ничего не найдено")
  }
}

private struct WPickRow: View {
  let row: WidgetPicker.Row
  let icon: String
  let action: () -> Void
  @State private var hover = false
  var body: some View {
    Button(action: action) {
      HStack(spacing: 10) {
        if row.logo.isEmpty { WBadge(icon: icon, size: 26) } else { WLogo(name: row.logo, size: 26) }
        VStack(alignment: .leading, spacing: 1) {
          Text(row.title).font(DS.Typo.bodyStrong).lineLimit(1)
          if !row.sub.isEmpty { Text(row.sub).font(.system(size: 11)).foregroundStyle(DS.Ink.secondary).lineLimit(1) }
        }
        Spacer(minLength: 4)
        if row.on { Solar("check-circle-bold", size: 20) }
      }
      .padding(.horizontal, 12)
      .frame(height: 47)
      .background(Color.white.opacity(hover ? 0.06 : 0))
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .onHover { h in hover = h }
  }
}

// MARK: - Details (tap on a tile)

struct WidgetDetail: View {
  var store: WidgetStore
  let model: IslandModel

  static func height(_ c: WidgetConfig) -> CGFloat {
    switch c.kind {
    case .crypto: 207 + 8 + 32
    case .weather: 143 + 8 + 73
    case .load: 73 + 8 + WLoadList.h
    default: 100
    }
  }

  var body: some View {
    if let c = store.detailItem {
      VStack(spacing: 8) {
        switch c.kind {
        case .crypto: crypto(c)
        case .weather: weather(c)
        case .load: load
        default: EmptyView()
        }
      }
      .frame(width: WidgetLayout.width, alignment: .top)
    }
  }

  private var low: UnevenRoundedRectangle {
    UnevenRoundedRectangle(cornerRadii: .init(topLeading: 12, bottomLeading: T.rInner, bottomTrailing: T.rInner, topTrailing: 12), style: .continuous)
  }
  private var card: RoundedRectangle { RoundedRectangle(cornerRadius: 12, style: .continuous) }

  @ViewBuilder private func crypto(_ c: WidgetConfig) -> some View {
    let key = CryptoFeed.key(c)
    let cur = c["cur"].isEmpty ? "USD" : c["cur"]
    let q = CryptoFeed.shared.quotes[key]
    let period = store.period
    let hist = period == "day" ? q?.series : CryptoFeed.shared.history[key + "|" + period]
    let base = period == "day" ? q?.open : hist?.first
    let price = q?.price
    let diff = price.flatMap { p in base.map { p - $0 } }
    let pct = diff.flatMap { d in base.map { $0 > 0 ? d / $0 * 100 : 0 } }
    let color: Color = diff.map { $0 >= 0 ? WFmt.green : WFmt.red } ?? .white.opacity(0.5)
    let since = period == "day" ? L("за сутки") : period == "week" ? L("за неделю") : period == "month" ? L("за месяц") : L("за год")
    let lo = period == "day" ? q?.low : hist?.min(), hi = period == "day" ? q?.high : hist?.max()
    let failed = CryptoFeed.shared.failedKeys
    let message = WNetState.message(failed: failed.contains(key) || failed.contains(key + "|" + period))
    VStack(alignment: .leading, spacing: 0) {
      HStack(alignment: .top) {
        VStack(alignment: .leading, spacing: 2) {
          if let price {
            Text(WFmt.money(price, cur)).font(DS.Typo.display).wDigits().frame(height: 34)
          } else if message == nil {
            WSkeleton { WGhost(154, 24) }.frame(height: 34)
          } else {
            Text(WCoins.name(c["coin"])).wTitle().frame(height: 34)
          }
          if let diff, let price {
            Text(WCrypto.change(diff, cur, price: price) + " " + since).font(DS.Typo.label).foregroundStyle(color).wDigits().frame(height: 15)
          } else if message == nil {
            WSkeleton { WGhost(98, 9) }.frame(height: 15)
          } else {
            Text(since).wSub().frame(height: 15)
          }
        }
        Spacer(minLength: 4)
        if let pct { WPill(text: WFmt.pct(pct), color: color).padding(.top, 5) }
      }
      Group {
        if let hist, !hist.isEmpty {
          WChart(values: hist, base: base, color: color)
        } else {
          WSkeleton(message: message) { WGhost(nil, 84) }
        }
      }
      .frame(height: 84)
      .padding(.top, 10)
      WAxis(labels: WCrypto.axis(period, now: Date())).padding(.top, 5)
      HStack {
        Text(q?.source ?? "Coinbase")
        Spacer()
        if let lo, let hi { Text(L("мин %@ · макс %@", WFmt.money(lo, cur), WFmt.money(hi, cur))).wDigits() }
      }
      .font(.system(size: 11)).foregroundStyle(DS.Ink.tertiary)
      .frame(height: 13)
      .padding(.top, 8)
    }
    .padding(12)
    .frame(width: WidgetLayout.width, height: 207, alignment: .top)
    .background(card.fill(DS.Fill.card))
    .onAppear { CryptoFeed.shared.loadHistory(key, period: period) }

    WSegment(options: [("day", L("День")), ("week", L("Неделя")), ("month", L("Месяц")), ("year", L("Год"))], selected: period, bottom: T.rInner) { p in
      withAnimation(T.spring(T.contentIn)) { store.period = p }
      CryptoFeed.shared.loadHistory(key, period: p)
    }
    .frame(height: 32)
  }

  @ViewBuilder private func weather(_ c: WidgetConfig) -> some View {
    let w = WWeather.data(c)
    let city = WWeather.city(c)
    let message = WWeather.message(c)
    Group {
      if let w {
        VStack(alignment: .leading, spacing: 0) {
          HStack(alignment: .center, spacing: 10) {
            Solar(WeatherFeed.icon(w.code, day: w.isDay), size: 34)
            VStack(alignment: .leading, spacing: 0) {
              Text(WFmt.temp(w.temp)).font(.system(size: 24, weight: .bold)).wDigits()
              Text(city + ", " + WeatherFeed.text(w.code)).font(.system(size: 11)).foregroundStyle(DS.Ink.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            Text("↑ " + WFmt.temp(w.hi) + "  ↓ " + WFmt.temp(w.lo)).font(DS.Typo.labelStrong).foregroundStyle(.white.opacity(0.7)).wDigits()
          }
          .frame(height: 46)
          Rectangle().fill(DS.Fill.chip).frame(height: 1).padding(.top, 11)
          WHours(w: w)
            .frame(height: 62)
            .padding(.top, 11)
        }
      } else if let message {
        VStack(spacing: 8) {
          Text(city).wTitle()
          Text(message).wSub()
        }
      } else {
        WForecastSkeleton(city: city, hours: true)
      }
    }
    .padding(.horizontal, 12)
    .frame(width: WidgetLayout.width, height: 143)
    .background(card.fill(DS.Fill.card))

    let aqi = w?.aqi
    let air = aqi.map { WeatherFeed.air($0) }
    VStack(alignment: .leading, spacing: 0) {
      HStack {
        Text(L("Качество воздуха")).font(DS.Typo.labelStrong).foregroundStyle(.white.opacity(0.7))
        Spacer()
        if w == nil && message == nil {
          WSkeleton { WGhost(82, 10) }
        } else {
          Text(aqi.map { "\($0), " + (air?.0 ?? "") } ?? L("Нет данных")).font(DS.Typo.labelStrong).foregroundStyle(air?.1 ?? .white.opacity(0.5))
        }
      }
      .frame(height: 15)
      Group {
        if let aqi { WBar(value: Double(aqi) / 200, color: air?.1 ?? .white) }
        else if w == nil && message == nil { WSkeleton { WGhost(nil, 4) } }
        else { Color.clear.frame(height: 4) }
      }.padding(.top, 8)
      HStack {
        Text(w?.pm25.map { L("PM2.5 %@ мкг/м³", WFmt.num($0, digits: 0)) } ?? "").font(.system(size: 11)).foregroundStyle(DS.Ink.secondary)
        Spacer()
        Text(L("данные Open-Meteo")).font(DS.Typo.caption).foregroundStyle(DS.Ink.quiet)
      }
      .frame(height: 13)
      .padding(.top, 8)
    }
    .padding(.horizontal, 12)
    .frame(width: WidgetLayout.width, height: 73)
    .background(low.fill(DS.Fill.card))
  }

  @ViewBuilder private var load: some View {
    let s = SystemLoad.shared
    let (net, unit) = WFmt.speed(s.down)
    let (upv, _) = WFmt.speed(s.up, like: s.down)
    HStack(spacing: 6) {
      Button { selectMetric(.cpu) } label: {
        LoadMetricColumn(label: L("ЦП"), value: "\(Int((s.cpu * 100).rounded()))", unit: "%", bar: s.cpu)
          .padding(.horizontal, 10).frame(height: 73)
      }.buttonStyle(LoadButtonStyle(active: store.loadSort == .cpu))
      Button { selectMetric(.memory) } label: {
        LoadMetricColumn(label: L("Память"), value: "\(Int((s.mem * 100).rounded()))", unit: "%", bar: s.mem)
          .padding(.horizontal, 10).frame(height: 73)
      }.buttonStyle(LoadButtonStyle(active: store.loadSort == .memory))
      Button { selectMetric(.network) } label: {
        LoadMetricColumn(label: L("Сеть"), value: net, unit: unit, bar: s.netBar, note: "↑ " + upv)
          .padding(.horizontal, 10).frame(height: 73)
      }.buttonStyle(LoadButtonStyle(active: store.loadSort == .network))
    }
    .frame(width: WidgetLayout.width, height: 73)

    WLoadList(store: store, model: model)
  }

  private func selectMetric(_ value: LoadProcess.Metric) {
    model.holdOpen()
    withAnimation(WidgetStore.roll) { store.loadSort = value }
  }

  private func info(_ title: String, _ value: String) -> some View {
    HStack {
      Text(title).font(DS.Typo.bodyStrong)
      Spacer(minLength: 8)
      Text(value).font(.system(size: 13)).foregroundStyle(DS.Ink.secondary).wDigits().lineLimit(1)
    }
    .frame(height: 36)
  }
}

private struct LoadButtonStyle: ButtonStyle {
  var active = false
  var radius = DS.Radius.card
  @State private var hover = false

  func makeBody(configuration: Configuration) -> some View {
    let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
    let fill = configuration.isPressed ? DS.Fill.tonalPressed : active ? DS.Fill.tonal : DS.Fill.card
    configuration.label
      .background(shape.fill(fill))
      .background(shape.fill(DS.Fill.plateHover).opacity(hover ? 1 : 0))
      .overlay(shape.strokeBorder(.white.opacity(active ? 0.09 : 0), lineWidth: 1))
      .contentShape(shape)
      .scaleEffect(configuration.isPressed && !T.reducedMotion ? 0.97 : 1)
      .animation(T.spring(T.press), value: configuration.isPressed)
      .onHover { h in withAnimation(DS.Motion.hover(entering: h)) { hover = h } }
  }
}

private struct LoadSkeleton: View {
  let network: Bool

  var body: some View {
    WSkeleton {
      VStack(spacing: WLoadList.gap) {
        ForEach(0..<WLoadList.rows, id: \.self) { index in
          HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 6, style: .continuous).frame(width: 24, height: 24)
            Capsule().frame(width: [88, 112, 68, 96, 78][index], height: 9)
            Spacer(minLength: 0)
            Capsule().frame(width: network ? 30 : 42, height: 4)
            VStack(alignment: .trailing, spacing: 5) {
              Capsule().frame(width: network ? 54 : 42, height: 8)
              if network { Capsule().frame(width: 40, height: 6).opacity(0.65) }
            }
          }
          .padding(.leading, 8).padding(.trailing, 30)
          .frame(height: WLoadList.rowHeight)
          .background(DS.Fill.card, in: RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous))
        }
      }
    }
  }
}

struct WLoadList: View {
  static let rows = 5
  static let rowHeight: CGFloat = 40
  static let gap: CGFloat = 4
  static let listHeight = CGFloat(rows) * (rowHeight + gap) - gap
  static let h: CGFloat = 8 + 28 + 6 + listHeight + 8
  let store: WidgetStore
  let model: IslandModel
  @State private var tabs: [Int32: String] = [:]

  static func size(_ bytes: Double) -> String {
    let gb = bytes / 1_073_741_824
    return gb >= 1 ? L("%@ ГБ", WFmt.num(gb, digits: 1)) : L("%@ МБ", WFmt.num(bytes / 1_048_576, digits: 0))
  }

  @State private var rates: [Int32: NetworkTraffic]?
  @State private var unavailable = false

  private func observeNetwork() async {
    rates = nil
    unavailable = false
    guard store.loadSort == .network else { return }
    var previous: NetworkSample?
    while !Task.isCancelled {
      let sample = await SystemLoad.networkSample()
      guard !Task.isCancelled else { return }
      unavailable = sample == nil
      if let sample, let previous {
        withAnimation(WidgetStore.roll) { rates = sample.rates(since: previous) }
      } else {
        rates = nil
      }
      previous = sample
      do { try await Task.sleep(for: .seconds(rates == nil && !unavailable ? 1 : 2)) }
      catch { return }
    }
  }

  static func speed(_ bytes: Double) -> String {
    if bytes < 1000 { return WFmt.num(bytes.rounded(.up), digits: 0) + " " + L("Б/с") }
    let scale: Double = bytes >= 1_000_000_000 ? 1_000_000_000 : bytes >= 1_000_000 ? 1_000_000 : 1000
    let unit = scale == 1000 ? L("КБ/с") : scale == 1_000_000 ? L("МБ/с") : L("ГБ/с")
    return WFmt.num(bytes / scale, digits: bytes / scale < 10 ? 1 : 0) + " " + unit
  }

  private var heading: String {
    switch store.loadSort {
    case .network: L("Что использует сеть")
    case .memory: L("Что занимает память")
    case .cpu: L("Что грузит процессор")
    }
  }

  private func summary(_ group: LoadProcess?) -> String {
    let s = SystemLoad.shared
    switch store.loadSort {
    case .network:
      let down = group?.traffic.down ?? s.down
      let up = group?.traffic.up ?? s.up
      return "↓ " + Self.speed(down) + "  ↑ " + Self.speed(up)
    case .memory:
      return group.map { Self.size($0.mem) } ?? L("%@ из %@ ГБ", WFmt.num(s.memUsed / 1_073_741_824, digits: 1), WFmt.num(s.memTotal / 1_073_741_824, digits: 0))
    case .cpu:
      return group.map { WFmt.num($0.cpu, digits: 1) + " %" } ?? "\(Int((s.cpu * 100).rounded())) %"
    }
  }

  private var emptyMessage: String? {
    if SystemLoad.shared.processReadFailed { return L("Не удалось получить список процессов") }
    if store.loadSort == .network {
      if unavailable { return L("Нет данных о трафике") }
      if rates != nil && !SystemLoad.shared.procs.isEmpty { return L("Нет процессов с активным трафиком") }
    }
    return nil
  }

  var body: some View {
    let metric = store.loadSort
    let network = metric == .network
    let group = store.loadGroup
    let source = group?.members ?? SystemLoad.shared.procs
    let measured = network ? source.map { $0.withTraffic(rates ?? [:]) } : source
    let active = network && (group == nil || rates == nil) ? measured.filter { $0.traffic.total > 0 } : measured
    let ranked = LoadProcess.ranked(active, by: metric)
    let list = group == nil ? Array(ranked.prefix(Self.rows)) : ranked
    let top = max(list.first?.value(for: metric) ?? 1, 0.0001)
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 8) {
        if let group {
          PageTitleButton(title: group.name, action: model.widgetsBack)
            .help(L("Назад"))
        } else {
          Text(heading)
            .font(DS.Typo.labelStrong).foregroundStyle(.white.opacity(0.7))
            .padding(.leading, 4)
        }
        Spacer(minLength: 0)
        if !network || group == nil || rates != nil {
          Text(summary(network ? group?.withTraffic(rates ?? [:]) : group))
            .font(DS.Typo.meta).foregroundStyle(DS.Ink.secondary).wDigits().fixedSize().padding(.trailing, 4)
        }
      }
      .frame(height: 28)
      .zIndex(1)
      Spacer().frame(height: 6)
      if list.isEmpty {
        if let message = emptyMessage {
          Text(message).wSub()
            .frame(maxWidth: .infinity)
            .frame(height: Self.listHeight)
        } else {
          LoadSkeleton(network: network)
            .transition(.opacity)
        }
      } else {
        ScrollView(.vertical) {
          LazyVStack(spacing: Self.gap) {
            ForEach(list) { p in
              LoadRow(process: p, metric: metric, top: top, detail: group != nil || list.contains { $0.name == p.name && $0.pid != p.pid },
                      tab: p.isWebKit ? tabs[p.pid] : nil, model: model) {
                model.holdOpen()
                withAnimation(DS.Motion.state) { store.loadGroupID = p.id }
              }
            }
          }
        }
        .frame(height: Self.listHeight)
        .scrollIndicators(.never)
        .contentShape(Rectangle())
        .scrollDisabled(list.count <= Self.rows)
        .id(group?.id ?? "top")
        .task(id: group?.id) {
          tabs = [:]
          guard group?.pid == -1 else { return }
          let result = await SafariProcesses.run()
          if !Task.isCancelled { tabs = SystemLoad.Proc.uniqueTabs(result) }
        }
        .transition(.opacity)
      }
    }
    .task(id: metric) { await observeNetwork() }
    .padding(8)
    .frame(width: WidgetLayout.width, height: Self.h, alignment: .top)
    .background(DS.Fill.card, in: UnevenRoundedRectangle(cornerRadii: .init(
      topLeading: DS.Radius.card, bottomLeading: T.rInner,
      bottomTrailing: T.rInner, topTrailing: DS.Radius.card), style: .continuous))
  }
}

// MARK: - Strip under the player

/// Up to three chips under the player buttons; a tap opens a sheet under the chip with the same tile at full width.
struct WidgetStrip: View {
  @Bindable var model: IslandModel
  var store = WidgetStore.shared

  /// What the sheet under a chip shows: a wide tile; weather includes the hourly forecast.
  static func sheetConfig(_ c: WidgetConfig) -> WidgetConfig {
    var s = c
    s.size = .full
    if c.kind == .weather { s["hours"] = "1" }
    return s
  }
  static func sheetHeight(_ c: WidgetConfig) -> CGFloat { WidgetLayout.tileHeight(sheetConfig(c)) }

  var body: some View {
    let items = store.strip
    let open = store.stripOpen.flatMap { id in items.first { $0.id == id } }
    let low = UnevenRoundedRectangle(cornerRadii: .init(topLeading: 12, bottomLeading: T.rInner, bottomTrailing: T.rInner, topTrailing: 12), style: .continuous)
    VStack(spacing: 8) {
      HStack(spacing: 8) {
        ForEach(Array(items.enumerated()), id: \.element.id) { i, c in
          WidgetChip(cfg: c, count: items.count, on: open?.id == c.id,
                     bl: open == nil && i == 0 ? T.rInner : 12, br: open == nil && i == items.count - 1 ? T.rInner : 12) {
            // A chip leads to the widget itself; the sheet under the chip no longer opens (Alex, Dec 20).
            model.openWidget(c)
          }
        }
      }
      .frame(height: 32)
      if let open {
        let s = Self.sheetConfig(open)
        WidgetTile(cfg: s)
          .frame(width: WidgetLayout.width, height: WidgetLayout.tileHeight(s))
          .background(low.fill(DS.Fill.card))
          .id(open.id)
          .transition(.islandContent)
      }
    }
    .frame(width: WidgetLayout.width, alignment: .top)
    .foregroundStyle(.white)
    .onAppear { store.show("strip", true) }
    .onDisappear { store.show("strip", false) }
  }
}

struct WidgetChip: View {
  let cfg: WidgetConfig
  let count: Int
  let on: Bool
  let bl: CGFloat
  let br: CGFloat
  let action: () -> Void
  @State private var hover = false

  var body: some View {
    let shape = UnevenRoundedRectangle(cornerRadii: .init(topLeading: 12, bottomLeading: bl, bottomTrailing: br, topTrailing: 12), style: .continuous)
    Button(action: action) {
      content
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, minHeight: 32, maxHeight: 32)
        .background(shape.fill(Color.white.opacity(on ? 0.14 : hover ? 0.1 : 0.06)))
        .contentShape(Rectangle())
    }
    .buttonStyle(PressStyle(scale: 0.96))
    .onHover { h in withAnimation(DS.Motion.hover) { hover = h } }
    .islandTip(cfg.kind.title)
  }

  @ViewBuilder private var content: some View {
    if waiting {
      HStack(spacing: 6) {
        WKindIcon(cfg: cfg, size: 16).accessibilityLabel(cfg.kind.title)
        WSkeleton { WGhost(count == 1 ? 82 : 44, 10) }
        if count == 1 { Spacer(minLength: 0); WSkeleton { WGhost(62, 8) } }
      }
    } else if count == 1 { single } else { compact }
  }

  private var waiting: Bool {
    if cfg.kind == .custom { return !cfg["cmd"].isEmpty && ShortcutFeed.shared.results[cfg.id] == nil }
    guard !WNetState.shared.offline else { return false }
    switch cfg.kind {
    case .crypto:
      let key = CryptoFeed.key(cfg)
      return CryptoFeed.shared.quotes[key] == nil && !CryptoFeed.shared.failedKeys.contains(key)
    case .weather, .sun:
      return WWeather.data(cfg) == nil && WWeather.message(cfg) == nil
    case .pr:
      guard let key = GitHubFeed.key(cfg) else { return false }
      return GitHubFeed.shared.prs[key] == nil && GitHubFeed.shared.errors[key] == nil
    default: return false
    }
  }

  @ViewBuilder private func rateValue(_ currency: String, _ to: String) -> some View {
    let key = WRate.pair(currency, to)
    if let rate = RatesFeed.shared.rates[key] {
      val(WRate.value(rate))
    } else if WNetState.message(failed: RatesFeed.shared.failedKeys.contains(key)) == nil {
      WSkeleton { WGhost(38, 10) }
    } else {
      val("—")
    }
  }

  private func val(_ s: String, _ color: Color = .white) -> some View {
    Text(s).font(DS.Typo.bodyStrong).foregroundStyle(color).wDigits().lineLimit(1)
  }
  private func dim(_ s: String, _ color: Color = .white.opacity(0.5)) -> some View {
    Text(s).font(.system(size: 11, weight: .semibold)).foregroundStyle(color).wDigits().lineLimit(1)
  }

  /// A single chip takes the whole strip width, so show all the essentials, not one number (Alex, Dec 20).
  @ViewBuilder private var single: some View {
    let now = WidgetStore.shared.now
    switch cfg.kind {
    case .crypto:
      let q = CryptoFeed.shared.quotes[CryptoFeed.key(cfg)]
      let cur = cfg["cur"].isEmpty ? "USD" : cfg["cur"]
      let color = WCrypto.color(q)
      HStack(spacing: 6) {
        WLogo(name: WCoins.logo(cfg["coin"]), size: 16)
        val(q.map { WFmt.money($0.price, cur) } ?? "—")
        if let q {
          dim(WFmt.pct(q.change) + " " + L("за сутки"), color)
          Spacer(minLength: 6)
          WChart(values: q.series, color: color, line: 1.25, area: false, dot: false).frame(width: 72, height: 14)
        }
      }
    case .rate:
      let to = WRate.to(cfg)
      // The chip has room for all three currencies, even if the tile is half width (Alex, Dec 20).
      let curs = WRate.curs(cfg, max: 3)
      if curs.count > 1 {
        HStack(spacing: 0) {
          ForEach(Array(curs.enumerated()), id: \.offset) { _, c in
            HStack(spacing: 5) {
              WLogo(name: WCurrencies.flag(c), size: 16)
              rateValue(c, to)
              dim(WCurrencies.unit(to)).layoutPriority(-1)
            }
            .frame(maxWidth: .infinity)
          }
        }
      } else {
        let r = RatesFeed.shared.rates[WRate.pair(curs[0], to)]
        HStack(spacing: 6) {
          WLogo(name: WCurrencies.flag(curs[0]), size: 16)
          rateValue(curs[0], to)
          dim(WCurrencies.unit(to))
          if let (t, col) = WRate.delta(r) { dim(t, col) }
          Spacer(minLength: 6)
          if let r { dim(WRate.asOf(r.date), .white.opacity(0.35)).layoutPriority(-1) }
        }
      }
    case .weather:
      let w = WWeather.data(cfg)
      HStack(spacing: 6) {
        Solar(w.map { WeatherFeed.icon($0.code, day: $0.isDay) } ?? "cloud-bold", size: 16)
        val(w.map { WFmt.temp($0.temp) } ?? "—")
        dim(w.map { WWeather.city(cfg) + ", " + WeatherFeed.text($0.code) } ?? WWeather.city(cfg)).layoutPriority(-1)
        Spacer(minLength: 6)
        if let w {
          dim("↑ " + WFmt.temp(w.hi) + " ↓ " + WFmt.temp(w.lo), .white.opacity(0.7))
          if let a = w.aqi {
            Circle().fill(WeatherFeed.air(a).1).frame(width: 6, height: 6).padding(.leading, 4)
            dim("\(a)", .white)
          }
        }
      }
    case .load:
      let s = SystemLoad.shared
      let (net, unit) = WFmt.speed(s.down)
      // Values sit in fixed-width slots: digits change while labels and bars stay put.
      HStack(spacing: 0) {
        meter(L("ЦП"), "\(Int((s.cpu * 100).rounded())) %", "00 %", s.cpu)
        Spacer(minLength: 4)
        meter(L("память"), "\(Int((s.mem * 100).rounded())) %", "00 %", s.mem)
        Spacer(minLength: 4)
        meter(L("сеть"), net + " " + unit, "0,0 " + L("МБ/с"), s.netBar)
      }
    case .clocks:
      let zones = [cfg["tz1"], cfg["tz2"], cfg["tz3"]].filter { !$0.isEmpty }
      if zones.count > 1 {
        HStack(spacing: 0) {
          ForEach(Array(zones.enumerated()), id: \.offset) { _, z in
            HStack(spacing: 5) {
              dim(WFmt.city(z)).layoutPriority(-1)
              val(TimeZone(identifier: z).map { WFmt.clock(now, zone: $0) } ?? "—")
            }
            .frame(maxWidth: .infinity)
          }
        }
      } else {
        let z = zones[0]
        HStack(spacing: 6) {
          Solar("clock-circle-bold", size: 16)
          val(TimeZone(identifier: z).map { WFmt.clock(now, zone: $0) } ?? "—")
          dim(WFmt.city(z))
          Spacer(minLength: 6)
          dim(WFmt.offsetShort(z, now: now), .white.opacity(0.35)).layoutPriority(-1)
        }
      }
    case .sun:
      let w = WWeather.data(cfg)
      let info = w.flatMap { WSun.info($0, now: now) }
      let zone = w?.zone ?? .current
      HStack(spacing: 6) {
        Solar("sunrise-bold", size: 16, color: .white.opacity(0.6))
        val(info.map { WFmt.clock($0.sunrise, zone: zone) } ?? "—")
        Solar("sunset-bold", size: 16, color: WFmt.yellow).padding(.leading, 6)
        val(info.map { WFmt.clock($0.sunset, zone: zone) } ?? "—")
        Spacer(minLength: 6)
        if let info { dim(info.day ? L("до заката %@", WFmt.span(info.left)) : L("до восхода %@", WFmt.span(info.left))).layoutPriority(-1) }
      }
    case .countdown:
      let info = WCountdown.info(cfg, now: now)
      let n = max(0, info?.left ?? 0)
      HStack(spacing: 6) {
        Solar("hourglass-bold", size: 16)
        val(info == nil ? "—" : "\(n) " + WFmt.days(n))
        dim(cfg["title"]).layoutPriority(-1)
        Spacer(minLength: 6)
        if let info { dim(L("до %@", WFmt.day(info.target)), .white.opacity(0.35)) }
      }
    case .pr:
      let pr = GitHubFeed.key(cfg).flatMap { GitHubFeed.shared.prs[$0] }
      let st = pr.map { WPR.status($0) }
      // Status, check count, approvals; the PR title only if it fits entirely.
      ViewThatFits(in: .horizontal) {
        prLine(pr, st, name: true)
        prLine(pr, st, name: false)
      }
    case .calendar:
      let events = CalendarFeed.shared.events.filter { $0.end > now }
      HStack(spacing: 6) {
        Solar("calendar-bold", size: 16)
        if events.isEmpty {
          val(WCal.dateShort(now))
          dim(WCal.empty).layoutPriority(-1)
          Spacer(minLength: 0)
        } else if events.count == 1, let e = events.first {
          calEvent(e, now)
          Spacer(minLength: 6)
          dim(WCal.soon(e, now: now) ?? WCal.dateShort(now), .white.opacity(0.35)).fixedSize()
        } else {
          // The next two events, half a chip each.
          ForEach(events.prefix(2)) { e in calEvent(e, now).frame(maxWidth: .infinity, alignment: .leading) }
        }
      }
    case .custom:
      let res = ShortcutFeed.shared.results[cfg.id]
      let name = cfg["label"].isEmpty ? cfg["cmd"] : cfg["label"]
      HStack(spacing: 6) {
        Solar("layers-minimalistic-bold", size: 16)
        if cfg["type"] == "image" {
          val(name)
        } else {
          val(res?.text ?? "—")
          dim(name).layoutPriority(-1)
        }
        Spacer(minLength: 6)
        if let res { dim(WFmt.ago(res.at, now: now), .white.opacity(0.35)).layoutPriority(-2) }
      }
    }
  }

  /// Two or three chips: icon 16, value 13 Semibold, a second value 11 Semibold while there are at most two chips.
  @ViewBuilder private var compact: some View {
    let now = WidgetStore.shared.now
    let wide = count <= 2
    switch cfg.kind {
    case .crypto:
      let q = CryptoFeed.shared.quotes[CryptoFeed.key(cfg)]
      chip(AnyView(WLogo(name: WCoins.logo(cfg["coin"]), size: 16)), q.map { WFmt.money($0.price, cfg["cur"].isEmpty ? "USD" : cfg["cur"]) } ?? "—",
           wide ? q.map { WFmt.pct($0.change) } : nil, WCrypto.color(q))
    case .rate:
      let to = WRate.to(cfg)
      let curs = WRate.curs(cfg, max: wide ? 2 : 1)
      if curs.count > 1 {
        // Two chips and a wide rate: two currencies fit.
        HStack(spacing: 10) {
          ForEach(Array(curs.enumerated()), id: \.offset) { _, c in
            HStack(spacing: 5) {
              WLogo(name: WCurrencies.flag(c), size: 16)
              rateValue(c, to)
            }
          }
        }
      } else {
        HStack(spacing: 6) {
          WLogo(name: WCurrencies.flag(curs[0]), size: 16)
          rateValue(curs[0], to)
          if wide { dim(WCurrencies.unit(to)).layoutPriority(-1) }
        }
      }
    case .weather:
      let w = WWeather.data(cfg)
      chip(AnyView(Solar(w.map { WeatherFeed.icon($0.code, day: $0.isDay) } ?? "cloud-bold", size: 16)), w.map { WFmt.temp($0.temp) } ?? "—",
           wide ? w?.aqi.map { L("воздух %d", $0) } : nil, w?.aqi.map { WeatherFeed.air($0).1 } ?? .white.opacity(0.5))
    case .load:
      let s = SystemLoad.shared
      HStack(spacing: 6) {
        Solar("cpu-bold", size: 16)
        WSlot(text: "\(Int((s.cpu * 100).rounded())) %", sample: "00 %").font(DS.Typo.bodyStrong).wDigits()
        if wide { dim(L("память %d %%", Int((s.mem * 100).rounded()))).fixedSize() }
      }
    case .clocks:
      let z = cfg["tz1"]
      chip(AnyView(Solar("clock-circle-bold", size: 16)), TimeZone(identifier: z).map { WFmt.clock(now, zone: $0) } ?? "—", wide ? WFmt.city(z) : nil)
    case .sun:
      let w = WWeather.data(cfg)
      let info = w.flatMap { WSun.info($0, now: now) }
      chip(AnyView(Solar(info?.day == false ? "sunrise-bold" : "sunset-bold", size: 16, color: info?.day == false ? .white : WFmt.yellow)),
           info.map { WFmt.clock($0.day ? $0.sunset : $0.sunrise, zone: w?.zone ?? .current) } ?? "—", wide ? (info?.day == false ? L("восход") : L("закат")) : nil)
    case .countdown:
      let n = max(0, WCountdown.info(cfg, now: now)?.left ?? 0)
      chip(AnyView(Solar("hourglass-bold", size: 16)), "\(n) " + WFmt.days(n), wide ? cfg["title"] : nil)
    case .pr:
      let pr = GitHubFeed.key(cfg).flatMap { GitHubFeed.shared.prs[$0] }
      let st = pr.map { WPR.status($0) }
      chip(AnyView(Solar("github-bold", size: 16)), st?.0 ?? "PR", nil, .white.opacity(0.5), color: st?.1 ?? .white)
    case .calendar:
      let e = CalendarFeed.shared.events.first { $0.end > now }
      chip(AnyView(Solar("calendar-bold", size: 16)), e.map { WCal.when($0, now: now) } ?? WCal.dateShort(now), wide ? e?.title : nil)
    case .custom:
      let res = ShortcutFeed.shared.results[cfg.id]
      chip(AnyView(Solar("layers-minimalistic-bold", size: 16)), cfg["type"] == "image" ? (cfg["label"].isEmpty ? cfg["cmd"] : cfg["label"]) : (res?.text ?? "—"),
           wide && cfg["type"] != "image" ? cfg["label"] : nil)
    }
  }

  private func chip(_ icon: AnyView, _ value: String, _ extra: String?, _ extraColor: Color = .white.opacity(0.5), color: Color = .white) -> some View {
    HStack(spacing: 6) {
      icon
      Text(value).font(DS.Typo.bodyStrong).foregroundStyle(color).wDigits().lineLimit(1)
      if let extra, !extra.isEmpty {
        Text(extra).font(.system(size: 11, weight: .semibold)).foregroundStyle(extraColor).wDigits().lineLimit(1).layoutPriority(-1)
      }
    }
  }

  /// An event in the chip: the calendar's colour bar, the time, the title.
  private func calEvent(_ e: CalendarFeed.Event, _ now: Date) -> some View {
    HStack(spacing: 5) {
      RoundedRectangle(cornerRadius: 1.5, style: .continuous).fill(e.color).frame(width: 3, height: 14)
      val(WCal.when(e, now: now)).fixedSize()
      dim(e.title)
    }
  }

  private func prLine(_ pr: GitHubFeed.PR?, _ st: (String, Color)?, name: Bool) -> some View {
    HStack(spacing: 6) {
      Solar("github-bold", size: 16)
      val(st?.0 ?? "PR", st?.1 ?? .white).fixedSize()
      if let pr, pr.checks > 0, pr.state == "open" { dim(L("%d из %d", pr.passed, pr.checks)).fixedSize() }
      Spacer(minLength: 6)
      if name { dim(WPR.name(cfg, short: true), .white.opacity(0.35)).fixedSize() }
      if let pr { dim(WPR.approvals(pr.approvals)).fixedSize() }
    }
  }

  private func meter(_ label: String, _ value: String, _ sample: String, _ bar: Double) -> some View {
    HStack(spacing: 5) {
      Text(label).font(DS.Typo.meta).foregroundStyle(DS.Ink.secondary).lineLimit(1).fixedSize()
      WSlot(text: value, sample: sample).font(DS.Typo.bodyStrong).wDigits()
      WBar(value: bar).frame(width: 24)
    }
  }
}

private struct LoadRow: View {
  let process: SystemLoad.Proc
  let metric: LoadProcess.Metric
  let top: Double
  let detail: Bool
  let tab: String?
  let model: IslandModel
  let expand: () -> Void
  private func open() {
    if process.pid == -1 { expand(); return }
    model.collapse()
    if let tab, process.isCurrent {
      Task {
        let result = await SafariProcesses.run(pid: process.pid, title: tab)
        if !result.hasPrefix("ok") { process.showInMonitor() }
      }
    } else { process.openProcess() }
  }

  var body: some View {
    let app = process.regularApp
    let name = tab ?? app?.localizedName ?? process.name
    let grouped = !process.members.isEmpty
    HStack(spacing: 4) {
      Button(action: open) {
        HStack(spacing: 8) {
          if let icon = app?.icon {
            Image(nsImage: icon).resizable().interpolation(.high).frame(width: 24, height: 24)
          } else { WBadge(icon: "cpu-bold", size: 24) }
          VStack(alignment: .leading, spacing: 1) {
            Text(name).font(DS.Typo.bodyStrong).lineLimit(1).truncationMode(.middle)
            if detail { Text(verbatim: "PID \(process.pid)").wNote().wDigits() }
          }
          Spacer(minLength: 0)
          WBar(value: process.value(for: metric) / top).frame(width: metric == .network ? 30 : 42)
            .opacity(metric == .network && process.traffic.total == 0 ? 0 : 1)
          if metric == .network {
            VStack(alignment: .trailing, spacing: 1) {
              Text("↓ " + WLoadList.speed(process.traffic.down)).font(DS.Typo.labelStrong)
              Text("↑ " + WLoadList.speed(process.traffic.up)).font(DS.Typo.meta).foregroundStyle(DS.Ink.secondary)
            }
            .wDigits().fixedSize()
          } else {
            WSlot(text: metric == .memory ? WLoadList.size(process.mem) : WFmt.num(process.cpu, digits: process.cpu >= 10 ? 0 : 1) + " %",
                  sample: metric == .memory ? WLoadList.size(88.8 * 1_073_741_824) : "00,0 %")
              .font(DS.Typo.labelStrong).wDigits()
          }
          Solar(process.pid == -1 ? "alt-arrow-right-linear" : "arrow-right-up-linear", size: 14, color: DS.Ink.secondary)
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, minHeight: WLoadList.rowHeight, maxHeight: WLoadList.rowHeight)
      }
      .buttonStyle(LoadButtonStyle(radius: DS.Radius.control))
      .help(process.pid > 0 ? "\(name) · PID \(process.pid)" : L("Показать процессы"))
      if grouped && process.pid > 0 {
        Button(action: expand) {
          HStack(spacing: 2) {
            Text("\(process.members.count)").font(DS.Typo.labelStrong).wDigits()
            Solar("alt-arrow-right-linear", size: 14).opacity(0.65)
          }.frame(width: 52, height: WLoadList.rowHeight)
        }
        .buttonStyle(LoadButtonStyle(radius: DS.Radius.control))
        .accessibilityLabel(L("Показать процессы"))
        .islandTip(L("Показать процессы"))
      }
    }
    .contextMenu {
      if grouped { Button(L("Показать процессы"), action: expand) }
      if process.pid > 0 {
        Text(verbatim: "PID \(process.pid)")
        if let url = process.fileURL {
          Button(L("Показать в Finder")) {
            model.collapse()
            NSWorkspace.shared.activateFileViewerSelecting([url])
          }
        }
        Button(L("Открыть в Мониторинге системы")) { model.collapse(); process.showInMonitor() }
        if let app, app != .current, app.bundleIdentifier != "com.apple.finder" {
          Divider()
          Button(L("Завершить…"), role: .destructive) { model.collapse(); process.confirmQuit() }
        }
      }
    }
  }
}
