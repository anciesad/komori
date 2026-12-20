import AppKit
import SwiftUI

/// All animation and geometry numbers. The source of truth is motion-tokens.json from the sandbox
/// (a copy is in Resources). If the file is missing, the defaults below are used.
enum T {
  struct SpringTok {
    var response: Double
    var damping: Double
  }

  // Springs (SwiftUI .spring(response:dampingFraction:))
  static var morphOpen = SpringTok(response: 0.48, damping: 0.78)
  static var morphClose = SpringTok(response: 0.40, damping: 0.92)
  static var peek = SpringTok(response: 0.32, damping: 0.70)
  static var contentIn = SpringTok(response: 0.42, damping: 0.90)
  static var contentOut = SpringTok(response: 0.18, damping: 1.00)
  static var split = SpringTok(response: 0.45, damping: 0.72)
  static var trackSwap = SpringTok(response: 0.38, damping: 0.86)
  static var released = SpringTok(response: 0.60, damping: 0.74)
  static var page = SpringTok(response: 0.44, damping: 0.86)
  static var press = SpringTok(response: 0.22, damping: 0.60)

  // Delays, ms
  static var hoverOpen: Double = 150
  static var hoverCloseGrace: Double = 320
  static var maxIntentSpeed: Double = 0.9 // pt/ms
  static var hudHide: Double = 1500
  static var deviceShow: Double = 4200
  static var deviceBannerMs: Double = 1900
  static var shelfShow: Double = 4200
  static var shelfBanner: Double = 2200

  // Geometry
  /// The notch the island hugs. Replaced at launch by the real notch of the built-in screen (see `measuredNotch`).
  static var notch = CGSize(width: 185, height: 32)
  /// The cutout as designed: the notch of a 16" MacBook Pro at the default scaling. Drawn on screens without a notch
  /// and used when no notch can be measured.
  static var designNotch = CGSize(width: 185, height: 32)
  static var peekDelta = CGSize(width: 18, height: 6)
  static var compactSide: CGFloat = 40
  /// How far the compact view stretches down to show the new track's title.
  static let trackToastH: CGFloat = 26
  /// How long the title stays: pause + time for one pass of a long title (capped at 9 s).
  static let trackToastMs: Double = 2800
  /// Dec 16: the designer asked for a narrower panel, the player buttons were too far apart. 380 is the minimum at which
  /// the tabs (12 + 3×26) still fit into the left "ear" next to the 185 camera.
  static var expandedWidth: CGFloat = 380
  static var musicHeight: CGFloat = 202
  static var musicRouteHeight: CGFloat = 392
  static var emptyMusicHeight: CGFloat = 100
  static var hud = CGSize(width: 320, height: 58)
  static var deviceBanner = CGSize(width: 400, height: 40)
  /// The shelf arrival banner has two lines and its own size (the device banner became one line).
  static var shelfBannerSize = CGSize(width: 400, height: 84)
  static var drop = CGSize(width: 420, height: 126)

  // Radii
  static var rIdle: CGFloat = 10
  static var rPeek: CGFloat = 14
  static var rExpanded: CGFloat = 32
  static var rCompact: CGFloat = 12
  static var rHud: CGFloat = 22
  static var rBanner: CGFloat = 32
  static var shoulderIdle: CGFloat = 5
  static var shoulderExpanded: CGFloat = 12

  // Hover zones
  static var exitInsetX: CGFloat = 28
  static var exitInsetBottom: CGFloat = 32

  // Content
  static var contentScaleFrom: CGFloat = 0.94
  static var contentBlurFrom: CGFloat = 6

  // Inner padding (Figma v2)
  static let pad: CGFloat = 12
  static let rInner: CGFloat = 20 // 32 − 12: concentric with the island
  static let compactInset: CGFloat = 5
  static let compactSlot: CGFloat = 22
  /// Where the tabs are: the satellite, a separate drop to the left of the island (Figma "Flow 10 · N2", Alex Dec 17);
  /// false = a capsule under the notch (option B), kept in the code as a fallback.
  static var tabsSatellite = true
  /// The capsule row under the header (option B): height 32. The satellite has no row.
  static var tabBarH: CGFloat { tabsSatellite ? 0 : 32 }
  /// Satellite: a 44-wide drop (capsule r22), 36×36 circular tabs, padding 4, gap 2; 10 pt to the left of the island, 6 from the top.
  /// Header button icons on the right (sleep, eyedropper, trash, refresh…): one size and one brightness on every tab (Alex, Dec 18).
  static let headIcon: CGFloat = 15
  static let headIconDim: Double = 0.5
  static let headIconHover: Double = 0.85
  static let satW: CGFloat = 44
  static let satGapX: CGFloat = 10
  static let satTop: CGFloat = 6
  static var satH: CGFloat { 4 + CGFloat(Page.tabs.count) * 36 + CGFloat(Page.tabs.count - 1) * 2 + 4 }

