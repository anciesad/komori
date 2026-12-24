import AppKit
import Compression
import KomoriCore

/// What Figma puts on the clipboard on ⌘C (Alex, Dec 17): there's no image, but the HTML holds a binary copy of the layers
/// (fig-kiwi). We parse it on device, with no internet or token, and get the name, type, size, layer count,
/// text and main colour of what was copied.
struct FigmaClip {
  var name: String
  var type: String          // FRAME, SYMBOL, INSTANCE, TEXT, GROUP…
  var size: CGSize?
  var layers: Int           // all layers inside (including the selected one)
  var count: Int            // how many layers are selected
  var text: String?
  var color: NSColor?

  var isComponent: Bool { type == "SYMBOL" || type == "INSTANCE" }

  /// "Component", "Instance", "Frame", "Text"…
  var typeTitle: String {
    switch type {
    case "SYMBOL": L("Компонент")
    case "INSTANCE": L("Экземпляр")
    case "TEXT": L("Текст")
    case "GROUP": L("Группа")
    case "SECTION": L("Секция")
    case "VECTOR", "BOOLEAN_OPERATION", "STAR", "LINE", "ELLIPSE", "REGULAR_POLYGON", "RECTANGLE", "ROUNDED_RECTANGLE": L("Фигура")
    default: L("Фрейм")
    }
  }

  /// «12 слоёв» / "12 layers".
  static func layersNoun(_ n: Int) -> String {
    if !Lang.ru { return "\(n) " + (n == 1 ? "layer" : "layers") }
    let m10 = n % 10, m100 = n % 100
    let f = m10 == 1 && m100 != 11 ? 0 : (2...4).contains(m10) && !(12...14).contains(m100) ? 1 : 2
    return "\(n) " + ["слой", "слоя", "слоёв"][f]
  }

  // MARK: - Parsing

  static func parse(html: String) -> FigmaClip? {
    guard let b64 = between(html, "(figma)", "(/figma)"), let buf = Data(base64Encoded: b64) else { return nil }
    guard buf.count > 12, String(data: buf.prefix(8), encoding: .ascii) == "fig-kiwi" else { return nil }
    var chunks: [Data] = []
    var o = 12
    while o + 4 <= buf.count {
      let n = Int(buf.u32(at: o))
      o += 4
      guard o + n <= buf.count else { break }
      chunks.append(buf.subdata(in: buf.startIndex + o ..< buf.startIndex + o + n))
      o += n
    }
    guard chunks.count >= 2, let schemaBytes = unpack(chunks[0]), let dataBytes = unpack(chunks[1]) else { return nil }
    guard let schema = Kiwi.Schema(schemaBytes), let msg = schema.decode(dataBytes, root: "Message")?.obj else { return nil }
    return summarize(msg)
  }

