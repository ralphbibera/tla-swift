import XCTest

@testable import TLA

final class ObligationLevelsTests: XCTestCase {
  func testFreshVariablesAndBuiltinLevels() throws {
    let constant = adjoin(nil, obFresh("c", .constant))
    let state = adjoin(nil, obFresh("s", .state))
    let action = adjoin(nil, obFresh("a", .action))
    let temporal = adjoin(nil, obFresh("t", .temporal))

    XCTAssertEqual(try getExprLevel(constant, obIx(1)), 0)
    XCTAssertEqual(try getExprLevel(state, obIx(1)), 1)
    XCTAssertEqual(try getExprLevel(action, obIx(1)), 2)
    XCTAssertEqual(try getExprLevel(temporal, obIx(1)), 3)
    XCTAssertEqual(try getExprLevel(state, obInternal(.plus)), 0)
    XCTAssertEqual(
      try getExprLevel(state, obApply(obInternal(.plus), [obIx(1), obInternal(.nat)])), 1)
  }

  func testOperatorDefinitionLevelComesFromBody() throws {
    let state = adjoin(nil, obFresh("s", .state))
    let definition = Defn(.operator(name: "F", body: obIx(1), shouldBindSelf: false))
    let scope = adjoin(
      state,
      Hyp(
        .defn(
          DefnHyp(
            definition: definition, whereDefined: .user, visibility: .visible, isLocal: false))))
    XCTAssertEqual(try getExprLevel(scope, obIx(1)), 1)
  }

  func testBuiltinArityErrorCarriesFailureName() throws {
    do {
      _ = try getExprLevel(nil, obApply(obInternal(.neg), []))
      XCTFail("expected arity error")
    } catch let error as TlaProofError {
      XCTAssertEqual(error.failure, "Expr.Levels: ARITY")
      XCTAssertEqual(try error.message, "Invalid number of arguments")
    }
  }

  func testActionOperatorsCheckArgumentLevels() throws {
    let state = adjoin(nil, obFresh("s", .state))
    let action = adjoin(nil, obFresh("a", .action))
    let temporal = adjoin(nil, obFresh("t", .temporal))

    resetLevelScanFlags()
    XCTAssertEqual(try getExprLevel(state, obApply(obInternal(.prime), [obIx(1)])), 2)
    XCTAssertEqual(
      levelScanFlags & (levelFlagCommute | levelFlagCoalesce),
      levelFlagCommute | levelFlagCoalesce)
    XCTAssertEqual(try getExprLevel(state, obApply(obInternal(.unchanged), [obIx(1)])), 2)
    XCTAssertEqual(try getExprLevel(action, obApply(obInternal(.enabled), [obIx(1)])), 1)
    XCTAssertEqual(try getExprLevel(state, obApply(obInternal(.cdot), [obIx(1)])), 2)
    XCTAssertEqual(
      try getExprLevel(temporal, obApply(obInternal(.leadsto), [obIx(1), obIx(1)])), 3)

    XCTAssertThrowsError(try getExprLevel(action, obApply(obInternal(.prime), [obIx(1)])))
    XCTAssertThrowsError(try getExprLevel(temporal, obApply(obInternal(.enabled), [obIx(1)])))
    XCTAssertThrowsError(try getExprLevel(action, obApply(obInternal(.unchanged), [obIx(1)])))
  }

  func testQuantifierBoundsPushTheirLevels() throws {
    let bound = obBound("y", .action)
    XCTAssertEqual(try getExprLevel(nil, obQuant(.forall, [bound], obIx(1))), 2)
    let setBound = obBound("y", .state, domain: obIx(1))
    let outer = adjoin(nil, obFresh("x", .constant))
    XCTAssertEqual(try getExprLevel(outer, obQuant(.exists, [setBound], obIx(1))), 1)
    let constantBound = obBound("y", .constant)
    XCTAssertEqual(try getExprLevel(outer, obQuant(.exists, [constantBound], obIx(2))), 0)
  }

  func testLambdaInfoReportsWeightsAndCapturedParameters() throws {
    let scope = adjoin(nil, obFresh("s", .state))
    let parameterUse = obLambda(["x"], obIx(1))
    let info = try getLevelInfo(scope, parameterUse)
    XCTAssertEqual(info.level, 0)
    XCTAssertEqual(info.weights, [true])
    XCTAssertTrue(info.params.isEmpty)

    let capture = obLambda(["x"], obIx(2))
    let captured = try getLevelInfo(scope, capture)
    XCTAssertEqual(captured.level, 1)
    XCTAssertEqual(captured.weights, [false])
    XCTAssertEqual(captured.params, ["s"])
  }

  func testGetLevelInfoForBuiltinCarriesArityWeights() throws {
    let info = try getLevelInfo(nil, obInternal(.plus))
    XCTAssertEqual(info.level, 0)
    XCTAssertEqual(info.weights, [true, true])
    XCTAssertTrue(info.params.isEmpty)
  }

  func testContextLevelAndFlags() throws {
    resetLevelScanFlags()
    let hyps = [
      obFresh("x", .state, shape: 0),
      Hyp(
        .fresh(
          FreshHyp(
            name: "y", shape: 0, level: .constant, domain: obIx(1), domainVisibility: .visible))),
    ]
    let context = try getContextLevel(nil, hyps)
    XCTAssertEqual(context.level, 1)
    XCTAssertEqual(context.scope?.size, 2)
    XCTAssertNotEqual(levelScanFlags & levelFlagSub, 0)
    XCTAssertNotEqual(levelScanFlags & levelFlagCoalesce, 0)
  }

  func testFlatLevelsMatchScopedLevels() throws {
    let hyps = [obFresh("x", .state), obFresh("y", .action)]
    let infos = [
      LevelInfo(level: 1, weights: [], params: []),
      LevelInfo(level: 2, weights: [], params: []),
    ]
    XCTAssertEqual(try getExprLevelFlat(hyps, infos, 2, obIx(1)), 2)
    XCTAssertEqual(try getExprLevelFlat(hyps, infos, 2, obIx(2)), 1)

    let fact = Hyp(.fact(FactHyp(expression: obIx(1), visibility: .visible, time: .now)))
    let info = try getHypLevelInfoFlat(hyps, infos, 2, fact)
    XCTAssertEqual(info.level, 2)
    let freshInfo = try getHypLevelInfoFlat(hyps, infos, 2, obFresh("z", .constant, shape: 2))
    XCTAssertEqual(freshInfo.level, 0)
    XCTAssertEqual(freshInfo.weights, [true, true])
  }

  func testBoundOverAVariableMakesTheScopeNow() throws {
    func getBoundTime(_ domain: Hyp) throws -> Time {
      getScopeTime([domain], [getBoundedFresh("c", obIx(1))], .always)
    }
    XCTAssertEqual(try getBoundTime(obFresh("x", .state)), .now)
    XCTAssertEqual(try getBoundTime(obFresh("k", .constant)), .always)
  }
}
