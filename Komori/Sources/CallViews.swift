import AVFoundation
import AppKit
import EventKit
import SwiftUI

// MARK: - Preview camera

/// Front camera for the Call tab: on only while the tab is open (Figma, flow 13).
/// Average frame brightness → "Good light" / "A bit dark" chip.
@Observable
final class CallCamera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
  static let shared = CallCamera()

  let session = AVCaptureSession()
  private(set) var running = false
  /// The user turned the preview off with the Camera button.
  /// Off by default: the camera turns on only when pressed (Alex, Dec 18), like in Zoom and FaceTime.
  var enabled = false { didSet { enabled ? start() : stop() } }
  private(set) var brightness: Double = 0.5
  private(set) var denied = false
  @ObservationIgnored private var configured = false
  @ObservationIgnored private let queue = DispatchQueue(label: "komori.callcam")
  @ObservationIgnored private var lastSample = Date.distantPast

  func start() {
    guard enabled, !running else { return }
    switch AVCaptureDevice.authorizationStatus(for: .video) {
    case .notDetermined:
      Permissions.shared.willPrompt?()
      AVCaptureDevice.requestAccess(for: .video) { ok in DispatchQueue.main.async { ok ? self.start() : (self.denied = true) } }
      return
    case .denied, .restricted:
      denied = true
      return
    default: break
    }
    denied = false
    queue.async {
      if !self.configured {
        self.session.beginConfiguration()
        self.session.sessionPreset = .medium
        if let dev = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front) ?? AVCaptureDevice.default(for: .video),
           let input = try? AVCaptureDeviceInput(device: dev), self.session.canAddInput(input) {
          self.session.addInput(input)
        }
        let out = AVCaptureVideoDataOutput()
        out.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
        out.alwaysDiscardsLateVideoFrames = true
        out.setSampleBufferDelegate(self, queue: self.queue)
        if self.session.canAddOutput(out) { self.session.addOutput(out) }
        self.session.commitConfiguration()
        self.configured = true
      }
      // By the time the queue gets here the camera may already be off; then don't start.
      guard DispatchQueue.main.sync(execute: { self.enabled }) else { return }
      self.session.startRunning()
      DispatchQueue.main.async { self.running = self.session.isRunning && self.enabled }
    }
  }

  /// Always stop, even if the start is still queued: otherwise the preview could stay on while the button is off.
  func stop() {
    queue.async {
      self.session.stopRunning()
      DispatchQueue.main.async { self.running = false }
    }
  }

  nonisolated func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
    // Brightness once a second: average of the Y plane with a step of 16.
    let now = Date()
    guard now.timeIntervalSince(lastSample) > 1, let px = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
    lastSample = now
    CVPixelBufferLockBaseAddress(px, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(px, .readOnly) }
    guard let base = CVPixelBufferGetBaseAddressOfPlane(px, 0) else { return }
    let w = CVPixelBufferGetWidthOfPlane(px, 0), h = CVPixelBufferGetHeightOfPlane(px, 0), row = CVPixelBufferGetBytesPerRowOfPlane(px, 0)
    let p = base.assumingMemoryBound(to: UInt8.self)
    var sum = 0, n = 0
    var y = 0
    while y < h { var x = 0; while x < w { sum += Int(p[y * row + x]); n += 1; x += 16 }; y += 16 }
    let b = n > 0 ? Double(sum) / Double(n) / 255 : 0.5
    DispatchQueue.main.async { self.brightness = b }
  }
}

/// Camera preview is mirrored.
struct CameraPreview: NSViewRepresentable {
  let session: AVCaptureSession
  func makeNSView(context: Context) -> NSView {
    let v = NSView()
    v.wantsLayer = true
    let l = AVCaptureVideoPreviewLayer(session: session)
    l.videoGravity = .resizeAspectFill
    if let c = l.connection, c.isVideoMirroringSupported {
      c.automaticallyAdjustsVideoMirroring = false
      c.isVideoMirrored = true
    }
    v.layer = l
    return v
  }
  func updateNSView(_ v: NSView, context: Context) {
    if let l = v.layer as? AVCaptureVideoPreviewLayer, let c = l.connection, c.isVideoMirroringSupported, !c.isVideoMirrored {
      c.automaticallyAdjustsVideoMirroring = false
      c.isVideoMirrored = true
    }
  }
}

// MARK: - Call tab

struct CallPage: View {
  @Bindable var model: IslandModel
  var mon = CallMonitor.shared
  var cam = CallCamera.shared

  /// The camera in the Call tab is off for now (Alex, Dec 18): we can't control another app's camera, so it adds little.
  /// The code is kept; set this to true to bring it back.
  static let cameraFeature = false
  /// The separate Call tab is hidden for now too (Alex, Dec 18): the microphone is muted by clicking the "in a call" compact view.
  static let tabFeature = false

  static let previewH: CGFloat = 170
  static let ctrlH: CGFloat = 64
  static let meetH: CGFloat = 52
  static let rowH: CGFloat = 44
  static let bigH: CGFloat = 64