  static var reducedMotion: Bool = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

  /// Not a spring but a curve with a firm ending (Alex, Dec 16): springs with damping < 1 overshot
  /// by 4–5 pt and spent another ~0.15 s settling, which was the visible shift at the end.
  /// Ease-out (0.25, 0.9, 0.35, 1): leaves fast, lands softly and settles exactly on time.
  /// The duration is the token's response; a light springy feel is kept only for presses.
  static func spring(_ s: SpringTok) -> Animation {
    if reducedMotion { return .easeInOut(duration: 0.2) }
    if s.response < 0.25 && s.damping < 0.8 { return .spring(response: s.response, dampingFraction: 0.86) }
    return .timingCurve(0.25, 0.9, 0.35, 1, duration: s.response)
  }

  /// Picks up motion-tokens.json if it's next to the app.
  static func load() {
    guard let url = Res.url("motion-tokens.json"),
          let data = try? Data(contentsOf: url),
          let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
    if let s = j["springs"] as? [String: [String: Any]] {
      func sp(_ k: String, _ v: inout SpringTok) {
        guard let o = s[k], let r = o["response"] as? Double, let d = o["dampingFraction"] as? Double else { return }
        v = SpringTok(response: r, damping: d)
      }
      sp("morphOpen", &morphOpen); sp("morphClose", &morphClose); sp("peek", &peek)
      sp("contentIn", &contentIn); sp("contentOut", &contentOut); sp("split", &split)
      sp("trackSwap", &trackSwap); sp("released", &released); sp("page", &page); sp("press", &press)
    }
    if let d = j["delays"] as? [String: Double] {
      hoverOpen = d["hoverOpen"] ?? hoverOpen
      hoverCloseGrace = d["hoverCloseGrace"] ?? hoverCloseGrace
      maxIntentSpeed = d["maxIntentSpeed"] ?? maxIntentSpeed
      hudHide = d["hudHide"] ?? hudHide
      deviceShow = d["deviceShow"] ?? deviceShow
      deviceBannerMs = d["deviceBanner"] ?? deviceBannerMs
      shelfShow = d["shelfShow"] ?? shelfShow
      shelfBanner = d["shelfBanner"] ?? shelfBanner
    }
    if let s = j["sizes"] as? [String: Any] {
      func size(_ o: Any?) -> CGSize? {
        guard let o = o as? [String: Double], let w = o["width"], let h = o["height"] else { return nil }
        return CGSize(width: w, height: h)
      }
      notch = size(s["notch"]) ?? notch
      designNotch = notch
      peekDelta = size(s["peekDelta"]) ?? peekDelta
      if let c = s["compactSide"] as? Double { compactSide = c }
      hud = size(s["hud"]) ?? hud
      deviceBanner = size(s["deviceBanner"]) ?? deviceBanner
      drop = size(s["drop"]) ?? drop
      if let pages = s["pages"] as? [String: Any], let m = size(pages["music"]) {
        expandedWidth = min(m.width, expandedWidth)
        musicHeight = m.height
      }
      if let r = size(s["musicRoute"]) { musicRouteHeight = r.height }
    }
    if let r = j["radii"] as? [String: Double] {
      rIdle = r["idle"] ?? rIdle
      rPeek = r["peek"] ?? rPeek
      rExpanded = r["expanded"] ?? rExpanded
      rCompact = r["compact"] ?? rCompact
      rHud = r["hud"] ?? rHud
      rBanner = r["banner"] ?? rBanner
      shoulderIdle = r["shoulderIdle"] ?? shoulderIdle
      shoulderExpanded = r["shoulderExpanded"] ?? shoulderExpanded
    }
    if let z = j["zones"] as? [String: Double] {
      exitInsetX = z["exitInsetX"] ?? exitInsetX
      exitInsetBottom = z["exitInsetBottom"] ?? exitInsetBottom
    }
    if let c = j["content"] as? [String: Double] {
      contentScaleFrom = c["scaleFrom"] ?? contentScaleFrom
      contentBlurFrom = c["blurFrom"] ?? contentBlurFrom
    }
  }
}

/// Resource lookup: in a built .app, Contents/Resources; when run from Xcode, the Resources folder next to the sources.
enum Res {
  static func url(_ name: String) -> URL? {
    if let r = Bundle.main.resourceURL?.appendingPathComponent(name), FileManager.default.fileExists(atPath: r.path) {
      return r
    }
    // This file is Komori/Sources/Design/Tokens.swift, so Resources is three levels up from it.
    let src = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
      .appendingPathComponent("Resources").appendingPathComponent(name)
    if FileManager.default.fileExists(atPath: src.path) { return src }
    // motion-tokens.json lives in the sandbox: take it from there so sandbox edits show up right away.
    let sandbox = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent()
      .appendingPathComponent("shima-sandbox").appendingPathComponent(name)
    if FileManager.default.fileExists(atPath: sandbox.path) { return sandbox }
    return nil
  }
}
