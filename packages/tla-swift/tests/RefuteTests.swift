import XCTest

@testable import TLA

/// Z3 is asked first for values that make a theorem false. It must never call a true one false.
final class RefuteTests: XCTestCase {
  private func check(_ theorems: [String]) async throws -> [String] {
    let source =
      "---- MODULE Refute ----\nEXTENDS Integers, TLAPS\n"
      + theorems.map { "THEOREM \($0)\n  BY Z3\n" }.joined() + "====\n"
    var options = ProveOptions(source: source)
    options.workers = 2
    options.cache = .disabled
    options.isTyped = true
    let result = try await prove(options).obligations.filter { $0.status != .trivial }
    return result.map { $0.reason ?? $0.status.rawValue }
  }

  func testTrueTheoremsAreProved() async throws {
    try requireSolver()
    let theorems = [
      #"\A a \in Int : a + 1 > a"#,
      #"\A a, b \in Int : (a < b /\ b < a + 2) => b = a + 1"#,
      #"\A a \in Int : (a \div 2) * 2 <= a /\ a % 2 < 2 /\ a % 2 >= 0"#,
      #"\A a \in {"p", "q"} : a = "p" \/ a = "q""#,
      #"\A a \in STRING, b \in {"p"} : (a = b) => (a = "p")"#,
      #"\A a \in BOOLEAN, b \in BOOLEAN : (a <=> b) \/ (a <=> ~b)"#,
      #"\A a \in Int : (\A x : (x = a + 1) => x > a) /\ (\A b \in Int : (b = a) => ~(b < a))"#,
    ]
    let found = try await check(theorems)
    XCTAssertEqual(found, theorems.map { _ in "proved" })
  }

  func testFalseTheoremsAreRefuted() async throws {
    try requireSolver()
    let theorems = [
      #"\A a \in Int : a + 1 > 0"#,
      #"\A a \in {"p", "q"} : a = "p""#,
      #"\A a \in STRING : a = "p" \/ a = "q""#,
      #"\A a \in Int : (a > 0 => a > 0) /\ (\A b \in Int : b > a => b > a + 1)"#,
      #"\A a \in Int : a % 3 < 2"#,
    ]
    let found = try await check(theorems)
    XCTAssertEqual(found, theorems.map { _ in "z3 answered sat" })
  }

  /// The plain question says less than the theorem here, so it isn't asked.
  func testOtherTheoremsAreLeftToTheProof() async throws {
    try requireSolver()
    let facts = """
      ASSUME NEW a \\in Int, a > 3 PROVE a > 2
      """
    let found = try await check([
      facts, #"\A s \in SUBSET Int : s \subseteq Int"#, #"\A a \in Int : a \in Int"#,
    ])
    XCTAssertEqual(found, ["proved", "proved", "proved"])
    let mixed = try await check([#"\A a \in Int : a # "p""#, #"\A a \in Int : a \div (0 - 2) = 0"#])
    XCTAssertFalse(mixed.contains("z3 answered sat"), "\(mixed)")
  }
}
