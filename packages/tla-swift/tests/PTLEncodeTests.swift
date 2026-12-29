import XCTest

@testable import TLA

final class PTLEncodeTests: XCTestCase {
  private func internalBuiltin(_ builtin: ProofBuiltin) -> Expr {
    Expr(.internal(builtin))
  }

  func testSimpleTemporalEncodings() throws {
    XCTAssertEqual(
      try encodePtl(Sequent(context: [], active: internalBuiltin(.true))),
      "not ((cc | ~ cc))")
    let box = Expr(.apply(operator: internalBuiltin(.boxTrue), args: [internalBuiltin(.true)]))
    XCTAssertEqual(
      try encodePtl(Sequent(context: [], active: box)),
      "not ((always (cc | ~ cc)))")
    let conjunction = Expr(
      .apply(
        operator: internalBuiltin(.conj), args: [internalBuiltin(.true), internalBuiltin(.false)]))
    XCTAssertEqual(
      try encodePtl(Sequent(context: [], active: conjunction)),
      "not (((cc | ~ cc) & (cc & ~ cc)))")
  }
}
