import XCTest

@testable import TLA

final class FirstOrderTests: XCTestCase {
  func testPicklePlainEncodedAndForbiddenNames() throws {
    XCTAssertEqual(try pickle("Foo"), "Foo")
    XCTAssertEqual(try pickle("Var1"), "a_Var1a")
    XCTAssertEqual(try pickle("foo_bar"), "a_foounde_bara")
    XCTAssertEqual(try pickle("a-b"), "a_adash_ba")
    XCTAssertEqual(try pickle("case"), "a_casea")
    XCTAssertEqual(try pickle(""), "a_a")
  }

  func testUnprintableErrors() throws {
    XCTAssertTrue(getUnprintableError(.prime, 1, "where") is TlapmBugError)
    let temporal = getUnprintableError(.leadsto, 2, "where") as? TlaProverError
    XCTAssertEqual(try temporal?.message, "Unsupported operator `Leadsto`.\n")
    let wrongArity = getUnprintableError(.diamond, 2, "where") as? TlaProverError
    XCTAssertEqual(try wrongArity?.message, "where")
  }

  func testSplitFirstBoundMovesDittoDomainToInnerQuantifier() throws {
    let domain = Expr(.opaque("D"))
    let first = ProofBound(
      name: "x", level: .constant, domain: .domain(domain), location: nil)
    let second = ProofBound(
      name: "y", level: .constant, domain: .ditto, location: nil)
    let body = Expr(.ix(1))
    let split = try splitFirstBound(.forall, [first, second], body)
    XCTAssertEqual(split.first.name, "x")
    guard case .quant(let quantifier, let bounds, let innerBody) = split.inner.core else {
      return XCTFail("expected quantifier")
    }
    if case .forall = quantifier {} else { XCTFail("expected forall") }
    XCTAssertEqual(bounds.count, 1)
    guard case .domain(let assigned) = bounds[0].domain else {
      return XCTFail("expected domain")
    }
    XCTAssertTrue(assigned === domain)
    XCTAssertTrue(innerBody === body)
  }

  func testSuccessorCountParsesPrefixAndRejectsLargeCounts() throws {
    XCTAssertEqual(try getSuccessorCount("12abc"), 12)
    XCTAssertEqual(try getSuccessorCount("0"), 0)
    XCTAssertThrowsError(try getSuccessorCount("1000001")) { error in
      XCTAssertTrue(error is TlaUnsupportedError)
    }
  }
}