  static func height() -> CGFloat {
    let top: CGFloat = 32 + T.tabBarH + 8
    let m = CallMonitor.shared
    if m.inCall {
      let n = CGFloat(max(1, m.micApps.count + (m.fake != nil ? 1 : 0)))
      return top + n * rowH + 8 + bigH + T.pad
    }
    let meet: CGFloat = CallPage.nextMeeting() != nil ? 8 + meetH : 0
    return top + (cameraFeature ? previewH + 8 : 0) + ctrlH + meet + T.pad
  }

  static func nextMeeting() -> (EKEvent, URL)? {
    let st = CalendarStore.shared
    guard let e = st.next, let u = st.joinURL(e), e.startDate.timeIntervalSinceNow < 12 * 3600 else { return nil }
    return (e, u)
  }

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 0) {
        Spacer()
        IPhoneCameraButton(icon: "i-phone-linear", controller: nil)
      }
      .padding(.trailing, T.pad)
      .padding(.top, 4)
      .frame(height: 32, alignment: .top)
      .padding(.bottom, T.tabBarH + 8)

      Group {
        if mon.inCall { during } else { before }
      }
      .padding(.horizontal, T.pad)
      Spacer(minLength: 0)
    }
    .foregroundStyle(.white)
    .frame(width: T.expandedWidth, height: Self.height(), alignment: .top)
    .onDisappear { cam.enabled = false }
    // A call started: turn our preview off, the call app needs the camera.
    .onChange(of: mon.inCall) { _, c in if c { cam.enabled = false } }
  }

  // MARK: Before a meeting

  private var before: some View {
    VStack(spacing: 8) {
      if Self.cameraFeature {
      ZStack(alignment: .bottomLeading) {
        RoundedRectangle(cornerRadius: 12, style: .continuous).fill(DS.Fill.card)
        Group {
          if cam.running {
            CameraPreview(session: cam.session)
          } else {
            // Label only: the camera is turned on with the Camera button at the bottom (Alex, Dec 18).
            VStack(spacing: 6) {
              Solar("videocamera-linear", size: 22).opacity(0.5)
              Text(cam.denied ? L("Нет доступа к камере") : cam.enabled ? L("Включаем камеру") : L("Камера выключена"))
                .font(DS.Typo.label).foregroundStyle(DS.Ink.secondary)
              // Refused earlier: macOS won't ask again, so the way back is System Settings → Camera.
              if cam.denied {
                Button { model.holdOpen(); Permissions.shared.openSettings(.camera) } label: {
                  Text(L("Открыть Настройки")).font(DS.Typo.labelStrong).padding(.horizontal, 10).frame(height: 24)
                    .background(RoundedRectangle(cornerRadius: DS.Radius.small, style: .continuous).fill(DS.Fill.tonal))
                }
                .buttonStyle(PressStyle(scale: 0.94))
                .padding(.top, 2)
              }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
          }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        if cam.running {
          Text(cam.brightness > 0.28 ? L("Свет хороший") : L("Темновато"))
            .font(.system(size: 11, weight: .semibold))
            .padding(.horizontal, 8).frame(height: 22)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.black.opacity(0.55)))
            .padding(8)
        }
      }
      .frame(height: Self.previewH)
      }

      HStack(spacing: 8) {
        // Buttons sit at the island's bottom corners: this corner is 20, concentric (if there is no meeting below).
        let low = Self.nextMeeting() == nil
        CallToggle(icon: mon.muted ? "microphone-3-off-bold" : "microphone-3-bold", title: mon.muted ? L("Микрофон выключен везде") : L("Микрофон"), on: !mon.muted, alert: mon.muted,
                   corner: low ? (Self.cameraFeature ? .leading : .both) : nil) { mon.toggleMute() }
        if Self.cameraFeature {
          CallToggle(icon: cam.enabled ? "videocamera-bold" : "videocamera-linear", title: L("Камера"), on: cam.enabled, corner: low ? .trailing : nil) { cam.enabled.toggle() }
        }
      }
      .frame(height: Self.ctrlH)

      if let (e, u) = Self.nextMeeting() {
        MeetingRow(event: e, url: u)
          .frame(height: Self.meetH)
      }
    }
  }

  // MARK: During a meeting

  private var during: some View {
    VStack(spacing: 8) {
      VStack(spacing: 0) {
        let apps = (mon.fake.map { [$0] } ?? []) + mon.micApps
        ForEach(Array(apps.enumerated()), id: \.element.id) { i, a in
          if i > 0 { Rectangle().fill(DS.Fill.plateHover).frame(height: 1).padding(.leading, 50) }
          HStack(spacing: 10) {
            AppLogo(app: a, size: 28)
            Text(a.name).font(DS.Typo.body).lineLimit(1)
            Spacer(minLength: 0)
            MicCamIcons(size: 15, cam: CallPage.cameraFeature && i == 0 && mon.camBusy)
          }
          .padding(.horizontal, 12)
          .frame(height: Self.rowH)
        }
      }
      .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(DS.Fill.card))

      HStack(spacing: 8) {
        BigCallButton(icon: mon.muted ? "microphone-3-off-bold" : "microphone-3-bold", title: L("Микрофон"), corner: Self.cameraFeature ? .leading : .both,
                      sub: mon.muted ? L("выключен везде") : L("включён"), alert: mon.muted) { mon.toggleMute() }
        // macOS doesn't let us turn off another app's camera: the button honestly opens the call app.
        if Self.cameraFeature {
        BigCallButton(icon: mon.camBusy ? "videocamera-bold" : "videocamera-linear", title: L("Камера"), corner: .trailing,
                      sub: mon.leadApp.map { L("выключается в %@", $0.name) } ?? (mon.camBusy ? L("занята") : L("свободна")), alert: false) {
          // Another app's camera can't be controlled, so we open that app.
          if let a = mon.leadApp, let app = NSRunningApplication.runningApplications(withBundleIdentifier: a.bundleID).first { app.activate() }
        }
        }
      }
      .frame(height: Self.bigH)
    }
  }
}

