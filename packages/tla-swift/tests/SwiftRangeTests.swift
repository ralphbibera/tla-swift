import XCTest

@testable import TLA

final class SwiftRangeTests: XCTestCase {
  private func check(_ source: String) throws -> CheckResult {
    try SwiftSourceCompiler.compile(source: source, moduleName: "Model").check()
  }

  /// `final` is what compiled Swift leaves in `n` after one call to `step`.
  private func assertStep(
    _ declarations: String, leaves final: Int, file: StaticString = #filePath, line: UInt = #line
  ) throws {
    let result = try check(
      "var n: Int = 0\n\(declarations)\n/// @always\nfunc ok() -> Bool { return n != \(final) }\n")
    XCTAssertEqual(result.violation?.name, "ok", file: file, line: line)
  }

  func testRangeBoundsAreEvaluatedOnce() throws {
    try assertStep(
      """
      private func top() -> Int { n += 1; return 2 }
      func step() { if n == 0 { for _ in 0..<top() { n += 10 } } }
      """, leaves: 21)
    try assertStep(
      """
      var limit: Int = 3
      func step() { if n == 0 { for _ in 0..<limit { limit -= 1; n += 1 } } }
      """, leaves: 3)
  }

  func testNestedRuntimeRanges() throws {
    try assertStep(
      """
      var limit: Int = 3
      func step() { if n == 0 { for i in 0..<limit { for j in 0..<i { n = n * 10 + i + j } } } }
      """, leaves: 123)
  }

  func testInvalidRangeFails() throws {
    for range in ["0..<high", "0...high"] {
      let result = try check(
        """
        var n: Int = 0
        var high: Int = -2
        func step() { for i in \(range) { n += i } }
        """)
      XCTAssertEqual(result.status, .error, range)
    }
    XCTAssertThrowsError(try check("var n: Int = 0\nfunc step() { for i in 3..<1 { n += i } }\n"))
  }
}
