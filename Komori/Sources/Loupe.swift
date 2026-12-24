import AppKit
import ScreenCaptureKit

/// Our own eyedropper instead of NSColorSampler (on macOS 27 the system loupe doesn't return a colour to Komori).
/// The screen capture is frozen, with a transparent window on top showing a round 11×11 pixel loupe and the HEX.
/// Click picks the colour, Esc or right-click cancels. The answer arrives exactly once.
@MainActor
final class Loupe {
  static let shared = Loupe()
  /// The colour under the pointer while the loupe is open, for the live swatch in the notch.
  var onHover: ((NSColor) -> Void)?
  private var window: LoupeWindow?
  private var done: ((NSColor?) -> Void)?
  private var keyMonitor: Any?
  /// Counts picks: a screenshot asked for by an earlier one must not open a second loupe.
  private var pickID = 0

  func pick(on screen: NSScreen, _ completion: @escaping (NSColor?) -> Void) {
    finish(nil)
    done = completion
    pickID += 1
    let id = pickID
    // Not a single permission call (CGPreflight/CGRequest/capture) on the main thread: SkyLight waits for tccd
    // with no timeout, and on the main thread this froze the whole island.
    Task { @MainActor in
      let image = await Self.capture(screen)
      guard id == pickID else { return }
      guard let image else {
        komoriLog("eyedropper: no screenshot, closing")
        finish(nil)
        return
      }
      show(image, on: screen)
    }
  }

  /// Screen capture in the background with a timeout: SkyLight's permission check can wait for tccd forever,
  /// and on the main thread this froze the whole island.
  private static func capture(_ screen: NSScreen) async -> CGImage? {
    typealias Fn = @convention(c) (CGDirectDisplayID) -> Unmanaged<CGImage>?
    guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
          let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGDisplayCreateImage") else { return nil }
    let scale = screen.backingScaleFactor
    return await withCheckedContinuation { (cont: CheckedContinuation<CGImage?, Never>) in
      let lock = NSLock()
      var resumed = false
      func resume(_ img: CGImage?) {
        lock.lock(); defer { lock.unlock() }
        guard !resumed else { return }
        resumed = true
        cont.resume(returning: img)
      }
      // ScreenCaptureKit: replayd checks the permissions. The old CG calls (CGPreflight, CGDisplayCreateImage)
      // hang for Komori on macOS 27 inside SkyLight's permission check, with no answer.
      // Capture through the system screencapture tool: for Komori on macOS 27 both the CG calls and the in-process
      // ScreenCaptureKit replies never return, while the tool finishes in a fraction of a second.
      DispatchQueue.global(qos: .userInteractive).async {
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("komori-loupe-\(UUID().uuidString).png")
        // A picture of the whole screen doesn't stay on disk.
        defer { try? FileManager.default.removeItem(at: url) }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        let n = (NSScreen.screens.firstIndex(where: { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID) == id }) ?? 0) + 1
        p.arguments = ["-x", "-D", "\(n)", url.path]
        do { try p.run() } catch { komoriLog("eyedropper: screencapture didn't start"); resume(nil); return }
        p.waitUntilExit()
        let img = (try? Data(contentsOf: url)).flatMap { CGImageSourceCreateWithData($0 as CFData, nil) }.flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
        if img == nil { komoriLog("eyedropper: no screenshot, code \(p.terminationStatus)") }
        resume(img)
      }
      DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
        lock.lock(); let late = !resumed; lock.unlock()
        if late { komoriLog("eyedropper: the screenshot didn't respond within 3 s") }
        resume(nil)
      }
    }
  }

  private func refresh(_ screen: NSScreen) {
    Task { @MainActor in
      try? await Task.sleep(nanoseconds: 150_000_000)
      guard let w = window, let img = await Self.capture(screen), window === w else { return }
      w.view.update(img)
      refresh(screen)
    }
  }

  private func show(_ image: CGImage, on screen: NSScreen) {
    let w = LoupeWindow(screen: screen, image: image)
    w.view.onPick = { [weak self] c in self?.finish(c) }
    window = w
    NSApp.activate(ignoringOtherApps: true)
    w.makeKeyAndOrderFront(nil)
    w.makeFirstResponder(w.view)
    NSCursor.hide()
    keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
      if e.keyCode == 53 { self?.finish(nil); return nil }
      return e
    }
    refresh(screen)
    komoriLog("eyedropper: loupe shown, window \(w.frame), screen \(screen.frame), snapshot \(image.width)×\(image.height)")
  }

  private func finish(_ c: NSColor?) {
    if window != nil { NSCursor.unhide() }
    window?.orderOut(nil)
    window = nil
    if let m = keyMonitor { NSEvent.removeMonitor(m) }
    keyMonitor = nil
    let d = done
    done = nil
    d?(c)
  }
}

