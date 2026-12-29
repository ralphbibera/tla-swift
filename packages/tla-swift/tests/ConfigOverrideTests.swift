import XCTest

@testable import TLA

final class ConfigOverrideTests: XCTestCase {
  private func runAssumption(_ body: String, _ config: String) throws -> CheckResult {
    let source = "---- MODULE Root ----\n\(body)\n===="
    let base = "---- MODULE Base ----\nK == 1\nGet == K\nF(a) == a\n===="
    var options = CheckOptions(
      source: .text(source),
      config: .text("CONSTANTS " + config))
    options.loadModule = { name in name == "Base" ? base : nil }
    return try checkSequentially(options, 0, Clock { 0 })
  }

  private func check(_ body: String, _ config: String) throws {
    let result = try runAssumption(body, config)
    XCTAssertEqual(
      result.status, .success, result.failure?.message ?? result.violation?.message ?? "")
  }

  func testTable() throws {
    try check(
      "CONSTANT F(_, _)\nASSUME F(1, {2, 3}) = 9",
      "F(1, {3, 2}) = 9 F(1, {2, 3}) = 5")
    try check("F(a) == a\nASSUME F(2) = 8", "F(1) = 7 F(2) = 8")
  }

  func testTableMiss() throws {
    let result = try runAssumption("CONSTANT F(_)\nASSUME F(9) = 2", "F(1) = 2")
    XCTAssertEqual(result.status, .assumptionViolation)
    XCTAssertEqual(
      result.violation?.message,
      "Attempted to apply operator:\n{ <1, 2>}\nto arguments (9), which is undefined.")
  }

  func testScopedOverrides() throws {
    try check(
      "I == INSTANCE Base\nAlt == 2\nASSUME I!Get = 2 /\\ I!K = 2 /\\ I!F(3) = 7",
      "K <- [Base] Alt F(3) = [Base] 7")
    try check("EXTENDS Base\nASSUME Get = 2", "K = [Base] 2")
    try check("EXTENDS Base\nASSUME Get = 4", "K = [Base] 2 K = 4")
    try check(
      "I(x) == INSTANCE Base\nAlt(y) == y\nASSUME I(1)!F(3) = 3",
      "F <- [Base] Alt")
  }

  func testErrors() {
    for (config, expected) in [
      (
        "F(1) = 2 F(1, 2) = 3",
        "The arity of the operator F is inconsistent in the configuration file."
      ),
      (
        "K <- [Missing] Alt",
        "In the configuration file, the module name Missing is not a module in the specification."
      ),
      (
        "K <- [Base] Unknown",
        "The configuration file substitutes for K with the undefined identifier Unknown."
      ),
      (
        "K <- [Base] F",
        "The configuration file substitutes for K with F of different number of arguments."
      ),
    ] {
      do {
        _ = try runAssumption("EXTENDS Base\nAlt == 2", config)
        XCTFail("expected TlaConfigError for \(config)")
      } catch let error as TlaConfigError {
        let actual: String
        do {
          actual = try error.message
        } catch {
          XCTFail("unexpected error reading message: \(error)")
          continue
        }
        XCTAssertEqual(actual, expected, config)
      } catch {
        XCTFail("expected TlaConfigError for \(config), got \(error)")
      }
    }
  }
}
