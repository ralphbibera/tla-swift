import Foundation
import XCTest

@testable import TLA

/// The checker tests a `@loopInvariant` at the start of each turn, and also when the loop ends.
final class SilLoopInvariantTests: XCTestCase {
  private func check(_ text: String) throws -> CheckResult {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).swift")
    try text.write(to: file, atomically: true, encoding: .utf8)
    defer { do { try FileManager.default.removeItem(at: file) } catch { XCTFail("\(error)") } }
    let model = try compileSil([file.path], calls: 3, isDeadlockChecked: false)
    var options = CheckOptions(source: .text(model.module), config: .text(model.config))
    options.allowsWideIntegers = true
    options.loadModule = { $0 == silLibraryModuleName ? silLibraryModule : nil }
    return try checkSilSearch(options, check: parallelCheck, bounded: { _ in })
  }

  private func program(_ loop: String, _ invariant: String, more: String = "") -> String {
    """
    private(set) var total = 0
    /// @range(0...3)
    func run(_ count: Int) \(loop)
    /// @loopInvariant run
    func turn\(invariant)
    /// @constraint
    func isSmall() -> Bool { total < 7 }
    /// @always
    func isNumber() -> Bool { total > -99 }
    \(more)
    """
  }

  func testInvariantsThatHold() throws {
    for (loop, invariant) in [
      ("{ for i in 0..<count { total += i } }", "(i: Int) -> Bool { total >= 0 && i >= 0 }"),
      ("{ for i in 0...count { total += i } }", "(i: Int) -> Bool { i <= 4 }"),
      ("{ var i = 0; while i < count { i += 1 }; total = i }", "(i: Int) -> Bool { i <= 3 }"),
    ] {
      XCTAssertEqual(try check(program(loop, invariant)).status, .success, loop)
    }
  }

  func testInvariantsThatFail() throws {
    let range = "{ for i in 0..<count { total += i } }"
    for (loop, invariant, more) in [
      ("{ for _ in 0..<count { total -= 1 } }", "() -> Bool { total >= 0 }", ""),
      // Only the end of the last turn breaks these.
      (range, "(i: Int) -> Bool { i < 3 }", ""),
      ("{ var i = 0; while i < count { i += 1 }; total = i }", "(i: Int) -> Bool { i < 3 }", ""),
      (
        "{ var i = 0; repeat { i += 1 } while i < count; total = i }",
        "(i: Int) -> Bool { i < 2 }", ""
      ),
      (range, "(i: Int) -> Bool { i < 2 }", "/// @skipsCrashes\nfunc touch() {}"),
      (
        "async { var i = 0; while i < count { await pause(); i += 1 }; total = i }",
        "(i: Int) -> Bool { i < 2 }", "func pause() async {}"
      ),
      (
        "{ total = max(sum(count), 0) }", "Again() -> Bool { true }",
        """
        private func sum(_ n: Int) -> Int { var s = 0; var i = 0; while i < n { s += i; i += 1 }; return s }
        /// @loopInvariant sum
        func isLow(s: Int) -> Bool { s < 0 }
        """
      ),
    ] {
      var source = program(loop, invariant, more: more)
      if invariant.hasPrefix("Again") {
        source = source.replacingOccurrences(of: "/// @loopInvariant run\n", with: "")
      }
      let result = try check(source)
      XCTAssertEqual(
        result.failure?.message.contains("is false at the start of a turn"), true, loop)
    }
  }

  func testInvariantThatNamesNothingIsRefused() {
    XCTAssertThrowsError(
      try check(program("{ for i in 0..<count { total += i } }", "(k: Int) -> Bool { k > 0 }")))
  }

  /// The check drops what a condition writes, so it could hold only because of its own write.
  func testInvariantThatChangesStateIsRefused() {
    let loop = "{ for i in 0..<count { total += i } }"
    for invariant in [
      "() -> Bool { total = 1; return total == 1 }", "() -> Bool { reset(); return total == 0 }",
    ] {
      XCTAssertThrowsError(
        try check(program(loop, invariant, more: "private func reset() { total = 0 }")), invariant
      ) { XCTAssertTrue("\($0)".contains("may only read the state"), "\($0)") }
    }
  }
}
