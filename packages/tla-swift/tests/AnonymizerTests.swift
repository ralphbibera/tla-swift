import XCTest
@testable import TLA

final class AnonymizerTests: XCTestCase {
  private func makeAnonymizer(isRecursionOpaque: Bool = false) -> Anonymizer {
    createAnonymizer(
      { "_a1" },
      { _, _ in [] },
      { _ in },
      isRecursionOpaque: isRecursionOpaque)
  }

  private func definitionScope(_ name: String, _ body: Expr, whereDefined: ObligationWhereDefined = .user)
    -> ObligationScope
  {
    adjoin(
      nil,
      getDefinitionHyp(
        Defn(kind: .operator(name, body, false)), whereDefined, .visible, false, nil))
  }

  func testAnonymizesOperatorApplication() throws {
    let scope = definitionScope("F", Expr(.ix(1)))
    let expression = Expr(.apply(Expr(.opaque("F")), [Expr(.string("x"))]))
    let mapped = try makeAnonymizer().expr(scope, expression)
    guard case .apply(let operatorExpr, let args) = mapped.kind else {
      return XCTFail("expected apply")
    }
    guard case .ix(let index) = operatorExpr.kind else { return XCTFail("expected ix") }
    XCTAssertEqual(index, 1)
    XCTAssertEqual(args.count, 1)
    guard case .string(let text) = args[0].kind else { return XCTFail("expected string") }
    XCTAssertEqual(text, "x")
  }

  func testUnknownOperatorThrows() {
    let expression = Expr(.opaque("Missing"))
    XCTAssertThrowsError(try makeAnonymizer().expr(nil, expression)) { error in
      XCTAssertEqual((error as? TlaProofError)?.message, "Operator \"Missing\" not found")
    }
  }

  func testRecursiveOperatorIsRejectedOrOpaque() throws {
    let scope = adjoin(
      nil,
      getDefinitionHyp(
        Defn(kind: .recursive("R", 0)), .user, .visible, false, nil))
    let expression = Expr(.opaque("R"))
    XCTAssertThrowsError(try makeAnonymizer().expr(scope, expression)) { error in
      XCTAssertEqual(
        (error as? TlaProofError)?.message, "Recursive operators not supported by TLAPS")
    }
    let mapped = try makeAnonymizer(isRecursionOpaque: true).expr(scope, expression)
    guard case .ix(let index) = mapped.kind else { return XCTFail("expected ix") }
    XCTAssertEqual(index, 1)
  }
}
