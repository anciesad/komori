# Komori design system

Komori should feel like part of macOS, as if Apple had shipped a Dynamic Island for the Mac. This page lists the rules that make it look that way. Every value here also exists in code, so build new UI from the tokens and don't invent your own.

Pull requests that change the UI are reviewed against this page.

## Where it lives in code

Everything is in [`Komori/Sources/Design`](../Komori/Sources/Design):

| File | What it holds |
|---|---|
| `DesignSystem.swift` | `DS`: colours (`DS.Palette`), text levels (`DS.Ink`), background levels (`DS.Fill`), radii, spacing, control sizes, the type scale (`DS.Typo`) and quick animations (`DS.Motion`) |
| `Tokens.swift` | `T`: island geometry, springs and timings. Defaults are in code; `Resources/motion-tokens.json` can override them |
| `IslandShape.swift` | The island outline: a flat top, concave shoulders and superellipse bottom corners |
| `Solar.swift` | `Solar("name", size:, color:)`: the only way to draw an icon |
| `Tooltip.swift` | `.islandTip(...)`: the only tooltip |

Shared controls live next to the screens that introduced them. Reuse them before you write a new one: `PressStyle` (IslandRoot.swift), `IslandButton` (MusicViews.swift), `HoverTileStyle` (ShelfViews.swift), `HeadButton` (TimerCalendar.swift).

If you need a value that isn't a token yet, add it to `DesignSystem.swift` and to this page in the same pull request.

## Principles

1. **Black and quiet.** The island is pure black, with no gradients, no glow and no translucency. Colour is rare and always means something.
2. **Nothing in the camera.** The camera area of the notch stays empty in every state.
3. **One shape language.** Every corner is a superellipse, and nested corners are concentric.
4. **Content first.** Artwork, numbers and text carry the screen, and chrome stays out of the way.
5. **Calm motion.** Things ease out and land exactly. Nothing bounces, except the short squish of a press.
6. **Native behaviour.** The pointer stays an arrow. Menus are real system menus and the Settings window is a standard macOS window.

## The island and the camera zone

- The island hugs the real notch, which is measured at launch (`T.notch`). On a 16" MacBook Pro at the default scaling it is 185 × 32 pt. Don't hard-code 185: use `T.notch.width`.
- **Camera zone:** a rectangle the size of the notch, centred at the top. Draw no text, icons or fills in it, in any state.
- **Ears:** content in the compact and banner states goes left and right of the camera zone. One ear is `5 + max(22, content) + 6` pt wide (`IslandModel.ear`); a text ear adds 3 pt on each side of the text (`IslandModel.textEar`).
- Expanded island: 380 pt wide (`T.expandedWidth`), corner radius 32, 12 pt padding on every page.
- Tabs live in the "satellite", a separate 44 pt drop to the left of the island with 36 × 36 round tabs.
- On screens without a notch Komori draws a 185 × 32 island (`T.designNotch`), 24 to 40 pt tall.

## Colour

The island is `DS.Palette.island` (black). Text and icons are white at fixed levels:

| Token | Value | Use |
|---|---|---|
| `DS.Ink.primary` | white | Titles, values, active icons |
| `DS.Ink.strong` | white 85 % | Readable secondary text, such as empty-state subtitles |
| `DS.Ink.secondary` | white 50 % | Artist, time, captions, inactive header icons |
| `DS.Ink.tertiary` | white 45 % | Meta lines such as "type · size · source" |
| `DS.Ink.quiet` | white 35 % | Placeholders, disabled items, chart labels, empty-state icons |

Plates get lighter as they get more "live":

| Token | Value | Use |
|---|---|---|
| `DS.Fill.card` | white 6 % | Cards, tiles and rows at rest |
| `DS.Fill.plateHover` | white 7 % | Header icon buttons and tabs on hover |
| `DS.Fill.chip` | white 8 % | Chips and inputs |
| `DS.Fill.hover` | white 10 % | Tiles and cards on hover, the highlighted row |
| `DS.Fill.tonal` | white 14 % | Tonal buttons, anything pressed or switched on |
| `DS.Fill.tonalPressed` | white 20 % | A tonal button while pressed |

A tonal button also has a 1 pt white highlight on top (an inner shadow, white 10 %, y 1). Use `.tonalBackground(shape)`.

