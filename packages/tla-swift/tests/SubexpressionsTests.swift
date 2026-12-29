import XCTest

@testable import TLA
import class TLA.Expression

private func evaluateModuleExpression(_ expression: Expression, _ context: Context) throws -> Value {
  try evaluate(expression, context)
}

final class SubexpressionsTests: XCTestCase {
  func testTrailingOperandSelectorSplitsQualifiedName() {
    let selectors = getNameSelectors("L!G!1", [], nil)
    XCTAssertEqual(selectors.count, 3)
    XCTAssertEqual(selectors[0].kind, .name)
    XCTAssertEqual(selectors[0].name, "L")
    XCTAssertEqual(selectors[1].kind, .name)
    XCTAssertEqual(selectors[1].name, "G")
    XCTAssertEqual(selectors[2].kind, .operand)
    if case .number(let number)? = selectors[2].operand {
      XCTAssertEqual(number, 1)
    } else {
      XCTFail("Expected operand number 1")
    }
  }

  func testOperandSelectionPreservesSubstitutionWrapper() {
    let location = Point(line: 2, column: 1)
    let first = Expression(kind: .number, location: location)
    let second = Expression(kind: .number, location: location)
    let body = Expression(kind: .apply, location: location)
    body.args = [first, second]
    let frame = Expression(kind: .letIn, location: location)
    let wrapped = withSubstitutionFrames(body, [frame])
    let operands = getOperands(wrapped)
    XCTAssertTrue(operands?.first === first)
    XCTAssertTrue(substitutionFrames.get(wrapped)?.first === frame)
  }
}

final class SubexpressionResolutionTests: XCTestCase {
  private func loadEnv(_ modules: [String: String], root: String = "M") throws -> Specification {
    let source = modules[root] ?? ""
    let loader: ModuleLoader = { name in modules[name] }
    return try createEnvironment(
      try parseConfig("", .master),
      EnvironmentOptions(
        source: .text(source), loadModule: loader, print: { _ in }, files: FileSystem()))
  }

  private func load(_ body: String) throws -> Specification {
    try loadEnv(["M": "---- MODULE M ----\n\(body)\n===="])
  }

  private func hasDefinition(_ spec: Specification, _ name: String) -> Bool {
    guard let key = spec.environment.rootKeys.get(name) else { return false }
    return spec.environment.definitions.get(key) != nil
  }

  private func evaluate(_ spec: Specification, _ name: String) throws -> Value {
    guard let key = spec.environment.rootKeys.get(name),
      let definition = spec.environment.definitions.get(key)
    else {
      XCTFail("Missing definition \(name)")
      return .boolean(false)
    }
    return try evaluateModuleExpression(
      definition.body,
      Context(environment: spec.environment, scope: nil, state: emptyState, next: nil))
  }

  func testOperandOfParameterizedDefinition() throws {
    let spec = try load(
      """
      EXTENDS Naturals
      Op(a) == a + 1
      Test == Op(5)!1 = 5 /\\ Op(5)!2 = 1
      """)
    guard case .boolean(let result) = try evaluate(spec, "Test") else {
      return XCTFail("Expected a boolean")
    }
    XCTAssertTrue(result)
  }

  func testSelectionBecomesOperatorArgument() throws {
    let spec = try load(
      """
      EXTENDS Naturals
      Ap(F(_), x) == F(x)
      Op(a) == a + 1
      Test == Ap(Op!1, 7) = 7
      """)
    guard case .boolean(let result) = try evaluate(spec, "Test") else {
      return XCTFail("Expected a boolean")
    }
    XCTAssertTrue(result)
  }

  func testSelectionWrapsPreviousSelection() throws {
    let spec = try load(
      """
      EXTENDS Naturals
      Base == <<{7, 8}, 9>>
      Op == Base!1
      P == Op!1
      """)
    let value = try evaluate(spec, "P")
    let expected = Value.object(try createSet(ValueArray([.number(7), .number(8)])))
    XCTAssertTrue(try isEqualLikeTlc(value, expected))
  }

  func testSelectionThroughParameterizedInstance() throws {
    let spec = try load(
      """
      EXTENDS Naturals
      ---- MODULE I ----
      CONSTANT c
      Op == c = 1
      ====
      M(a) == INSTANCE I WITH c <- a
      Test == M(7)!Op!1 = 7
      """)
    guard case .boolean(let result) = try evaluate(spec, "Test") else {
      return XCTFail("Expected a boolean")
    }
    XCTAssertTrue(result)
  }

