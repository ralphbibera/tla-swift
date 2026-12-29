import XCTest

@testable import TLA

final class EnabledAxiomsTests: XCTestCase {
  func testAssumptionLevelCountsVisibleFacts() throws {
    let context = [
      getFact(obInternal(.true), .visible, .always, nil),
      getFact(obApply(obInternal(.prime), [obInternal(.true)]), .visible, .always, nil),
    ]
    XCTAssertEqual(try getAssumptionLevel(context), 2)
    let hidden = [
      getFact(obApply(obInternal(.prime), [obInternal(.true)]), .hidden, .always, nil)
    ]
    XCTAssertEqual(try getAssumptionLevel(hidden), 0)
  }

  func testEnabledAxiomsRejectsActionLevelAssumptions() throws {
    let context = [
      getFact(obApply(obInternal(.prime), [obInternal(.true)]), .visible, .always, nil)
    ]
    let proof = ObligationProof(
      .obvious,
      ProofProps(method: OldMethod(name: "enabledaxioms", tactic: nil, timeout: nil)))
    var warnings: [String] = []
    let result = try checkEnabledAxioms(context, proof) { warnings.append($0.text) }
    XCTAssertEqual(result.props.isEnabledAxiomsSound, false)
    XCTAssertTrue(
      warnings.contains {
        $0.contains("ENABLEDaxioms depends on assumption of expression level > 1")
      })
  }

  func testEnabledAxiomsAcceptsConstantAssumptions() throws {
    let context = [getFact(obInternal(.true), .visible, .always, nil)]
    let proof = ObligationProof(
      .obvious,
      ProofProps(method: OldMethod(name: "enabledaxioms", tactic: nil, timeout: nil)))
    let result = try checkEnabledAxioms(context, proof) { _ in }
    XCTAssertEqual(result.props.isEnabledAxiomsSound, true)
  }
}
