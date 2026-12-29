import XCTest

@testable import TLA

final class ActionTests: XCTestCase {
  private func noWarning(_ warning: ObligationWarning) {}

  private func makeAnonymizer() -> Anonymizer {
    createAnonymizer(
      { throw TlapmBugError() }, { _, _ in throw TlapmBugError() }, noWarning)
  }

  func testLambdifyEnabledWrapsTheOperator() throws {
    let expression = obApply(obInternal(.enabled), [obIx(1)])
    let scope = adjoin(nil, obFresh("x", .state))
    let result = try lambdify(makeAnonymizer(), noWarning, scope, expression)
    guard case .apply(let wrapper, let args) = result.core,
      case .opaque(let wrapperName) = wrapper.core,
      case .lambda(let params, let body) = args[0].core,
      case .ix(let index) = body.core
    else { return XCTFail("expected EnabledWrapper lambda") }
    XCTAssertEqual(wrapperName, "EnabledWrapper")
    XCTAssertEqual(params.map { $0.name }, ["r#0"])
    XCTAssertEqual(index, 2)
  }

  func testExpandActionOperatorsReplacesEnabledWithExists() throws {
    let expression = obApply(obInternal(.enabled), [obInternal(.true)])
    let result = try expandActionOperators(
      makeAnonymizer(), noWarning, nil, expression,
      ActionOptions(isEnabled: true, isCdot: false, isAutoUse: true))
    guard case .quant(.exists, let bounds, let body) = result.core,
      let first = bounds.first
    else { return XCTFail("expected existential quantifier") }
    XCTAssertEqual(first.name, "r#0")
    guard case .internal(.true) = body.core else {
      return XCTFail("expected TRUE body, got \(try obRender(result))")
    }
    XCTAssertTrue(try obRender(result).contains("\\E r#0"))
  }
}
