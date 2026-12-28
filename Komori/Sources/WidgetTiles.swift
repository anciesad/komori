import AppKit
import SwiftUI

// MARK: - Building blocks

/// Colour coin logos and flags (Resources/Widgets) aren't templates; they're drawn as is.
enum WidgetArt {
  private static var cache: [String: NSImage] = [:]
  static func image(_ name: String) -> NSImage? {
    if let i = cache[name] { return i }
    guard let url = Res.url("Widgets/\(name).svg"), let i = NSImage(contentsOf: url) else { return nil }
    cache[name] = i
    return i
  }
}

struct WLogo: View {
  let name: String
  var size: CGFloat = 18
  var body: some View {
    if let i = WidgetArt.image(name) {
      Image(nsImage: i).resizable().interpolation(.high).frame(width: size, height: size).clipShape(Circle())
    } else {
      // A coin without a colour logo: a circle with the first letters of its code.
      let code = name.hasPrefix("cryptocurrency-color-") ? String(name.dropFirst(21).prefix(size >= 22 ? 4 : 3)).uppercased() : ""
      Circle().fill(Color.white.opacity(0.12)).frame(width: size, height: size)
        .overlay { Text(code).font(.system(size: (size * (code.count > 3 ? 0.3 : 0.36)).rounded(), weight: .bold)).foregroundStyle(.white.opacity(0.8)) }
    }
  }
}

/// Kind badge: a white 12% plate (r5 at 18, r7 at 26) with a Solar icon.
struct WBadge: View {
  let icon: String
  var size: CGFloat = 18
  var color: Color = .white
  var body: some View {
    RoundedRectangle(cornerRadius: (size * 5 / 18).rounded(), style: .continuous).fill(Color.white.opacity(0.12))
      .frame(width: size, height: size)
      .overlay { Solar(icon, size: (size * 0.64).rounded(), color: color) }
  }
}

/// Widget badge: the coin logo for crypto, a flag for rates, a plate for the rest.
struct WKindIcon: View {
  let cfg: WidgetConfig
  var size: CGFloat = 18
  var body: some View {
    switch cfg.kind {
    case .crypto: WLogo(name: WCoins.logo(cfg["coin"]), size: size)
    case .rate: WLogo(name: WCurrencies.flag(WRate.curs(cfg, max: 1)[0]), size: size)
    default: WBadge(icon: cfg.kind.icon, size: size)
    }
  }
}

extension EnvironmentValues {
  /// Tile in edit mode: a gear sits on the right of the header, so the labels there are hidden.
  @Entry var widgetEdit = false
}

extension View {
  /// Digits: monospaced and flipping when they change, like the timer and volume.
  func wDigits() -> some View { monospacedDigit().contentTransition(.numericText()) }
  func wTitle() -> some View { font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.7)).lineLimit(1) }
  func wNote() -> some View { font(.system(size: 10, weight: .medium)).foregroundStyle(DS.Ink.quiet).lineLimit(1).contentTransition(.numericText()) }
  func wSub(_ color: Color = .white.opacity(0.5)) -> some View { font(.system(size: 11, weight: .medium)).foregroundStyle(color).lineLimit(1).contentTransition(.numericText()) }
  func wLabel() -> some View { font(.system(size: 11)).foregroundStyle(DS.Ink.secondary).lineLimit(1) }
}

/// Tile header: badge 18, title 12 Semibold 70%, a small label on the right (source, date, "5 min ago").
struct WHead<Icon: View>: View {
  let title: String
  var note: String? = nil
  @ViewBuilder var icon: () -> Icon
  @Environment(\.widgetEdit) private var edit
  var body: some View {
    HStack(spacing: 6) {
      icon()
      Text(title).wTitle()
      Spacer(minLength: 4)
      if let note, !edit { Text(note).wNote().layoutPriority(-1) }
    }
    .frame(height: 18)
  }
}

/// A number with its unit: «385,12 драм», "23 %".
struct WValue: View {
  let text: String
  var unit: String? = nil
  var size: CGFloat = 20
  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 3) {
      Text(text).font(.system(size: size, weight: .bold)).wDigits().lineLimit(1).minimumScaleFactor(0.7)
      if let unit { Text(unit).font(.system(size: size >= 20 ? 12 : 11, weight: .semibold)).foregroundStyle(DS.Ink.secondary).lineLimit(1) }
    }
  }
}

/// Short values keep a stable width. Wider numbers expand the slot.
struct WSlot: View {
  let text: String
  /// The sample sets the minimum width, e.g. two digits for typical percentages.
  let sample: String
  var alignment: Alignment = .trailing
  var body: some View {
    ZStack(alignment: alignment) {
      Text(sample).hidden().accessibilityHidden(true)
      Text(text)
    }
    .lineLimit(1)
    .fixedSize()
  }
}

/// Bar h4 r2: track white 10%, filled in white (or a colour).
struct WBar: View {
  var value: Double
  var color: Color = .white
  var body: some View {
    GeometryReader { g in
      ZStack(alignment: .leading) {
        Capsule().fill(DS.Fill.hover)
        Capsule().fill(color).frame(width: max(4, g.size.width * min(1, max(0, value))))
      }
    }
    .frame(height: 4)
  }
}

/// "+2.4% in 24h" pill: background in the colour at 14%, r6.
struct WPill: View {
  let text: String
  let color: Color
  var body: some View {
    Text(text).font(.system(size: 11, weight: .semibold)).foregroundStyle(color).wDigits()
      .padding(.horizontal, 7).padding(.vertical, 3)
      .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(color.opacity(0.14)))
  }
}

/// Chart: line, 12% fill, dashed line at the price a day ago, a dot at the end. It's also the sparkline without the fill and dot.
struct WChart: View {
  var values: [Double]
  var base: Double? = nil
  var color: Color
  var line: CGFloat = 2
  var area = true
  var dot = true

