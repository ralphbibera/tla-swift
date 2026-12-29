import XCTest

@testable import TLA

final class AnonymizerTests: XCTestCase {
  private func makeAnonymizer(isRecursionOpaque: Bool = false) -> Anonymizer {
    createAnonymizer(
      { "_a1" },
      { _, _ in [] },
      { _ in },
      AnonymizerOptions(isRecursionOpaque: isRecursionOpaque))
  }

  private func definitionScope(_ name: String, _ body: Expr, whereDefined: WhereDefined = .user)
    -> ProofScope
  {
    adjoin(
      nil,
      getDefinitionHyp(
        Defn(.operator(name: name, body: body, shouldBindSelf: false)), whereDefined, .visible,
        false, nil))
  }

  func testAnonymizesOperatorApplication() throws {
    let scope = definitionScope("F", Expr(.ix(1)))
    let expression = Expr(.apply(operator: Expr(.opaque("F")), args: [Expr(.string("x"))]))
    let mapped = try makeAnonymizer().expr(scope, expression)
    guard case .apply(let operatorExpr, let args) = mapped.core else {
      return XCTFail("expected apply")
    }
    guard case .ix(let index) = operatorExpr.core else { return XCTFail("expected ix") }
    XCTAssertEqual(index, 1)
    XCTAssertEqual(args.count, 1)
    guard case .string(let text) = args[0].core else { return XCTFail("expected string") }
    XCTAssertEqual(text, "x")
  }

  func testUnknownOperatorThrows() throws {
    let expression = Expr(.opaque("Missing"))
    do {
      _ = try makeAnonymizer().expr(nil, expression)
      XCTFail("expected TlaProofError")
    } catch let error as TlaProofError {
      XCTAssertEqual(try error.message, "Operator \"Missing\" not found")
    }
  }

  func testRecursiveOperatorIsRejectedOrOpaque() throws {
    let scope = adjoin(
      nil,
      getDefinitionHyp(
        Defn(.recursive(name: "R", shape: 0)), .user, .visible, false, nil))
    let expression = Expr(.opaque("R"))
    do {
      _ = try makeAnonymizer().expr(scope, expression)
      XCTFail("expected TlaProofError")
    } catch let error as TlaProofError {
      XCTAssertEqual(try error.message, "Recursive operators not supported by TLAPS")
    }
    let mapped = try makeAnonymizer(isRecursionOpaque: true).expr(scope, expression)
    guard case .ix(let index) = mapped.core else { return XCTFail("expected ix") }
    XCTAssertEqual(index, 1)
  }
}
