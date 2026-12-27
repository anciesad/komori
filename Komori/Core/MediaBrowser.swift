import Foundation

/// Each browser owns its tab IDs. Chromium IDs can coincide across applications.
public enum MediaBrowser: String, CaseIterable, Sendable, Identifiable {
  case dia = "company.thebrowser.dia"
  case chrome = "com.google.Chrome"
  case safari = "com.apple.Safari"
  case arc = "company.thebrowser.Browser"
  case edge = "com.microsoft.edgemac"
  case brave = "com.brave.Browser"
  case vivaldi = "com.vivaldi.Vivaldi"
  case opera = "com.operasoftware.Opera"
  case chromium = "org.chromium.Chromium"
  case comet = "ai.perplexity.comet"
  case yandex = "ru.yandex.desktop.yandex-browser"
  case safariPreview = "com.apple.SafariTechnologyPreview"

  public var id: String { rawValue }
  public var isSafari: Bool { self == .safari || self == .safariPreview }
  public var prefix: String { self == .dia ? "dia" : rawValue }

  public static func owner(of source: String?) -> Self? {
    guard let source, let first = source.firstIndex(of: ":"),
          source[first...].hasPrefix(":youtube:") || source[first...].hasPrefix(":twitch:") else { return nil }
    let prefix = String(source[..<first])
    return prefix == "dia" ? .dia : Self(rawValue: prefix)
  }

  public static func match(bundle: String?, title: String, tabs: [String:String]) -> String? {
    guard let bundle, let browser = Self(rawValue: bundle) else { return nil }
    return BrowserMedia.match(title: title, tabs: tabs.filter { owner(of: $0.key) == browser })
  }

  /// Window focus for source selection is distinct from the selected browser's
  /// active tab used for playback. Multiple browsers can each have one.
  public static func focus(in browser: Self?, candidates: [String]) -> String? {
    guard let browser else { return nil }
    let matches = candidates.filter { owner(of: $0) == browser }
    return matches.count == 1 ? matches.first : nil
  }

  /// Only fixed dictionary terms and known bundle IDs enter the script.
  /// User-controlled tab titles, URLs and commands are never interpolated.
  public func script(template: String) -> String {
    let active: String
    let focus: String
    if isSafari {
      active = "(index of current tab of w) is tabNumber"
      focus = "set current tab of w to t"
    } else if self == .arc {
      active = "(id of active tab of w) as text is tabKey"
      focus = "select t"
    } else {
      active = "(active tab index of w) is tabNumber"
      focus = "set active tab index of w to tabNumber"
    }
    return template
      .replacingOccurrences(of: "__BUNDLE__", with: rawValue)
      .replacingOccurrences(of: "__KEY__", with: isSafari ? "my safariKey((id of w) as text, u, seenKeys)" : "(id of t) as text")
      .replacingOccurrences(of: "__ACTIVE__", with: active)
      .replacingOccurrences(of: "__FOCUS__", with: focus)
      .replacingOccurrences(of: "__TITLE__", with: isSafari ? "name" : "title")
      .replacingOccurrences(of: "__EXECUTE__", with: isSafari ? "do JavaScript scriptText in t" : "execute t javascript scriptText")
  }
}