/// Busy icons on the right: microphone orange (or red and crossed out if we muted it), camera green.
struct MicCamIcons: View {
  var size: CGFloat = 15
  var cam: Bool
  var mon = CallMonitor.shared
  static let orange = DS.Palette.orange
  static let green = DS.Palette.green
  var body: some View {
    HStack(spacing: 6) {
      if cam { Solar("videocamera-bold", size: size, color: Self.green) }
      Solar(mon.muted ? "microphone-3-off-bold" : "microphone-3-bold", size: size, color: mon.muted ? LimitsStore.red : Self.orange)
    }
  }
}

struct AppLogo: View {
  let app: CallMonitor.App
  var size: CGFloat = 28
  var body: some View {
    Group {
      if let i = app.icon { Image(nsImage: i).resizable().interpolation(.high) }
      else { RoundedRectangle(cornerRadius: size / 4, style: .continuous).fill(DS.Fill.tonal).overlay(Solar("microphone-3-linear", size: size * 0.5)) }
    }
    .frame(width: size, height: size)
  }
}

/// Button shape: 12, and the corner touching the island's bottom corner is T.rInner (20).
enum CallCorner { case leading, trailing, both }

func callShape(_ corner: CallCorner?) -> UnevenRoundedRectangle {
  let l = corner == .leading || corner == .both, t = corner == .trailing || corner == .both
  return UnevenRoundedRectangle(cornerRadii: .init(topLeading: 12, bottomLeading: l ? T.rInner : 12,
                                                   bottomTrailing: t ? T.rInner : 12, topTrailing: 12), style: .continuous)
}

struct CallToggle: View {
  let icon: String
  let title: String
  let on: Bool
  var alert = false
  var corner: CallCorner? = nil
  let action: () -> Void
  @State private var hover = false
  var body: some View {
    Button(action: action) {
      VStack(spacing: 4) {
        Solar(icon, size: 20, color: alert ? LimitsStore.red : .white).opacity(on || alert ? 1 : 0.6)
        Text(title).font(DS.Typo.labelStrong).foregroundStyle(alert ? LimitsStore.red : .white).opacity(on || alert ? 1 : 0.6)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(callShape(corner)
        .fill((alert ? LimitsStore.red.opacity(0.16) : Color.white.opacity(on ? 0.14 : hover ? 0.09 : 0.06))
          .shadow(.inner(color: .white.opacity(on && !alert ? 0.1 : 0), radius: 0, x: 0, y: 1))))
      .contentShape(Rectangle())
      .onHover { h in withAnimation(DS.Motion.hover) { hover = h } }
    }
    .buttonStyle(PressStyle(scale: 0.96))
  }
}

struct BigCallButton: View {
  let icon: String
  let title: String
  var corner: CallCorner? = nil
  let sub: String
  let alert: Bool
  let action: () -> Void
  @State private var hover = false
  var body: some View {
    Button(action: action) {
      HStack(spacing: 10) {
        Solar(icon, size: 22, color: alert ? LimitsStore.red : .white)
        VStack(alignment: .leading, spacing: 1) {
          Text(title).font(.system(size: 14, weight: .semibold))
          Text(sub).font(.system(size: 11)).opacity(alert ? 0.9 : 0.55)
        }
        .foregroundStyle(alert ? LimitsStore.red : .white)
        Spacer(minLength: 0)
      }
      .padding(10)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(callShape(corner)
        .fill(alert ? LimitsStore.red.opacity(0.16) : Color.white.opacity(hover ? 0.1 : 0.06)))
      .contentShape(Rectangle())
      .onHover { h in withAnimation(DS.Motion.hover) { hover = h } }
    }
    .buttonStyle(PressStyle(scale: 0.97))
  }
}

/// Next meeting with a link: logo of the app that will open the link, title, "in 4 min, 15:00–15:30", "Join".
struct MeetingRow: View {
  let event: EKEvent
  let url: URL
  @State private var hover = false
  var body: some View {
    let hm = DateFormatter()
    hm.dateFormat = Lang.hmShort
    let icon = NSWorkspace.shared.urlForApplication(toOpen: url).map { NSWorkspace.shared.icon(forFile: $0.path) }
    return HStack(spacing: 10) {
      Group {
        if let icon { Image(nsImage: icon).resizable() } else { Solar("videocamera-record-bold", size: 18) }
      }
      .frame(width: 28, height: 28)
      VStack(alignment: .leading, spacing: 1) {
        Text(event.title ?? L("Встреча")).font(DS.Typo.body).lineLimit(1)
        Text("\(CalendarStore.shared.until(event)), \(hm.string(from: event.startDate))–\(hm.string(from: event.endDate))")
          .font(.system(size: 11)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
      }
      Spacer(minLength: 0)
      Button { NSWorkspace.shared.open(url) } label: {
        Text(L("Войти")).font(DS.Typo.labelStrong)
          .padding(.horizontal, 12).frame(height: 28)
          .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(hover ? 0.2 : 0.14)))
      }
      .buttonStyle(PressStyle(scale: 0.94))
      .onHover { h in withAnimation(DS.Motion.hover) { hover = h } }
    }
    .padding(.horizontal, 12)
    .frame(maxHeight: .infinity)
    .background(UnevenRoundedRectangle(cornerRadii: .init(topLeading: 12, bottomLeading: T.rInner, bottomTrailing: T.rInner, topTrailing: 12), style: .continuous).fill(DS.Fill.card))
  }
}

