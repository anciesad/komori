/// Which language a text goes into. The selection hotkey and the Translate tab share one pair (Alex, Dec 23):
/// with Russian → English, Russian text goes into English and English text goes into Russian.
public enum TranslationPair {
  /// "pt-PT" → "pt".
  public static func code(_ id: String) -> String {
    id.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map { $0.lowercased() } ?? id.lowercased()
  }

  /// The first language that differs from the source and that the system can translate into:
  /// the chosen target, the other side of the pair, recent languages, the Mac's languages, then English and Spanish.
  /// An empty `supported` means the list hasn't loaded yet: nothing is filtered out.
  public static func target(source: String, to: String, from: String?, recent: [String], mac: [String], supported: [String]) -> String {
    let src = code(source)
    for id in [to] + [from].compactMap({ $0 }) + recent + mac + ["en", "es"] where code(id) != src {
      if let known = known(id, in: supported) { return known }
    }
    return to
  }

  /// The target to show and use: the chosen one if the system has it, otherwise the first of the Mac's languages it has, then English.
  public static func listed(_ to: String, mac: [String], supported: [String]) -> String {
    ([to] + mac).lazy.compactMap { known($0, in: supported) }.first ?? "en"
  }

  /// The language as the system lists it: "ru-AM" is translated as "ru", Armenian isn't there at all (nil).
  public static func known(_ id: String, in supported: [String]) -> String? {
    if supported.isEmpty || supported.contains(id) { return id }
    let c = code(id)
    return supported.contains(c) ? c : supported.first { code($0) == c }
  }
}
