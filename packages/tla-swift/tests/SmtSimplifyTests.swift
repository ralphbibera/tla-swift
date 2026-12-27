import XCTest
@testable import TLA

final class SmtSimplifyTests: XCTestCase {
  private func num(_ value: String) -> Expr { Expr(.num(value, "")) }
  private func applyExpr(_ builtin: ObligationBuiltin, _ args: [Expr]) -> Expr {
    applyBuiltin(builtin, args, from: AT_NOWHERE)
  }
  private func set(_ values: [String]) -> Expr {
    Expr(.setEnum(values.map(num)))
  }

  func testSetSimplification() {
    let notmem = Sequent(
      context: [],
      active: applyExpr(.notmem, [num("1"), set(["1", "2"])]))
    XCTAssertEqual(renderDoc(printSequent(simplifySets(notmem, 1))), "~1 \\in {1, 2}")
    XCTAssertEqual(
      renderDoc(printSequent(simplifySets(notmem, 2))),
      "~(\\/ 1 = 1\n  \\/ 1 = 2)")
    let subset = Sequent(
      context: [],
      active: applyExpr(.subseteq, [set(["1"]), set(["1", "2"])]))
    XCTAssertEqual(
      renderDoc(printSequent(simplifySets(subset, 1))),
      "\\A x : x \\in {1} => x \\in {1, 2}")
    XCTAssertEqual(
      renderDoc(printSequent(simplifySets(subset, 2))),
      "\\A x : x = 1 => (\\/ x = 1\n                 \\/ x = 2)")
    XCTAssertEqual(
      renderDoc(printSequent(simplifySets(notmem, 0))),
      renderDoc(printSequent(notmem)))
  }
}