// MARK: - "In a call" compact view and "listening" banner

struct CallCompactView: View {
  let app: CallMonitor.App?
  let muted: Bool
  let width: CGFloat
  var body: some View {
    HStack(spacing: 0) {
      if let app {
        AppLogo(app: app, size: 22).clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
      }
      Spacer(minLength: 0)
      HStack(spacing: 6) {
        if CallPage.cameraFeature && CallMonitor.shared.camBusy { Solar("videocamera-bold", size: 15, color: MicCamIcons.green) }
        // Clicking the microphone toggles global mute; clicking anything else opens the Call tab.
        Button { CallMonitor.shared.toggleMute() } label: {
          Solar(muted ? "microphone-3-off-bold" : "microphone-3-bold", size: 15, color: muted ? LimitsStore.red : MicCamIcons.orange)
            .frame(width: 22, height: 22)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.8))
      }
    }
    .padding(.horizontal, T.compactInset)
    .frame(width: width, height: T.notch.height)
  }

  /// Right ear E: microphone 15 (+ camera 15 and a 6 gap), at least the 22 slot.
  static var ear: CGFloat { CallPage.cameraFeature && CallMonitor.shared.camBusy ? 15 + 6 + 22 : 22 }
}

struct LineBannerEvent: Equatable {
  enum Kind: Equatable {
    case listening(CallMonitor.App), waitingPhoto
    /// First launch: a macOS permission prompt is up, onboarding waits in the notch.
    case waitingAccess
    /// Copied on iPhone: "Text" or an image thumbnail (Flow 14).
    case iphoneText, iphoneImage(URL)
    /// Focus on / off: the mode's SF Symbol, its colour and name.
    case focus(name: String, symbol: String, tint: NSColor, on: Bool)
    /// Translation copied.
    case translated
    /// The microphone was muted or unmuted everywhere with the shortcut.
    case microphone(on: Bool)
  }
  var kind: Kind
  var id = UUID()
  var start = Date()

  var text: String {
    switch kind {
    case .listening: return L("слушает")
    case .waitingPhoto: return L("Ждём снимок")
    case .waitingAccess: return L("Ждём доступ")
    case .iphoneText: return L("Текст")
    case .iphoneImage: return ""
    case .focus(let n, _, _, let on): return on ? n : L("Фокус выкл.")
    case .translated: return L("Скопировано")
    case .microphone(let on): return on ? L("Микрофон включён") : L("Микрофон выключен")
    }
  }

  /// How long it stays: "listening" 2 s, waiting for a photo up to 180 s, focus 2 s, everything else 1.5 s.
  var life: TimeInterval {
    switch kind {
    case .listening, .focus, .microphone: return 2
    case .waitingPhoto: return 180
    // Onboarding takes it away itself, when the prompt is answered.
    case .waitingAccess: return 3600
    default: return 1.5
    }
  }

  /// E: 24 on the left, on the right icon 14 + 4 + text.
  var ear: CGFloat {
    let w = ceil((text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13, weight: .semibold)]).width)
    switch kind {
    case .listening: return max(T.compactSlot, 14 + 4 + w + 6)
    case .waitingPhoto, .waitingAccess: return max(24, w + 4)
    case .iphoneImage: return T.compactSlot
    // Right ear: text 12 Semibold; the compact view is at most 400 wide (long mode names are truncated).
    case .iphoneText, .focus, .translated, .microphone:
      let w12 = ceil((text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12, weight: .semibold)]).width)
      return min(max(T.compactSlot, w12 + 4), (400 - T.notch.width) / 2 - T.compactInset - 6)
    }
  }
  /// "listening": banner W = 16 + 2E + 197, h40. "Waiting for photo" is a regular compact view at notch height (Alex, Dec 18):
  /// ear = padding 5 + content + 6 gap to the camera zone, text 13 Semibold, same as the timer and calendar.
  var size: CGSize {
    switch kind {
    case .listening: return CGSize(width: T.notch.width + 2 * IslandModel.ear(ear), height: T.notch.height)
    case .waitingPhoto: return CGSize(width: T.notch.width + 2 * IslandModel.ear(Self.waitW), height: T.notch.height)
    case .waitingAccess: return CGSize(width: T.notch.width + 2 * IslandModel.ear(ear + 2), height: T.notch.height)
    default: return CGSize(width: T.notch.width + 2 * IslandModel.ear(ear), height: T.notch.height)
    }
  }
  static var waitW: CGFloat { ceil((L("Ждём снимок") as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13, weight: .semibold)]).width) + 6 }
}

