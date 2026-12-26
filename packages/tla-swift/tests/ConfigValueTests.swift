import XCTest
@testable import TLA

final class ConfigValueTests: XCTestCase {
  func testNegativeConstantIsNotAValue() {
    XCTAssertThrowsError(try Config.parse("CONSTANT c = -1\nCONSTANT m = m")) {
      XCTAssertEqual(($0 as? ConfigError)?.code, Code.cfgExpectedSymbol)
      XCTAssertEqual(($0 as? ConfigError)?.parameters.first, "2")
    }
  }

  func testOversizedIntegerIsUnexpectedException() {
    XCTAssertThrowsError(try Config.parse("CONSTANT c = 2147483648")) {
      let error = $0 as? ConfigError
      XCTAssertEqual(error?.code, Code.general)
      XCTAssertTrue(error?.parameters.first?.contains("java.lang.NumberFormatException") == true)
    }
  }

  func testMixedSetErrorIsUnexpectedException() {
    XCTAssertThrowsError(try Config.parse("CONSTANT c = {1, \"a\"}")) {
      let error = $0 as? ConfigError
      XCTAssertEqual(error?.code, Code.general)
      XCTAssertTrue(error?.parameters.first?.contains("java.lang.RuntimeException") == true)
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
