import XCTest

@testable import TLA

final class PrepNormalizeTests: XCTestCase {
  func testExpandDefsInlinesVisibleOperatorDefinition() throws {
    let body = obApply(obInternal(.plus), [obIx(1), obIx(1)])
    let definition = Defn(.operator(name: "F", body: body, shouldBindSelf: false))
    let defnHyp = Hyp(
      .defn(
        DefnHyp(
          definition: definition, whereDefined: .user, visibility: .visible, isLocal: false)))
    let sequent = Sequent(context: [defnHyp], active: obIx(1))
    let expanded = try expandDefs(sequent)
    XCTAssertTrue(expanded.context.isEmpty)
    guard case .apply(let op, let args) = expanded.active.core,
      case .internal(let builtin) = op.core
    else { return XCTFail("expected inlined operator body") }
    XCTAssertEqual(builtin, .plus)
    XCTAssertEqual(args.count, 2)
  }

  func testFlattenSplitsConjunctionOfEqualities() throws {
    let equality1 = obApply(obInternal(.eq), [obIx(1), Expr(.num(integer: "1", fraction: "0"))])
    let equality2 = obApply(obInternal(.eq), [obIx(1), Expr(.num(integer: "2", fraction: "0"))])
    let conjunction = obApply(obInternal(.conj), [equality1, equality2])
    let sequent = Sequent(
      context: [getFact(conjunction, .visible, .now, nil)], active: obInternal(.true))
    let flattened = try flatten(sequent)
    XCTAssertEqual(flattened.context.count, 2)
    guard case .fact(let first) = flattened.context[0].core,
      first.visibility == .visible,
      case .fact(let second) = flattened.context[1].core,
      second.visibility == .visible
    else { return XCTFail("expected two visible facts") }
    guard case .apply(_, let firstArgs) = first.expression.core,
      case .apply(_, let secondArgs) = second.expression.core
    else { return XCTFail("expected equalities") }
    guard case .ix(1) = firstArgs[0].core, case .ix(2) = secondArgs[0].core else {
      return XCTFail("expected shifted index in second equality")
    }
  }

  func testIsTrivialMatchesVisibleFact() throws {
    let sequent = Sequent(
      context: [getFact(Expr(.num(integer: "1", fraction: "0")), .visible, .now, nil)],
      active: Expr(.num(integer: "1", fraction: "0")))
    XCTAssertTrue(try isTrivial(sequent))
  }

  func testExpandedHiddenFactIsDeferredAndTrivial() throws {
    let sequent = Sequent(
      context: [getFact(Expr(.num(integer: "1", fraction: "0")), .hidden, .now, nil)],
      active: Expr(.num(integer: "1", fraction: "0")))
    let expanded = try normalizeExpand(ExpandedObligation(sequent: sequent))
    XCTAssertNotNil(deferredHiddenMap.get(expanded))
    XCTAssertTrue(try isTrivial(expanded))
  }

  func testDeferredHiddenTablesFollowTheirOwnIdentity() throws {
    let first = try normalizeExpand(
      ExpandedObligation(
        sequent: Sequent(
          context: [getFact(Expr(.num(integer: "1", fraction: "0")), .hidden, .now, nil)],
          active: Expr(.num(integer: "1", fraction: "0")))))
    let second = try normalizeExpand(
      ExpandedObligation(
        sequent: Sequent(
          context: [getFact(Expr(.num(integer: "2", fraction: "0")), .hidden, .now, nil)],
          active: Expr(.num(integer: "2", fraction: "0")))))
    XCTAssertFalse(first === second)
    XCTAssertNotNil(deferredHiddenMap.get(first))
    XCTAssertNotNil(deferredHiddenMap.get(second))
  }

  func testNormalizeSequentRewritesRecordExcept() throws {
    let record = Expr(
      .record([
        ProofField(name: "a", value: Expr(.num(integer: "1", fraction: "0"))),
        ProofField(name: "b", value: Expr(.num(integer: "2", fraction: "0"))),
      ]))
    let except = Expr(
      .except(
        function: record,
        specs: [
          ExceptSpec(trail: [.dot(field: "a")], value: Expr(.num(integer: "3", fraction: "0")))
        ]))
    let sequent = Sequent(context: [], active: except)
    let normalized = try normalizeSequent(sequent)
    guard case .record(let fields) = normalized.active.core else {
      return XCTFail("expected normalized record")
    }
    XCTAssertEqual(fields.count, 2)
    XCTAssertEqual(fields[0].name, "a")
    guard case .num(let integer, _) = fields[0].value.core else {
      return XCTFail("expected numeric field value")
    }
    XCTAssertEqual(integer, "3")
  }
}