struct LineBannerView: View {
  let e: LineBannerEvent
  var body: some View {
    HStack(spacing: 0) {
      switch e.kind {
      case .listening(let a):
        AppLogo(app: a, size: T.compactSlot).clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        Spacer(minLength: 0)
        HStack(spacing: 4) {
          Solar("microphone-3-bold", size: 14, color: MicCamIcons.orange)
          Text(e.text).font(DS.Typo.bodyStrong)
        }
        .padding(.horizontal, 3)
      case .waitingPhoto:
        Solar("i-phone-linear", size: 18).frame(width: T.compactSlot, height: T.compactSlot)
        Spacer(minLength: 0)
        Text(e.text).font(DS.Typo.bodyStrong).padding(.horizontal, 3)
      case .waitingAccess:
        Solar("shield-check-linear", size: 18).frame(width: T.compactSlot, height: T.compactSlot)
        Spacer(minLength: 0)
        Text(e.text).font(DS.Typo.bodyStrong).padding(.horizontal, 3)
      case .iphoneText:
        Solar("i-phone-linear", size: 18).frame(width: T.compactSlot, height: T.compactSlot)
        Spacer(minLength: 0)
        Text(e.text).font(DS.Typo.labelStrong).foregroundStyle(.white.opacity(0.9)).padding(.horizontal, 2)
      case .iphoneImage(let url):
        Solar("i-phone-linear", size: 18).frame(width: T.compactSlot, height: T.compactSlot)
        Spacer(minLength: 0)
        Group {
          if let img = NSImage(contentsOf: url) { Image(nsImage: img).resizable().aspectRatio(contentMode: .fill) } else { Color.white.opacity(0.1) }
        }
        .frame(width: T.compactSlot, height: T.compactSlot)
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.white.opacity(0.1), lineWidth: 0.5))
      case .focus(_, let symbol, let tint, let on):
        Image(systemName: on ? symbol + (symbol.hasSuffix(".fill") ? "" : "") : symbol.replacingOccurrences(of: ".fill", with: ""))
          .font(.system(size: 15, weight: .semibold))
          .foregroundStyle(on ? Color(nsColor: tint) : Color.white.opacity(0.55))
          .frame(width: T.compactSlot, height: T.compactSlot)
        Spacer(minLength: 0)
        Text(e.text).font(DS.Typo.labelStrong).foregroundStyle(.white.opacity(on ? 0.9 : 0.55))
          .lineLimit(1).truncationMode(.tail).padding(.horizontal, 2)
      case .translated:
        // "Copied" is confirmed with the green filled check, as everywhere (Alex, Dec 21).
        Solar("check-circle-bold", size: 18, color: DS.Palette.green).frame(width: T.compactSlot, height: T.compactSlot)
        Spacer(minLength: 0)
        Text(e.text).font(DS.Typo.labelStrong).foregroundStyle(.white.opacity(0.9)).padding(.horizontal, 2)
      case .microphone(let on):
        // The same two icons as in the call view.
        Solar(on ? "microphone-3-bold" : "microphone-3-off-bold", size: 18, color: on ? MicCamIcons.orange : LimitsStore.red)
          .frame(width: T.compactSlot, height: T.compactSlot)
        Spacer(minLength: 0)
        Text(e.text).font(DS.Typo.labelStrong).foregroundStyle(.white.opacity(0.9)).lineLimit(1).padding(.horizontal, 2)
      }
    }
    .foregroundStyle(.white)
    .padding(.horizontal, T.compactInset)
    .frame(width: e.size.width, height: e.size.height)
  }
}

// MARK: - iPhone camera

/// Header button (shelf, Call): the system Continuity Camera menu: "Take Photo", "Scan Documents", "Add Sketch".
struct IPhoneCameraButton: View {
  var icon = "camera-linear"
  let controller: IslandController?
  @State private var hover = false
  var body: some View {
    Button { IPhoneImport.shared.showMenu() } label: {
      ZStack {
        RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.white.opacity(IPhoneImport.shared.menuOpen ? 0.14 : 0.07))
          .opacity(hover || IPhoneImport.shared.menuOpen ? 1 : 0)
        Solar(icon, size: T.headIcon).opacity(hover || IPhoneImport.shared.menuOpen ? T.headIconHover : T.headIconDim)
      }
      .frame(width: 26, height: 24)
      .contentShape(Rectangle())
      .onHover { h in withAnimation(DS.Motion.fadeOut) { hover = h } }
    }
    .buttonStyle(PressStyle(scale: 0.86))
    .islandTip(L("Камера iPhone"))
  }
}