  var body: some View {
    Canvas { ctx, size in
      guard values.count > 1 else { return }
      var lo = values.min() ?? 0, hi = values.max() ?? 1
      if let base { lo = min(lo, base); hi = max(hi, base) }
      if hi - lo < 1e-9 { hi += 1; lo -= 1 }
      let inset: CGFloat = dot ? 6 : line
      let w = size.width - (dot ? 5 : 0)
      func y(_ v: Double) -> CGFloat { inset + (size.height - 2 * inset) * CGFloat(1 - (v - lo) / (hi - lo)) }
      func pt(_ i: Int) -> CGPoint { CGPoint(x: w * CGFloat(i) / CGFloat(values.count - 1), y: y(values[i])) }
      var p = Path()
      p.move(to: pt(0))
      for i in 1..<values.count { p.addLine(to: pt(i)) }
      if area {
        var a = p
        a.addLine(to: CGPoint(x: w, y: size.height))
        a.addLine(to: CGPoint(x: 0, y: size.height))
        a.closeSubpath()
        ctx.fill(a, with: .color(color.opacity(0.12)))
      }
      if let base {
        var b = Path()
        b.move(to: CGPoint(x: 0, y: y(base)))
        b.addLine(to: CGPoint(x: size.width, y: y(base)))
        ctx.stroke(b, with: .color(.white.opacity(0.25)), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
      }
      ctx.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round))
      if dot {
        let e = pt(values.count - 1)
        ctx.fill(Path(ellipseIn: CGRect(x: e.x - 5, y: e.y - 5, width: 10, height: 10)), with: .color(.black))
        ctx.fill(Path(ellipseIn: CGRect(x: e.x - 3.5, y: e.y - 3.5, width: 7, height: 7)), with: .color(color))
      }
    }
  }
}

/// Labels under the chart: spread evenly across the width, 10 Medium 35%.
struct WAxis: View {
  let labels: [String]
  var body: some View {
    HStack(spacing: 0) {
      ForEach(Array(labels.enumerated()), id: \.offset) { i, s in
        Text(s).wNote()
        if i < labels.count - 1 { Spacer(minLength: 0) }
      }
    }
    .frame(height: 12)
  }
}

// Shared by tiles, detail pages and the strip. Keep the parent button tappable.
struct WSkeleton<Content: View>: View {
  var message: String? = nil
  @ViewBuilder let content: () -> Content
  @State private var bright = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    if let message {
      Text(message).wSub().minimumScaleFactor(0.8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    } else {
      content()
        .foregroundStyle(.white.opacity(bright ? 0.16 : 0.09))
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("Загрузка…"))
        .onAppear {
          guard !reduceMotion && !T.reducedMotion else { return }
          withAnimation(.easeInOut(duration: 0.85).repeatForever(autoreverses: true)) { bright = true }
        }
    }
  }
}

struct WGhost: View {
  let width: CGFloat?
  let height: CGFloat
  init(_ width: CGFloat?, _ height: CGFloat) {
    self.width = width
    self.height = height
  }

  var body: some View {
    RoundedRectangle(cornerRadius: min(height / 2, 8), style: .continuous)
      .frame(width: width, height: height)
  }
}

struct WValueSkeleton: View {
  var message: String?
  var width: CGFloat = 84
  var body: some View {
    WSkeleton(message: message) {
      VStack(alignment: .leading, spacing: 8) {
        WGhost(width, 15)
        WGhost(width * 0.75, 8).opacity(0.7)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .frame(height: 39)
  }
}

struct WForecastSkeleton: View {
  let city: String
  let hours: Bool
  @Environment(\.widgetEdit) private var edit

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 10) {
        WSkeleton { WGhost(34, 34) }
        VStack(alignment: .leading, spacing: 5) {
          WSkeleton { WGhost(48, 18) }
          Text(city).wSub()
        }
        Spacer(minLength: 4)
        if !edit {
          VStack(alignment: .trailing, spacing: 5) {
            WSkeleton { WGhost(70, 9) }
            Text("Open-Meteo").wNote()
          }
        }
      }
      .frame(height: 46)
      if hours {
        Rectangle().fill(DS.Fill.chip).frame(height: 1).padding(.vertical, 11)
        WSkeleton {
          HStack(spacing: 0) {
            ForEach(0..<6, id: \.self) { _ in
              VStack(spacing: 8) {
                WGhost(29, 8)
                WGhost(18, 18)
                WGhost(21, 10)
              }
              .frame(maxWidth: .infinity)
            }
          }
        }
        .frame(height: 62)
      }
    }
  }
}

// MARK: - Tile

/// Tile content (no background): the size is set by the layout, margins 12.
struct WidgetTile: View {
  let cfg: WidgetConfig

  var body: some View {
    let full = cfg.effectiveSize == .full
    Group {
      switch cfg.kind {
      case .crypto: CryptoTile(cfg: cfg, full: full)
      case .rate: RateTile(cfg: cfg, full: full)
      case .weather: WeatherTile(cfg: cfg, full: full)
      case .load: LoadTile(full: full)
      case .custom: CustomTile(cfg: cfg, full: full)
      case .clocks: ClocksTile(cfg: cfg, full: full)
      case .sun: SunTile(cfg: cfg, full: full)
      case .countdown: CountdownTile(cfg: cfg, full: full)
      case .pr: PRTile(cfg: cfg, full: full)
      case .calendar: CalendarTile(full: full)
      }
    }
    .padding(12)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .foregroundStyle(.white)
  }
}

// MARK: Crypto

enum WCrypto {
  /// The difference in money with the same precision as the price: no cents for bitcoin.
  static func change(_ d: Double, _ cur: String, price: Double) -> String {
    (d < 0 ? "−" : "+") + WFmt.money(abs(d), cur, digits: WFmt.priceDigits(price))
  }
  static func color(_ q: CryptoFeed.Quote?) -> Color { q.map { $0.up ? WFmt.green : WFmt.red } ?? .white.opacity(0.5) }

