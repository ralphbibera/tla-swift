import XCTest
@testable import TLA

final class ZenonEncodeTests: XCTestCase {
  private func internalBuiltin(_ builtin: ObligationBuiltin) -> Expr {
    Expr(.internal(builtin))
  }

  private func freshSequence() -> Sequent {
    let fresh = Hyp(
      kind: .fresh(
        name: "x", shape: 0, level: .constant, domain: internalBuiltin(.nat),
        domainVisibility: .visible), location: nil)
    let equality = Expr(
      .apply(
        internalBuiltin(.eq),
        [Expr(.ix(1)), internalBuiltin(.nat)]))
    return Sequent(context: [fresh], active: equality)
  }

  func testZenonEncoding() throws {
    XCTAssertEqual(
      try encodeZenon(7, Sequent(context: [], active: internalBuiltin(.true))),
      ";; obligation #7\n$goal T.")
    XCTAssertEqual(
      try encodeZenon(7, freshSequence()),
      ";; obligation #7\n$hyp \"x_in\" (TLA.in x arith.N)\n$goal (= x\narith.N)")
  }
}
