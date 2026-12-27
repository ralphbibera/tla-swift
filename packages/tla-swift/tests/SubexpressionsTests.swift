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

  func testBuiltinFieldNameWarning() throws {
    let loader = ModuleLoader { name in
      name == "M" ? "---- MODULE M ----\nTest == [TRUE |-> 2].TRUE\n====" : StandardModules.read(name)
    }
    _ = try loader.load("M")
    XCTAssertEqual(loader.lintWarnings.count, 1)
    XCTAssertTrue(loader.lintWarnings[0].message.contains("named TRUE, located at In module --TLA+ BUILTINS--."))
  }

  func testRecordSetFieldNameWarning() throws {
    let loader = ModuleLoader { name in
      name == "M"
        ? "---- MODULE M ----\nx == 1\nTest == [x : {2}] = {[x |-> 2]}\n===="
        : StandardModules.read(name)
    }
    _ = try loader.load("M")
    XCTAssertEqual(loader.lintWarnings.count, 2)
  }


}