/// Continuity Camera: the standard NSMenuItem.importFromDeviceIdentifier; the result arrives through NSServicesMenuRequestor.
@Observable
final class IPhoneImport: NSResponder, NSServicesMenuRequestor, NSMenuDelegate {
  static let shared = IPhoneImport()
  var menuOpen = false
  @ObservationIgnored var modelProvider: (() -> IslandModel?)?
  var model: IslandModel? { modelProvider?() }
  @ObservationIgnored private var host: NSWindow?
  @ObservationIgnored private var picked: NSMenuItem?
  @ObservationIgnored var testCancel = false
  @ObservationIgnored private var registered = false

  /// Host window: the Continuity Camera menu looks for a responder with readSelection in the key window's responder chain.
  private func hostWindow() -> NSWindow {
    if let host { return host }
    let w = ImportHostWindow(contentRect: NSRect(x: 0, y: 0, width: 1, height: 1), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    w.level = .popUpMenu
    w.becomesKeyOnlyIfNeeded = false
    w.hasShadow = false
    w.isReleasedWhenClosed = false
    w.alphaValue = 0
    w.importer = self
    let v = ImportHostView(frame: NSRect(x: 0, y: 0, width: 1, height: 1))
    v.importer = self
    w.contentView = v
    host = w
    return w
  }

  /// Debug: a sheet on the host window, like Continuity Camera's, to see what happens to the window.
  func sheetTest() {
    let w = hostWindow()
    w.setFrameOrigin(NSEvent.mouseLocation)
    w.makeKeyAndOrderFront(nil)
    let a = NSAlert(); a.messageText = "test"
    a.beginSheetModal(for: w) { _ in }
    DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
      for x in NSApp.windows where x.isVisible { komoriLog("sheet: \(type(of: x)) \(x.frame) alpha \(x.alphaValue)") }
      w.endSheet(a.window); w.orderOut(nil)
    }
  }

  /// The 1×1 host sits at the centre of the screen under the camera notch, so the capture sheet slides out from there, centred under the island.
  static func sheetOrigin() -> NSPoint {
    let scr = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
    let top = scr.frame.maxY - max(scr.safeAreaInsets.top, NSStatusBar.system.thickness) - 6
    return NSPoint(x: scr.frame.midX, y: top)
  }

  /// Host window for the capture sheet while the iPhone camera menu is in use.
  func sheetHost() -> NSWindow? {
    guard let h = host, h.isVisible else { return nil }
    return h
  }

  func showMenu() {
    // Close leftovers from the previous capture (a capture window still hanging around) so they don't pile up.
    if let h = host, let old = h.attachedSheet { h.endSheet(old) }
    // Without registering the types we accept, AppKit doesn't fill in the Continuity Camera item ("Take Photo", "Scan").
    if !registered {
      NSApp.registerServicesMenuSendTypes([], returnTypes: [.png, .tiff, .pdf, NSPasteboard.PasteboardType("public.jpeg"), NSPasteboard.PasteboardType("public.heic")])
      registered = true
    }
    picked = nil
    let menu = NSMenu()
    menu.delegate = self
    // Context menu: AppKit adds the Continuity Camera items ("Take Photo", "Scan Documents") by itself
    // after asking the view for validRequestor. A custom item with importFromDeviceIdentifier only works in the menu bar.
    let head = NSMenuItem(title: L("Камера iPhone"), action: nil, keyEquivalent: "")
    head.isEnabled = false
    menu.addItem(head)
    menu.autoenablesItems = false
    let w = hostWindow()
    // The host window sits right under the pointer (off-screen, the Continuity Camera menu doesn't work).
    w.setFrameOrigin(Self.sheetOrigin())
    // Don't activate the app: switching the active app closes the menu. A non-activating panel gets key window status, which is enough.
    w.makeKeyAndOrderFront(nil)
    w.makeMain()
    let view = w.contentView!
    w.makeFirstResponder(view)
    menuOpen = true
    model?.holdOpen()
    let p = NSEvent.mouseLocation
    if testCancel {
      let d = Timer(timeInterval: 0.8, repeats: false) { [weak self] _ in self?.logMenu(menu, "after 0.8 s") }
      RunLoop.main.add(d, forMode: .eventTracking)
      let t = Timer(timeInterval: 6, repeats: false) { _ in menu.cancelTracking() }
      RunLoop.main.add(t, forMode: .eventTracking)
    }
    _ = p
    guard let ev = NSEvent.mouseEvent(with: .rightMouseDown, location: NSPoint(x: 0.5, y: 0.5), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                      windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return }
    NSMenu.popUpContextMenu(menu, with: ev, for: view)
  }

  func menuWillOpen(_ menu: NSMenu) { komoriLog("iphone: key \(NSApp.keyWindow.map { String(describing: type(of: $0)) } ?? "none") active \(NSApp.isActive)"); logMenu(menu, "opened") }