  /// Axis labels: a day shows hours, a week and month show dates, a year shows months.
  static func axis(_ period: String, now: Date) -> [String] {
    switch period {
    case "week": return (0..<4).map { WFmt.day(now.addingTimeInterval(-Double(3 - $0) * 2 * 86400 - 86400)) } + [L("сейчас")]
    case "month": return (0..<3).map { WFmt.day(now.addingTimeInterval(-Double(3 - $0) * 10 * 86400)) } + [L("сейчас")]
    case "year":
      let f = DateFormatter()
      f.locale = Lang.locale
      f.setLocalizedDateFormatFromTemplate("LLL")
      return (0..<4).map { f.string(from: now.addingTimeInterval(-Double(4 - $0) * 91 * 86400)) } + [L("сейчас")]
    default: return (0..<4).map { WFmt.clock(now.addingTimeInterval(-Double(4 - $0) * 6 * 3600)) } + [L("сейчас")]
    }
  }
}

private struct CryptoTile: View {
  let cfg: WidgetConfig
  let full: Bool
  @Environment(\.widgetEdit) private var edit

  var body: some View {
    let coin = cfg["coin"].isEmpty ? "BTC" : cfg["coin"]
    let cur = cfg["cur"].isEmpty ? "USD" : cfg["cur"]
    let q = CryptoFeed.shared.quotes[CryptoFeed.key(cfg)]
    let color = WCrypto.color(q)
    if let q {
      quote(q, coin: coin, cur: cur, color: color)
    } else {
      let message = WNetState.message(failed: CryptoFeed.shared.failedKeys.contains(CryptoFeed.key(cfg)))
      VStack(alignment: .leading, spacing: 0) {
        WHead(title: full ? WCoins.name(coin) : coin) { WLogo(name: WCoins.logo(coin)) }
        if full {
          WSkeleton(message: message) {
            VStack(alignment: .leading, spacing: 13) {
              WGhost(132, 20)
              WGhost(nil, 64)
              HStack { ForEach(0..<5, id: \.self) { _ in WGhost(nil, 7).padding(.horizontal, 9) } }
            }
          }
          .padding(.top, 12)
        } else {
          WValueSkeleton(message: message, width: 96).padding(.top, 6)
        }
      }
    }
  }

  @ViewBuilder private func quote(_ q: CryptoFeed.Quote, coin: String, cur: String, color: Color) -> some View {
    if full {
      VStack(alignment: .leading, spacing: 0) {
        HStack(spacing: 6) {
          WLogo(name: WCoins.logo(coin))
          Text(WCoins.name(coin)).wTitle()
          Spacer(minLength: 4)
          if !edit { WPill(text: WFmt.pct(q.change) + " " + L("за сутки"), color: color) }
        }
        .frame(height: 18)
        HStack(alignment: .firstTextBaseline, spacing: 6) {
          Text(WFmt.money(q.price, cur)).font(.system(size: 24, weight: .bold)).wDigits()
          Text(WCrypto.change(q.price - q.open, cur, price: q.price)).font(DS.Typo.labelStrong).foregroundStyle(color).wDigits()
        }
        .padding(.top, 8)
        WChart(values: q.series, base: q.open, color: color)
          .frame(height: 64)
          .padding(.top, 8)
        WAxis(labels: WCrypto.axis("day", now: q.at))
          .padding(.top, 5)
      }
    } else {
      VStack(alignment: .leading, spacing: 0) {
        HStack(spacing: 6) {
          WLogo(name: WCoins.logo(coin))
          Text(coin).wTitle()
          Spacer(minLength: 4)
          if !edit { WChart(values: q.series, color: color, line: 1.25, area: false, dot: false).frame(width: 40, height: 14) }
        }
        .frame(height: 18)
        Text(WFmt.money(q.price, cur)).font(.system(size: 20, weight: .bold)).wDigits()
          .lineLimit(1).minimumScaleFactor(0.7)
          .padding(.top, 6)
        Text(WFmt.pct(q.change) + " " + L("за сутки")).wSub(color).wDigits()
          .padding(.top, 1)
      }
    }
  }
}

// MARK: Exchange rates

private struct RateTile: View {
  let cfg: WidgetConfig
  let full: Bool

  var body: some View {
    let feed = RatesFeed.shared
    let to = WRate.to(cfg)
    let unit = WCurrencies.unit(to)
    if full {
      let curs = WRate.curs(cfg, max: 3)
      let date = curs.compactMap { feed.rates[WRate.pair($0, to)]?.date }.max()
      let src = WRate.source(to, curs)
      VStack(alignment: .leading, spacing: 0) {
        WHead(title: L("Курс валют"), note: date.map { L("%@, на %@", src, WFmt.day($0)) } ?? src) { WBadge(icon: "dollar-minimalistic-bold") }
        HStack(alignment: .top, spacing: 12) {
          ForEach(Array(curs.enumerated()), id: \.offset) { _, c in
            let r = feed.rates[WRate.pair(c, to)]
            VStack(alignment: .leading, spacing: 2) {
              HStack(spacing: 5) {
                WLogo(name: WCurrencies.flag(c), size: 14)
                Text(WCurrencies.name(c)).wLabel()
              }
              if let r {
                WValue(text: WRate.value(r), unit: unit, size: 17)
                if let (t, col) = WRate.delta(r) { Text(t).wSub(col).wDigits() }
              } else {
                WValueSkeleton(message: WNetState.message(failed: feed.failedKeys.contains(WRate.pair(c, to))), width: 64)
              }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
          }
        }
        .padding(.top, 10)
      }
    } else {
      let c = WRate.curs(cfg, max: 1)[0]
      let r = feed.rates[WRate.pair(c, to)]
      VStack(alignment: .leading, spacing: 0) {
        WHead(title: c, note: r.map { WRate.asOf($0.date) }) { WLogo(name: WCurrencies.flag(c)) }
        if let r {
          WValue(text: WRate.value(r), unit: unit).padding(.top, 6)
          Group {
            if let (t, col) = WRate.delta(r) {
              (Text(t).foregroundStyle(col) + Text(col == .white.opacity(0.5) ? "" : " " + L("за день")).foregroundStyle(DS.Ink.secondary))
                .font(DS.Typo.meta).wDigits().lineLimit(1)
            } else {
              Text(WRate.source(to, [c])).wSub()
            }
          }
          .padding(.top, 1)
        } else {
          WValueSkeleton(message: WNetState.message(failed: feed.failedKeys.contains(WRate.pair(c, to)))).padding(.top, 6)
        }
      }
    }
  }
}

// MARK: Weather

enum WWeather {
  static func message(_ cfg: WidgetConfig) -> String? {
    let feed = WeatherFeed.shared
    return WNetState.message(failed: WeatherFeed.key(cfg).map { feed.failedKeys.contains($0) } ?? feed.homeLookupFailed)
  }

