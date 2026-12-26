import XCTest
@testable import TLA

final class LevelTests: XCTestCase {
  private func resolve(_ body: String) throws -> TLA.Module {
    try ModuleLoader { name in
      if name == "M" { return "---- MODULE M ----\nVARIABLE x\n\(body)\n====" }
      return StandardModules.read(name)
    }.load("M")
  }
  func testErrors() {
    for (body, text) in [
      ("F == x' ~> []x", "Action used"),
      ("F == []x -+-> x'", "Action used"),
      ("F == <>(x')", "<> followed"),
      ("F == [](x')", "[] followed"),
      ("F == \\A i \\in {}, j \\in x' : []x", "Action-level bound"),
      ("F == x' /\\ []x", "\\land has both"),
      ("F == (x')'", "applying operator '"),
      ("F == ENABLED []x", "applying operator ENABLED"),
      ("F == {x'} \\cup [](x = 1)", "applying operator \\union"),
      ("F == x' # []x", "applying operator /="),
      ("F == [x' EXCEPT ![1] = @']", "applying operator '"),
      ("F == [x EXCEPT ![1] = x', ![2] = @']", "applying operator '"),
      ("F == \\E v, w \\in [](x = 1) : TRUE", "range for the bounded variable"),
      ("Pr(a) == a'\nF == Pr(x')", "applying operator Pr"),
      ("Pr(a) == a'\nAp(G(_), b) == G(b)\nF == Ap(Pr, x')", "applying operator Ap"),
      ("Pr(a) == a'\nAp(G(_)) == G(x')\nF == Ap(Pr)", "must be at least 2"),
      ("ASSUME x = 1", "assumptions must be level 0"),
      ("RECURSIVE R(_)\nR(a) == a'", "recursive operator R is primed"),
      ("F == LET Bad == (x')' IN TRUE", "applying operator '"),
      ("---- MODULE Inner ----\nCONSTANT k\nVARIABLE z\nK == k\n====\nI == INSTANCE Inner WITH k <- x, z <- x", "instantiating module 'Inner'"),
      ("---- MODULE Inner ----\nCONSTANT G(_)\n====\nPr(a) == a'\nINSTANCE Inner WITH G <- Pr", "non-Leibniz operator"),
      ("---- MODULE Inner ----\nCONSTANT k\nK == k\n====\nI == INSTANCE Inner WITH k <- x'\nF == [](I!K)", "[] followed"),
    ] {
      XCTAssertThrowsError(try resolve(body), body) { error in
        XCTAssertTrue((error as? SemanticError)?.message.contains(text) == true, "\(body): \(error)")
      }
    }
  }
  func testLevels() throws {
    let module = try resolve("""
    Ignore(a) == TRUE
    A == Ignore(x')
    B == ENABLED TRUE
    C == 1'
    D == [x EXCEPT ![1] = @', ![2] = x']
    E == [][x' = x]_x
    F == <><<x' = x>>_x
    """)
    XCTAssertEqual(module.definitions.compactMap { $0.definition?.body.level },
      [.constant, .constant, .state, .action, .action, .temporal, .temporal])
  }
  func testStandard() throws {
    for name in ["Naturals", "TLC", "Sequences", "FiniteSets", "Integers"] {
      _ = try ModuleLoader(readModule: StandardModules.read).load(name)
    }
  }
}