  func logMenu(_ menu: NSMenu, _ tag: String) {
    func dump(_ m: NSMenu, _ pad: String) -> String {
      m.items.map { "\(pad)\($0.title)\($0.isEnabled ? "" : " (off)")" + ($0.submenu.map { "\n" + dump($0, pad + "  ") } ?? "") }.joined(separator: "\n")
    }
    komoriLog("iphone: menu \(tag)\n\(dump(menu, "  "))")
  }

  func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) { picked = item }

  func dumpWindows(_ tag: String) {
    for x in NSApp.windows where x.isVisible {
      komoriLog("windows \(tag): \(type(of: x)) \(x.frame) alpha \(x.alphaValue) level \(x.level.rawValue) bg \(x.backgroundColor.map { "\($0)" } ?? "-") sheet \(x.isSheet) parent \(x.sheetParent.map { "\(type(of: $0))" } ?? "-")")
    }
  }

  func menuDidClose(_ menu: NSMenu) {
    menuOpen = false
    logMenu(menu, "closed")
    let test = testCancel
    testCancel = false
    // Don't remove the host window right away: the "Take Photo on iPhone" window attaches to the key window. Remove it and it attaches
    // to the island's transparent panel and dims it with a grey rectangle (Alex, Dec 18).
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
      guard let self, let host = self.host else { return }
      if let sheet = host.attachedSheet, !test {
        komoriLog("iphone: waiting for the photo")
        self.model?.startPhotoWait()
        self.sheetObserver = NotificationCenter.default.addObserver(forName: NSWindow.didEndSheetNotification, object: host, queue: .main) { [weak self] _ in
          _ = sheet
          self?.sheetEnded()
        }
      } else {
        host.orderOut(nil)
      }
    }
  }

  @ObservationIgnored private var sheetObserver: NSObjectProtocol?

  /// The capture window closed: the photo arrived or the capture was cancelled.
  private func sheetEnded() {
    if let o = sheetObserver { NotificationCenter.default.removeObserver(o); sheetObserver = nil }
    host?.orderOut(nil)
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
      // The photo never arrived: remove "Waiting for photo".
      self?.model?.finishPhoto(nil)
    }
  }

  // NSServicesMenuRequestor
  override func validRequestor(forSendType sendType: NSPasteboard.PasteboardType?, returnType: NSPasteboard.PasteboardType?) -> Any? {
    komoriLog("iphone: asked for \(sendType?.rawValue ?? "-") → \(returnType?.rawValue ?? "-")")
    guard let r = returnType, NSImage.imageTypes.contains(r.rawValue) || r == .pdf || r == .png || r == .tiff || r.rawValue == "public.jpeg" else {
      return super.validRequestor(forSendType: sendType, returnType: returnType)
    }
    return self
  }

  func readSelection(from pboard: NSPasteboard) -> Bool {
    komoriLog("iphone: received \(pboard.types?.map(\.rawValue).joined(separator: ",") ?? "")")
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appendingPathComponent("komori-iphone", isDirectory: true)
    try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
    let stamp = { () -> String in let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH.mm.ss"; return f.string(from: Date()) }()
    var url: URL?
    var pages = 1
    if let d = pboard.data(forType: .pdf) {
      let u = dir.appendingPathComponent(L("Скан %@", stamp) + ".pdf")
      if (try? d.write(to: u)) != nil { url = u }
      pages = CGPDFDocument(u as CFURL)?.numberOfPages ?? 1
    } else if let d = pboard.data(forType: NSPasteboard.PasteboardType("public.jpeg")) ?? pboard.data(forType: .png) ?? pboard.data(forType: .tiff),
              let img = NSImage(data: d), let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
              let jpg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.9]) {
      let u = dir.appendingPathComponent(L("Фото %@", stamp) + ".jpg")
      if (try? jpg.write(to: u)) != nil { url = u }
    }
    guard let url else { model?.finishPhoto(nil); return false }
    host?.orderOut(nil)
    model?.finishPhoto(IPhoneResult(url: url, pages: pages))
    return true
  }
}

final class ImportHostView: NSView {
  weak var importer: IPhoneImport?
  override var acceptsFirstResponder: Bool { true }
  override func validRequestor(forSendType sendType: NSPasteboard.PasteboardType?, returnType: NSPasteboard.PasteboardType?) -> Any? {
    importer?.validRequestor(forSendType: sendType, returnType: returnType) ?? super.validRequestor(forSendType: sendType, returnType: returnType)
  }
}

final class ImportHostWindow: NSPanel {
  weak var importer: IPhoneImport?
  override var canBecomeKey: Bool { true }
  /// The "Take Photo on iPhone" window attaches to the main window and dims it. The invisible 1×1 host must be main,
  /// otherwise the island's transparent panel gets dimmed: a grey rectangle across half the screen (Alex, Dec 18).
  override var canBecomeMain: Bool { true }
  override func validRequestor(forSendType sendType: NSPasteboard.PasteboardType?, returnType: NSPasteboard.PasteboardType?) -> Any? {
    importer?.validRequestor(forSendType: sendType, returnType: returnType) ?? super.validRequestor(forSendType: sendType, returnType: returnType)
  }
  override func cancelOperation(_ sender: Any?) { orderOut(nil); importer?.model?.finishPhoto(nil) }
}

