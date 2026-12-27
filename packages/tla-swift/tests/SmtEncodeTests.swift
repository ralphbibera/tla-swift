import XCTest
@testable import TLA

final class SmtEncodeTests: XCTestCase {
  private func num(_ value: String) -> Expr { Expr(.num(value, "")) }
  private func set(_ values: [String]) -> Expr { Expr(.setEnum(values.map(num))) }
  private func applyExpr(_ builtin: ObligationBuiltin, _ args: [Expr]) -> Expr {
    applyBuiltin(builtin, args, from: AT_NOWHERE)
  }

  func testEncodeSimpleSequent() throws {
    let fact = Hyp(
      kind: .fact(
        expression: applyExpr(.mem, [num("1"), set(["1", "2"])]),
        visibility: .visible, time: .now, useLocation: nil))
    let sequent = Sequent(
      context: [fact],
      active: applyExpr(.eq, [num("1"), num("1")]))
    let header = SmtHeader(
      version: "1.0", id: 3, location: "test.tla", logic: "AUFLIA")
    let encoded = try encodeSmt(
      sequent, SmtEncodingSession(), header, SmtEncoding(), false)
    XCTAssertEqual(
      encoded,
      """
      ;; TLA+ Proof Manager 1.0
      ;; Proof obligation #3
      ;; Generated from test.tla

      (set-logic AUFLIA)

      ;; Sorts


      ;; Hypotheses

      (assert (or (= 1 1) (= 1 2)))

      ;; Goal
      (assert (! (not (= 1 1)) :named |Goal|))

      (check-sat)
      (exit)

      """)
    let compact = try encodeSmt(
      sequent, SmtEncodingSession(), header, SmtEncoding(), true)
    XCTAssertEqual(
      compact,
      """
      (set-logic AUFLIA)
      (assert (or (= 1 1) (= 1 2)))
      (assert (! (not (= 1 1)) :named |Goal|))
      (check-sat)
      (exit)

      """)
  }

  func testHiddenFactStaysInContext() throws {
    let hidden = Hyp(
      kind: .fact(
        expression: applyExpr(.mem, [num("2"), set(["2", "3"])]),
        visibility: .hidden, time: .now, useLocation: nil))
    let visible = Hyp(
      kind: .fact(
        expression: applyExpr(.mem, [num("1"), set(["1", "2"])]),
        visibility: .visible, time: .now, useLocation: nil))
    let sequent = Sequent(
      context: [visible, hidden],
      active: applyExpr(.eq, [num("1"), num("1")]))
    let header = SmtHeader(
      version: "1.0", id: 4, location: "test.tla", logic: "AUFLIA")
    let encoded = try encodeSmt(
      sequent, SmtEncodingSession(), header,
      SmtEncoding(isArithmetic: true, rewriteLevel: 0, isSetExtensional: true, isTyped: true),
      false)
    XCTAssertTrue(encoded.contains("; hidden fact"))
  }
}
