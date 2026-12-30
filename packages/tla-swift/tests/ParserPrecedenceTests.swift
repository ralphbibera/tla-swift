import XCTest

import class TLA.Expression

@testable import TLA

final class ParserPrecedenceTests: XCTestCase {
  private func parseBody(_ expression: String) throws -> Expression {
    let source = "---- MODULE Probe ----\nV == \(expression)\n====\n"
    let module = try parse(source, .sany)
    guard let definition = module.definitions.first else {
      throw TlaSyntaxError("Expected expression")
    }
    return definition.body
  }

  private func assertConflict(
    _ expression: String, file: StaticString = #filePath, line: UInt = #line
  ) {
    XCTAssertThrowsError(try parseBody(expression), file: file, line: line) { error in
      let message = (error as? TlaError).flatMap { try? $0.message } ?? "\(error)"
      XCTAssertTrue(
        message.contains("Precedence conflict"), "Unexpected error: \(message)", file: file,
        line: line)
    }
  }

  func testUnaryMinusAsApplicationArgumentParses() throws {
    let body = try parseBody("F(-1, -x)")
    XCTAssertEqual(body.kind, .apply)
    XCTAssertEqual(body.operatorName, "F")
    XCTAssertEqual(body.args.count, 2)
    XCTAssertEqual(body.args[0].kind, .apply)
    XCTAssertEqual(body.args[0].operatorName, "-.")
    XCTAssertEqual(body.args[0].args[0].kind, .number)
    XCTAssertEqual(body.args[1].kind, .apply)
    XCTAssertEqual(body.args[1].operatorName, "-.")
    XCTAssertEqual(body.args[1].args[0].name, "x")
  }

  func testMixedSamePrecedenceOperatorsConflict() {
    assertConflict("x + y ++ z")
    assertConflict("x \\cup y \\cap z")
  }

  func testNegationAfterTighterInfixConflicts() {
    assertConflict("x * -1")
    assertConflict("x ^ -1")
  }

  func testPrecedenceConflictInsideCallRecordsSanyStack() throws {
    let source = "---- MODULE Probe ----\nV == PrintT(1 & 2 && 3)\n====\n"
    let report = try XCTUnwrap(getSanyParseError(source))
    let stackLines = report.split(separator: "\n").map(String.init).filter {
      $0.contains(" starting at line ")
    }
    XCTAssertEqual(stackLines.count, 5, report)
    XCTAssertTrue(stackLines[3].hasPrefix("Optional Arguments starting at line "), report)
    XCTAssertTrue(stackLines[4].hasPrefix("Primitive expression starting at line "), report)
  }

  func testNonfixOperatorApplicationParses() throws {
    let body = try parseBody("\\cap({1}, {1})")
    XCTAssertEqual(body.kind, .apply)
    XCTAssertEqual(body.operatorName, "\\cap")
    XCTAssertEqual(body.args.count, 2)
  }

  func testMinusDotIsNotAnExpressionPrefix() {
    XCTAssertThrowsError(try parseBody("-. x"))
    XCTAssertNoThrow(try parseBody("-.(x)"))
  }

  func testUnicodeSynonymsAndIdentifiersParse() throws {
    XCTAssertNoThrow(try parseBody("⟨1, 2⟩[2] = 2"))
    XCTAssertNoThrow(try parseBody("ℕ = 1"))
    XCTAssertNoThrow(try parseBody("TRUE ∧ ¬FALSE"))
  }

  func testKeywordAndUnderscoreFieldNamesParse() throws {
    XCTAssertNoThrow(try parseBody("[SF_ |-> 3].SF_ = 3"))
    XCTAssertNoThrow(try parseBody("[_ |-> 3]._ = 3"))
    XCTAssertNoThrow(try parseBody("[DOMAIN |-> 3].DOMAIN = 3"))
  }
}
