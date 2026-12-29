import XCTest

@testable import TLA

final class SetOperationsTests: XCTestCase {
  private func run(_ body: String) -> (code: Int32, output: String) {
    var output = ""
    let source = """
      ---- MODULE SetOpsTest ----
      EXTENDS Integers, Naturals, Sequences, FiniteSets, TLC
      VARIABLE x
      Init == x = 0
      Next == UNCHANGED x
      \(body)
      ====
      """
    var printed = ""
    var options = CheckOptions(source: .text(source), config: .text("INIT Init\nNEXT Next"))
    options.loadModule = { $0 == "SetOpsTest" ? source : nil }
    options.onPrint = { printed += $0 + "\n" }
    let clock = Clock { 0 }
    do {
      let result = try checkSequentially(options, 0, clock)
      let code = Int32(result.failure?.exitCode ?? tlcExitCodes[result.status] ?? ExitStatus.error)
      let output = [result.failure?.message ?? result.violation?.message ?? "", printed].joined(
        separator: "\n")
      return (code, output)
    } catch {
      return (255, "\(error)\n\(printed)")
    }
  }

  func testMembershipInNonEnumerableUnionReportsError() {
    let result = run("ASSUME 1 \\in UNION Nat")
    XCTAssertNotEqual(result.code, 0)
    XCTAssertTrue(result.output.contains("UNION(Nat)"), result.output)
  }

  func testFinitenessOfNonEnumerableUnionReportsError() {
    let result = run("ASSUME IsFiniteSet(UNION Nat)")
    XCTAssertNotEqual(result.code, 0)
    XCTAssertTrue(result.output.contains("UNION(Nat)"), result.output)
  }

  func testLambdaMemberOfFunctionSet() {
    let result = run("ASSUME [i \\in {1, 2} |-> i] \\in [1..2 -> Nat]")
    XCTAssertEqual(result.code, 0, result.output)
  }

  func testSetFilterVisitsElementsInTLCNormalizedOrder() {
    let result = run("ASSUME {y \\in {3, 1, 2} : PrintT(y)} = {1, 2, 3}")
    XCTAssertEqual(result.code, 0, result.output)
    let visits = result.output.components(separatedBy: "\n").filter {
      $0 == "1" || $0 == "2" || $0 == "3"
    }
    XCTAssertEqual(visits, ["1", "2", "3"], result.output)
  }

  func testMixedSetSubsetRaisesComparisonError() {
    let result = run("ASSUME {1, \"a\"} \\subseteq {1}")
    XCTAssertNotEqual(result.code, 0)
    XCTAssertTrue(
      result.output.contains("Attempted to compare string \"a\" with non-string"), result.output)
  }

  func testUnionedMixedLiteralRaisesComparisonError() {
    let result = run("ASSUME 1 \\in UNION {1..2, Nat}")
    XCTAssertNotEqual(result.code, 0)
    XCTAssertTrue(
      result.output.contains("Attempted to compare overridden value Nat with non-overridden value"),
      result.output)
  }

  func testMixedSetMembershipErrorNormalizesPrintedSet() {
    let result = run("ASSUME {1, \"a\"} \\in Int")
    XCTAssertNotEqual(result.code, 0)
    XCTAssertTrue(
      result.output.contains("Attempted to compare string \"a\" with non-string"), result.output)
  }

  func testMixedSetEqualityErrorNormalizesPrintedSet() {
    let result = run("ASSUME Int = {1, \"a\"}")
    XCTAssertNotEqual(result.code, 0)
    XCTAssertTrue(
      result.output.contains("Attempted to compare string \"a\" with non-string"), result.output)
  }

  func testUnionReadsTheEnumeratedSideBeforeAnyIsTested() {
    let result = run("ASSUME \"q\" \\in Any \\cup {1}")
    XCTAssertNotEqual(result.code, 0)
    XCTAssertTrue(
      result.output.contains("Attempted to check equality of integer 1 with non-integer"),
      result.output)
  }
}
