import AppKit
import SwiftUI

/// AirDrop и «Поделиться» (Figma, флоу 11, Alex 17.12) — только системными средствами:
/// значки и список служб берём у macOS (NSSharingService), окно выбора устройства AirDrop — системное.
/// Список устройств рядом и прогресс по каждому macOS приложениям не отдаёт — их показывает её окно.
final class ShareCenter: NSObject, NSSharingServiceDelegate {
  static let shared = ShareCenter()
  weak var model: IslandModel?
  private var started: Date?
  /// Закрыть остров, когда открывается окно AirDrop/«Поделиться».
  var onShare: (() -> Void)?

  static var airDrop: NSSharingService? { NSSharingService(named: .sendViaAirDrop) }

  /// Службы для файлов, как в системном «Поделиться»: AirDrop первым.
  static func services(for items: [Any]) -> [NSSharingService] {
    let all = NSSharingService.sharingServices(forItems: items)
    return all.sorted { a, b in (a == airDrop || a.title == "AirDrop" ? 0 : 1) < (b == airDrop || b.title == "AirDrop" ? 0 : 1) }
  }

  func airDrop(_ urls: [URL]) {
    guard let s = Self.airDrop, s.canPerform(withItems: urls) else {
      komoriLog("AirDrop: недоступен")
      return
    }
    perform(s, urls)
  }

  func perform(_ s: NSSharingService, _ items: [Any]) {
    s.delegate = self
    // Окно AirDrop/служб — у приложения; Komori живёт без Dock, поэтому поднимаем её на передний план.
    NSApp.activate(ignoringOtherApps: true)
    // Лист, прикреплённый к невидимому окну под камерой, давал полупрозрачный квадрат и обрезанную тень,
    // а раскрытый остров его перекрывал (Alex, 17.12). Теперь — обычное системное окно по центру,
    // а остров перед ним закрываем.
    DispatchQueue.main.async { self.onShare?() }
    started = Date()
    s.perform(withItems: items)
    komoriLog("поделиться: \(s.title), \(items.count) шт.")
  }

  func sharingService(_ s: NSSharingService, didShareItems items: [Any]) {
    let dt = started.map { Date().timeIntervalSince($0) } ?? 0
    komoriLog("поделиться: \(s.title) — готово за \(String(format: "%.1f", dt)) с, получатели \(s.recipients?.count ?? -1), файлы \(s.attachmentFileURLs?.count ?? -1), тема \(s.subject ?? "-")")
    // macOS сообщает «готово» и когда окно AirDrop просто закрыли, без отправки (Alex, 17.12).
    // Надёжного признака отправки нет, поэтому галочку для AirDrop пока не показываем.
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self.host?.orderOut(nil) }
  }

  func sharingService(_ s: NSSharingService, didFailToShareItems items: [Any], error: Error) {
    komoriLog("поделиться: \(s.title) — не вышло: \(error.localizedDescription)")
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self.host?.orderOut(nil) }
  }

  /// Невидимое окно-«крючок» прямо под вырезом: система вешает на него AirDrop листом (Alex, 17.12),
  /// и он выезжает из-под камеры, а не открывается отдельным окном посреди экрана.
  private(set) var host: NSWindow?

  /// Для отладки: закрыть открытый лист AirDrop.
  func closeSheet() {
    if let h = host, let s = h.attachedSheet { h.endSheet(s); s.orderOut(nil) }
    // Окна AirDrop системные: закрывать их по одному нельзя — остаётся тень (Alex, 17.12).
    host?.orderOut(nil)
  }

  private func placeHost() {
    guard let screen = anchor?.screen ?? NSScreen.main else { return }
    let w: CGFloat = 400
    // Тень листа уходит ~40 pt выше его верхнего края: опускаем лист, чтобы она не обрезалась краем экрана
    // и не заходила под остров (Alex, 17.12: «обрезанная тень»).
    let top = screen.frame.maxY - max(screen.safeAreaInsets.top, T.notch.height) - 46
    let f = NSRect(x: screen.frame.midX - w / 2, y: top - 262, width: w, height: 262)
    let win = host ?? {
      let n = NSWindow(contentRect: f, styleMask: [.borderless], backing: .buffered, defer: false)
      n.isOpaque = false
      n.backgroundColor = .clear
      n.hasShadow = false
      n.ignoresMouseEvents = true
      n.isReleasedWhenClosed = false
      n.level = .statusBar
      n.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
      return n
    }()
    win.setFrame(f, display: false)
    win.orderFrontRegardless()
    host = win
    anchorRect = NSRect(x: f.midX - 20, y: top - 40, width: 40, height: 40)
  }

  /// Окно, к которому система «прикрепит» AirDrop: панель острова — тогда лист выезжает из-под выреза,
  /// а не отдельным окном посреди экрана (если система так умеет для этой службы).
  weak var anchor: NSWindow?
  var anchorRect: NSRect = .zero

  func sharingService(_ s: NSSharingService, sourceWindowForShareItems items: [Any], sharingContentScope: UnsafeMutablePointer<NSSharingService.SharingContentScope>) -> NSWindow? {
    sharingContentScope.pointee = .item
    return nil
  }

  func sharingService(_ s: NSSharingService, sourceFrameOnScreenForShareItem item: Any) -> NSRect { anchorRect }
}

