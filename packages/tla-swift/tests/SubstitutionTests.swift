import XCTest

@testable import TLA

final class SubstitutionTests: XCTestCase {
  func testShiftChangesOnlyIndicesAboveCutoff() throws {
    let unchanged = obIx(1)
    XCTAssertTrue(try shiftExpr(0, unchanged) === unchanged)
    guard case .ix(let shifted) = try shiftExpr(2, unchanged).core else {
      return XCTFail("shifted expression is not an index")
    }
    XCTAssertEqual(shifted, 3)

    let lambda = obLambda(["x"], obIx(2))
    guard case .lambda(_, let body) = try shiftExpr(1, lambda).core,
      case .ix(let bodyIndex) = body.core
    else {
      return XCTFail("expected shifted lambda body")
    }
    XCTAssertEqual(bodyIndex, 3)
  }

  func testNormalizeApplySubstitutesLambdaAndFlattensApply() throws {
    let lambda = Expr(
      .lambda(params: [ProofParam(name: "x", shape: 0, location: nil)], body: obIx(1)))
    let applied = obApply(lambda, [obIx(5)])
    XCTAssertEqual(try obRender(try shiftExpr(1, applied)), try obRender(obIx(6)))

    let function = obIx(9)
    let nested = obApply(obApply(function, [obIx(1)]), [obIx(2)])
    guard case .apply(let op, let args) = try shiftExpr(1, nested).core else {
      return XCTFail("expected flattened apply")
    }
    guard case .ix(let opIndex) = op.core else {
      return XCTFail("expected shifted operator index")
    }
    XCTAssertEqual(opIndex, 10)
    XCTAssertEqual(args.count, 2)
    guard case .ix(let first) = args[0].core, case .ix(let second) = args[1].core else {
      return XCTFail("expected shifted arguments")
    }
    XCTAssertEqual([first, second], [2, 3])
  }

  func testConsSubstitutionReplacesInOrder() throws {
    let one = try substituteExpr(
      consSubstitution(obIx(3), shift(0)), obIx(1))
    guard case .ix(let oneIndex) = one.core else { return XCTFail("expected index") }
    XCTAssertEqual(oneIndex, 3)

    let all = try substituteExpr(
      consAll([obIx(3), obIx(4)], shift(0)), obIx(2))
    guard case .ix(let twoIndex) = all.core else { return XCTFail("expected index") }
    XCTAssertEqual(twoIndex, 3)
  }

  func testBumpShiftsConsArguments() throws {
    let substitution = bumpBy(1, consSubstitution(obIx(5), shift(0)))
    guard case .ix(let lower) = try substituteExpr(substitution, obIx(1)).core else {
      return XCTFail("expected index")
    }
    XCTAssertEqual(lower, 1)
    guard case .ix(let upper) = try substituteExpr(substitution, obIx(2)).core else {
      return XCTFail("expected index")
    }
    XCTAssertEqual(upper, 6)
  }

  func testSubstituteBoundsShiftsDomainsAndBumps() throws {
    let bounds = [obBound("x", .state, domain: obIx(1))]
    let result = try substituteBounds(shift(1), bounds)
    XCTAssertTrue(isIdentitySubstitution(result.0) == false)
    guard case .bump(let amount, let rest) = result.0,
      case .shift(let inner) = rest
    else {
      return XCTFail("expected bump of shift")
    }
    XCTAssertEqual(amount, 1)
    XCTAssertEqual(inner, 1)
    guard case .domain(let domain) = result.1[0].domain,
      case .ix(let index) = domain.core
    else {
      return XCTFail("expected shifted domain")
    }
    XCTAssertEqual(index, 2)
  }

  func testSubstituteDefnAndSequent() throws {
    let originalBody = obIx(2)
    let definition = Defn(.operator(name: "F", body: originalBody, shouldBindSelf: false))
    let unchanged = try substituteDefn(shift(0), definition)
    guard case .operator(_, let unchangedBody, _) = unchanged.core else {
      return XCTFail("expected operator definition")
    }
    XCTAssertTrue(unchangedBody === originalBody)
    let shifted = try substituteDefn(shift(1), definition)
    guard case .operator(_, let body, _) = shifted.core,
      case .ix(let bodyIndex) = body.core
    else {
      return XCTFail("expected shifted definition")
    }
    XCTAssertEqual(bodyIndex, 3)

    let sequent = Sequent(context: [obFresh("a", .state)], active: obIx(2))
    let substituted = try substituteSequent(
      consSubstitution(obIx(4), shift(0)), sequent)
    XCTAssertEqual(substituted.context.count, 1)
    guard case .ix(let activeIndex) = substituted.active.core else {
      return XCTFail("expected substituted active formula")
    }
    XCTAssertEqual(activeIndex, 5)
  }
}
