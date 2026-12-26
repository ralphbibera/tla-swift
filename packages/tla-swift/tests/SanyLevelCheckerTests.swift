import XCTest
@testable import TLA

final class SanyLevelCheckerTests: XCTestCase {
  private let location = SanyLocation(
    file: "M", beginLine: 1, beginColumn: 1, endLine: 1, endColumn: 2)

  private func formal(_ name: String) -> FormalParamNode {
    FormalParamNode(id: 100, name: name, arity: 0, location: nil)
  }

  private func application(
    _ operatorSymbol: SymbolNode,
    _ operands: [ExprNode] = [],
    id: Int = 1000,
    location: SanyLocation? = nil
  ) -> ExprNode {
    .opAppl(
      OpApplNode(
        id: id, operator: operatorSymbol,
        operands: operands.map { ExprOrOpArgNode.expr($0) },
        location: location ?? self.location))
  }

  private func addBuiltin(
    _ name: String, level: Int, arity: Int, maxLevels: [Int], weights: [Int], module: ModuleNode,
    id: Int
  ) -> OpDefNode {
    let params = (0..<arity).map { formal("Formal_\($0)") }
    let op = OpDefNode(
      id: id, name: name, arity: arity, params: params, location: location, module: module)
    op.defKind = .builtIn
    op.level = level
    op.maxLevels = maxLevels
    op.weights = weights
    addToContext(module.context, .opDef(op))
    return op
  }

  private func addDefinition(
    _ name: String, params: [FormalParamNode] = [], body: ExprNode, module: ModuleNode, id: Int
  ) -> OpDefNode {
    let definition = OpDefNode(
      id: id, name: name, arity: params.count, params: params, body: body, location: location,
      module: module)
    definition.weights = params.map { _ in 0 }
    definition.maxLevels = params.map { _ in TEMPORAL_LEVEL }
    definition.isLeibnizArg = params.map { _ in true }
    addToContext(module.context, .opDef(definition))
    return definition
  }

  private func makeModule() -> (ModuleNode, OpDeclNode) {
    let module = ModuleNode(id: 1, name: "M", location: location)
    let variable = OpDeclNode(
      id: 2, name: "x", arity: 0, declKind: VARIABLE_DECL_KIND, location: location, module: module)
    variable.level = VARIABLE_LEVEL
    addToContext(module.context, .opDecl(variable))
    return (module, variable)
  }

  func testActionLevelDefinition() {
    let (module, variable) = makeModule()
    let prime = addBuiltin(
      "'", level: 2, arity: 1, maxLevels: [1], weights: [0], module: module, id: 3)
    let xPrime = application(.opDef(prime), [application(.opDecl(variable))], id: 4)
    let definition = addDefinition("F", body: xPrime, module: module, id: 5)
    let check = LevelCheck()
    XCTAssertTrue(checkModuleLevels(module, check))
    XCTAssertEqual(check.messages, [])
    XCTAssertEqual(definition.level, ACTION_LEVEL)
  }

  func testAssumptionMustBeConstant() {
    let (module, variable) = makeModule()
    let prime = addBuiltin(
      "'", level: 2, arity: 1, maxLevels: [1], weights: [0], module: module, id: 3)
    let xPrime = application(.opDef(prime), [application(.opDecl(variable))], id: 4)
    let assume = AssumeNode(id: 5, body: xPrime, location: location)
    module.topLevel = [.assume(assume)]
    let check = LevelCheck()
    XCTAssertTrue(checkModuleLevels(module, check))
    XCTAssertEqual(check.messages.count, 1)
    XCTAssertTrue(
      check.messages[0].text.contains("Level error: assumptions must be level 0 (Constant)"))
    XCTAssertEqual(check.messages[0].location, .location(location))
  }

  func testArgumentLevelExceedsMaximum() {
    let (module, variable) = makeModule()
    let box = addBuiltin(
      "[]", level: 3, arity: 1, maxLevels: [3], weights: [0], module: module, id: 3)
    let equal = addBuiltin(
      "=", level: 0, arity: 2, maxLevels: [2, 2], weights: [1, 1], module: module, id: 4)
    let boxed = application(.opDef(box), [application(.opDecl(variable))], id: 5)
    let numeral = ExprNode.numeral(NumeralNode(id: 6, value: "1", location: location))
    let body = application(.opDef(equal), [boxed, numeral], id: 7)
    let definition = addDefinition("F", body: body, module: module, id: 8)
    let check = LevelCheck()
    XCTAssertFalse(checkModuleLevels(module, check))
    XCTAssertFalse(definition.levelCorrect)
    XCTAssertEqual(
      check.messages.map { $0.text },
      [
        "Level error in applying operator =:\nThe level of argument 1 exceeds the maximum level allowed by the operator."
      ])
  }

  func testBoxedActionCheck() {
    let (module, variable) = makeModule()
    let prime = addBuiltin(
      "'", level: 2, arity: 1, maxLevels: [1], weights: [0], module: module, id: 3)
    let box = addBuiltin(
      "[]", level: 3, arity: 1, maxLevels: [3], weights: [0], module: module, id: 4)
    let xPrime = application(.opDef(prime), [application(.opDecl(variable))], id: 5)
    let body = application(.opDef(box), [xPrime], id: 6)
    _ = addDefinition("F", body: body, module: module, id: 7)
    let check = LevelCheck()
    XCTAssertFalse(checkModuleLevels(module, check))
    XCTAssertTrue(
      check.messages.contains { $0.text == "[] followed by action not of form [A]_v." })
  }

  func testMessageLocationFormatting() {
    XCTAssertEqual(formatSanyLocation(.unknown), "Unknown location")
    XCTAssertEqual(formatSanyLocation(.module("M")), "In module M")
    XCTAssertEqual(
      formatSanyLocation(
        .location(
          SanyLocation(file: "M", beginLine: 0, beginColumn: 0, endLine: 0, endColumn: 0))),
      "In module M")
    XCTAssertEqual(
      formatSanyLocation(
        .location(
          SanyLocation(file: "M", beginLine: 1, beginColumn: 2, endLine: 3, endColumn: 4))),
      "line 1, col 2 to line 3, col 4 of module M")
    var messages: [SanyMessage] = []
    let message = SanyMessage(location: .unknown, text: "t", isWarning: false, code: nil)
    addSanyMessage(&messages, message)
    addSanyMessage(&messages, message)
    XCTAssertEqual(messages.count, 1)
  }
}