struct IPhoneResult: Equatable {
  let url: URL
  let pages: Int
  /// A link copied on iPhone (banner "iPhone / just now", "Open" button opens the browser).
  var link: URL? = nil
  var id = UUID()
  var start = Date()
  var isPDF: Bool { url.pathExtension.lowercased() == "pdf" }

  var title: String {
    if let l = link { return (l.host ?? l.absoluteString).replacingOccurrences(of: "www.", with: "") + l.path }
    return isPDF ? (pages > 1 ? L("Скан, %d стр.", pages) : L("Скан")) : L("Фото")
  }
  var detail: String {
    if link != nil { return L("Ссылка, уже на полке") }
    let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) } ?? ""
    return L("%@, %@, уже на полке", isPDF ? "PDF" : "JPG", size)
  }
}

/// Two-line banner "file from iPhone on the shelf" (like the drop banner, without the brand colour).
struct IPhoneResultBanner: View {
  let r: IPhoneResult
  static let size = CGSize(width: 400, height: 100)
  var body: some View {
    let shape = UnevenRoundedRectangle(cornerRadii: .init(topLeading: 12, bottomLeading: 20, bottomTrailing: 20, topTrailing: 12), style: .continuous)
    VStack(spacing: 0) {
      HStack {
        Text("iPhone")
        Spacer()
        Text(L("только что"))
      }
      .font(DS.Typo.labelStrong)
      .foregroundStyle(.white.opacity(0.55))
      .frame(height: 32)

      HStack(spacing: 10) {
        if r.link != nil {
          Solar("link-linear", size: 20)
            .frame(width: 40, height: 40)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(DS.Fill.hover))
        } else {
          Group {
            if let img = NSImage(contentsOf: r.url) {
              Image(nsImage: img).resizable().aspectRatio(contentMode: .fill)
            } else {
              Color.white.opacity(0.1)
            }
          }
          .frame(width: 40, height: 48)
          .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
          .onDrag { NSItemProvider(contentsOf: r.url) ?? NSItemProvider() }
        }
        VStack(alignment: .leading, spacing: 1) {
          Text(r.title).font(.system(size: 15, weight: .semibold)).lineLimit(1).truncationMode(.middle)
          Text(r.detail).font(.system(size: 12)).foregroundStyle(.white.opacity(0.55))
        }
        Spacer(minLength: 0)
        Button { if let l = r.link { NSWorkspace.shared.open(l) } else { ShelfActions.quickLookURL(r.url) } } label: {
          Text(L("Открыть")).font(DS.Typo.labelStrong).foregroundStyle(.black)
            .padding(.horizontal, 12).frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white))
        }
        .buttonStyle(PressStyle(scale: 0.92))
      }
      .padding(EdgeInsets(top: 4, leading: 8, bottom: 4, trailing: 10))
      .frame(height: 56)
      .background(shape.fill(DS.Fill.card))
    }
    .foregroundStyle(.white)
    .padding(.horizontal, 12)
    .frame(width: Self.size.width, height: Self.size.height, alignment: .top)
  }
}

// MARK: - Right satellite: Limits and Call

struct RightSatellite: View {
  @Bindable var model: IslandModel
  @Namespace private var ns
  @State private var hovered: Page?
  static var pages: [Page] { CallPage.tabFeature ? [.widgets, .limits, .translator, .call] : [.widgets, .limits, .translator] }
  static var height: CGFloat { 4 + CGFloat(pages.count) * 36 + CGFloat(pages.count - 1) * 2 + 4 }

  var body: some View {
    VStack(spacing: 2) {
      ForEach(Array(Self.pages.enumerated()), id: \.element) { i, p in
        let on = model.page == p
        Button { model.setPage(p) } label: {
          ZStack {
            if on {
              Circle().fill(Color.white.opacity(0.14).shadow(.inner(color: .white.opacity(0.1), radius: 0, x: 0, y: 1)))
                .matchedGeometryEffect(id: "rpill", in: ns)
            }
            // Translate: the filled Solar icon has a different drawing, so the active one is the same linear icon with a thicker stroke (Alex, Dec 18).
            Solar(p.icon == "translate" ? (on ? "translate-heavy" : "translate-linear") : "\(p.icon)-\(on ? "bold" : "linear")", size: 18).opacity(on || hovered == p ? 1 : 0.5)
          }
          .frame(width: 36, height: 36)
          .contentShape(Circle())
          .onHover { h in withAnimation(DS.Motion.hover) { hovered = h ? p : (hovered == p ? nil : hovered) } }
        }
        .buttonStyle(PressStyle(scale: 0.88))
        .islandTip(p.title, keys: "\(5 + i)")
      }
    }
    .animation(T.spring(T.page), value: model.page)
    .padding(4)
    .background(Capsule(style: .continuous).fill(Color.black))
    .shadow(color: .black.opacity(0.45), radius: 25, y: 18)
    .shadow(color: .black.opacity(0.3), radius: 7, y: 4)
    .environment(\.colorScheme, .dark)
  }
}