  static func city(_ cfg: WidgetConfig) -> String { cfg["city"].isEmpty ? Geo.home.name : cfg["city"] }
  static func data(_ cfg: WidgetConfig) -> WeatherFeed.Weather? { WeatherFeed.key(cfg).flatMap { WeatherFeed.shared.data[$0] } }
}

/// The next six hours: time 11, icon 18, temperature 13 Semibold.
struct WHours: View {
  let w: WeatherFeed.Weather
  var body: some View {
    HStack(spacing: 0) {
      ForEach(Array(w.hours.prefix(6).enumerated()), id: \.offset) { i, h in
        VStack(spacing: 5) {
          Text(i == 0 ? L("сейчас") : WFmt.clock(h.date, zone: w.zone)).font(.system(size: 11)).foregroundStyle(DS.Ink.secondary).lineLimit(1)
          Solar(WeatherFeed.icon(h.code, day: h.day), size: 18).opacity(0.9)
          Text(WFmt.temp(h.temp)).font(DS.Typo.bodyStrong).wDigits()
        }
        .frame(maxWidth: .infinity)
      }
    }
  }
}

/// "air 42, good" with a coloured dot.
struct WAir: View {
  let aqi: Int
  var short = false
  var body: some View {
    let (word, color) = WeatherFeed.air(aqi)
    HStack(spacing: 5) {
      Circle().fill(color).frame(width: 6, height: 6)
      Text(short ? L("воздух %d", aqi) : L("воздух %d, %@", aqi, word)).font(.system(size: 11, weight: .semibold)).lineLimit(1)
    }
  }
}

private struct WeatherTile: View {
  let cfg: WidgetConfig
  let full: Bool
  @Environment(\.widgetEdit) private var edit

  private func header(_ city: String, icon: String) -> some View {
    HStack(spacing: 6) {
      Solar(icon, size: 18)
      if edit {
        Text(city).wTitle()
      } else {
        ViewThatFits(in: .horizontal) {
          HStack(spacing: 4) {
            Text(city).wTitle().fixedSize()
            Spacer(minLength: 0)
            Text("Open-Meteo").wNote().fixedSize()
          }
          VStack(alignment: .leading, spacing: 0) {
            Text(city).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
            Text("Open-Meteo").font(.system(size: 9)).foregroundStyle(DS.Ink.quiet)
          }
        }
      }
      Spacer(minLength: 0)
    }
    .frame(height: 18)
  }

  var body: some View {
    let w = WWeather.data(cfg)
    let city = WWeather.city(cfg)
    if let w {
      forecast(w, city: city)
    } else {
      let message = WWeather.message(cfg)
      if full && message == nil {
        WForecastSkeleton(city: city, hours: cfg["hours"] == "1")
      } else {
        VStack(alignment: .leading, spacing: 0) {
          header(city, icon: "cloud-bold")
          if let message {
            Text(message).wSub().frame(maxWidth: .infinity, maxHeight: .infinity)
          } else {
            WValueSkeleton(message: nil, width: 56).padding(.top, 6)
          }
        }
      }
    }
  }

  @ViewBuilder private func forecast(_ w: WeatherFeed.Weather, city: String) -> some View {
    if full {
      VStack(alignment: .leading, spacing: 0) {
        HStack(alignment: .center, spacing: 10) {
          Solar(WeatherFeed.icon(w.code, day: w.isDay), size: 34)
          VStack(alignment: .leading, spacing: 0) {
            Text(WFmt.temp(w.temp)).font(.system(size: 24, weight: .bold)).wDigits()
            Text(city + ", " + WeatherFeed.text(w.code)).font(.system(size: 11)).foregroundStyle(DS.Ink.secondary).lineLimit(1)
          }
          Spacer(minLength: 4)
          if !edit {
            VStack(alignment: .trailing, spacing: 2) {
              Text("↑ " + WFmt.temp(w.hi) + "  ↓ " + WFmt.temp(w.lo)).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.7)).wDigits()
              if let a = w.aqi { WAir(aqi: a) }
              // Open-Meteo, CC BY 4.0: crediting the source is required.
              Text("Open-Meteo").wNote()
            }
          }
        }
        .frame(height: 46)
        if cfg["hours"] == "1" {
          Rectangle().fill(DS.Fill.chip).frame(height: 1).padding(.top, 12)
          WHours(w: w)
            .frame(height: 62)
            .padding(.top, 12)
        }
      }
    } else {
      VStack(alignment: .leading, spacing: 0) {
        header(city, icon: WeatherFeed.icon(w.code, day: w.isDay))
        HStack(alignment: .firstTextBaseline, spacing: 6) {
          Text(WFmt.temp(w.temp)).font(.system(size: 20, weight: .bold)).wDigits()
          Text("↑ " + WFmt.temp(w.hi) + " ↓ " + WFmt.temp(w.lo)).font(DS.Typo.meta).foregroundStyle(DS.Ink.secondary).wDigits().lineLimit(1)
        }
        .padding(.top, 6)
        Group {
          if let a = w.aqi {
            let (_, color) = WeatherFeed.air(a)
            HStack(spacing: 5) {
              Text(WeatherFeed.text(w.code)).wSub().layoutPriority(-1)
              Circle().fill(color).frame(width: 6, height: 6)
              Text("\(a)").font(.system(size: 11, weight: .semibold)).wDigits()
            }
          } else {
            Text(WeatherFeed.text(w.code)).wSub()
          }
        }
        .padding(.top, 1)
      }
    }
  }
}

