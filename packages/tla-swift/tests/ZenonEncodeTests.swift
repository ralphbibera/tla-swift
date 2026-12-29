import XCTest

@testable import TLA

final class ZenonEncodeTests: XCTestCase {
  private func internalBuiltin(_ builtin: ProofBuiltin) -> Expr {
    Expr(.internal(builtin))
  }

  private func freshSequence() -> Sequent {
    let fresh = Hyp(
      .fresh(
        FreshHyp(
          name: "x", shape: 0, level: .constant, domain: internalBuiltin(.nat),
          domainVisibility: .visible)))
    let equality = Expr(
      .apply(
        operator: internalBuiltin(.eq),
        args: [Expr(.ix(1)), internalBuiltin(.nat)]))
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
