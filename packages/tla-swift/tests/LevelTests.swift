import XCTest

@testable import TLA

final class LevelTests: XCTestCase {
  private func load(_ name: String, _ source: String) throws -> ModuleNode {
    let parsed = try parseSanySpecification(
      source, { moduleName in getSanyStandardModuleText(moduleName) },
      SanyParseOptions(rootFileName: name))
    let sources = parsed.map {
      ParsedSource(text: $0.text, module: $0.module, tokens: $0.tokens)
    }
    let spec = try generateSanySpecification(
      sources,
      SanyGenerationOptions(onModule: { module, messages in
        if messages.items.allSatisfy(\.isWarning) {
          checkSanyModuleLevels(module, SanyLevelCheck(messages: messages, isTlc174: false))
        }
      }))
    let errors = spec.messages.filter { !$0.isWarning }
    if !errors.isEmpty {
      throw createSanyError(
        errors.map {
          SanyError(
            location: formatSanyLocation($0.location), message: $0.text, code: $0.code)
        })
    }
    return spec.root
  }

  private func resolve(_ body: String) throws -> ModuleNode {
    try load("M", "---- MODULE M ----\nVARIABLE x\n\(body)\n====")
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
      (
        "---- MODULE Inner ----\nCONSTANT k\nVARIABLE z\nK == k\n====\nI == INSTANCE Inner WITH k <- x, z <- x",
        "instantiating module 'Inner'"
      ),
      (
        "---- MODULE Inner ----\nCONSTANT G(_)\n====\nPr(a) == a'\nINSTANCE Inner WITH G <- Pr",
        "non-Leibniz operator"
      ),
      (
        "---- MODULE Inner ----\nCONSTANT k\nK == k\n====\nI == INSTANCE Inner WITH k <- x'\nF == [](I!K)",
        "[] followed"
      ),
    ] {
      XCTAssertThrowsError(try resolve(body), body) { error in
        let message = try? (error as? TlaSyntaxError)?.message
        XCTAssertTrue(message?.contains(text) == true, "\(body): \(error)")
      }
    }
  }
  func testLevels() throws {
    let module = try resolve(
      """
      Ignore(a) == TRUE
      A == Ignore(x')
      B == ENABLED TRUE
      C == 1'
      D == [x EXCEPT ![1] = @', ![2] = x']
      E == [][x' = x]_x
      F == <><<x' = x>>_x
      """)
    XCTAssertEqual(
      getOpDefs(module).compactMap { $0.body?.fields.level },
      [
        constantLevel, constantLevel, variableLevel, actionLevel, actionLevel, temporalLevel,
        temporalLevel,
      ])
  }
  func testStandard() throws {
    for name in ["Naturals", "TLC", "Sequences", "FiniteSets", "Integers"] {
      guard let source = getSanyStandardModuleText(name) else {
        return XCTFail("missing standard module \(name)")
      }
      _ = try load(name, source)
    }
  }

  func testDuplicateCoparameterLevelErrorIsPreserved() throws {
    let source = """
      ---- MODULE M ----
      VARIABLE x
      Pr(p) == p'
      Prime(F(_), a) == F(a)'
      D == Prime(Pr, []x)
      Init == x = 0
      Next == x' = x
      ====
      """
    let options = CheckOptions(source: .text(source), config: .text("INIT Init\nNEXT Next"))
    XCTAssertThrowsError(try checkSequentially(options, 0, Clock { 0 })) { error in
      guard let syntax = error as? TlaSyntaxError else {
        return XCTFail("Expected TlaSyntaxError, got \(error)")
      }
      let expected = [
        "line 5, col 6 to line 5, col 19 of module M\n\nLevel error in applying operator Prime:\nThe level of argument 1 exceeds the maximum level allowed by the operator.",
        "line 5, col 6 to line 5, col 19 of module M\n\nLevel error in applying operator Prime:\nThe level of argument 2 exceeds the maximum level allowed by the operator.",
        "line 5, col 6 to line 5, col 19 of module M\n\nLevel error in applying operator Prime:\nThe level of argument 2 exceeds the maximum level allowed by the operator.",
      ].joined(separator: "\n\n")
      do {
        let message = try syntax.message
        XCTAssertEqual(message, expected)
      } catch {
        XCTFail("Failed to read error message: \(error)")
      }
    }
  }
}