// MARK: Mac load

/// The label, first digit and bar share a leading edge at every value.
struct LoadMetricColumn: View {
  let label: String
  let value: String
  let unit: String
  let bar: Double
  var note: String? = nil

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 0) {
        Text(label).wLabel()
        Spacer(minLength: 2)
        if let note { Text(note).wNote().wDigits().minimumScaleFactor(0.8) }
      }
      .frame(height: 13)
      HStack(alignment: .firstTextBaseline, spacing: 3) {
        Text(value).font(DS.Typo.headline).wDigits().lineLimit(1)
        Text(unit).font(.system(size: 11, weight: .semibold)).foregroundStyle(DS.Ink.secondary).lineLimit(1).fixedSize()
      }
      .frame(height: 21).padding(.top, 2)
      WBar(value: bar).padding(.top, 5)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

private struct LoadTile: View {
  let full: Bool

  var body: some View {
    let s = SystemLoad.shared
    let (net, unit) = WFmt.speed(s.down)
    let (upv, _) = WFmt.speed(s.up, like: s.down)
    let cpu = "\(Int((s.cpu * 100).rounded()))", mem = "\(Int((s.mem * 100).rounded()))"
    VStack(alignment: .leading, spacing: 0) {
      WHead(title: L("Нагрузка Mac")) { WBadge(icon: "cpu-bold") }
      if full {
        HStack(alignment: .top, spacing: 14) {
          LoadMetricColumn(label: L("ЦП"), value: cpu, unit: "%", bar: s.cpu)
          LoadMetricColumn(label: L("Память"), value: mem, unit: "%", bar: s.mem)
          LoadMetricColumn(label: L("Сеть"), value: net, unit: unit, bar: s.netBar, note: "↑ " + upv)
        }
        .padding(.top, 8)
      } else {
        VStack(spacing: 7) {
          row(L("ЦП"), cpu + " %", s.cpu)
          row(L("Память"), mem + " %", s.mem)
          row(L("Сеть"), net + " " + unit, s.netBar)
        }
        .padding(.top, 10)
      }
    }
  }

  private func row(_ label: String, _ value: String, _ bar: Double) -> some View {
    VStack(spacing: 3) {
      HStack {
        Text(label).wLabel()
        Spacer(minLength: 2)
        Text(value).font(.system(size: 13, weight: .bold)).wDigits().lineLimit(1).fixedSize()
      }
      .frame(height: 15)
      WBar(value: bar)
    }
  }
}

// MARK: Custom widget (Shortcut)

private struct CustomTile: View {
  let cfg: WidgetConfig
  let full: Bool

  var body: some View {
    let res = ShortcutFeed.shared.results[cfg.id]
    let now = WidgetStore.shared.now
    let name = cfg["label"].isEmpty ? (cfg["cmd"].isEmpty ? L("Свой виджет") : cfg["cmd"]) : cfg["label"]
    let note = res.map { WFmt.ago($0.at, now: now) }
    VStack(alignment: .leading, spacing: 0) {
      WHead(title: name, note: note) { WBadge(icon: "layers-minimalistic-bold") }
      if cfg["cmd"].isEmpty {
        Text(L("Выбери команду в настройках")).wSub().padding(.top, 10)
      } else if res == nil {
        switch cfg["type"] {
        case "image":
          WSkeleton { WGhost(nil, 96) }.padding(.top, 8)
        case "text":
          WSkeleton {
            VStack(alignment: .leading, spacing: 7) {
              WGhost(nil, 9)
              WGhost(full ? 196 : 94, 9)
              if !full { WGhost(66, 9) }
            }
          }.padding(.top, 11)
        default:
          WValueSkeleton(message: nil).padding(.top, 6)
          if full && (Double(cfg["goal"]) ?? 0) > 0 { WSkeleton { WGhost(nil, 4) }.padding(.top, 5) }
        }
      } else if res?.failed == true {
        Text(cfg["type"] == "image" ? L("Команда не вернула картинку") : L("Команда не вернула данные"))
          .wSub().frame(maxWidth: .infinity, maxHeight: .infinity)
      } else if cfg["type"] == "image" {
        Group {
          if let img = res?.image {
            Image(nsImage: img).resizable().aspectRatio(contentMode: .fill)
          } else {
            Text(L("Команда не вернула картинку")).wSub()
          }
        }
        .frame(maxWidth: .infinity, minHeight: 96, maxHeight: 96)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .padding(.top, 8)
      } else if cfg["type"] == "text" {
        Text(res?.text ?? "").font(DS.Typo.body)
          .foregroundStyle(.white.opacity(res?.text == nil ? 0.5 : 0.9))
          .lineLimit(full ? 2 : 3).fixedSize(horizontal: false, vertical: true)
          .padding(.top, 8)
      } else {
        let raw = res?.text ?? ""
        let v = Double(raw.replacingOccurrences(of: ",", with: ".").filter { "0123456789.-".contains($0) })
        let goal = Double(cfg["goal"]) ?? 0
        Text(v.map { WFmt.num($0, digits: $0 == $0.rounded() ? 0 : 1) } ?? (raw.isEmpty ? "—" : raw))
          .font(.system(size: full ? 24 : 20, weight: .bold)).wDigits().lineLimit(1).minimumScaleFactor(0.6)
          .padding(.top, 6)
        if full, goal > 0 {
          WBar(value: (v ?? 0) / goal).padding(.top, 6)
          Text(L("цель %@", WFmt.num(goal, digits: 0))).wSub().padding(.top, 5)
        } else {
          Text(cfg["cmd"]).wSub().padding(.top, 1)
        }
      }
    }
  }
}

