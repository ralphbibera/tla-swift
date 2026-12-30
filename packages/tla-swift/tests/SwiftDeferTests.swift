import XCTest

@testable import TLA

final class SwiftDeferTests: XCTestCase {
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

  func testDeferRunsAtEveryExit() throws {
    try assertStep(
      """
      private func f() -> Int { defer { n = 7 }; return n }
      func step() { if n == 0 { let r = f(); n = n * 10 + r } }
      """, leaves: 70)
    try assertStep(
      """
      private func f(_ k: Int) -> Int { defer { n += 1 }; if k > 0 { defer { n *= 3 }; n += 2; return n }; return 50 }
      func step() { if n == 0 { let r = f(1); n = n * 10 + r } }
      """, leaves: 72)
    try assertStep(
      """
      enum Failure: Error { case bad }
      private func f() throws { defer { n += 1 }; throw Failure.bad }
      func step() { if n == 0 { do { try f() } catch { n += 10 } } }
      """, leaves: 11)
    try assertStep(
      "func step() { if n == 0 { for i in 0..<2 { defer { n += 1 }; if i == 0 { continue }; n += 10 } } }",
      leaves: 12)
    try assertStep(
      "func step() { if n == 0 { for i in 0..<5 { defer { n += 1 }; if i == 2 { break } } } }",
      leaves: 3)
  }

  func testThrowingCallAfterDeferIsRefused() {
    XCTAssertThrowsError(
      try check(
        """
        enum Failure: Error { case bad }
        var n: Int = 0
        private func g() throws { n += 1; throw Failure.bad }
        private func f() throws { defer { n *= 10 }; try g() }
        func step() { do { try f() } catch { n = 0 } }
        """)
    ) { error in
      XCTAssertTrue(
        "\(error)".contains("a throwing call after 'defer' is not supported"), "\(error)")
    }
  }
}
