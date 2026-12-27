import XCTest
@testable import TLA

final class SanyParseErrorTests: XCTestCase {
  func testValidModuleHasNoParseError() {
    let source = """
      ---- MODULE M ----
      VARIABLE x
      Init == x = 0
      ====
      """
    XCTAssertNil(getSanyParseError(source))
  }

  func testKeywordRecordFieldDoesNotEndDefinition() {
    let source = """
      ---- MODULE M ----
      Op == [THEOREM |-> 3].THEOREM
      Next == 1
      ====
      """
    XCTAssertNil(getSanyParseError(source))
  }

  func testMissingEqualsReportsSanyMessage() {
    let source = """
      ---- MODULE M ----
      VARIABLE x
      Init == x 0
      ====
      """
    let message = getSanyParseError(source)
    XCTAssertNotNil(message)
    XCTAssertTrue(message?.contains("***Parse Error***") == true, message ?? "")
    XCTAssertTrue(message?.contains("Was expecting") == true, message ?? "")
  }

  func testSetEnumerationsWithInAreAccepted() {
    for set in ["{a, e \\in S}", "{<<1, 2>> \\in S}"] {
      let source = """
        ---- MODULE M ----
        CONSTANTS a, e, S
        X == \(set)
        ====
        """
      XCTAssertNil(getSanyParseError(source), set)
    }
  }

  func testFunctionDefinitionsWithLetBoundsAreAccepted() {
    let sources = [
      "---- MODULE M ----\nf[v \\in LET N == 1 IN {N}] == v\n====\n",
      "---- MODULE M ----\nD == LET f[v \\in {LET N == 1 IN N}] == v IN f[1]\n====\n",
    ]
    for source in sources {
      XCTAssertNil(getSanyParseError(source), source)
    }
  }

  func testKeywordFieldSelectorsAreAccepted() {
    let source = """
      ---- MODULE M ----
      r == [a |-> 1]
      F == r.THEOREM
      G == [r EXCEPT !.AXIOM = 1]
      H == r.DOMAIN
      I == 1
      ====
      """
    XCTAssertNil(getSanyParseError(source))
  }

  func testDecimalLexicalErrorIsReported() {
    let message = getSanyParseError("---- MODULE M ----\nA == \\b1.1\n====\n")
    XCTAssertTrue(message?.hasPrefix("***Parse Error***\nExpected decimal digits") == true)
  }
}
