import XCTest

@testable import TLA

final class ConfigValueTests: XCTestCase {
  private func assertConfigError(_ body: () throws -> Void, _ check: (String) -> Void) throws {
    do {
      try body()
      XCTFail("expected TlaConfigError")
    } catch let error as TlaConfigError {
      check(try error.message)
    }
  }

  func testNegativeConstantIsNotAValue() throws {
    try assertConfigError({ _ = try parseConfig("CONSTANT c = -1\nCONSTANT m = m") }) { message in
      XCTAssertTrue(message.contains("at line 2"), message)
      XCTAssertTrue(message.contains("It was expecting"), message)
    }
  }

  func testOversizedIntegerReportsTlcLimit() throws {
    try assertConfigError({ _ = try parseConfig("CONSTANT c = 2147483648") }) { message in
      XCTAssertEqual(message, "TLC can't handle a number this big.\n2147483648")
    }
  }

  func testMixedSetErrorIsUnexpectedException() throws {
    let source = "---- MODULE Root ----\nCONSTANT c\nASSUME c = c\n====\n"
    let options = CheckOptions(source: .text(source), config: .text("CONSTANT c = {1, \"a\"}"))
    do {
      _ = try checkSequentially(options, 0, Clock { 0 })
      XCTFail("expected error")
    } catch let error as TlaError {
      let message = try error.message
      XCTAssertTrue(message.contains("java.lang.RuntimeException"), message)
    }
  }

  func testLexicalErrorDoesNotHideEarlierSyntaxError() throws {
    try assertConfigError({ _ = try parseConfig("I6IT Init\n\u{FFFD}") }) { message in
      XCTAssertTrue(message.contains("at line 1"), message)
      XCTAssertTrue(message.contains("It was expecting"), message)
    }
  }

  func testLexicalErrorAfterValidTokensReports5007() throws {
    try assertConfigError({ _ = try parseConfig("INIT Init\n\u{FFFD}") }) { message in
      XCTAssertTrue(message.contains("TLC found an error in the configuration file:\n"), message)
      XCTAssertTrue(message.contains("\\ufffd"), message)
      XCTAssertTrue(message.contains("(65533)"), message)
    }
  }

  func testLoneCarriageReturnCountsAsLineBreakInConfig() throws {
    try assertConfigError({ _ = try parseConfig("INIT Init\rBAD") }) { message in
      XCTAssertTrue(message.contains("at line 2"), message)
      XCTAssertTrue(message.contains("It was expecting"), message)
    }
  }

  func testMissingConfigIdentifierUsesHashtableOrder() throws {
    let source = "---- MODULE Root ----\nVARIABLE x\nInit == x = 0\nNext == x' = x\n====\n"
    let config = try parseConfig(
      """
      CONSTANT CarsRight <- a
      CONSTANT CarsLeft <- b
      CONSTANT Bridge <- c
      CONSTANT Positions <- d
      """)
    let options = CheckOptions(source: .text(source), config: .model(config))
    try assertConfigError({ _ = try checkSequentially(options, 0, Clock { 0 }) }) { message in
      XCTAssertEqual(
        message,
        "In the configuration file, the identifier Positions does not appear in the specification.")
    }
  }

  func testStringSubstitutionKeepsQuotes() throws {
    let config = try parseConfig("CONSTANT c <- \"a\"")
    XCTAssertEqual(config.substitutions.first?.target, "\"a\"")
  }

  func testBooleanSubstitutionResolvesToValue() throws {
    let source = "---- MODULE Root ----\nCONSTANT c\nASSUME c\n====\n"
    let options = CheckOptions(source: .text(source), config: .text("CONSTANT c <- TRUE"))
    let result = try checkSequentially(options, 0, Clock { 0 })
    XCTAssertEqual(result.status, .success, result.failure?.message ?? "")
  }
}
