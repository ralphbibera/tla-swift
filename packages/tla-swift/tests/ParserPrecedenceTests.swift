import XCTest
@testable import TLA

final class ParserPrecedenceTests: XCTestCase {
  private func parseBody(_ expression: String) throws -> TLA.Expression {
    let source = "---- MODULE Probe ----\nV == \(expression)\n====\n"
    do {
      let modules = try parseModules(source)
      guard let definition = modules[0].definitions.first else {
        throw SyntaxError(message: "Expected expression", line: 1, column: 1)
      }
      return buildSyntaxExpression(definition.body, modules[0].name)
    } catch let error as SyntaxParseError {
      throw SyntaxError(
        message: error.message, line: error.line, column: error.column,
        stackTrace: error.stackTrace)
    }
  }

  private func assertConflict(_ expression: String, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertThrowsError(try parseBody(expression), file: file, line: line) { error in
      XCTAssertTrue(
        "\(error)".contains("Precedence conflict"), "Unexpected error: \(error)", file: file, line: line)
    }
  }

  func testUnaryMinusAsApplicationArgumentParses() throws {
    let body = try parseBody("F(-1, -x)")
    XCTAssertEqual(body.operation, .name)
    let arguments = body.parts[0].arguments
    XCTAssertEqual(arguments.count, 2)
    XCTAssertEqual(arguments[0].parts[0].name, "-.")
    XCTAssertEqual(arguments[0].parts[0].arguments[0].operation, .numeral)
    XCTAssertEqual(arguments[1].parts[0].name, "-.")
    XCTAssertEqual(arguments[1].parts[0].arguments[0].parts[0].name, "x")
  }

  func testMixedSamePrecedenceOperatorsConflict() {
    assertConflict("x + y ++ z")
    assertConflict("x \\cup y \\cap z")
  }

  func testNegationAfterTighterInfixConflicts() {
    assertConflict("x * -1")
    assertConflict("x ^ -1")
  }

  func testPrecedenceConflictInsideCallRecordsSanyStack() {
    XCTAssertThrowsError(try parseBody("PrintT(1 & 2 && 3)")) { error in
      guard let syntaxError = error as? SyntaxError else { return XCTFail("Expected SyntaxError") }
      XCTAssertEqual(syntaxError.stackTrace.count, 5)
      XCTAssertTrue(syntaxError.stackTrace[3].hasPrefix("Optional Arguments starting at line "))
      XCTAssertTrue(syntaxError.stackTrace[4].hasPrefix("Primitive expression starting at line "))
    }
  }

  func testNonfixOperatorApplicationParses() throws {
    let body = try parseBody("\\cap({1}, {1})")
    XCTAssertEqual(body.operation, .intersection)
    XCTAssertEqual(body.arguments.count, 2)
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
