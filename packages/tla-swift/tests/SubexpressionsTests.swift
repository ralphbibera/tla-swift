import XCTest
@testable import TLA

final class SubexpressionsTests: XCTestCase {
  func testTrailingOperandSelectorSplitsQualifiedName() {
    let location = Location(
      module: "Sub", beginLine: 1, beginColumn: 1, endLine: 1, endColumn: 10)
    let parts = [
      NamePart(name: "L", arguments: [], location: location),
      NamePart(name: "G", arguments: [], location: location),
      NamePart(name: "1", arguments: [], location: location),
    ]
    let selection = Subexpressions.trailingOperand(parts)
    XCTAssertEqual(selection?.base.map(\.name), ["L", "G"])
    XCTAssertEqual(selection?.index, 1)
  }

  func testOperandSelectionPreservesSubstitutionWrapper() {
    let location = Location(
      module: "Sub", beginLine: 2, beginColumn: 1, endLine: 2, endColumn: 5)
    let first = Expression(.numeral, [], at: location)
    let second = Expression(.numeral, [], at: location)
    let body = Expression(.apply, [first, second], at: location)
    let wrapper = Expression(.substitution, [body], at: location)
    let selected = Subexpressions.operand(of: wrapper, index: 1)
    XCTAssertEqual(selected?.operation, .substitution)
    XCTAssertTrue(selected?.arguments.first === first)
  }
}

final class SubexpressionResolutionTests: XCTestCase {
  private func load(_ body: String) throws -> TLA.Module {
    try ModuleLoader { name in
      name == "M" ? "---- MODULE M ----\n\(body)\n====" : StandardModules.read(name)
    }.load("M")
  }

  private func evaluate(_ module: TLA.Module, _ name: String) throws -> Value {
    guard let definition = module.definitions.first(where: { $0.name == name })?.definition else {
      XCTFail("Missing definition \(name)")
      return .bool(false)
    }
    return try Evaluator().evaluate(definition.body)
  }

  func testOperandOfParameterizedDefinition() throws {
    let module = try load("""
      EXTENDS Naturals
      Op(a) == a + 1
      Test == Op(5)!1 = 5 /\\ Op(5)!2 = 1
      """)
    guard case .bool(let result) = try evaluate(module, "Test") else {
      return XCTFail("Expected a boolean")
    }
    XCTAssertTrue(result)
  }

  func testSelectionBecomesOperatorArgument() throws {
    let module = try load("""
      EXTENDS Naturals
      Ap(F(_), x) == F(x)
      Op(a) == a + 1
      Test == Ap(Op!1, 7) = 7
      """)
    guard case .bool(let result) = try evaluate(module, "Test") else {
      return XCTFail("Expected a boolean")
    }
    XCTAssertTrue(result)
  }

  func testSelectionWrapsPreviousSelection() throws {
    let module = try load("""
      EXTENDS Naturals
      Base == <<{7, 8}, 9>>
      Op == Base!1
      P == Op!1
      """)
    let value = try evaluate(module, "P")
    let expected = Value.set(
      EnumeratedSet([.integer(7), .integer(8)], isNormalized: true))
    XCTAssertTrue(try value.isEqual(to: expected))
  }

  func testSelectionThroughParameterizedInstance() throws {
    let module = try load("""
      EXTENDS Naturals
      ---- MODULE I ----
      CONSTANT c
      Op == c = 1
      ====
      M(a) == INSTANCE I WITH c <- a
      Test == M(7)!Op!1 = 7
      """)
    guard case .bool(let result) = try evaluate(module, "Test") else {
      return XCTFail("Expected a boolean")
    }
    XCTAssertTrue(result)
  }

  func testSelectedOperatorArgumentsUseEndingArity() throws {
    let module = try load("""
      EXTENDS Naturals
      Ap(F(_)) == F(5)
      Ap2(F(_, _)) == F(1, 2)
      H(K(_)) == K(7)
      ConstH(Z(_)) == 1
      L == LET argument0(a) == a + 100 IN H(argument0)
      ---- MODULE Pure ----
      CONSTANT c, Op(_)
      THEOREM T == Op(c) = Op(c)
      Ph(K(_)) == K(c)
      E2(z) == Op(z)
      E9 == Ph(E2)
      E25(y) == Ph(E2)
      ====
      J == INSTANCE Pure WITH c <- 1, Op <- LAMBDA a : a + 1
      P(G(_)) == INSTANCE Pure WITH c <- 1, Op <- G
      Test == /\\ Ap(L!1!1) = 105
              /\\ Ap(J!E9!1) = 6
              /\\ Ap2(J!E25!1) = 3
              /\\ ConstH(P!T) = 1
      """)
    guard case .bool(let result) = try evaluate(module, "Test") else {
      return XCTFail("Expected a boolean")
    }
    XCTAssertTrue(result)
  }