When a plate overlaps other content and must not let it show through (a dragged tile, a floating toast, an image placeholder, an illustration card, the translator's swap button), use the opaque version of the same level:

| Token | Value | Matches |
|---|---|---|
| `DS.Solid.low` | white 0.11 | `Fill.hover` over black |
| `DS.Solid.mid` | white 0.16 | `Fill.tonal` over black |
| `DS.Solid.high` | white 0.23 | `Fill.tonalPressed` over black |

Accents are the dark-mode system colours, and each has a meaning:

| Token | Hex | Meaning |
|---|---|---|
| `DS.Palette.green` | #30D158 | Good, connected, charging, rising |
| `DS.Palette.red` | #FF453A | Destructive, live, recording, falling, battery under 20 % |
| `DS.Palette.orange` | #FF9F0A | The timer. Nothing else uses orange |
| `DS.Palette.yellow` | #FFD60A | Caution or in progress, and the sun |
| `DS.Palette.blue` | #0A84FF | Selection |
| `DS.Palette.purple` | #BF5AF2 | Merged pull requests, screen recording |
| `DS.Palette.figma` | #C4A0FF | Items that came from Figma |
| `DS.Palette.desktop` | #334D8F | Only in illustrations, as a stand-in for the Mac desktop |

Brand colours (Claude, OpenAI and so on, in Limits.swift) appear only on that service's own marks.

## Shape

- Every rounded rectangle is a superellipse: `RoundedRectangle(cornerRadius:, style: .continuous)` or `.superellipse(r)`. The island outline uses the Figma smoothing of 60 %.
- **Concentric corners:** inner radius = outer radius − padding. A block that touches the island's bottom corner gets 32 − 12 = 20 on that corner (`DS.Radius.inner`) and 12 on the others. Use `UnevenRoundedRectangle` for this.

| Token | Value | Use |
|---|---|---|
| `DS.Radius.island` | 32 | The expanded island |
| `DS.Radius.inner` | 20 | Corners that sit in the island's corner |
| `DS.Radius.card` | 12 | Cards, tiles, rows, big buttons |
| `DS.Radius.control` | 8 | Segmented controls, menus, small plates |
| `DS.Radius.small` | 7 | 26 × 24 header buttons, tooltips, chips |
| `DS.Radius.pill` | 6 | Badges |

Compact states use radius 12, the HUD 22 and banners 32 (`T.rCompact`, `T.rHud`, `T.rBanner`).

## Spacing and sizes

- Spacing is 12 (page padding), 8 (between cards), 6, 4 and 2 (between rows): `DS.Space`.
- Header icon button: 26 × 24. Island button: 48 × 40. Big round button: 56. A button row inside a card is at most 36 tall: `DS.Size`.

## Typography

SF Pro only, through `DS.Typo`. List text is Medium, never Regular. Numbers always use monospaced digits.

| Token | Size, weight | Use |
|---|---|---|
| `micro` | 8 Bold | A code inside a tiny badge (language chip) |
| `caption` / `captionNumber` | 10 Medium / Bold monospaced | Source credits; a number inside a small ring |
| `meta` | 11 Medium | Meta lines, chart labels |
| `label` / `labelStrong` | 12 Medium / Semibold | Labels, chips, the page title in the ear |
| `body` / `bodyStrong` | 13 Medium / Semibold | Body text, settings rows, button titles |
| `row` | 14 Medium | Shelf and list rows |
| `title` | 15 Bold | Track title, empty-state title |
| `large` | 17 Medium | Translator input |
| `headline` | 17 Bold | A big title: the track in "playing on", a single translated word |
| `number` | 20 Bold, monospaced | Big numbers on tiles |
| `hero` | 24 Bold, monospaced | Numbers on wide tiles |
| `display` | 28 Bold, monospaced | The main value on a details page |
| `timer` | 40 Bold, monospaced | The timer, running and on the dial |

Long single-line text scrolls in a marquee with faded edges (`MarqueeText`). Don't truncate it with "…".

## Icons

- Solar icons only (`Resources/Icons`, CC BY 4.0), drawn with `Solar(...)`.
- **Linear** when inactive, **Bold** when active, **Bold Duotone** in the player.
- An "on" toggle is the same Linear icon in white with a 2 pt dot under it. It gets no fill and no plate.
- Header icons on the right are 15 pt at 50 %, and 85 % on hover (`T.headIcon`, `T.headIconDim`, `T.headIconHover`). They are the same size on every tab.
- Opacity goes on the whole icon, not on the stroke colour.
- A small checkmark in a badge is the `CheckMark` shape, stroked with round caps.
- SF Symbols are only for the Settings window and for symbols Solar doesn't have (see the exceptions below).

## Motion

- Island and page motion uses `T.spring(T.token)`. Despite the name, it is an ease-out curve (0.25, 0.9, 0.35, 1) that lands on time with no overshoot. Only short press tokens stay real springs.

| Token | Duration | Use |
|---|---|---|
| `morphOpen` / `morphClose` | 0.48 / 0.40 s | The island growing and shrinking |
| `peek` | 0.32 s | Hover peek |
| `contentIn` / `contentOut` | 0.42 / 0.18 s | Content appearing and leaving |
| `page` | 0.44 s | Switching tabs |
| `trackSwap` | 0.38 s | Artwork stack on track change |
| `split` | 0.45 s | The second activity budding off |
| `released` | 0.60 s | Something let go after a drag |
| `press` | 0.22 s | Press feedback (a real spring) |

- Quick animations use `DS.Motion`: `hover` (0.15 s ease-out), `hover(entering:)` (in 0.12 s, out 0.2 s), `fadeOut` (0.12 s), `state` (0.2 s), `flash` (0.35 s), `pulse` (one soft blink while processing), `breathe` (a slow loop while waiting), `progress` (linear, for ticking progress) and `spin` (a loading spinner).
- Content enters with opacity, a scale from 0.94 and a 6 pt blur (`T.contentScaleFrom`, `T.contentBlurFrom`).
- **Rolling digits:** every number that changes in place (volume, prices, the timer, percentages) uses `.contentTransition(.numericText())` with monospaced digits and the `DS.Motion.roll` spring. Give the number a fixed-width slot, so its neighbours don't move.
- Respect Reduce Motion: `T.spring` already falls back to a short ease, and press scaling turns off.

## Interaction

- **Pointer:** always the arrow, as in system apps. Never use the pointing hand.
- **Hover:** a plate fades in at `DS.Fill.plateHover` or `DS.Fill.hover`. Hover can also slightly lift artwork (× 1.04).
- **Press:** the control shrinks from its own centre (0.84 for icon buttons, 0.86 for tiles, 0.97 for wide buttons) and springs back with `T.press`. Use `PressStyle(scale:)`.
- **Tooltips:** only on buttons without text. A 24 pt plate with radius 7, #2C2C2E and a white 12 % hairline, in SF Pro Medium 12, with the shortcut at 45 %. It appears after 600 ms of hover, or immediately while another tooltip was shown in the last 1.5 s.
- **Menus:** real `NSMenu`s, greyed-out items instead of hidden ones.
- **Undo instead of confirm:** deleting is immediate and offers "Undo" for a few seconds.

## Patterns

**Compact.** The island keeps the notch's height and grows sideways into the ears. Put an icon or artwork (a 22 × 22 slot) on the left and a value on the right, and nothing under the camera.

**Banners.** A device banner (charging, AirPods, AirDrop) is one line, 400 × 40, with the icon on the left and the value on the right. A shelf arrival banner has two lines and is 400 × 84. Both disappear on their own.

**HUD.** Volume and brightness show a 320 × 58 panel with radius 22: a live icon in the left ear, the number in the right ear and an 8 pt bar with 15 segments below.

**Cards and tiles.** Background `DS.Fill.card`, radius 12, and 20 on corners that sit in the island's corner. Tiles come in half and full width, 356 pt wide in total with 8 pt gaps. On hover the background brightens. While dragged, a tile gets a solid fill, tilts 2° and casts a shadow.

**Lists.** Rows are 14 Medium with the meta line in 12 at 45 %. They use 2 pt gaps and show at most 4.5 rows, so the half row hints that the list scrolls. A list runs to the island's bottom edge, which clips it.

**Empty states.** Centre them: a Linear icon (22 to 28 pt at 35 to 50 %), a short title (13 to 15), one line in 12 Medium at 45 to 50 % and at most one action. Keep the copy friendly and short.

**Settings.** A standard macOS settings window with toolbar tabs and SF Symbols, which follows the system appearance. Don't restyle it to look like the island.

## Copy and languages

The interface is English by default and Russian optionally. Wrap every visible string in `L("…")` and add the English text to `Strings.swift`. Keep copy short, plain and friendly, written in the second person.

## Checklist for UI pull requests

- [ ] Colours, fills, radii, spacing and fonts come from `DS` or `T`, with no new literals.
- [ ] Nothing is drawn in the camera zone, in any state.
- [ ] Corners are continuous and concentric.
- [ ] Icons are Solar: Linear when inactive, Bold when active.
- [ ] Motion uses `T.spring` or `DS.Motion`, with no bounce. Numbers roll.
- [ ] Hover, press and tooltip behave like the existing controls. The pointer stays an arrow.
- [ ] Strings go through `L()`.
- [ ] The pull request has a before/after screenshot or a short recording.

## Allowed exceptions

The views take their colours, fonts and motion from the tokens. Some sizes and opacities are still written as numbers in views where they are one-off layout values (an icon's exact size, a bar's height); when one of them turns out to be shared, move it into `DS`. These few places step outside the tokens on purpose:

- **Brand colours.** Claude, OpenAI and other services keep their own colours on their logos and marks (`Limits.swift`, `ClaudeStatusLine.swift`). Logo colours that are too dark or too light are lifted to light grey so they show on black.
- **Content colours.** Calendar colours, colours picked with the eyedropper, Figma layer colours and coin logos are the user's or the source's colours, shown as they are.
- **The transparency checkerboard** behind a transparent PNG uses its own light grey.
- **Fade masks.** Gradients appear only as alpha masks that fade the edges of scrolling text and lists. They are never visible as colour.
- **Shadows** only under something lifted off the island (dragged artwork, a dragged tile, a stack of previews) or under a floating panel.
- **SF Symbols** where Solar has no icon: Caps Lock, Focus modes (macOS gives each Focus its own symbol), the AirDrop fallback when the system glyph can't be loaded, and the standard macOS windows (Settings, the language pack download).
