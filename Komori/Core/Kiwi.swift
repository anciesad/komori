import Foundation

/// Minimal Kiwi decoder (Evan Wallace's format, used by the Figma clipboard): the schema is in the clipboard itself.
public enum Kiwi {
  public indirect enum Value {
    case int(Int64), num(Double), str(String), bool(Bool), bytes(Data), arr([Value]), obj([String: Value])
    public var obj: [String: Value]? { if case .obj(let o) = self { o } else { nil } }
    public var arr: [Value]? { if case .arr(let a) = self { a } else { nil } }
    public var str: String? { if case .str(let s) = self { s } else { nil } }
    public var int: Int64? { if case .int(let i) = self { i } else { nil } }
    public var bool: Bool? { if case .bool(let b) = self { b } else { nil } }
    public var num: Double? {
      switch self { case .num(let d): d; case .int(let i): Double(i); default: nil }
    }
  }

  struct Reader {
    let d: [UInt8]
    var i = 0
    init(_ data: Data) { d = [UInt8](data) }
    mutating func byte() -> UInt8? { guard i < d.count else { return nil }; defer { i += 1 }; return d[i] }
    mutating func vu() -> UInt64? {
      var r: UInt64 = 0, sh: UInt64 = 0
      while true {
        guard let c = byte() else { return nil }
        r |= UInt64(c & 127) << sh
        sh += 7
        if c & 128 == 0 || sh >= 70 { return r }
      }
    }
    mutating func vi() -> Int64? { guard let v = vu() else { return nil }; return Int64(bitPattern: (v >> 1) ^ (0 &- (v & 1))) }
    mutating func float() -> Double? {
      guard let f = byte() else { return nil }
      if f == 0 { return 0 }
      guard i + 3 <= d.count else { return nil }
      var bits = UInt32(f) | UInt32(d[i]) << 8 | UInt32(d[i + 1]) << 16 | UInt32(d[i + 2]) << 24
      i += 3
      bits = (bits << 23) | (bits >> 9)
      return Double(Float(bitPattern: bits))
    }
    mutating func string() -> String? {
      guard let e = d[i...].firstIndex(of: 0) else { return nil }
      defer { i = e + 1 }
      return String(decoding: d[i..<e], as: UTF8.self)
    }
  }

  struct Field { let name: String; let type: Int64; let array: Bool; let value: UInt64 }
  struct Def { let name: String; let kind: UInt8; let fields: [Field]; let byValue: [UInt64: Int] }

  public struct Schema {
    let defs: [Def]
    let index: [String: Int]

    public init?(_ data: Data) {
      var r = Reader(data)
      guard let n = r.vu() else { return nil }
      var defs: [Def] = []
      for _ in 0..<n {
        guard let name = r.string(), let kind = r.byte(), let fc = r.vu() else { return nil }
        var fields: [Field] = []
        for _ in 0..<fc {
          guard let fn = r.string(), let t = r.vi(), let a = r.byte(), let v = r.vu() else { return nil }
          fields.append(Field(name: fn, type: t, array: a != 0, value: v))
        }
        var by: [UInt64: Int] = [:]
        for (k, f) in fields.enumerated() { by[f.value] = k }
        defs.append(Def(name: name, kind: kind, fields: fields, byValue: by))
      }
      self.defs = defs
      index = Dictionary(defs.enumerated().map { ($1.name, $0) }, uniquingKeysWith: { a, _ in a })
    }

    public func decode(_ data: Data, root: String) -> Value? {
      guard let t = index[root] else { return nil }
      var r = Reader(data)
      return one(Int64(t), &r, 0)
    }

    /// The clipboard belongs to whoever wrote it: sizes are checked against the data and nesting has a limit.
    private func one(_ t: Int64, _ r: inout Reader, _ depth: Int) -> Value? {
      guard depth < 64 else { return nil }
      if t < 0 {
        switch ~t {
        case 0: return r.byte().map { .bool($0 != 0) }
        case 1: return r.byte().map { .int(Int64($0)) }
        case 2: return r.vi().map { .int($0) }
        case 3: return r.vu().map { .int(Int64(bitPattern: $0)) }
        case 4: return r.float().map { .num($0) }
        case 5: return r.string().map { .str($0) }
        case 6: return r.vu().map { .int(Int64(bitPattern: ($0 >> 1) ^ (0 &- ($0 & 1)))) }
        case 7: return r.vu().map { .int(Int64(bitPattern: $0)) }
        default: return nil
        }
      }
      guard Int(t) < defs.count else { return nil }
      let def = defs[Int(t)]
      switch def.kind {
      case 0:
        guard let v = r.vu() else { return nil }
        return .str(def.byValue[v].map { def.fields[$0].name } ?? "\(v)")
      case 1:
        var o: [String: Value] = [:]
        for f in def.fields { guard let v = field(f, &r, depth) else { return nil }; o[f.name] = v }
        return .obj(o)
      default:
        var o: [String: Value] = [:]
        while true {
          guard let v = r.vu() else { return nil }
          if v == 0 { return .obj(o) }
          guard let k = def.byValue[v] else { return nil }
          let f = def.fields[k]
          guard let val = field(f, &r, depth) else { return nil }
          o[f.name] = val
        }
      }
    }

    private func field(_ f: Field, _ r: inout Reader, _ depth: Int) -> Value? {
      guard f.array else { return one(f.type, &r, depth + 1) }
      guard let n = r.vu(), n <= UInt64(r.d.count - r.i) else { return nil }
      if f.type == ~1 {
        let c = Int(n)
        defer { r.i += c }
        return .bytes(Data(r.d[r.i..<r.i + c]))
      }
      var a: [Value] = []
      a.reserveCapacity(Int(min(n, 1000)))
      for _ in 0..<n { guard let v = one(f.type, &r, depth + 1) else { return nil }; a.append(v) }
      return .arr(a)
    }
  }
}
