import XCTest

@testable import TLA

final class PrepActionTests: XCTestCase {
  private func num(_ integer: String) -> Expr { Expr(.num(integer: integer, fraction: "")) }

  func testProcessObligationMatchesReferenceHashes() throws {
    let s1 = Sequent(context: [getFresh("x", .state)], active: obIx(1))
    let s2 = Sequent(
      context: [getFresh("x", .state)],
      active: obApply(obInternal(.prime), [obIx(1)]))
    let bound = ProofBound(
      name: "i", level: .constant, domain: .domain(obInternal(.nat)), location: nil)
    let s4 = Sequent(
      context: [getBoundedFresh("n", obInternal(.nat))],
      active: obQuant(.forall, [bound], obApply(obInternal(.eq), [obIx(1), obIx(2)])))

    let cases: [(Sequent, String)] = [
      (s1, "4911da1158fd6bc4f7119036f0c49765"),
      (s2, "68b673b97532f72d01dcbe2bfe5157c8"),
      (s4, "d379b06cef6c053d8cedb8d07bac9678"),
    ]
    for (sequent, expected) in cases {
      let processed = try processObligation(sequent)
      XCTAssertEqual(try getIsabelleFingerprint(processed), expected)
    }
  }
}