final class LoupeWindow: NSPanel {
  let view: LoupeView

  init(screen: NSScreen, image: CGImage) {
    view = LoupeView(image: image, scale: screen.backingScaleFactor)
    super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    setFrame(screen.frame, display: false)
    level = .screenSaver
    isOpaque = false
    backgroundColor = .clear
    hasShadow = false
    // The loupe itself is excluded from captures, so the capture can be refreshed while it's open.
    sharingType = .none
    acceptsMouseMovedEvents = true
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
    contentView = view
  }

  override var canBecomeKey: Bool { true }
}

final class LoupeView: NSView {
  private var image: CGImage
  private var rep: NSBitmapImageRep

  /// A fresh screen capture: the loupe is live, not a frozen frame from the moment it opened.
  func update(_ img: CGImage) {
    image = img
    rep = NSBitmapImageRep(cgImage: img)
    needsDisplay = true
  }
  private let scale: CGFloat
  private var point: CGPoint?
  var onPick: ((NSColor?) -> Void)?

  private let cells = 11
  private let cell: CGFloat = 11

  init(image: CGImage, scale: CGFloat) {
    self.image = image
    self.rep = NSBitmapImageRep(cgImage: image)
    self.scale = scale
    super.init(frame: .zero)
  }

  required init?(coder: NSCoder) { fatalError() }

