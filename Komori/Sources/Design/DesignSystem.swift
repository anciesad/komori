import SwiftUI

/// Komori's design system in code. docs/DESIGN.md explains each rule; this file holds the values.
///
/// - `DS` (this file): colours, text levels, fills, radii, spacing, type scale, quick animations.
/// - `T` (Tokens.swift): island geometry, springs and timings, loaded from motion-tokens.json.
/// - `IslandShape` / `squircleCorner` (IslandShape.swift): the island outline with superellipse corners.
/// - `Solar` (Solar.swift): icons. `IslandTooltip` (Tooltip.swift): tooltips.
///
/// New UI takes its values from here. If a value you need is missing, add a token here first
/// (and to docs/DESIGN.md) instead of writing a literal in the view.
enum DS {

  // MARK: - Colour

  enum Palette {
    /// The island is pure black: no gradients, no glow, no translucency.
    static let island = Color.black
    /// Tooltip plate (#2C2C2E).
    static let tooltip = Color(red: 0x2C / 255, green: 0x2C / 255, blue: 0x2E / 255)
    /// A stand-in for the Mac desktop in illustrations (onboarding), so the black island shows against it.
    /// Only for illustrations.
    static let desktop = Color(red: 0.2, green: 0.3, blue: 0.56)

    // Accents: the dark-mode system colours. Each one has a meaning; don't use them for decoration.
    /// Good, connected, charging, rising (#30D158).
    static let green = Color(red: 0x30 / 255, green: 0xD1 / 255, blue: 0x58 / 255)
    /// Destructive, live, recording, falling, battery under 20 % (#FF453A).
    static let red = Color(red: 0xFF / 255, green: 0x45 / 255, blue: 0x3A / 255)
    /// The timer, and warnings (#FF9F0A). Orange belongs to the timer: nothing else on the timer page uses it.
    static let orange = Color(red: 0xFF / 255, green: 0x9F / 255, blue: 0x0A / 255)
    /// Caution and "in progress" (moderate air quality, checks running), and the sun (#FFD60A).
    static let yellow = Color(red: 0xFF / 255, green: 0xD6 / 255, blue: 0x0A / 255)
    /// Selection and links: batch selection, the default permission tint (#0A84FF).
    static let blue = Color(red: 0x0A / 255, green: 0x84 / 255, blue: 0xFF / 255)
    /// Merged pull requests, the screen-recording permission (#BF5AF2).
    static let purple = Color(red: 0xBF / 255, green: 0x5A / 255, blue: 0xF2 / 255)
    /// Things that came from Figma on the shelf (#C4A0FF).
    static let figma = Color(red: 0xC4 / 255, green: 0xA0 / 255, blue: 0xFF / 255)
  }

  /// Text and icons on black are white at a few fixed levels.
  enum Ink {
    /// Titles, values, active icons.
    static let primary = Color.white
    /// Secondary text that should still read easily (subtitles in empty states).
    static let strong = Color.white.opacity(0.85)
    /// Most secondary text: artist, time, captions, page title in the ear, inactive header icons.
    static let secondary = Color.white.opacity(0.5)
    /// Details and meta lines: "type · size · source".
    static let tertiary = Color.white.opacity(0.45)
    /// Placeholders, disabled items, chart labels, empty-state icons.
    static let quiet = Color.white.opacity(0.35)
  }

  /// Background levels for plates on the black island. A plate gets lighter as it gets more "live".
  enum Fill {
    /// Cards, tiles and list rows at rest.
    static let card = Color.white.opacity(0.06)
    /// Header icon buttons and tabs on hover.
    static let plateHover = Color.white.opacity(0.07)
    /// Selectable chips and inputs at rest.
    static let chip = Color.white.opacity(0.08)
    /// Tiles and cards on hover, the highlighted row ("next event").
    static let hover = Color.white.opacity(0.1)
    /// Tonal buttons and anything pressed or switched on.
    static let tonal = Color.white.opacity(0.14)
    /// A tonal button while pressed.
    static let tonalPressed = Color.white.opacity(0.2)
    /// Hairline divider inside a card.
    static let divider = Color.white.opacity(0.06)
    /// The 1 pt highlight on top of a tonal button (an inner shadow, white 10 %, y 1).
    static let tonalHighlight = Color.white.opacity(0.1)
  }

  /// Opaque plates, for things that overlap other content and must not let it show through: a lifted tile,
  /// floating toasts, image placeholders, illustration cards, a button that cuts into two cards.
  /// Each matches a `Fill` level over black.
  enum Solid {
    /// Image placeholders, a dragged tile, floating capsules (≈ `Fill.hover` over black).
    static let low = Color(white: 0.11)
    /// Illustration cards, artwork placeholders, the translator's swap button (≈ `Fill.tonal` over black).
    static let mid = Color(white: 0.16)
    /// The same on hover (≈ `Fill.tonalPressed` over black).
    static let high = Color(white: 0.23)
  }

  // MARK: - Shape

  /// Corner radii. Every rounded rectangle uses `style: .continuous` (a superellipse), and nested corners are
  /// concentric: inner radius = outer radius − padding.
  enum Radius {
    /// The expanded island (= T.rExpanded).
    static let island: CGFloat = 32
    /// A block that touches the island's bottom corner: 32 − 12 padding.
    static let inner: CGFloat = 20
    /// Cards, tiles, list rows, big buttons.
    static let card: CGFloat = 12
    /// Small plates inside a card: segmented controls, menus.
    static let control: CGFloat = 8
    /// Header icon buttons (26×24), tooltips, language chips.
    static let small: CGFloat = 7
    /// Pills and badges ("+2.4% in 24h").
    static let pill: CGFloat = 6
    /// The Figma superellipse smoothing the island outline uses.
    static let smoothing: CGFloat = 0.6
  }