// MARK: World clocks

private struct ClocksTile: View {
  let cfg: WidgetConfig
  let full: Bool

  var body: some View {
    let now = WidgetStore.shared.now
    if full {
      let zones = [cfg["tz1"], cfg["tz2"], cfg["tz3"]].filter { !$0.isEmpty }
      VStack(alignment: .leading, spacing: 0) {
        WHead(title: L("Мировые часы"), note: L("у тебя %@", WFmt.clock(now))) { WBadge(icon: "clock-circle-bold") }
        HStack(alignment: .top, spacing: 12) {
          ForEach(Array(zones.enumerated()), id: \.offset) { _, z in
            VStack(alignment: .leading, spacing: 2) {
              Text(WFmt.city(z)).wLabel()
              Text(TimeZone(identifier: z).map { WFmt.clock(now, zone: $0) } ?? "—").font(.system(size: 20, weight: .bold)).wDigits()
              Text(WFmt.offsetShort(z, now: now)).wSub()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
          }
        }
        .padding(.top, 10)
      }
    } else {
      let z = cfg["tz1"]
      VStack(alignment: .leading, spacing: 0) {
        WHead(title: WFmt.city(z)) { WBadge(icon: "clock-circle-bold") }
        Text(TimeZone(identifier: z).map { WFmt.clock(now, zone: $0) } ?? "—").font(.system(size: 20, weight: .bold)).wDigits()
          .padding(.top, 6)
        Text(WFmt.offsetShort(z, now: now)).wSub().padding(.top, 1)
      }
    }
  }
}

// MARK: Sunrise and sunset

enum WSun {
  struct Info {
    var day: Bool
    var sunrise: Date
    var sunset: Date
    var progress: Double
    var passed: TimeInterval
    var left: TimeInterval
  }

  static func info(_ w: WeatherFeed.Weather, now: Date) -> Info? {
    guard let sr0 = w.sunrise.first, let ss0 = w.sunset.first else { return nil }
    let sr1 = w.sunrise.count > 1 ? w.sunrise[1] : sr0.addingTimeInterval(86400)
    let ss1 = w.sunset.count > 1 ? w.sunset[1] : ss0.addingTimeInterval(86400)
    // Offline since yesterday: the "tomorrow" in the data has become today.
    if now >= sr1 {
      guard now < ss1 else { return nil }
      return Info(day: true, sunrise: sr1, sunset: ss1, progress: now.timeIntervalSince(sr1) / ss1.timeIntervalSince(sr1), passed: now.timeIntervalSince(sr1), left: ss1.timeIntervalSince(now))
    }
    if now < sr0 {
      // Before dawn: the night began with yesterday's sunset (roughly a day before today's).
      let start = ss0.addingTimeInterval(-86400)
      return Info(day: false, sunrise: sr0, sunset: ss0, progress: now.timeIntervalSince(start) / sr0.timeIntervalSince(start), passed: now.timeIntervalSince(start), left: sr0.timeIntervalSince(now))
    }
    if now < ss0 {
      return Info(day: true, sunrise: sr0, sunset: ss0, progress: now.timeIntervalSince(sr0) / ss0.timeIntervalSince(sr0), passed: now.timeIntervalSince(sr0), left: ss0.timeIntervalSince(now))
    }
    return Info(day: false, sunrise: sr1, sunset: ss1, progress: now.timeIntervalSince(ss0) / sr1.timeIntervalSince(ss0), passed: now.timeIntervalSince(ss0), left: sr1.timeIntervalSince(now))
  }
}

private struct SunTile: View {
  let cfg: WidgetConfig
  let full: Bool

  var body: some View {
    let now = WidgetStore.shared.now
    let w = WWeather.data(cfg)
    let info = w.flatMap { WSun.info($0, now: now) }
    let zone = w?.zone ?? .current
    if let info {
      times(info, zone: zone)
    } else {
      let message = w == nil ? WWeather.message(cfg) : L("Нет данных")
      VStack(alignment: .leading, spacing: 0) {
        WHead(title: L("Восход и закат"), note: full ? WWeather.city(cfg) : nil) { WBadge(icon: "sunset-bold") }
        if full {
          WSkeleton(message: message) {
            VStack(spacing: 12) {
              HStack(spacing: 12) {
                ForEach(0..<2, id: \.self) { _ in
                  HStack(spacing: 8) {
                    WGhost(22, 22)
                    VStack(alignment: .leading, spacing: 6) { WGhost(43, 8); WGhost(62, 15) }
                  }.frame(maxWidth: .infinity, alignment: .leading)
                }
              }
              WGhost(nil, 4)
              HStack { WGhost(92, 8); Spacer(); WGhost(92, 8) }
            }
          }.padding(.top, 14)
        } else {
          WValueSkeleton(message: message, width: 62).padding(.top, 6)
        }
      }
    }
  }

