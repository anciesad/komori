import AppKit
import SwiftUI

/// Все числа анимаций и геометрии. Источник истины — motion-tokens.json из песочницы
/// (копия лежит в Resources). Если файла нет, берутся значения по умолчанию ниже.
enum T {
  struct SpringTok {
    var response: Double
    var damping: Double
  }

  // Пружины (SwiftUI .spring(response:dampingFraction:))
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

  // Задержки, мс
  static var hoverOpen: Double = 150
  static var hoverCloseGrace: Double = 320
  static var maxIntentSpeed: Double = 0.9 // pt/мс
  static var hudHide: Double = 1500
  static var deviceShow: Double = 4200
  static var deviceBannerMs: Double = 1900
  static var shelfShow: Double = 4200
  static var shelfBanner: Double = 2200

  // Геометрия
  static var notch = CGSize(width: 185, height: 32)
  static var peekDelta = CGSize(width: 18, height: 6)
  static var compactSide: CGFloat = 40
  /// Насколько вытягивается compact вниз, чтобы показать название нового трека.
  static let trackToastH: CGFloat = 26
  /// Сколько держим название: пауза + время на один проезд длинного (сверху — до 9 с).
  static let trackToastMs: Double = 2800
  /// 16.12: дизайнер попросил панель уже — кнопки плеера стояли слишком редко. 380 — минимум, при котором
  /// вкладки (12 + 3×26) ещё помещаются в левое «ухо» рядом с камерой 185.
  static var expandedWidth: CGFloat = 380
  static var musicHeight: CGFloat = 202
  static var musicRouteHeight: CGFloat = 392
  static var emptyMusicHeight: CGFloat = 100
  static var hud = CGSize(width: 320, height: 58)
  static var deviceBanner = CGSize(width: 400, height: 40)
  /// Баннер прилёта на полку — две строки, свой размер (баннер устройства стал однострочным).
  static var shelfBannerSize = CGSize(width: 400, height: 84)
  static var drop = CGSize(width: 420, height: 126)

  // Радиусы
  static var rIdle: CGFloat = 10
  static var rPeek: CGFloat = 14
  static var rExpanded: CGFloat = 32
  static var rCompact: CGFloat = 12
  static var rHud: CGFloat = 22
  static var rBanner: CGFloat = 32
  static var shoulderIdle: CGFloat = 5
  static var shoulderExpanded: CGFloat = 12

  // Зоны наведения
  static var exitInsetX: CGFloat = 28
  static var exitInsetBottom: CGFloat = 32

  // Контент
  static var contentScaleFrom: CGFloat = 0.94
  static var contentBlurFrom: CGFloat = 6

  // Внутренние отступы (Figma v2)
  static let pad: CGFloat = 12
  static let rInner: CGFloat = 20 // 32 − 12: концентрично острову
  static let compactInset: CGFloat = 5
  static let compactSlot: CGFloat = 22
  /// Где вкладки: спутник — отдельная капля слева от острова (Figma «Флоу 10 · N2», Alex 17.12);
  /// false — капсула под вырезом (вариант B), остаётся в коде запасным.
  static var tabsSatellite = true
  /// Строка капсулы под шапкой (вариант B): высота 32. У спутника строки нет.
  static var tabBarH: CGFloat { tabsSatellite ? 0 : 32 }
  /// Спутник: капля 44 шириной (капсула r22), вкладки 36×36 кругами, отступ 4, зазор 2; в 10 pt слева от острова, 6 от верха.
  /// Иконки кнопок в шапке справа (сон, пипетка, корзина, обновить…): один размер и одна яркость во всех вкладках (Alex, 18.12).
  static let headIcon: CGFloat = 15
  static let headIconDim: Double = 0.5
  static let headIconHover: Double = 0.85
  static let satW: CGFloat = 44
  static let satGapX: CGFloat = 10
  static let satTop: CGFloat = 6
  static var satH: CGFloat { 4 + CGFloat(Page.tabs.count) * 36 + CGFloat(Page.tabs.count - 1) * 2 + 4 }

  static var reducedMotion: Bool = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

  /// Не пружина, а кривая с жёстким концом (Alex, 16.12): пружины с damping < 1 перелетали
  /// на 4–5 pt и ещё ~0,15 с «доезжали» на место — это и было видимое смещение в конце.
  /// Ease-out (0.25, 0.9, 0.35, 1): быстро уходит, мягко садится и встаёт ровно в срок.
  /// Длительность — response токена; лёгкий «пружинный» характер оставлен только для нажатий.
  static func spring(_ s: SpringTok) -> Animation {
    if reducedMotion { return .easeInOut(duration: 0.2) }
    if s.response < 0.25 && s.damping < 0.8 { return .spring(response: s.response, dampingFraction: 0.86) }
    return .timingCurve(0.25, 0.9, 0.35, 1, duration: s.response)
  }

  /// Подхватывает motion-tokens.json, если он лежит рядом.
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

/// Поиск ресурсов: в собранном .app — Contents/Resources, при запуске из Xcode — папка Resources рядом с исходниками.
enum Res {
  static func url(_ name: String) -> URL? {
    if let r = Bundle.main.resourceURL?.appendingPathComponent(name), FileManager.default.fileExists(atPath: r.path) {
      return r
    }
    let src = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .appendingPathComponent("Resources").appendingPathComponent(name)
    if FileManager.default.fileExists(atPath: src.path) { return src }
    // motion-tokens.json живёт в песочнице: берём оттуда, чтобы правки в песочнице сразу доезжали.
    let sandbox = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
      .appendingPathComponent("shima-sandbox").appendingPathComponent(name)
    if FileManager.default.fileExists(atPath: sandbox.path) { return sandbox }
    return nil
  }
}
