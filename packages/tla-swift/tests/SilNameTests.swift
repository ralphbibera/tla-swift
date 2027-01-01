import Foundation
import XCTest

@testable import TLA

/// SIL prints backticks where a name is declared, and not where it is used.
final class SilNameTests: XCTestCase {
  private func check(_ source: String) throws -> TLA.CheckResult {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).swift")
    try source.write(to: file, atomically: true, encoding: .utf8)
    defer { do { try FileManager.default.removeItem(at: file) } catch { XCTFail("\(error)") } }
    return TLA.check(try TLA.compile(files: [file.path]))
  }

  func testNamesInsideAType() {
    XCTAssertEqual(silNames(in: "Outer<Int>.Box"), ["Outer", "Int", "Outer.Box"])
    XCTAssertEqual(
      silNames(in: "$A<B<Int>.C>.D<E>.F"),
      ["A", "B", "Int", "B.C", "A.D", "E", "A.D.F"])
    XCTAssertEqual(silNames(in: "Array<(Int) -> Gen<T>>"), ["Array", "Int", "Gen", "T"])
  }

  func testBackticksInADeclaration() {
    XCTAssertEqual(silWithoutBackticks("var `class`: `Type`"), "var class: Type")
    XCTAssertEqual(silWritten(silWithoutBackticks("var `my count`: Int")), "var my count: Int")
    XCTAssertEqual(
      silWithoutBackticks("func go(_ s: String = \"`a\\\"`\")"),
      "func go(_ s: String = \"`a\\\"`\")")
  }

  func testNamesInBackticks() throws {
    let limit = "if n < 3 { n += 1 }"
    for source in [
      """
      final class Word { private(set) var `class` = 0; func `do`() { \(limit) } }
      let word = Word()
      /// @always
      func ok() -> Bool { word.`class` < 2 }
      """.replacingOccurrences(of: "n ", with: "`class` "),
      """
      nonisolated(unsafe) private(set) var `var` = 0
      func `for`() { if `var` < 3 { `var` += 1 } }
      /// @always
      func `is`() -> Bool { `var` < 2 }
      """,
      """
      enum Mode { case `default`, `in`(Int) }
      nonisolated(unsafe) private(set) var mode = Mode.default
      func go() { mode = .in(3) }
      /// @always
      func ok() -> Bool { if case .in(let n) = mode { return n != 3 }; return true }
      """,
      """
      final class `Any1` { private(set) var n = 0; func go() { \(limit) } }
      let item = `Any1`()
      /// @always
      func ok() -> Bool { item.n < 2 }
      """,
    ] {
      XCTAssertNotNil(try check(source).violation, source)
    }
  }
}
