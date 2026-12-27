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
}
