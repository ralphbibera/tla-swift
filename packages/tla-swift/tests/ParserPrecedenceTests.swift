import XCTest
@testable import TLA

final class ParserPrecedenceTests: XCTestCase {
  private func parseBody(_ expression: String) throws -> TLA.Expression {
    let source = "---- MODULE Probe ----\nV == \(expression)\n====\n"
    let module = syntaxLowerModule(try parseModule(source))
    let definition = module.units.compactMap { unit -> DefinitionSyntax? in
      if case .definition(let definition) = unit { return definition }
      return nil
    }.first!
    guard case .expression(let body) = definition.body else {
      throw SyntaxParseError("Expected expression")
    }
    return body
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

  func testPrecedenceConflictInsideCallIsReported() {
    XCTAssertThrowsError(try parseBody("PrintT(1 & 2 && 3)")) { error in
      guard let parseError = error as? SyntaxParseError else {
        return XCTFail("Expected SyntaxParseError")
      }
      XCTAssertTrue(parseError.message.contains("Precedence conflict between & and &&"))
      XCTAssertEqual(parseError.line, 2)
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
