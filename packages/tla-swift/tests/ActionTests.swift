import XCTest
@testable import TLA

final class ActionTests: XCTestCase {
  private func noWarning(_ warning: ObligationWarning) {}

  func testLambdifyEnabledWrapsTheOperator() throws {
    let expression = obApply(obInternal(.enabled), [obIx(1)])
    let scope = adjoin(nil, obFresh("x", .state))
    let result = try lambdify({ _, expression in expression }, noWarning, scope, expression)
    guard case .apply(let wrapper, let args) = result.kind,
      case .opaque(let wrapperName) = wrapper.kind,
      case .lambda(let params, let body) = args[0].kind,
      case .ix(let index) = body.kind
    else { return XCTFail("expected EnabledWrapper lambda") }
    XCTAssertEqual(wrapperName, "EnabledWrapper")
    XCTAssertEqual(params.map(\.name), ["r#0"])
    XCTAssertEqual(index, 2)
  }

  func testExpandActionOperatorsReplacesEnabledWithExists() throws {
    let expression = obApply(obInternal(.enabled), [obInternal(.true)])
    let result = try expandActionOperators(
      { _, expression in expression }, noWarning, nil, expression,
      ActionOptions(isEnabled: true, isCdot: false, isAutoUse: true))
    guard case .quant(.exists, let bounds, let body) = result.kind,
      let first = bounds.first
    else { return XCTFail("expected existential quantifier") }
    XCTAssertEqual(first.name, "r#0")
    guard case .internal(.true) = body.kind else {
      return XCTFail("expected TRUE body, got \(obRender(result))")
    }
    XCTAssertTrue(obRender(result).contains("\\E r#0"))
  }
}
