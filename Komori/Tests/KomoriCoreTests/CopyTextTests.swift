import Foundation
import Testing
@testable import KomoriCore

@Suite struct CopyTextTests {
  @Test func brokenColoursAreNotColours() {
    // The first one used to crash the app.
    for s in ["hsl(1.2.3 50% 50%)", "hsl(25 1.0.0% 50%)", "hsl(25 100% 500%)", "rgb(300 0 0)", "rgb(٢٥٥ ٠ ٠)", "hsl(. .% .%)"] {
      #expect(CopyText.rgb(s) == nil, "\(s)")
    }
  }

  @Test func coloursRead() throws {
    let orange = try #require(CopyText.rgb("rgb(255, 106, 0)"))
    #expect(orange == (255, 106, 0))
    let red = try #require(CopyText.rgb("hsl(0deg 100% 50%)"))
    #expect(red == (255, 0, 0))
    #expect(CopyText.rgb("rgba(255 106 0 / 50%)") != nil)
  }

  @Test(arguments: [("10 машин", nil), ("3 marks", nil), ("5 decades", nil), ("7 Marines", nil), ("2 майки", nil), ("4 novels", nil),
                    ("24 декабря", 12), ("5 мая", 5), ("3 Mar", 3), ("1 сент.", 9), ("10 Sept 2026", 9)] as [(String, Int?)])
  func onlyWholeMonthNames(text: String, month: Int?) {
    #expect(CopyText.day(text, monthFirst: false)?.month == month)
  }

  @Test func numericDates() throws {
    #expect(CopyText.day("2.5", monthFirst: false) == nil)
    #expect(CopyText.day("1/2", monthFirst: true) == nil)
    #expect(CopyText.day("12.50", monthFirst: false) == nil)
    let us = try #require(CopyText.day("12/24", monthFirst: true))
    #expect((us.month, us.day) == (12, 24))
    let ru = try #require(CopyText.day("24.12.26", monthFirst: false))
    #expect(ru.year == 2026)
    #expect(try #require(CopyText.day("24.12", monthFirst: false)).year == nil)
  }

  @Test func typedDates() throws {
    let cal = Calendar(identifier: .gregorian)
    for s in ["25.01.2027", "25.01.27", "2027-01-25", "25/01/2027", " 25.1.2027 "] {
      // "25.01.27" used to become the year 27.
      #expect(cal.dateComponents([.year, .month, .day], from: try #require(CopyText.date(s))) == DateComponents(year: 2027, month: 1, day: 25), "\(s)")
    }
    #expect(CopyText.date("31.02.2027") == nil)
    #expect(CopyText.date("25.01") == nil)
    #expect(CopyText.date("25.01.202") == nil)
  }

  @Test(arguments: [("1,240 miles", "1240 miles"), ("1,000+500", "1000+500"), ("1,234,567.5", "1234567.5"), ("12,5", "12,5"),
                    ("0,125", "0,125"), ("1,2345", "1,2345")])
  func thousands(text: String, plain: String) {
    #expect(CopyText.withoutThousands(text) == plain)
  }

  @Test(arguments: [("1 500", 1500), ("1,500.25", 1500.25), ("12,50", 12.5), ("1.500,25", 1500.25), ("0,125", 0.125), ("1,240", 1240)])
  func moneyNumbers(text: String, value: Double) {
    #expect(CopyText.number(text) == value)
  }

  @Test(arguments: [("1,000+500", 1500), ("2+2*2", 6), ("(2+2)*2", 8), ("-5^2", -25), ("2^-1", 0.5), ("2^3^2", 512), ("12,5 * 2", 25),
                    ("100 - 20", 80), ("50% * 200", 100), ("1 200 + 300", 1500), ("7 × 8", 56), ("8 ÷ 2", 4)])
  func sums(text: String, value: Double) {
    #expect(CopyText.sum(text) == value)
  }

  @Test(arguments: ["10-20", "12/24", "555 123-4567", "8 999 123-45-67", "+7 999 123", "1920x1080", "1920 × 1080", "1/0 + 1", "(2+3", "2+", "...", "1..2+3", "42"])
  func notSums(text: String) {
    #expect(CopyText.sum(text) == nil)
  }

  /// Nothing copied may crash or hang the parser.
  @Test func randomTextIsSafe() {
    var g = SystemRandomNumberGenerator()
    let alphabet = Array("0123456789.,+-*/x×÷^()% −hslrgbdeg#mayмай:°")
    for _ in 0..<3_000 {
      let s = String((0..<Int.random(in: 0...30, using: &g)).map { _ in alphabet.randomElement(using: &g)! })
      _ = CopyText.sum(s)
      _ = CopyText.rgb("hsl(" + s + ")")
      _ = CopyText.number(s)
      _ = CopyText.day(s, monthFirst: true)
      _ = CopyText.withoutThousands(s)
    }
  }
}
