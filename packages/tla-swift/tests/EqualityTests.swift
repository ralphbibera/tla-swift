import XCTest
@testable import TLA

final class EqualityTests: XCTestCase {
  func testIgnoresLocationsAndParentheses() throws {
    let locus = Locus(file: "spec.tla", startLine: 1, startColumn: 1, endLine: 1, endColumn: 2)
    let plain = obIx(1)
    let located = Expr(.ix(1), location: locus, isAtomic: true)
    XCTAssertTrue(try isEqualExpr(plain, located))
    let parenthesized = Expr(.parens(plain, .syntax))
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
    let first = Expr(.record([
      ObligationField(name: "a", value: obIx(1)),
      ObligationField(name: "b", value: obIx(2)),
    ]))
    let reordered = Expr(.record([
      ObligationField(name: "b", value: obIx(2)),
      ObligationField(name: "a", value: obIx(1)),
    ]))
    XCTAssertTrue(try isEqualExpr(first, reordered))
    let duplicateLeft = Expr(.record([
      ObligationField(name: "a", value: obIx(1)),
      ObligationField(name: "a", value: obIx(2)),
    ]))
    let duplicateRight = Expr(.record([ObligationField(name: "a", value: obIx(2))]))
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

    let bangLeft = Expr(.bang(obIx(1), [.label("A", [obIx(2)])]))
    let bangRight = Expr(.bang(obIx(1), [.label("A", [obIx(2)])]))
    XCTAssertTrue(try isEqualExpr(bangLeft, bangRight))
    let otherLabel = Expr(.bang(obIx(1), [.label("B", [obIx(2)])]))
    XCTAssertFalse(try isEqualExpr(bangLeft, otherLabel))
  }

  func testDefnIgnoresNameAndComparesInstanceSubstitutions() throws {
    let left = Defn(kind: .operator("A", obIx(1), false), location: nil)
    let right = Defn(kind: .operator("B", obIx(1), false), location: nil)
    let hypLeft = Hyp(kind: .defn(
      definition: left, whereDefined: .user, visibility: .visible, isLocal: false,
      isConstnessUnset: nil))
    let hypRight = Hyp(kind: .defn(
      definition: right, whereDefined: .user, visibility: .visible, isLocal: false,
      isConstnessUnset: nil))
    XCTAssertTrue(try isEqualHyp(hypLeft, hypRight))

    let args = ["T"]
    let instanceLeft = Defn(
      kind: .instance(
        "I",
        InstanceDefinition(
          args: args, module: "M",
          substitutions: [
            InstanceSubstitution(name: "x", expression: obIx(3), location: nil)
          ], location: nil, instanceLocation: nil)),
      location: nil)
    let instanceRight = Defn(
      kind: .instance(
        "I",
        InstanceDefinition(
          args: args, module: "M",
          substitutions: [
            InstanceSubstitution(name: "x", expression: obIx(2), location: nil)
          ], location: nil, instanceLocation: nil)),
      location: nil)
    let instanceHypLeft = Hyp(
      kind: .defn(
        definition: instanceLeft, whereDefined: .user, visibility: .visible, isLocal: false,
        isConstnessUnset: nil))
    let instanceHypRight = Hyp(
      kind: .defn(
        definition: instanceRight, whereDefined: .user, visibility: .visible, isLocal: false,
        isConstnessUnset: nil))
    XCTAssertFalse(try isEqualHypShifted(instanceHypLeft, instanceHypRight, 0))
    XCTAssertTrue(try isEqualHypShifted(instanceHypLeft, instanceHypRight, 1))
  }

  func testFreshHypComparesLevelShapeAndDomain() throws {
    let left = Hyp(
      kind: .fresh(
        name: "x", shape: 1, level: .state, domain: obIx(1), domainVisibility: .visible))
    let same = Hyp(
      kind: .fresh(
        name: "y", shape: 1, level: .state, domain: obIx(1), domainVisibility: .hidden))
    let differentLevel = Hyp(
      kind: .fresh(
        name: "x", shape: 1, level: .action, domain: obIx(1), domainVisibility: .visible))
    XCTAssertTrue(try isEqualHyp(left, same))
    XCTAssertFalse(try isEqualHyp(left, differentLevel))
  }
}
