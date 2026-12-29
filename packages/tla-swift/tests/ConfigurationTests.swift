import XCTest

@testable import TLA

final class ConfigurationTests: XCTestCase {
  func testUnderscoredKeywordsAndDuplicates() throws {
    let parsed = try parseConfig(
      "INIT Init\nNEXT Next\n_PERIODIC P\n_RL_REWARD R\n_POSSIBLE Q\n")
    XCTAssertEqual(parsed.periodic, "P")
    XCTAssertEqual(parsed.rlReward, "R")
    XCTAssertEqual(parsed.possible, ["Q"])
    do {
      _ = try parseConfig("_PERIODIC P\n_PERIODIC Q\n")
      XCTFail("expected duplicate keyword error")
    } catch let error as TlaConfigError {
      XCTAssertTrue(try error.message.contains("The keyword _PERIODIC appeared twice."))
    }
    do {
      _ = try parseConfig("_PERIODIC\n")
      XCTFail("expected missing identifier error")
    } catch let error as TlaConfigError {
      XCTAssertTrue(
        try error.message.contains("The keyword _PERIODIC was not followed by an identifier."))
    }
  }

  func testStringsKeepQuotesForNamesAndRejectEscapes() throws {
    let parsed = try parseConfig("CONSTANT S = \"hello\"\n")
    guard case .string(let value)? = parsed.constants.first?.value else {
      return XCTFail("expected string constant")
    }
    XCTAssertEqual(value, "hello")
    let named = try parseConfig("INIT \"Init\"\n")
    XCTAssertEqual(named.`init`, "\"Init\"")
    do {
      _ = try parseConfig("CONSTANT S = \"a\\tb\"\n")
      XCTFail("expected escape error")
    } catch let error as TlaConfigError {
      XCTAssertTrue(try error.message.contains("escape sequences are not supported"))
    }
  }

  func testEmbeddedConfigExtractsNamedBlock() throws {
    let source = """
      ---- MODULE Sample ----
      EXTENDS Naturals
      VARIABLE x
      ====
      ---- CONFIG Sample ----
      INIT Init
      NEXT Next
      ====
      """
    let extracted = getEmbeddedConfig(source, "Sample")
    let parsed = try parseConfig(extracted)
    XCTAssertEqual(parsed.`init`, "Init")
    XCTAssertEqual(parsed.next, "Next")
    XCTAssertEqual(getEmbeddedConfig(source, "Other"), "\n")
  }

  func testRadixNumberIsAnUnexpectedParseFailure() throws {
    do {
      _ = try parseConfig("CONSTANT N = \\hFF\n")
      XCTFail("expected NumberFormatException")
    } catch let error as TlaConfigError {
      let message = try error.message
      XCTAssertTrue(message.contains("NumberFormatException"), message)
      XCTAssertTrue(message.contains("\\hFF"), message)
    }
  }
}
