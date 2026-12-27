import XCTest
@testable import TLA

final class ConfigValueTests: XCTestCase {
  func testNegativeConstantIsNotAValue() {
    XCTAssertThrowsError(try Config.parse("CONSTANT c = -1\nCONSTANT m = m")) {
      XCTAssertEqual(($0 as? ConfigError)?.code, Code.cfgExpectedSymbol)
      XCTAssertEqual(($0 as? ConfigError)?.parameters.first, "2")
    }
  }

  func testOversizedIntegerReportsTlcLimit() {
    XCTAssertThrowsError(try Config.parse("CONSTANT c = 2147483648")) {
      let error = $0 as? ConfigError
      XCTAssertEqual(error?.code, Code.integerTooBig)
      XCTAssertEqual(error?.parameters.first, "2147483648")
    }
  }

  func testMixedSetErrorIsUnexpectedException() {
    XCTAssertThrowsError(try Config.parse("CONSTANT c = {1, \"a\"}")) {
      let error = $0 as? ConfigError
      XCTAssertEqual(error?.code, Code.general)
      XCTAssertTrue(error?.parameters.first?.contains("java.lang.RuntimeException") == true)
    }
  }

  func testLexicalErrorDoesNotHideEarlierSyntaxError() {
    XCTAssertThrowsError(try Config.parse("I6IT Init\n\u{FFFD}")) {
      let error = $0 as? ConfigError
      XCTAssertEqual(error?.code, Code.cfgExpectedSymbol)
      XCTAssertEqual(error?.parameters.first, "1")
    }
  }

  func testLexicalErrorAfterValidTokensReports5007() {
    XCTAssertThrowsError(try Config.parse("INIT Init\n\u{FFFD}")) {
      let error = $0 as? ConfigError
      XCTAssertEqual(error?.code, Code.cfgLexicalError)
      XCTAssertTrue(error?.parameters.first?.contains("\\ufffd") == true)
      XCTAssertTrue(error?.parameters.first?.contains("(65533)") == true)
    }
  }

  func testLoneCarriageReturnCountsAsLineBreakInConfig() {
    XCTAssertThrowsError(try Config.parse("INIT Init\rBAD")) {
      let error = $0 as? ConfigError
      XCTAssertEqual(error?.code, Code.cfgExpectedSymbol)
      XCTAssertEqual(error?.parameters.first, "2")
    }
  }

  func testMissingConfigIdentifierUsesHashtableOrder() throws {
    let loader = ModuleLoader { name in
      "---- MODULE \(name) ----\nVARIABLE x\nInit == x = 0\nNext == x' = x\n====\n"
    }
    let config = try Config.parse(
      """
      CONSTANT CarsRight <- a
      CONSTANT CarsLeft <- b
      CONSTANT Bridge <- c
      CONSTANT Positions <- d
      """)
    XCTAssertThrowsError(try Specification(module: loader.load("Root"), config: config)) {
      let error = $0 as? ConfigError
      XCTAssertEqual(error?.code, Code.configIdDoesNotAppearInSpec)
      XCTAssertEqual(error?.parameters.first, "Positions")
    }
  }

  func testStringSubstitutionKeepsQuotes() throws {
    let config = try Config.parse("CONSTANT c <- \"a\"")
    XCTAssertEqual(config.overrides.first?.target, "\"a\"")
  }

  func testBooleanSubstitutionResolvesToValue() throws {
    let loader = ModuleLoader { name in
      "---- MODULE \(name) ----\nCONSTANT c\nASSUME c\n====\n"
    }
    let specification = try Specification(
      module: loader.load("Root"), config: Config.parse("CONSTANT c <- TRUE"))
    let assumption = try XCTUnwrap(specification.module.assumptions.first)
    XCTAssertEqual(try specification.evaluator.evaluate(assumption.expression).description, "TRUE")
  }
}
