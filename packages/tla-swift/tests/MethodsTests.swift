import XCTest

@testable import TLA

final class MethodsTests: XCTestCase {
  func testParseOcamlFloat() {
    XCTAssertEqual(parseOcamlFloat("1_000"), 1000)
    XCTAssertEqual(parseOcamlFloat("0x1.8p1"), 3)
    XCTAssertEqual(parseOcamlFloat("-inf"), -.infinity)
    XCTAssertTrue(parseOcamlFloat("nan")?.isNaN == true)
    XCTAssertNil(parseOcamlFloat("bad"))
  }

  func testParseOcamlInt() {
    XCTAssertEqual(parseOcamlInt("0xff"), 255)
    XCTAssertEqual(parseOcamlInt("077"), 77)
    XCTAssertEqual(parseOcamlInt("0o10"), 8)
    XCTAssertEqual(parseOcamlInt("0b101"), 5)
    XCTAssertEqual(parseOcamlInt("0u42"), 42)
    XCTAssertEqual(parseOcamlInt("-42"), -42)
    XCTAssertNil(parseOcamlInt("4611686018427387904"))
    XCTAssertEqual(parseOcamlInt("4611686018427387903"), 4_611_686_018_427_387_903)
  }

  func testDefaultMethodsAndBudgets() throws {
    let methods = try parseDefaultMethods("zenon:2,auto:5")
    XCTAssertEqual(methods.map(\.prover), ["zenon", "isabelle"])
    XCTAssertEqual(methods[0].timeLimitMs, 2000)
    XCTAssertEqual(methods[1].tactic, "auto")
    XCTAssertEqual(methods[1].timeLimitMs, 5000)
    XCTAssertEqual(getBudget(Method(prover: "z3", timeLimitMs: 1000, rlimit: 7)), 7)
    XCTAssertThrowsError(try parseDefaultMethods("unknown"))
  }

  func testBackendLimitMethod() throws {
    let exact = try getBackendMethod(
      BackendLimit(name: "zenon", timeLimitMs: 2500))
    XCTAssertEqual(exact.timeLimitMs, 2500)
    XCTAssertEqual(exact.isLimitExact, true)
    XCTAssertThrowsError(try getBackendMethod(BackendLimit(name: "zenon", timeLimitMs: 0)))
  }
}