  @ViewBuilder private func times(_ info: WSun.Info, zone: TimeZone) -> some View {
    if full {
      VStack(alignment: .leading, spacing: 0) {
        WHead(title: L("Восход и закат"), note: WWeather.city(cfg)) { WBadge(icon: "sunset-bold") }
        HStack(spacing: 12) {
          side("sunrise-bold", .white.opacity(0.5), L("Восход"), WFmt.clock(info.sunrise, zone: zone))
          side("sunset-bold", WFmt.yellow, L("Закат"), WFmt.clock(info.sunset, zone: zone))
        }
        .padding(.top, 10)
        WBar(value: info.progress, color: !info.day ? .white.opacity(0.6) : WFmt.yellow).padding(.top, 12)
        HStack {
          Text(info.day ? L("светло уже %@", WFmt.span(info.passed)) : L("темно уже %@", WFmt.span(info.passed))).wSub()
          Spacer(minLength: 4)
          Text(info.day ? L("до заката %@", WFmt.span(info.left)) : L("до восхода %@", WFmt.span(info.left))).wSub()
        }
        .padding(.top, 6)
      }
    } else {
      let next = info.day ? info.sunset : info.sunrise
      VStack(alignment: .leading, spacing: 0) {
        WHead(title: !info.day ? L("Восход") : L("Закат")) {
          WBadge(icon: !info.day ? "sunrise-bold" : "sunset-bold", color: !info.day ? .white : WFmt.yellow)
        }
        Text(WFmt.clock(next, zone: zone)).font(.system(size: 20, weight: .bold)).wDigits().padding(.top, 6)
        Text(L("через %@", WFmt.span(info.left))).wSub().padding(.top, 1)
      }
    }
  }

