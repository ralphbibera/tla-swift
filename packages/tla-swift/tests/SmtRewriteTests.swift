import XCTest

@testable import TLA

final class SmtRewriteTests: XCTestCase {
  private func num(_ value: String) -> Expr { Expr(.num(integer: value, fraction: "")) }
  private func ix(_ index: Int) -> Expr { Expr(.ix(index)) }
  private func internalExpr(_ builtin: ProofBuiltin) -> Expr { Expr(.internal(builtin)) }
  private func applyExpr(_ builtin: ProofBuiltin, _ args: [Expr]) -> Expr {
    applyBuiltin(builtin, args, ExprProps())
  }
  private func bound(_ name: String, _ domain: BoundDomain = .noDomain) -> ProofBound {
    ProofBound(name: name, level: .constant, domain: domain, location: nil)
  }
  private func mode() -> SmtMode {
    SmtMode(isOmitted: false, polarity: .neither, at: nil, depth: 0)
  }
  private func encodeText(_ expression: Expr, _ encoder: SmtEncoder) throws -> String {
    try encodeBool(encoder, expression, createBaseEnv([]), mode())
  }

  func testBasicEncodings() throws {
    let encoder = createEncoder(EncodingSession(), SmtEncoding())
    XCTAssertEqual(try encodeText(internalExpr(.true), encoder), "true")
    XCTAssertEqual(
      try encodeText(num("5"), encoder),
      "(= (smt__TLA____Cast__Int 5) smt__TLA____Tt__Idv)")
    XCTAssertEqual(
      try encodeText(num("42"), encoder),
      "(= (smt__TLA____Cast__Int 42) smt__TLA____Tt__Idv)")
    XCTAssertEqual(
      try encodeText(num("007"), encoder),
      "(= (smt__TLA____Cast__Int 7) smt__TLA____Tt__Idv)")
    XCTAssertEqual(
      try encodeText(Expr(.setEnum([num("1"), num("2")])), encoder),
      "(= (smt__TLA____SetEnum__2 (smt__TLA____Cast__Int 1) (smt__TLA____Cast__Int 2)) smt__TLA____Tt__Idv)"
    )
    XCTAssertEqual(
      try encodeText(Expr(.string("a b")), encoder),
      "(= smt__TLA____StrLit__aspace__b smt__TLA____Tt__Idv)")
    let list = Expr(
      .list(
        .and,
        items: [
          applyExpr(.mem, [num("1"), Expr(.setEnum([num("1")]))]),
          internalExpr(.true),
        ]))
    XCTAssertEqual(
      try encodeText(list, encoder),
      "(and (smt__TLA____Mem (smt__TLA____Cast__Int 1) (smt__TLA____SetEnum__1 (smt__TLA____Cast__Int 1))) true)"
    )
  }

  func testQuantifiersAndFlattening() throws {
    let equality = applyExpr(.eq, [ix(1), ix(1)])
    let quant = Expr(.quant(.forall, bounds: [bound("x")], body: equality))
    let encoder = createEncoder(EncodingSession(), SmtEncoding())
    XCTAssertEqual(
      try encodeText(quant, encoder),
      "(forall ((x#0 Idv)) (= x#0 x#0))")
    let domainSet = Expr(.setEnum([num("1"), num("2")]))
    let quantDomain = Expr(
      .quant(
        .forall, bounds: [bound("x", .domain(domainSet))],
        body: applyExpr(.mem, [ix(1), Expr(.setEnum([num("1"), num("2")]))])))
    let encoder2 = createEncoder(EncodingSession(), SmtEncoding())
    XCTAssertEqual(
      try encodeText(quantDomain, encoder2),
      "(forall ((x:Int#0 Int)) (=> (smt__TLA____Mem (smt__TLA____Cast__Int x:Int#0) (smt__TLA____SetEnum__2 (smt__TLA____Cast__Int 1) (smt__TLA____Cast__Int 2))) (smt__TLA____Mem (smt__TLA____Cast__Int x:Int#0) (smt__TLA____SetEnum__2 (smt__TLA____Cast__Int 1) (smt__TLA____Cast__Int 2)))))"
    )
    let choose = Expr(
      .choose(
        name: "x", domain: Expr(.setEnum([num("1")])),
        body: applyExpr(.eq, [ix(1), num("1")])))
    let encoder3 = createEncoder(EncodingSession(), SmtEncoding())
    XCTAssertEqual(
      try encodeText(choose, encoder3),
      "(= smt__TLA____Choose__flatnd__1 smt__TLA____Tt__Idv)")
    let entries = getEntries(encoder3, "(Mem x y)")
    XCTAssertEqual(entries.count, 2)
    guard case .flattened(let flat) = entries[0] else { return XCTFail("expected flattened") }
    XCTAssertEqual(flat.symbol, "smt__TLA____Choose__flatnd__1")
    XCTAssertEqual(
      flat.getLines([]),
      [
        "(declare-fun smt__TLA____Choose__flatnd__1 () Idv)",
        "(assert (! (forall ((x Idv)) (=> (and (smt__TLA____Mem x (smt__TLA____SetEnum__1 (smt__TLA____Cast__Int 1))) (= x (smt__TLA____Cast__Int 1))) (and (smt__TLA____Mem smt__TLA____Choose__flatnd__1 (smt__TLA____SetEnum__1 (smt__TLA____Cast__Int 1))) (= smt__TLA____Choose__flatnd__1 (smt__TLA____Cast__Int 1))))) :named |ChooseDef TLA__Choose_flatnd_1|))",
      ])
    guard case .string(let line) = entries[1] else { return XCTFail("expected line") }
    XCTAssertEqual(line, "(Mem x y)")
    let setSt = Expr(
      .setSt(
        name: "x", domain: Expr(.setEnum([num("1"), num("2")])),
        body: applyExpr(.mem, [ix(1), Expr(.setEnum([num("1")]))])))
    let encoder4 = createEncoder(EncodingSession(), SmtEncoding())
    XCTAssertEqual(
      try encodeText(setSt, encoder4),
      "(= (smt__TLA____SetSt__flatnd__1 (smt__TLA____SetEnum__2 (smt__TLA____Cast__Int 1) (smt__TLA____Cast__Int 2))) smt__TLA____Tt__Idv)"
    )
  }
}