/// Значок AirDrop — монохромный системный глиф из боковой панели Finder (Alex, 17.12: цветной слишком яркий).
/// SF Symbol для AirDrop публично нет; глиф берём из CoreTypes и красим как наши Linear-иконки.
struct AirDropIcon: View {
  var size: CGFloat = 24
  var color: Color = .white
  static let glyph: NSImage? = {
    let img = NSImage(contentsOfFile: "/System/Library/CoreServices/CoreTypes.bundle/Contents/Resources/SidebarAirDrop.icns")
    img?.isTemplate = true
    return img
  }()
  var body: some View {
    if let img = Self.glyph {
      Image(nsImage: img).renderingMode(.template).resizable().interpolation(.high)
        .foregroundStyle(color).frame(width: size, height: size)
    } else {
      Image(systemName: "dot.radiowaves.up.forward").font(.system(size: size * 0.8)).foregroundStyle(color)
    }
  }
}

/// Карман AirDrop справа от зоны полки при перетаскивании (Figma «AirDrop · карман при перетаскивании»).
struct AirDropPocket: View {
  let over: Bool
  static let width: CGFloat = 80

  var body: some View {
    let shape = UnevenRoundedRectangle(cornerRadii: .init(topLeading: 12, bottomLeading: 12, bottomTrailing: T.rInner, topTrailing: 12), style: .continuous)
    VStack(spacing: 6) {
      AirDropIcon(size: 26, color: .white.opacity(over ? 1 : 0.7))
        .scaleEffect(over && !T.reducedMotion ? 1.08 : 1)
      Text("AirDrop").font(.system(size: 12, weight: .semibold))
    }
    .frame(width: Self.width, height: 74)
    .background(shape.fill(Color.white.opacity(over ? 0.14 : 0.06)))
    .overlay(shape.strokeBorder(Color.white.opacity(over ? 0.5 : 0.22), style: StrokeStyle(lineWidth: 1.5, dash: over ? [] : [5, 4])))
    .scaleEffect(over && !T.reducedMotion ? 1.03 : 1)
    .animation(T.spring(T.press), value: over)
  }
}

/// «Поделиться» в меню строки: AirDrop отдельно, ниже — подменю с системными службами и их значками.
struct ShareMenuItems: View {
  let items: [Any]
  let controller: IslandController

  var body: some View {
    let services = ShareCenter.services(for: items)
    if let ad = services.first(where: { $0.title == ShareCenter.airDrop?.title }) {
      Button { ShareCenter.shared.model = controller.model; ShareCenter.shared.anchor = controller.panel; ShareCenter.shared.onShare = { [weak controller] in controller?.collapse() }; ShareCenter.shared.perform(ad, items) } label: {
        Label { Text("AirDrop") } icon: { Image(nsImage: ad.image) }
      }
    }
    Menu(L("Поделиться")) {
      ForEach(Array(services.enumerated()), id: \.offset) { _, s in
        Button { ShareCenter.shared.model = controller.model; ShareCenter.shared.anchor = controller.panel; ShareCenter.shared.onShare = { [weak controller] in controller?.collapse() }; ShareCenter.shared.perform(s, items) } label: {
          Label { Text(s.menuItemTitle) } icon: { Image(nsImage: s.image) }
        }
      }
    }
    .disabled(services.isEmpty)
  }
}
