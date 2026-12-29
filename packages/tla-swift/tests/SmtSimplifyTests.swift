import XCTest

@testable import TLA

final class SmtSimplifyTests: XCTestCase {
  private func num(_ value: String) -> Expr { Expr(.num(integer: value, fraction: "")) }
  private func applyExpr(_ builtin: ProofBuiltin, _ args: [Expr]) -> Expr {
    applyBuiltin(builtin, args, ExprProps())
  }
  private func set(_ values: [String]) -> Expr {
    Expr(.setEnum(values.map(num)))
  }

  func testSetSimplification() throws {
    let notmem = Sequent(
      context: [],
      active: applyExpr(.notmem, [num("1"), set(["1", "2"])]))
    XCTAssertEqual(renderDoc(try printSequent(try simplifySets(notmem, 1))), "~1 \\in {1, 2}")
    XCTAssertEqual(
      renderDoc(try printSequent(try simplifySets(notmem, 2))),
      "~(\\/ 1 = 1\n  \\/ 1 = 2)")
    let subset = Sequent(
      context: [],
      active: applyExpr(.subseteq, [set(["1"]), set(["1", "2"])]))
    XCTAssertEqual(
      renderDoc(try printSequent(try simplifySets(subset, 1))),
      "\\A x : x \\in {1} => x \\in {1, 2}")
    XCTAssertEqual(
      renderDoc(try printSequent(try simplifySets(subset, 2))),
      "\\A x : x = 1 => (\\/ x = 1\n                 \\/ x = 2)")
    XCTAssertEqual(
      renderDoc(try printSequent(try simplifySets(notmem, 0))),
      renderDoc(try printSequent(notmem)))
  }
}
