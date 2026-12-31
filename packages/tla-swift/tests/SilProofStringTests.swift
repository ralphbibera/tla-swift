import XCTest

@testable import TLA

final class SilProofStringTests: XCTestCase {
  private func program(_ function: String, _ rule: String) -> String {
    """
    private(set) var name = "a"
    private(set) var count = 0
    \(function)
    /// @always
    func ok() -> Bool { \(rule) }
    """
  }

  func testStrings() async throws {
    try requireSolver()
    for (function, rule) in [
      ("func set(_ t: String) { if t != \"bad\" { name = t } }", "name != \"bad\""),
      ("func join(_ t: String) { if t + \"\" != t { count = 1 } }", "count == 0"),
      ("func order(_ a: String, _ b: String) { if a < b && b < a { count = 1 } }", "count == 0"),
    ] {
      let isProved = try await isTestProved(program(function, rule))
      XCTAssertTrue(isProved, function)
    }
    for (function, rule) in [
      ("func set(_ t: String) { if t != \"Bad\" { name = t } }", "name != \"bad\""),
      ("func join(_ t: String) { name = name + t }", "name != \"bad\""),
      ("func join() { name = \"b\" + \"ad\" }", "name != \"bad\""),
      ("func order(_ a: String) { if a < \"b\" && \"a\" < a { count = 1 } }", "count == 0"),
    ] {
      let isProved = try await isTestProved(program(function, rule))
      XCTAssertFalse(isProved, function)
    }
  }

  /// Swift calls these two spellings of é equal.
  func testTextOutsideAsciiIsRefused() {
    let source = program(
      "func set() { if \"\\u{e9}\" == \"e\\u{301}\" { count = 1 } }", "count == 0")
    XCTAssertThrowsError(try makeTestProof(source))
  }
}
