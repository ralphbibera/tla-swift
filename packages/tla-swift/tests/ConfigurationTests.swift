import XCTest
@testable import TLA

final class ConfigurationTests: XCTestCase {
  func testUnderscoredKeywordsAndDuplicates() throws {
    let parsed = try Config.parse(
      "INIT Init\nNEXT Next\n_PERIODIC P\n_RL_REWARD R\n_POSSIBLE Q\n")
    XCTAssertEqual(parsed["_PERIODIC"], "P")
    XCTAssertEqual(parsed["_RL_REWARD"], "R")
    XCTAssertEqual(parsed.names["POSSIBLE"], ["Q"])
    XCTAssertThrowsError(try Config.parse("_PERIODIC P\n_PERIODIC Q\n")) { error in
      XCTAssertEqual((error as? ConfigError)?.code, Code.cfgTwiceKeyword)
    }
    XCTAssertThrowsError(try Config.parse("_PERIODIC\n")) { error in
      XCTAssertEqual((error as? ConfigError)?.code, Code.cfgMissingId)
    }
  }

  func testStringsKeepQuotesForNamesAndRejectEscapes() throws {
    let parsed = try Config.parse("CONSTANT S = \"hello\"\n")
    XCTAssertEqual(parsed.constants.first?.value.description, "\"hello\"")
    let named = try Config.parse("INIT \"Init\"\n")
    XCTAssertEqual(named["INIT"], "\"Init\"")
    XCTAssertThrowsError(try Config.parse("CONSTANT S = \"a\\tb\"\n")) { error in
      XCTAssertEqual((error as? ConfigError)?.code, Code.cfgLexicalError)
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
    let extracted = EmbeddedConfig.extract(source: source, name: "Sample")
    let parsed = try Config.parse(extracted)
    XCTAssertEqual(parsed["INIT"], "Init")
    XCTAssertEqual(parsed["NEXT"], "Next")
    XCTAssertEqual(EmbeddedConfig.extract(source: source, name: "Other"), "")
  }

  func testRadixNumberIsAnUnexpectedParseFailure() {
    XCTAssertThrowsError(try Config.parse("CONSTANT N = \\hFF\n")) { error in
      let message = (error as? ConfigError)?.parameters.first ?? ""
      XCTAssertTrue(message.contains("NumberFormatException"))
      XCTAssertTrue(message.contains("\\hFF"))
    }
  }
}