  override var acceptsFirstResponder: Bool { true }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    follow?.invalidate()
    guard window != nil else { return }
    // A background app's window doesn't always get mouseMoved, so we track the pointer ourselves at 120 Hz.
    let t = Timer(timeInterval: 1.0 / 120, repeats: true) { [weak self] t in
      if let self { self.trackCursor() } else { t.invalidate() }
    }
    RunLoop.main.add(t, forMode: .common)
    follow = t
    trackCursor()
  }

  private var follow: Timer?

  private func trackCursor() {
    guard let w = window else { follow?.invalidate(); return }
    let p = convert(w.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
    guard p != point else { return }
    point = p
    needsDisplay = true
  }

  override func mouseMoved(with e: NSEvent) { point = convert(e.locationInWindow, from: nil); needsDisplay = true }
  override func mouseDragged(with e: NSEvent) { mouseMoved(with: e) }
  override func mouseDown(with e: NSEvent) {
    point = convert(e.locationInWindow, from: nil)
    onPick?(color(at: point!))
  }
  override func rightMouseDown(with e: NSEvent) { onPick?(nil) }
  override func keyDown(with e: NSEvent) { if e.keyCode == 53 { onPick?(nil) } else { super.keyDown(with: e) } }

  /// The capture pixel under a view point (the capture's origin is top left).
  private func pixel(_ p: CGPoint) -> (Int, Int) {
    let x = Int((p.x * scale).rounded(.down))
    let y = Int(((bounds.height - p.y) * scale).rounded(.down))
    return (min(max(0, x), rep.pixelsWide - 1), min(max(0, y), rep.pixelsHigh - 1))
  }

  private func color(at p: CGPoint) -> NSColor? {
    let (x, y) = pixel(p)
    return rep.colorAt(x: x, y: y)
  }

  override func draw(_ dirty: NSRect) {
    guard let p = point, let ctx = NSGraphicsContext.current?.cgContext else { return }
    let size = CGFloat(cells) * cell
    let r = CGRect(x: p.x - size / 2, y: p.y - size / 2, width: size, height: size)
    let (px, py) = pixel(p)
    let half = cells / 2
    let crop = CGRect(x: px - half, y: py - half, width: cells, height: cells)

    ctx.saveGState()
    let circle = CGPath(ellipseIn: r, transform: nil)
    ctx.setShadow(offset: CGSize(width: 0, height: -2), blur: 10, color: NSColor.black.withAlphaComponent(0.4).cgColor)
    ctx.addPath(circle); ctx.setFillColor(NSColor.black.cgColor); ctx.fillPath()
    ctx.setShadow(offset: .zero, blur: 0, color: nil)
    ctx.addPath(circle); ctx.clip()
    ctx.interpolationQuality = .none
    if let sub = image.cropping(to: crop) {
      // Screen edges: a cropped piece smaller than 11×11 is placed at its spot in the grid.
      let dx = CGFloat(Int(crop.minX) < 0 ? -Int(crop.minX) : 0) * cell
      let dyTop = CGFloat(Int(crop.minY) < 0 ? -Int(crop.minY) : 0) * cell
      let dst = CGRect(x: r.minX + dx, y: r.maxY - dyTop - CGFloat(sub.height) * cell,
                       width: CGFloat(sub.width) * cell, height: CGFloat(sub.height) * cell)
      ctx.draw(sub, in: dst)
    }
    ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.12).cgColor)
    ctx.setLineWidth(0.5)
    for i in 1..<cells {
      let o = CGFloat(i) * cell
      ctx.move(to: CGPoint(x: r.minX + o, y: r.minY)); ctx.addLine(to: CGPoint(x: r.minX + o, y: r.maxY))
      ctx.move(to: CGPoint(x: r.minX, y: r.minY + o)); ctx.addLine(to: CGPoint(x: r.maxX, y: r.minY + o))
    }
    ctx.strokePath()
    ctx.restoreGState()

    // Centre pixel and the circle outline.
    let c = CGRect(x: r.minX + CGFloat(half) * cell, y: r.minY + CGFloat(half) * cell, width: cell, height: cell)
    ctx.setLineWidth(1.5)
    ctx.setStrokeColor(NSColor.black.cgColor); ctx.stroke(c.insetBy(dx: -0.75, dy: -0.75))
    ctx.setStrokeColor(NSColor.white.cgColor); ctx.stroke(c.insetBy(dx: -2, dy: -2))
    ctx.addPath(CGPath(ellipseIn: r.insetBy(dx: 1, dy: 1), transform: nil))
    ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.9).cgColor); ctx.setLineWidth(2); ctx.strokePath()

    // HEX under the loupe.
    if let col = color(at: p) {
      Loupe.shared.onHover?(col.usingColorSpace(.sRGB) ?? col)
      let hex = (col.usingColorSpace(.sRGB) ?? col).hexString
      let attrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold),
        .foregroundColor: NSColor.white,
      ]
      let s = NSAttributedString(string: hex, attributes: attrs)
      let ts = s.size()
      let pill = CGRect(x: p.x - ts.width / 2 - 8, y: r.minY - ts.height - 14, width: ts.width + 16, height: ts.height + 6)
      ctx.addPath(CGPath(roundedRect: pill, cornerWidth: pill.height / 2, cornerHeight: pill.height / 2, transform: nil))
      ctx.setFillColor(NSColor.black.withAlphaComponent(0.85).cgColor); ctx.fillPath()
      s.draw(at: CGPoint(x: pill.minX + 8, y: pill.minY + 3))
    }
  }
}
