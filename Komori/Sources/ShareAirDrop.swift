import AppKit
import SwiftUI

/// AirDrop and Share (Figma, flow 11, Alex Dec 17), using only system means:
/// icons and the list of services come from macOS (NSSharingService); the AirDrop device picker is the system one.
/// macOS doesn't give apps the list of nearby devices or per-device progress; its own window shows them.
final class ShareCenter: NSObject, NSSharingServiceDelegate {
  static let shared = ShareCenter()
  weak var model: IslandModel?
  private var started: Date?
  /// Close the island when the AirDrop/Share window opens.
  var onShare: (() -> Void)?

  static var airDrop: NSSharingService? { NSSharingService(named: .sendViaAirDrop) }

  /// Services for files, as in the system Share menu: AirDrop first.
  static func services(for items: [Any]) -> [NSSharingService] {
    let all = NSSharingService.sharingServices(forItems: items)
    return all.sorted { a, b in (a == airDrop || a.title == "AirDrop" ? 0 : 1) < (b == airDrop || b.title == "AirDrop" ? 0 : 1) }
  }

  func airDrop(_ urls: [URL]) {
    guard let s = Self.airDrop, s.canPerform(withItems: urls) else {
      komoriLog("AirDrop: unavailable")
      return
    }
    perform(s, urls)
  }

  func perform(_ s: NSSharingService, _ items: [Any]) {
    s.delegate = self
    // The AirDrop/services window belongs to the app; Komori has no Dock icon, so we bring it to the front.
    NSApp.activate(ignoringOtherApps: true)
    // A sheet attached to an invisible window under the camera gave a translucent square and a clipped shadow,
    // and the expanded island covered it (Alex, Dec 17). Now it's a regular system window in the centre,
    // and the island in front of it is closed.
    DispatchQueue.main.async { self.onShare?() }
    started = Date()
    s.perform(withItems: items)
    komoriLog("share: \(s.title), \(items.count) items")
  }

  func sharingService(_ s: NSSharingService, didShareItems items: [Any]) {
    let dt = started.map { Date().timeIntervalSince($0) } ?? 0
    komoriLog("share: \(s.title) done in \(String(format: "%.1f", dt)) s, recipients \(s.recipients?.count ?? -1), files \(s.attachmentFileURLs?.count ?? -1), subject \(s.subject ?? "-")")
    // macOS reports "done" even when the AirDrop window was simply closed without sending (Alex, Dec 17).
    // There's no reliable sign of sending, so no checkmark for AirDrop for now.
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self.host?.orderOut(nil) }
  }

  func sharingService(_ s: NSSharingService, didFailToShareItems items: [Any], error: Error) {
    komoriLog("share: \(s.title) failed: \(error.localizedDescription)")
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self.host?.orderOut(nil) }
  }

  /// An invisible "hook" window right under the notch: the system hangs AirDrop on it as a sheet (Alex, Dec 17),
  /// so it slides out from under the camera instead of opening as a separate window in the middle of the screen.
  private(set) var host: NSWindow?

  /// For debugging: close the open AirDrop sheet.
  func closeSheet() {
    if let h = host, let s = h.attachedSheet { h.endSheet(s); s.orderOut(nil) }
    // AirDrop windows are system windows: closing them one by one leaves a shadow behind (Alex, Dec 17).
    host?.orderOut(nil)
  }

  private func placeHost() {
    guard let screen = anchor?.screen ?? NSScreen.main else { return }
    let w: CGFloat = 400
    // The sheet's shadow extends ~40 pt above its top edge: move the sheet down so the shadow isn't clipped by the screen edge
    // and doesn't go under the island (Alex, Dec 17: "clipped shadow").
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

  /// The window the system will attach AirDrop to: the island panel, so the sheet slides out from under the notch
  /// rather than as a separate window in the middle of the screen (if the system supports this for the service).
  weak var anchor: NSWindow?
  var anchorRect: NSRect = .zero

  func sharingService(_ s: NSSharingService, sourceWindowForShareItems items: [Any], sharingContentScope: UnsafeMutablePointer<NSSharingService.SharingContentScope>) -> NSWindow? {
    sharingContentScope.pointee = .item
    return nil
  }

  func sharingService(_ s: NSSharingService, sourceFrameOnScreenForShareItem item: Any) -> NSRect { anchorRect }
}

/// The AirDrop icon is the monochrome system glyph from the Finder sidebar (Alex, Dec 17: the colour one is too bright).
/// There's no public SF Symbol for AirDrop; the glyph comes from CoreTypes and is tinted like our Linear icons.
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

/// AirDrop pocket to the right of the shelf zone while dragging (Figma "AirDrop · pocket while dragging").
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

/// "Share" in the row menu: AirDrop on its own, below it a submenu with system services and their icons.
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