  func testLetInstancePrecedesFollowingDefinition() throws {
    let module = try ModuleLoader { name in
      switch name {
      case "M":
        return """
          ---- MODULE M ----
          EXTENDS Naturals
          G == LET J == INSTANCE N WITH v <- 0
                   RECURSIVE W(_)
                   W(k) == IF k = 0 THEN J!L(0) ELSE W(k - 1)
               IN W(1)
          ====
          """
      case "N":
        return """
          ---- MODULE N ----
          EXTENDS Naturals
          VARIABLE v
          RECURSIVE R(_)
          R(n) == IF n = 0 THEN TRUE ELSE R(n - 1)
          L(n) == TRUE
          ====
          """
      default:
        return StandardModules.read(name)
      }
    }.load("M")
    guard case .bool(let result) = try evaluate(module, "G") else {
      return XCTFail("Expected a boolean")
    }
    XCTAssertTrue(result)
  }

  func testAssumeProveTheoremWithNewThroughInstance() throws {
    let modules = [
      "Base": """
        ---- MODULE Base ----
        CONSTANT c
        THEOREM Foo == ASSUME NEW y PROVE y = c
        ====
        """,
      "M": """
        ---- MODULE M ----
        ---- MODULE Base ----
        CONSTANT c
        THEOREM Foo == ASSUME NEW y PROVE y = c
        ====
        I == INSTANCE Base WITH c <- 1
        J(p) == INSTANCE Base WITH c <- p
        Op(G(_)) == 1
        X == I!Foo
        Y == J(1)!Foo
        Z == Op(J!Foo)
        INSTANCE Base WITH c <- 1
        W == Foo
        ====
        """,
    ]
    let module = try ModuleLoader { name in
      modules[name] ?? StandardModules.read(name)
    }.load("M")
    XCTAssertNotNil(module.definitions.first { $0.name == "X" })
    XCTAssertNotNil(module.definitions.first { $0.name == "W" })
  }

  func testNestedAssumeProveLabels() throws {
    let module = try load("""
      THEOREM T == ASSUME a :: ASSUME 1 = 1 PROVE 2 = 2 PROVE TRUE
      X == T!a!2
      """)
    guard case .bool(let result) = try evaluate(module, "X") else {
      return XCTFail("Expected a boolean")
    }
    XCTAssertTrue(result)
  }

  func testSelectionKeepsWrapperOperand() throws {
    let modules = [
      "Base": """
        ---- MODULE Base ----
        THEOREM Thm == ASSUME TRUE PROVE l2 :: 1 = 2
        THEOREM T3 == ASSUME TRUE PROVE Thm!l2
        ====
        """,
      "M": """
        ---- MODULE M ----
        ---- MODULE Base ----
        THEOREM Thm == ASSUME TRUE PROVE l2 :: 1 = 2
        THEOREM T3 == ASSUME TRUE PROVE Thm!l2
        ====
        I == INSTANCE Base
        X == I!T3!2!1!1
        INSTANCE Base
        Y == T3!2!1!2
        ====
        """,
    ]
    let module = try ModuleLoader { name in
      modules[name] ?? StandardModules.read(name)
    }.load("M")
    guard case .integer(let x) = try evaluate(module, "X"),
      case .integer(let y) = try evaluate(module, "Y")
    else {
      return XCTFail("Expected integers")
    }
    XCTAssertEqual(x, 1)
    XCTAssertEqual(y, 2)
  }

  func testImplicitParameterSubstitutesPlainConstant() throws {
    let module = try ModuleLoader { name in
      switch name {
      case "M":
        return """
          ---- MODULE M ----
          P(X(_)) == INSTANCE N
          ====
          """
      case "N":
        return """
          ---- MODULE N ----
          CONSTANT X
          ====
          """
      default:
        return StandardModules.read(name)
      }
    }.load("M")
    XCTAssertNotNil(module.definitions.first { $0.name == "P" })
  }

