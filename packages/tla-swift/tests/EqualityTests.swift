import XCTest

@testable import TLA

final class EqualityTests: XCTestCase {
  func testIgnoresLocationsAndParentheses() throws {
    let locus = Locus(file: "spec.tla", startLine: 1, startColumn: 1, endLine: 1, endColumn: 2)
    let plain = obIx(1)
    let located = Expr(.ix(1), ExprProps(location: locus, isAtomic: true))
    XCTAssertTrue(try isEqualExpr(plain, located))
    let parenthesized = Expr(.parens(plain, form: .syntax))
    XCTAssertTrue(try isEqualExpr(parenthesized, plain))
    XCTAssertFalse(try isEqualExpr(obIx(1), obIx(2)))
  }

  func testDeltaRightAppliesAboveDepth() throws {
    XCTAssertTrue(try isEqualExprShifted(obIx(3), obIx(1), 2, 0))
    XCTAssertFalse(try isEqualExprShifted(obIx(3), obIx(1), 2, 1))
    let left = obLambda(["x"], obIx(3))
    let right = obLambda(["x"], obIx(2))
    XCTAssertTrue(try isEqualExprShifted(left, right, 1, 0))
  }

  func testRecordFieldsCompareByNameAndLastValueWins() throws {
    let first = Expr(
      .record([
        ProofField(name: "a", value: obIx(1)),
        ProofField(name: "b", value: obIx(2)),
      ]))
    let reordered = Expr(
      .record([
        ProofField(name: "b", value: obIx(2)),
        ProofField(name: "a", value: obIx(1)),
      ]))
    XCTAssertTrue(try isEqualExpr(first, reordered))
    let duplicateLeft = Expr(
      .record([
        ProofField(name: "a", value: obIx(1)),
        ProofField(name: "a", value: obIx(2)),
      ]))
    let duplicateRight = Expr(.record([ProofField(name: "a", value: obIx(2))]))
    XCTAssertTrue(try isEqualExpr(duplicateLeft, duplicateRight))
  }

  func testBoundsAndSelectors() throws {
    let left = obQuant(
      .forall, [obBound("x", .state, domain: obIx(1))], obIx(2))
    let right = obQuant(
      .forall, [obBound("y", .state, domain: obIx(1))], obIx(2))
    XCTAssertTrue(try isEqualExpr(left, right))
    let dittoRight = obQuant(.forall, [obBound("x", .state)], obIx(1))
    XCTAssertFalse(try isEqualExpr(left, dittoRight))

    let bangLeft = Expr(.bang(obIx(1), selectors: [.label("A", args: [obIx(2)])]))
    let bangRight = Expr(.bang(obIx(1), selectors: [.label("A", args: [obIx(2)])]))
    XCTAssertTrue(try isEqualExpr(bangLeft, bangRight))
    let otherLabel = Expr(.bang(obIx(1), selectors: [.label("B", args: [obIx(2)])]))
    XCTAssertFalse(try isEqualExpr(bangLeft, otherLabel))
  }

  func testDefnIgnoresNameAndComparesInstanceSubstitutions() throws {
    let left = Defn(.operator(name: "A", body: obIx(1), shouldBindSelf: false))
    let right = Defn(.operator(name: "B", body: obIx(1), shouldBindSelf: false))
    let hypLeft = Hyp(
      .defn(
        DefnHyp(
          definition: left, whereDefined: .user, visibility: .visible, isLocal: false)))
    let hypRight = Hyp(
      .defn(
        DefnHyp(
          definition: right, whereDefined: .user, visibility: .visible, isLocal: false)))
    XCTAssertTrue(try isEqualHyp(hypLeft, hypRight))

    let args = ["T"]
    let instanceLeft = Defn(
      .instance(
        name: "I",
        InstanceDefinition(
          args: args, module: "M",
          substitutions: [
            ProofSubstitution(name: "x", expression: obIx(3), location: nil)
          ], location: nil, instanceLocation: nil)))
    let instanceRight = Defn(
      .instance(
        name: "I",
        InstanceDefinition(
          args: args, module: "M",
          substitutions: [
            ProofSubstitution(name: "x", expression: obIx(2), location: nil)
          ], location: nil, instanceLocation: nil)))
    let instanceHypLeft = Hyp(
      .defn(
        DefnHyp(
          definition: instanceLeft, whereDefined: .user, visibility: .visible, isLocal: false)))
    let instanceHypRight = Hyp(
      .defn(
        DefnHyp(
          definition: instanceRight, whereDefined: .user, visibility: .visible, isLocal: false)))
    XCTAssertFalse(try isEqualHypShifted(instanceHypLeft, instanceHypRight, 0))
    XCTAssertTrue(try isEqualHypShifted(instanceHypLeft, instanceHypRight, 1))
  }

  func testFreshHypComparesLevelShapeAndDomain() throws {
    let left = Hyp(
      .fresh(
        FreshHyp(
          name: "x", shape: 1, level: .state, domain: obIx(1), domainVisibility: .visible)))
    let same = Hyp(
      .fresh(
        FreshHyp(
          name: "y", shape: 1, level: .state, domain: obIx(1), domainVisibility: .hidden)))
    let differentLevel = Hyp(
      .fresh(
        FreshHyp(
          name: "x", shape: 1, level: .action, domain: obIx(1), domainVisibility: .visible)))
    XCTAssertTrue(try isEqualHyp(left, same))
    XCTAssertFalse(try isEqualHyp(left, differentLevel))
  }
}