  /// Spacing. Keep to these numbers.
  enum Space {
    /// The island's inner padding and the margin of every page.
    static let pad: CGFloat = 12
    /// Between cards and between a list and its buttons.
    static let gap: CGFloat = 8
    /// Inside a plate: icon to label.
    static let small: CGFloat = 6
    static let tight: CGFloat = 4
    /// Between rows in a list.
    static let hairline: CGFloat = 2
  }

  /// Standard control sizes.
  enum Size {
    /// Header icon button in the ears and on tabs.
    static let headButton = CGSize(width: 26, height: 24)
    /// Player and island buttons.
    static let islandButton = CGSize(width: 48, height: 40)
    /// Big round player buttons and the timer's ▶ / Sleep.
    static let bigButton: CGFloat = 56
    /// The tallest a button row gets inside a card.
    static let rowButton: CGFloat = 36
  }

  // MARK: - Type

  /// SF Pro only. Sizes and weights in use; pick the closest role instead of a new size.
  /// List text is Medium, never Regular; numbers use monospaced digits.
  enum Typo {
    /// A language or count code inside a tiny badge (a 20 pt circle).
    static let micro = Font.system(size: 8, weight: .bold)
    /// Source credits and other fine print under a tile.
    static let caption = Font.system(size: 10, weight: .medium)
    /// A number inside a small ring or badge.
    static let captionNumber = Font.system(size: 10, weight: .bold).monospacedDigit()
    /// Meta lines, chart labels, small captions.
    static let meta = Font.system(size: 11, weight: .medium)
    /// Labels, captions, chips, the page title in the ear.
    static let label = Font.system(size: 12, weight: .medium)
    static let labelStrong = Font.system(size: 12, weight: .semibold)
    /// Body text, setting rows, button titles.
    static let body = Font.system(size: 13, weight: .medium)
    static let bodyStrong = Font.system(size: 13, weight: .semibold)
    /// Shelf and list rows.
    static let row = Font.system(size: 14, weight: .medium)
    /// Track title, empty-state title.
    static let title = Font.system(size: 15, weight: .bold)
    /// Input text in the translator.
    static let large = Font.system(size: 17, weight: .medium)
    /// A big title: the track in the "playing on" sheet, a single translated word.
    static let headline = Font.system(size: 17, weight: .bold)
    /// Big numbers on tiles.
    static let number = Font.system(size: 20, weight: .bold).monospacedDigit()
    /// Hero numbers on wide tiles.
    static let hero = Font.system(size: 24, weight: .bold).monospacedDigit()
    /// The main value on a details page (a coin's price).
    static let display = Font.system(size: 28, weight: .bold).monospacedDigit()
    /// The timer: running, and on the dial.
    static let timer = Font.system(size: 40, weight: .bold).monospacedDigit()
  }

  // MARK: - Motion

  /// Quick animations that are not island springs. Island and page motion uses `T.spring(T.…)`.
  enum Motion {
    /// Hover in and out: plates, opacity of icons.
    static let hover = Animation.easeOut(duration: 0.15)
    /// Something leaving fast: tooltip and toast removal, debug hover.
    static let fadeOut = Animation.easeOut(duration: 0.12)
    /// Small state changes inside a view (a label swap, a highlight).
    static let state = Animation.easeOut(duration: 0.2)
    /// A confirmation flash fading away ("saved" outline).
    static let flash = Animation.easeOut(duration: 0.35)
    /// Rolling digits: values that tick (volume, prices, timer) change with
    /// `.contentTransition(.numericText())` driven by this spring.
    static let roll = Animation.spring(response: 0.3, dampingFraction: 0.9)
    /// A progress value that ticks (the timer outline): linear, so it doesn't pulse.
    static let progress = Animation.linear(duration: 0.3)
    /// Hover that comes in quickly and leaves a little slower: tabs, back button, the minus on a tile.
    static func hover(entering: Bool) -> Animation { .easeOut(duration: entering ? 0.12 : 0.2) }
    /// One soft blink while something is processing.
    static let pulse = Animation.easeInOut(duration: 0.3)
    /// A slow breathing loop for "waiting" states (connecting AirPods).
    static let breathe = Animation.easeInOut(duration: 0.8).repeatForever(autoreverses: true)
    /// A loading spinner turning.
    static let spin = Animation.linear(duration: 0.8).repeatForever(autoreverses: false)
  }
}

extension View {
  /// The standard tonal fill: white 14 % with a 1 pt white highlight on top (an inner shadow).
  func tonalBackground<S: Shape>(_ shape: S, pressed: Bool = false) -> some View {
    background(shape.fill((pressed ? DS.Fill.tonalPressed : DS.Fill.tonal)
      .shadow(.inner(color: DS.Fill.tonalHighlight, radius: 0, x: 0, y: 1))))
  }
}

extension RoundedRectangle {
  /// A superellipse rectangle: the only kind of rounded rectangle Komori draws.
  static func superellipse(_ radius: CGFloat) -> RoundedRectangle {
    RoundedRectangle(cornerRadius: radius, style: .continuous)
  }
}

/// A small checkmark for badges (selected, granted). Stroke it with round caps.
struct CheckMark: Shape {
  func path(in r: CGRect) -> Path {
    var p = Path()
    p.move(to: CGPoint(x: r.minX + r.width * 0.18, y: r.minY + r.height * 0.52))
    p.addLine(to: CGPoint(x: r.minX + r.width * 0.42, y: r.minY + r.height * 0.76))
    p.addLine(to: CGPoint(x: r.minX + r.width * 0.84, y: r.minY + r.height * 0.28))
    return p
  }
}