  private func side(_ icon: String, _ color: Color, _ label: String, _ time: String) -> some View {
    HStack(spacing: 8) {
      Solar(icon, size: 28, color: color)
      VStack(alignment: .leading, spacing: 0) {
        Text(label).wLabel()
        Text(time).font(.system(size: 20, weight: .bold)).wDigits()
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

// MARK: Countdown

enum WCountdown {
  struct Info { var left: Int; var total: Int; var passed: Int; var target: Date; var from: Date }
  static func info(_ cfg: WidgetConfig, now: Date) -> Info? {
    guard let target = WFmt.iso.date(from: cfg["date"]) else { return nil }
    let cal = Calendar.current
    let today = cal.startOfDay(for: now)
    let from = WFmt.iso.date(from: cfg["from"]) ?? today
    let left = cal.dateComponents([.day], from: today, to: target).day ?? 0
    let total = max(1, cal.dateComponents([.day], from: from, to: target).day ?? 1)
    return Info(left: left, total: total, passed: max(0, min(total, total - left)), target: target, from: from)
  }
}

private struct CountdownTile: View {
  let cfg: WidgetConfig
  let full: Bool

  var body: some View {
    let now = WidgetStore.shared.now
    let info = WCountdown.info(cfg, now: now)
    let title = cfg["title"].isEmpty ? L("Обратный отсчёт") : cfg["title"]
    let n = max(0, info?.left ?? 0)
    VStack(alignment: .leading, spacing: 0) {
      WHead(title: title, note: full ? info.map { L("до %@", WFmt.day($0.target)) } : nil) { WBadge(icon: "hourglass-bold") }
      if let info {
        if info.left < 0 {
          Text(L("Уже прошло")).font(.system(size: full ? 24 : 20, weight: .bold)).padding(.top, full ? 8 : 6)
        } else if info.left == 0 {
          Text(L("Сегодня")).font(.system(size: full ? 24 : 20, weight: .bold)).padding(.top, full ? 8 : 6)
        } else {
          WValue(text: "\(n)", unit: WFmt.days(n), size: full ? 24 : 20).padding(.top, full ? 8 : 6)
        }
        if full {
          WBar(value: Double(info.passed) / Double(info.total)).padding(.top, 6)
          HStack {
            Text(L("с %@", WFmt.day(info.from))).wSub()
            Spacer(minLength: 4)
            Text(Lang.ru ? "прошло \(info.passed) из \(info.total) " + LimitWindow.ruPlural(info.total, "дня", "дней", "дней") : "\(info.passed) of \(info.total) days").wSub().wDigits()
          }
          .padding(.top, 6)
        } else {
          Text(L("до %@", WFmt.day(info.target))).wSub().padding(.top, 1)
        }
      } else {
        Text(L("Укажи дату в настройках")).wSub().padding(.top, 10)
      }
    }
  }
}

// MARK: GitHub PR

enum WPR {
  static func status(_ pr: GitHubFeed.PR) -> (String, Color) {
    if pr.state == "merged" { return (L("Слит"), WFmt.purple) }
    if pr.state == "closed" { return (L("Закрыт"), WFmt.red) }
    if pr.failed > 0 { return (L("Проверки упали"), WFmt.red) }
    if pr.checks > 0, pr.passed < pr.checks { return (L("Проверки идут"), WFmt.yellow) }
    if pr.draft { return (L("Черновик"), .white.opacity(0.6)) }
    if pr.changes > 0 { return (L("Нужны правки"), WFmt.orange) }
    if pr.checks > 0 { return (L("Проверки прошли"), WFmt.green) }
    return (L("Открыт"), WFmt.green)
  }

  static func approvals(_ n: Int) -> String {
    if n == 0 { return L("нет одобрений") }
    if !Lang.ru { return "\(n) " + (n == 1 ? "approval" : "approvals") }
    return "\(n) " + LimitWindow.ruPlural(n, "одобрение", "одобрения", "одобрений")
  }

  static func name(_ cfg: WidgetConfig, short: Bool) -> String {
    let (repo, num) = GitHubFeed.parse(cfg["repo"], cfg["num"])
    guard let repo, let num else { return L("PR в GitHub") }
    return (short ? String(repo.split(separator: "/").last ?? "") : repo) + " #\(num)"
  }
}

private struct PRTile: View {
  let cfg: WidgetConfig
  let full: Bool

  var body: some View {
    let now = WidgetStore.shared.now
    let key = GitHubFeed.key(cfg)
    let pr = key.flatMap { GitHubFeed.shared.prs[$0] }
    let err = key.flatMap { GitHubFeed.shared.errors[$0] }
    VStack(alignment: .leading, spacing: 0) {
      WHead(title: WPR.name(cfg, short: !full), note: full ? pr.map { WFmt.ago($0.updated, now: now) } : nil) { WBadge(icon: "github-bold") }
      if let pr {
        let (text, color) = WPR.status(pr)
        if full {
          Text(pr.title).font(.system(size: 15, weight: .semibold)).lineLimit(1).padding(.top, 8)
          HStack(spacing: 8) {
            HStack(spacing: 4) {
              Solar(pr.failed > 0 ? "close-circle-linear" : "check-circle-bold", size: 13, color: color)
              Text(pr.checks > 0 && pr.state == "open" ? L("проверки %d из %d", pr.passed, pr.checks) : text).wSub(color).wDigits()
            }
            Text(WPR.approvals(pr.approvals)).wSub()
            Spacer(minLength: 0)
            Text("+\(pr.additions)").wSub(WFmt.green).wDigits()
            Text("−\(pr.deletions)").wSub(WFmt.red).wDigits()
          }
          .padding(.top, 4)
        } else {
          Text(text).font(DS.Typo.title).foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.8).padding(.top, 8)
          // A long line doesn't fit in a half tile (especially in English): then drop the word "checks".
          let ap = WPR.approvals(pr.approvals)
          ViewThatFits(in: .horizontal) {
            if pr.checks > 0, pr.state == "open" {
              Text(L("проверки %d из %d", pr.passed, pr.checks) + ", " + ap).wSub().wDigits().fixedSize()
              Text(L("%d из %d", pr.passed, pr.checks) + ", " + ap).wSub().wDigits().fixedSize()
            }
            Text(ap).wSub()
          }
          .padding(.top, 2)
        }
      } else {
        let message = key == nil ? L("Укажи репозиторий и номер") : (err ?? WNetState.message(failed: false))
        WSkeleton(message: message) {
          VStack(alignment: .leading, spacing: 8) {
            WGhost(full ? 218 : 74, 13)
            HStack(spacing: 8) {
              WGhost(90, 8)
              if full { WGhost(60, 8); Spacer(); WGhost(46, 8) }
            }
          }
        }
        .padding(.top, 9)
      }
    }
  }
}

// MARK: Calendar

enum WCal {
  private static func fmt(_ template: String) -> DateFormatter {
    let f = DateFormatter()
    f.locale = Lang.locale
    f.setLocalizedDateFormatFromTemplate(template)
    return f
  }
  /// «вс, 20 дек.» / "Sun, Dec 20".
  static func dateShort(_ d: Date) -> String { fmt("EEE d MMM").string(from: d).replacingOccurrences(of: ".", with: "") }
  /// «воскресенье, 20 декабря» / "Sunday, December 20".
  static func dateLong(_ d: Date) -> String { fmt("EEEE d MMMM").string(from: d) }
  private static func weekday(_ d: Date) -> String { Lang.ru ? fmt("EEE").string(from: d).lowercased() : fmt("EEE").string(from: d) }

  /// When the event is: "14:00", "until 15:00" (already running), "all day", "tomorrow, 10:30", "Wed, 10:30".
  static func when(_ e: CalendarFeed.Event, now: Date) -> String {
    let c = Calendar.current
    let today = c.startOfDay(for: now)
    let day = max(c.startOfDay(for: e.start), today)
    let n = c.dateComponents([.day], from: today, to: day).day ?? 0
    let name = n == 0 ? "" : n == 1 ? L("завтра") : weekday(day)
    if e.allDay { return n == 0 ? L("весь день") : name }
    if e.start <= now { return L("до %@", WFmt.clock(e.end)) }
    return n == 0 ? WFmt.clock(e.start) : name + ", " + WFmt.clock(e.start)
  }

  /// "in 47 min", "now": only for today's timed events.
  static func soon(_ e: CalendarFeed.Event, now: Date) -> String? {
    if e.allDay { return nil }
    if e.start <= now { return L("идёт") }
    guard Calendar.current.isDate(e.start, inSameDayAs: now) else { return nil }
    return L("через %@", WFmt.span(e.start.timeIntervalSince(now) + 59))
  }

  /// What to say when there are no events: no access or an empty week.
  static var empty: String { CalendarStore.shared.access ? L("На неделе событий нет") : L("Нет доступа к календарю") }
}

private struct CalendarTile: View {
  let full: Bool

  var body: some View {
    let now = WidgetStore.shared.now
    let events = CalendarFeed.shared.events.filter { $0.end > now }
    VStack(alignment: .leading, spacing: 0) {
      if full {
        WHead(title: L("Календарь"), note: WCal.dateLong(now)) { WBadge(icon: "calendar-bold") }
        if events.isEmpty {
          Text(WCal.empty).wSub().frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        } else {
          VStack(spacing: 6) {
            ForEach(events.prefix(3)) { e in
              HStack(spacing: 7) {
                RoundedRectangle(cornerRadius: 1.5, style: .continuous).fill(e.color).frame(width: 3, height: 14)
                Text(e.title).font(DS.Typo.label).foregroundStyle(.white.opacity(0.9)).lineLimit(1)
                Spacer(minLength: 8)
                Text(WCal.when(e, now: now)).font(DS.Typo.meta).foregroundStyle(DS.Ink.secondary).wDigits().lineLimit(1).fixedSize()
              }
              .frame(height: 16)
            }
          }
          .padding(.top, 8)
        }
      } else {
        WHead(title: WCal.dateShort(now)) { WBadge(icon: "calendar-bold") }
        Spacer(minLength: 0)
        if let e = events.first {
          HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 1.5, style: .continuous).fill(e.color).frame(width: 3, height: 14)
            Text(e.title).font(DS.Typo.bodyStrong).lineLimit(1)
          }
          .frame(height: 18)
          Text([WCal.when(e, now: now), WCal.soon(e, now: now)].compactMap { $0 }.joined(separator: " · ")).wSub().wDigits().padding(.top, 3)
        } else {
          Text(WCal.empty).wSub().lineLimit(2).fixedSize(horizontal: false, vertical: true)
        }
      }
    }
  }
}
