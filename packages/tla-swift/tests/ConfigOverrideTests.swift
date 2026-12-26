import XCTest
@testable import TLA

final class ConfigOverrideTests: XCTestCase {
  private func specification(_ body: String, _ config: String) throws -> Specification {
    let loader = ModuleLoader { name in
      let declarations = name == "Root" ? body : "K == 1\nGet == K\nF(a) == a"
      return "---- MODULE \(name) ----\n\(declarations)\n===="
    }
    return try Specification(module: loader.load("Root"), config: Config.parse("CONSTANTS " + config))
  }

  private func check(_ body: String, _ config: String) throws {
    let spec = try specification(body, config)
    for assumption in spec.module.assumptions {
      XCTAssertEqual(try spec.evaluator.evaluate(assumption.expression).description, "TRUE")
    }
  }

  func testTable() throws {
    try check(
      "CONSTANT F(_, _)\nASSUME F(1, {2, 3}) = 9",
      "F(1, {3, 2}) = 9 F(1, {2, 3}) = 5")
    try check("F(a) == a\nASSUME F(2) = 8", "F(1) = 7 F(2) = 8")
  }

  func testTableMiss() throws {
    let spec = try specification("CONSTANT F(_)\nASSUME F(9) = 2", "F(1) = 2")
    XCTAssertThrowsError(try spec.evaluator.evaluate(spec.module.assumptions[0].expression)) {
      XCTAssertEqual(
        ($0 as? EvaluationError)?.message,
        "Attempted to apply operator:\n{ <1, 2>}\nto arguments (9), which is undefined.")
    }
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
    for (config, code) in [
      ("F(1) = 2 F(1, 2) = 3", Code.configOpArityInconsistent),
      ("K <- [Missing] Alt", Code.noModules),
      ("K <- [Base] Unknown", Code.configWrongSubstitution),
      ("K <- [Base] F", Code.configWrongSubstitutionNumberOfArgs),
    ] {
      XCTAssertThrowsError(try specification("EXTENDS Base\nAlt == 2", config)) {
        XCTAssertEqual(($0 as? ConfigError)?.code, code, "\(config): \($0)")
      }
    }
  }
}