  func testNestedModuleInstanceInsideInnerModule() throws {
    let module = try load("""
      ---- MODULE Inner ----
      ---- MODULE Nested ----
      J == 1
      ====
      K == 1
      ====
      F == LET N == INSTANCE Inner IN N!K
      """)
    XCTAssertNotNil(module.definitions.first { $0.name == "F" })
  }

  func testFieldSelectorBeforeFollowingDefinitionParses() throws {
    let module = try load("""
      r == [a |-> 1]
      F == r.THEOREM
      G == [r EXCEPT !.AXIOM = 1]
      H == r.DOMAIN
      I == 1
      """)
    XCTAssertNotNil(module.definitions.first { $0.name == "H" })
  }

  func testSubstitutionFollowedByLemmaParses() throws {
    let module = try ModuleLoader { name in
      switch name {
      case "M":
        return """
          ---- MODULE M ----
          EXTENDS Integers
          ---- MODULE Inner ----
          CONSTANT G(_, _)
          ====
          I == INSTANCE Inner WITH G <- -
          LEMMA TRUE
          ====
          """
      default:
        return StandardModules.read(name)
      }
    }.load("M")
    XCTAssertNotNil(module.definitions.first { $0.name == "I" })
  }

  func testQuantifierBoundAndBodySelection() throws {
    let module = try load("""
      Op == \\A x \\in {1} : x = 2
      Test == Op!1 = {1} /\\ Op!(2) /\\ ~Op!(1)
      """)
    guard case .bool(let result) = try evaluate(module, "Test") else {
      return XCTFail("Expected a boolean")
    }
    XCTAssertTrue(result)
  }

  func testAssumeProveTheoremClauseSelection() throws {
    let module = try load("""
      THEOREM T == ASSUME 1 = 1 PROVE 2 = 2
      Test == T!1 /\\ T!2
      """)
    guard case .bool(let result) = try evaluate(module, "Test") else {
      return XCTFail("Expected a boolean")
    }
    XCTAssertTrue(result)
  }

  func testRecordSelectFieldOperand() throws {
    let module = try load("""
      Op == [a |-> 1].a
      Test == Op!1 = [a |-> 1] /\\ Op!2 = "a"
      """)
    guard case .bool(let result) = try evaluate(module, "Test") else {
      return XCTFail("Expected a boolean")
    }
    XCTAssertTrue(result)
  }

  func testLabelSelectionBindsParameter() throws {
    let module = try load("""
      Op == \\A x \\in {1} : l(x):: x = 1
      Test == Op!l(1) /\\ ~Op!l(2)
      """)
    guard case .bool(let result) = try evaluate(module, "Test") else {
      return XCTFail("Expected a boolean")
    }
    XCTAssertTrue(result)
  }

  func testLabelRequiresBoundFormalParameters() {
    XCTAssertThrowsError(
      try load("Op == \\A x \\in {1} : l:: TRUE")
    ) { error in
      XCTAssertTrue(
        (error as? SemanticError)?.message.contains("must contain formal parameter `x'.") == true,
        "Unexpected error: \(error)")
    }
  }

  func testDuplicateRecordFieldsRejected() {
    XCTAssertThrowsError(try load("Test == [a |-> 1, a |-> 2].a")) { error in
      XCTAssertTrue(
        (error as? SemanticError)?.message == "Non-unique fields in constructor.",
        "Unexpected error: \(error)")
    }
  }

  private func lintRecordFields(_ source: String) throws -> [SanyMessage] {
    let module = try parse(source, .sany)
    let generated = generateSanySpecification([
      SanyParsedSource(text: source, module: module)
    ])
    return generated.modules.filter { $0.name == "M" }.flatMap(lintSanyModule)
  }

  func testBuiltinFieldNameWarning() throws {
    let warnings = try lintRecordFields(
      "---- MODULE M ----\nTest == [TRUE |-> 2].TRUE\n====")
    XCTAssertEqual(warnings.count, 1)
    XCTAssertTrue(warnings[0].text.contains("named TRUE, located at In module --TLA+ BUILTINS--."))
  }

  func testRecordSetFieldNameWarning() throws {
    let warnings = try lintRecordFields(
      "---- MODULE M ----\nx == 1\nTest == [x : {2}] = {[x |-> 2]}\n====")
    XCTAssertEqual(warnings.count, 2)
  }


}