  func testSelectedOperatorArgumentsUseEndingArity() throws {
    let spec = try load(
      """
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
    guard case .boolean(let result) = try evaluate(spec, "Test") else {
      return XCTFail("Expected a boolean")
    }
    XCTAssertTrue(result)
  }

  func testLetInstancePrecedesFollowingDefinition() throws {
    let spec = try loadEnv([
      "M": """
      ---- MODULE M ----
      EXTENDS Naturals
      G == LET J == INSTANCE N WITH v <- 0
               RECURSIVE W(_)
               W(k) == IF k = 0 THEN J!L(0) ELSE W(k - 1)
           IN W(1)
      ====
      """,
      "N": """
      ---- MODULE N ----
      EXTENDS Naturals
      VARIABLE v
      RECURSIVE R(_)
      R(n) == IF n = 0 THEN TRUE ELSE R(n - 1)
      L(n) == TRUE
      ====
      """,
    ])
    guard case .boolean(let result) = try evaluate(spec, "G") else {
      return XCTFail("Expected a boolean")
    }
    XCTAssertTrue(result)
  }

  func testAssumeProveTheoremWithNewThroughInstance() throws {
    let spec = try loadEnv([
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
    ])
    XCTAssertTrue(hasDefinition(spec, "X"))
    XCTAssertTrue(hasDefinition(spec, "W"))
  }

  func testNestedAssumeProveLabels() throws {
    let spec = try load(
      """
      THEOREM T == ASSUME a :: ASSUME 1 = 1 PROVE 2 = 2 PROVE TRUE
      X == T!a!2
      """)
    guard case .boolean(let result) = try evaluate(spec, "X") else {
      return XCTFail("Expected a boolean")
    }
    XCTAssertTrue(result)
  }

  func testSelectionKeepsWrapperOperand() throws {
    let spec = try loadEnv([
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
    ])
    guard case .number(let x) = try evaluate(spec, "X"),
      case .number(let y) = try evaluate(spec, "Y")
    else {
      return XCTFail("Expected integers")
    }
    XCTAssertEqual(x, 1)
    XCTAssertEqual(y, 2)
  }

  func testImplicitParameterSubstitutesPlainConstant() throws {
    let spec = try loadEnv([
      "M": """
      ---- MODULE M ----
      P(X(_)) == INSTANCE N
      ====
      """,
      "N": """
      ---- MODULE N ----
      CONSTANT X
      ====
      """,
    ])
    XCTAssertTrue(hasDefinition(spec, "P"))
  }

  func testNestedModuleInstanceInsideInnerModule() throws {
    let spec = try load(
      """
      ---- MODULE Inner ----
      ---- MODULE Nested ----
      J == 1
      ====
      K == 1
      ====
      F == LET N == INSTANCE Inner IN N!K
      """)
    XCTAssertTrue(hasDefinition(spec, "F"))
  }

  func testFieldSelectorBeforeFollowingDefinitionParses() throws {
    let spec = try load(
      """
      r == [a |-> 1]
      F == r.THEOREM
      G == [r EXCEPT !.AXIOM = 1]
      H == r.DOMAIN
      I == 1
      """)
    XCTAssertTrue(hasDefinition(spec, "H"))
  }

  func testSubstitutionFollowedByLemmaParses() throws {
    let spec = try loadEnv([
      "M": """
      ---- MODULE M ----
      EXTENDS Integers
      ---- MODULE Inner ----
      CONSTANT G(_, _)
      ====
      I == INSTANCE Inner WITH G <- -
      LEMMA TRUE
      ====
      """
    ])
    XCTAssertTrue(hasDefinition(spec, "I"))
  }

  func testQuantifierBoundAndBodySelection() throws {
    let spec = try load(
      """
      Op == \\A x \\in {1} : x = 2
      Test == Op!1 = {1} /\\ Op!(2) /\\ ~Op!(1)
      """)
    guard case .boolean(let result) = try evaluate(spec, "Test") else {
      return XCTFail("Expected a boolean")
    }
    XCTAssertTrue(result)
  }

  func testAssumeProveTheoremClauseSelection() throws {
    let spec = try load(
      """
      THEOREM T == ASSUME 1 = 1 PROVE 2 = 2
      Test == T!1 /\\ T!2
      """)
    guard case .boolean(let result) = try evaluate(spec, "Test") else {
      return XCTFail("Expected a boolean")
    }
    XCTAssertTrue(result)
  }

  func testRecordSelectFieldOperand() throws {
    let spec = try load(
      """
      Op == [a |-> 1].a
      Test == Op!1 = [a |-> 1] /\\ Op!2 = "a"
      """)
    guard case .boolean(let result) = try evaluate(spec, "Test") else {
      return XCTFail("Expected a boolean")
    }
    XCTAssertTrue(result)
  }

  func testLabelSelectionBindsParameter() throws {
    let spec = try load(
      """
      Op == \\A x \\in {1} : l(x):: x = 1
      Test == Op!l(1) /\\ ~Op!l(2)
      """)
    guard case .boolean(let result) = try evaluate(spec, "Test") else {
      return XCTFail("Expected a boolean")
    }
    XCTAssertTrue(result)
  }

  func testLabelRequiresBoundFormalParameters() {
    XCTAssertThrowsError(
      try load("Op == \\A x \\in {1} : l:: TRUE")
    ) { error in
      XCTAssertTrue(
        ((error as? TlaError).map { try? $0.message } ?? nil)?
          .contains("must contain formal parameter `x'.") == true,
        "Unexpected error: \(error)")
    }
  }

  func testDuplicateRecordFieldsRejected() {
    XCTAssertThrowsError(try load("Test == [a |-> 1, a |-> 2].a")) { error in
      XCTAssertTrue(
        ((error as? TlaError).map { try? $0.message } ?? nil)
          == "Non-unique fields in constructor.",
        "Unexpected error: \(error)")
    }
  }

  private func lintRecordFields(_ source: String) throws -> [SanyMessage] {
    let tokens = try tokenize(source)
    let module = try parse(source, .sany, sourceTokens: tokens)
    let generated = try generateSanySpecification([
      ParsedSource(text: source, module: module, tokens: tokens)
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
