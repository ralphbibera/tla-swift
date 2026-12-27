import XCTest
@testable import TLA

final class PrepNormalizeTests: XCTestCase {
  func testExpandDefsInlinesVisibleOperatorDefinition() throws {
    let body = obApply(obInternal(.plus), [obIx(1), obIx(1)])
    let definition = Defn(kind: .operator("F", body, false), location: nil)
    let defnHyp = Hyp(
      kind: .defn(
        definition: definition, whereDefined: .user, visibility: .visible, isLocal: false,
        isConstnessUnset: nil))
    let sequent = Sequent(context: [defnHyp], active: obIx(1))
    let expanded = try expandDefs(sequent)
    XCTAssertTrue(expanded.context.isEmpty)
    guard case .apply(let op, let args) = expanded.active.kind,
      case .internal(let builtin) = op.kind
    else { return XCTFail("expected inlined operator body") }
    XCTAssertEqual(builtin, .plus)
    XCTAssertEqual(args.count, 2)
  }

  func testFlattenSplitsConjunctionOfEqualities() throws {
    let equality1 = obApply(obInternal(.eq), [obIx(1), Expr(.num("1", "0"))])
    let equality2 = obApply(obInternal(.eq), [obIx(1), Expr(.num("2", "0"))])
    let conjunction = obApply(obInternal(.conj), [equality1, equality2])
    let sequent = Sequent(
      context: [getFact(conjunction, .visible, .now, nil)], active: obInternal(.true))
    let flattened = try flatten(sequent)
    XCTAssertEqual(flattened.context.count, 2)
    guard case .fact(let first, .visible, _, _) = flattened.context[0].kind,
      case .fact(let second, .visible, _, _) = flattened.context[1].kind
    else { return XCTFail("expected two visible facts") }
    guard case .apply(_, let firstArgs) = first.kind,
      case .apply(_, let secondArgs) = second.kind
    else { return XCTFail("expected equalities") }
    guard case .ix(1) = firstArgs[0].kind, case .ix(2) = secondArgs[0].kind else {
      return XCTFail("expected shifted index in second equality")
    }
  }

  func testIsTrivialMatchesVisibleFact() throws {
    let sequent = Sequent(
      context: [getFact(Expr(.num("1", "0")), .visible, .now, nil)],
      active: Expr(.num("1", "0")))
    XCTAssertTrue(try isTrivial(sequent))
  }

  func testExpandedHiddenFactIsDeferredAndTrivial() throws {
    let sequent = Sequent(
      context: [getFact(Expr(.num("1", "0")), .hidden, .now, nil)],
      active: Expr(.num("1", "0")))
    let expanded = try normalizeExpandFast(sequent)
    XCTAssertNotNil(getDeferredHiddenTable(expanded))
    XCTAssertTrue(try isTrivial(expanded))
  }

  func testDeferredHiddenTablesFollowTheirOwnIdentity() throws {
    let first = try normalizeExpandFast(
      Sequent(
        context: [getFact(Expr(.num("1", "0")), .hidden, .now, nil)],
        active: Expr(.num("1", "0"))))
    let second = try normalizeExpandFast(
      Sequent(
        context: [getFact(Expr(.num("2", "0")), .hidden, .now, nil)],
        active: Expr(.num("2", "0"))))
    XCTAssertNotNil(first.identity)
    XCTAssertNotNil(second.identity)
    XCTAssertFalse(first.identity === second.identity)
    XCTAssertNotNil(getDeferredHiddenTable(first))
    XCTAssertNotNil(getDeferredHiddenTable(second))
  }

  func testNormalizeSequentRewritesRecordExcept() throws {
    let record = Expr(
      .record([
        ObligationField(name: "a", value: Expr(.num("1", "0"))),
        ObligationField(name: "b", value: Expr(.num("2", "0"))),
      ]))
    let except = Expr(
      .except(record, [ExceptSpec(trail: [.dot("a")], value: Expr(.num("3", "0")))]))
    let sequent = Sequent(context: [], active: except)
    let normalized = try normalizeSequent(sequent)
    guard case .record(let fields) = normalized.active.kind else {
      return XCTFail("expected normalized record")
    }
    XCTAssertEqual(fields.count, 2)
    XCTAssertEqual(fields[0].name, "a")
    guard case .num(let integer, _) = fields[0].value.kind else {
      return XCTFail("expected numeric field value")
    }
    XCTAssertEqual(integer, "3")
  }
}
