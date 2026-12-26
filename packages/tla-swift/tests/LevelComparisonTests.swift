import XCTest
@testable import TLA

final class LevelComparisonTests: XCTestCase {
  private func fact(_ expression: Expr, visibility: ObligationVisibility) -> Hyp {
    Hyp(
      kind: .fact(
        expression: expression, visibility: visibility, time: .now, useLocation: nil))
  }

  func testMatchingVisibleFactReplacesGoalWithTrue() throws {
    let active = Expr(.opaque("A"))
    let result = try checkLevelChange(
      Sequent(context: [fact(active, visibility: .visible)], active: active))
    guard case .internal(.true) = result.active.kind else {
      return XCTFail("expected TRUE")
    }
  }

  func testInvisibleOrMissingFactIsRejected() {
    let active = Expr(.opaque("A"))
    let hidden = Sequent(context: [fact(active, visibility: .hidden)], active: active)
    XCTAssertThrowsError(try checkLevelChange(hidden)) { error in
      XCTAssertEqual((error as? TlaProverError)?.message, "LevelComparison proof directive did not succeed.\n")
    }
    let missing = Sequent(context: [], active: active)
    XCTAssertThrowsError(try checkLevelChange(missing))
  }
}