  private static func summarize(_ msg: [String: Kiwi.Value]) -> FigmaClip? {
    guard let nodes = msg["nodeChanges"]?.arr?.compactMap(\.obj), !nodes.isEmpty else { return nil }
    func gid(_ v: Kiwi.Value?) -> String? {
      guard let o = v?.obj, let s = o["sessionID"]?.int, let l = o["localID"]?.int else { return nil }
      return "\(s):\(l)"
    }
    var byID: [String: [String: Kiwi.Value]] = [:]
    var children: [String: [String]] = [:]
    for n in nodes {
      guard let id = gid(n["guid"]) else { continue }
      byID[id] = n
      if let p = gid(n["parentIndex"]?.obj?["guid"]) { children[p, default: []].append(id) }
    }
    // What exactly was copied: clipboardSelectionRegions; otherwise the top nodes whose parent isn't on the clipboard.
    var sel = msg["clipboardSelectionRegions"]?.arr?.flatMap { $0.obj?["nodes"]?.arr ?? [] }.compactMap { gid($0) } ?? []
    if sel.isEmpty {
      sel = nodes.compactMap { n -> String? in
        guard let id = gid(n["guid"]), let t = n["type"]?.str, t != "DOCUMENT", t != "CANVAS" else { return nil }
        let p = gid(n["parentIndex"]?.obj?["guid"])
        return p.flatMap { byID[$0] }.map { $0["type"]?.str == "CANVAS" } ?? true ? id : nil
      }
    }
    guard let first = sel.first, let top = byID[first] else { return nil }

    // The nodes name their own parents, so a damaged clipboard could make a circle.
    func count(_ id: String, _ depth: Int = 0) -> Int { depth > 200 ? 1 : 1 + (children[id] ?? []).reduce(0) { $0 + count($1, depth + 1) } }
    let type = top["type"]?.str ?? "FRAME"
    var name = top["name"]?.str ?? L("Слой из Figma")
    // A component variant "Property 1=denmark" reads better as "Flags / denmark".
    let regionParent = msg["clipboardSelectionRegions"]?.arr?.first?.obj?["parent"]
    let parentID = gid(regionParent) ?? gid(top["parentIndex"]?.obj?["guid"])
    if type == "SYMBOL", name.contains("="), let pid = parentID, let parent = byID[pid],
       parent["type"]?.str != "CANVAS", parent["type"]?.str != "DOCUMENT", let pn = parent["name"]?.str {
      let values = name.split(separator: ",").map { $0.split(separator: "=").last.map { String($0).trimmingCharacters(in: .whitespaces) } ?? "" }
      name = "\(pn) / " + values.joined(separator: ", ")
    }
    var size: CGSize?
    if let s = top["size"]?.obj, let w = s["x"]?.num, let h = s["y"]?.num, abs(w) < 1e7, abs(h) < 1e7 { size = CGSize(width: w, height: h) }

    // Text: the node itself or the first text layer inside.
    func firstText(_ id: String, _ depth: Int = 0) -> String? {
      guard depth < 200 else { return nil }
      if let n = byID[id], n["type"]?.str == "TEXT", let t = n["textData"]?.obj?["characters"]?.str, !t.isEmpty { return t }
      for c in children[id] ?? [] { if let t = firstText(c, depth + 1) { return t } }
      return nil
    }
    // Main colour: the node's visible solid fill, otherwise that of the first layer inside.
    func fill(_ n: [String: Kiwi.Value]) -> NSColor? {
      for p in n["fillPaints"]?.arr?.compactMap(\.obj) ?? [] {
        guard p["type"]?.str == "SOLID", p["visible"]?.bool != false, let c = p["color"]?.obj else { continue }
        let a = (c["a"]?.num ?? 1) * (p["opacity"]?.num ?? 1)
        guard a > 0.05 else { continue }
        return NSColor(srgbRed: c["r"]?.num ?? 0, green: c["g"]?.num ?? 0, blue: c["b"]?.num ?? 0, alpha: a)
      }
      return nil
    }
    func firstFill(_ id: String, depth: Int = 0) -> NSColor? {
      if let n = byID[id], let c = fill(n) { return c }
      guard depth < 4 else { return nil }
      for c in children[id] ?? [] { if let f = firstFill(c, depth: depth + 1) { return f } }
      return nil
    }
    let text = type == "TEXT" ? top["textData"]?.obj?["characters"]?.str : firstText(first)
    return FigmaClip(name: name, type: type, size: size, layers: sel.reduce(0) { $0 + count($1) }, count: sel.count,
                     text: text.map { String($0.prefix(200)) }, color: firstFill(first))
  }

  private static func between(_ s: String, _ a: String, _ b: String) -> String? {
    guard let r = s.range(of: a), let e = s.range(of: b, range: r.upperBound..<s.endIndex) else { return nil }
    return String(s[r.upperBound..<e.lowerBound])
  }

  /// Schema is raw deflate, data is zstd (newer versions) or deflate.
  private static func unpack(_ d: Data) -> Data? {
    if d.starts(with: [0x28, 0xB5, 0x2F, 0xFD]) { return Zstd.decompress(d) }
    return inflate(d)
  }

  private static func inflate(_ d: Data) -> Data? {
    var cap = max(d.count * 8, 1 << 16)
    for _ in 0..<6 {
      var out = Data(count: cap)
      let n = out.withUnsafeMutableBytes { o in
        d.withUnsafeBytes { i in
          compression_decode_buffer(o.bindMemory(to: UInt8.self).baseAddress!, cap, i.bindMemory(to: UInt8.self).baseAddress!, d.count, nil, COMPRESSION_ZLIB)
        }
      }
      if n > 0 && n < cap { return out.prefix(n) }
      cap *= 4
    }
    return nil
  }
}

enum Zstd {
  private typealias Dec = @convention(c) (UnsafeRawPointer, Int, UnsafeMutablePointer<UnsafeMutablePointer<UInt8>?>) -> Int
  private typealias Free = @convention(c) (UnsafeMutableRawPointer?) -> Void
  nonisolated(unsafe) private static var lib: UnsafeMutableRawPointer? = {
    guard let p = Bundle.main.path(forResource: "libKomoriZstd", ofType: "dylib") else { return nil }
    return dlopen(p, RTLD_NOW)
  }()

  static func decompress(_ d: Data) -> Data? {
    guard let lib, let a = dlsym(lib, "komori_zstd_decompress"), let f = dlsym(lib, "komori_zstd_free") else { return nil }
    let dec = unsafeBitCast(a, to: Dec.self), free = unsafeBitCast(f, to: Free.self)
    var out: UnsafeMutablePointer<UInt8>?
    let n = d.withUnsafeBytes { dec($0.baseAddress!, d.count, &out) }
    guard n > 0, let out else { return nil }
    defer { free(out) }
    return Data(bytes: out, count: n)
  }
}

private extension Data {
  func u32(at o: Int) -> UInt32 {
    let s = startIndex + o
    return UInt32(self[s]) | UInt32(self[s + 1]) << 8 | UInt32(self[s + 2]) << 16 | UInt32(self[s + 3]) << 24
  }
}
