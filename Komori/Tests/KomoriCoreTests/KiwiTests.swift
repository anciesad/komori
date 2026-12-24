import Foundation
import Testing
@testable import KomoriCore

@Suite struct KiwiTests {
  /// struct P { int x; string s }  message M { P[] l = 1; byte[] r = 2; }
  private let schema: [UInt8] = [
    2,
    0x50, 0, 1, 2, /* P, struct, 2 fields */ 0x78, 0, 5, 0, 1, /* x: int (~2) */ 0x73, 0, 11, 0, 2, /* s: string (~5) */
    0x4D, 0, 2, 2, /* M, message */ 0x6C, 0, 0, 1, 1, /* l: P[] */ 0x72, 0, 3, 1, 2, /* r: byte[] (~1) */
  ]

  @Test func readsAMessage() throws {
    let s = try #require(Kiwi.Schema(Data(schema)))
    let v = try #require(s.decode(Data([1, 2, 6, 0x68, 0x69, 0, 7, 0, 2, 3, 9, 8, 7, 0]), root: "M"))
    let list = try #require(v.obj?["l"]?.arr)
    #expect(list.count == 2)
    #expect(list[0].obj?["x"]?.int == 3)
    #expect(list[0].obj?["s"]?.str == "hi")
    #expect(list[1].obj?["x"]?.int == -4)
  }

  /// A length larger than Int used to crash the app.
  @Test func hugeLengths() throws {
    let s = try #require(Kiwi.Schema(Data(schema)))
    let huge: [UInt8] = [0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x01]
    #expect(s.decode(Data([2] + huge + [1, 2, 3]), root: "M") == nil)
    #expect(s.decode(Data([1] + huge + [1, 2, 3]), root: "M") == nil)
  }

  /// A struct that contains itself would recurse forever.
  @Test func selfReference() throws {
    let s = try #require(Kiwi.Schema(Data([1, 0x41, 0, 1, 1, 0x61, 0, 0, 0, 1])))
    #expect(s.decode(Data([1, 2, 3]), root: "A") == nil)
  }

  @Test func damagedDataIsSafe() {
    var g = SystemRandomNumberGenerator()
    let good: [UInt8] = [1, 2, 6, 0x68, 0x69, 0, 7, 0, 2, 3, 9, 8, 7, 0]
    for _ in 0..<20_000 {
      var a = schema, b = good
      for _ in 0..<Int.random(in: 0...3, using: &g) { a[Int.random(in: 0..<a.count, using: &g)] = .random(in: 0...255, using: &g) }
      for _ in 0..<Int.random(in: 0...3, using: &g) { b[Int.random(in: 0..<b.count, using: &g)] = .random(in: 0...255, using: &g) }
      _ = Kiwi.Schema(Data(a))?.decode(Data(b), root: "M")
    }
  }
}
