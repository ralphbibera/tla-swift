import XCTest

@testable import TLA

final class SmtTptpTests: XCTestCase {
  private func num(_ value: String) -> Expr { Expr(.num(integer: value, fraction: "")) }
  private func set(_ values: [String]) -> Expr { Expr(.setEnum(values.map(num))) }
  private func applyExpr(_ builtin: ProofBuiltin, _ args: [Expr]) -> Expr {
    applyBuiltin(builtin, args, ExprProps())
  }

  func testConvertScriptToTptp() throws {
    let fact = getFact(applyExpr(.mem, [num("1"), set(["1", "2"])]), .visible, .now, nil)
    let sequent = Sequent(
      context: [fact],
      active: applyExpr(.eq, [num("1"), num("1")]))
    let header = SmtHeader(
      version: "1.0", id: 3, location: "test.tla", logic: "AUFLIA")
    let script = try encodeSmt(
      sequent, EncodingSession(), header, SmtEncoding(), false)
    XCTAssertEqual(
      try convertToTptp(script),
      """
      fof(hypothesis_0, axiom, ((f0_1 = f0_1) | (f0_1 = f1_2))).
      fof(goal, conjecture, (f0_1 = f0_1)).

      """)
  }
}
