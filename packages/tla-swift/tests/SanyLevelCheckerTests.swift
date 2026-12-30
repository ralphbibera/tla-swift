import XCTest

@testable import TLA

final class SanyLevelCheckerTests: XCTestCase {
  private let location = SanyLocation(
    file: "M", beginLine: 1, beginColumn: 1, endLine: 1, endColumn: 2)

  private func formal(_ name: String) -> FormalParamNode {
    FormalParamNode(fields: createLevelFields(100), name: name, arity: 0, location: nil)
  }

  private func application(
    _ operatorSymbol: SymbolNode,
    _ operands: [ExprNode] = [],
    id: Int = 1000,
    location: SanyLocation? = nil
  ) -> ExprNode {
    .opAppl(
      OpApplNode(
        fields: createLevelFields(id), operator: operatorSymbol,
        operands: operands.map { $0.asExprOrOpArgNode },
        unbounded: nil, bounded: nil, tupleOrs: nil, ranges: [],
        location: location ?? self.location))
  }

  private func addBuiltin(
    _ name: String, level: Int, arity: Int, maxLevels: [Int], weights: [Int], module: ModuleNode,
    id: Int
  ) -> OpDefNode {
    let params = (0..<arity).map { formal("Formal_\($0)") }
    let fields = createLevelFields(id)
    fields.level = level
    let op = OpDefNode(
      fields: fields, defKind: .builtIn, name: name, arity: arity, params: params, body: nil,
      isLocal: false, location: location, module: module, source: nil, preComments: [],
      isDefined: true, inRecursive: false, inRecursiveSection: false, recursiveSection: -1,
      letInLevel: 0, weights: weights, isLeibnizArg: nil, isLeibniz: true, opLevelCond: nil,
      maxLevels: maxLevels, minMaxLevel: nil, labels: OrderedMap(), step: nil)
    addToContext(module.context, .opDef(op))
    return op
  }

  private func addDefinition(
    _ name: String, params: [FormalParamNode] = [], body: ExprNode, module: ModuleNode, id: Int
  ) -> OpDefNode {
    let definition = OpDefNode(
      fields: createLevelFields(id), defKind: .userDefined, name: name, arity: params.count,
      params: params, body: body, isLocal: false, location: location, module: module,
      source: nil, preComments: [], isDefined: true, inRecursive: false,
      inRecursiveSection: false, recursiveSection: -1, letInLevel: 0,
      weights: params.map { _ in 0 }, isLeibnizArg: params.map { _ in true }, isLeibniz: true,
      opLevelCond: nil, maxLevels: params.map { _ in temporalLevel }, minMaxLevel: nil,
      labels: OrderedMap(), step: nil)
    addToContext(module.context, .opDef(definition))
    return definition
  }

  private func makeModule() -> (ModuleNode, OpDeclNode) {
    let module = ModuleNode(
      id: 1, name: "M", location: location, extendees: [], context: createContext(),
      constantDecls: nil, variableDecls: nil, opDefs: nil, thmOrAssDefs: nil, topLevel: [],
      definitions: [], opDefsInRecursiveSection: [], isLevelChecked: false, levelCorrect: true,
      argLevelParams: OrderedMap(), levelConstraints: OrderedMap(),
      argLevelConstraints: OrderedMap(), records: [])
    let fields = createLevelFields(2)
    fields.level = variableLevel
    let variable = OpDeclNode(
      fields: fields, name: "x", arity: 0, declKind: variableDeclKind, location: location,
      module: module)
    addToContext(module.context, .opDecl(variable))
    return (module, variable)
  }

  func testActionLevelDefinition() {
    let (module, variable) = makeModule()
    let prime = addBuiltin(
      "'", level: 2, arity: 1, maxLevels: [1], weights: [0], module: module, id: 3)
    let xPrime = application(.opDef(prime), [application(.opDecl(variable))], id: 4)
    let definition = addDefinition("F", body: xPrime, module: module, id: 5)
    let check = SanyLevelCheck(messages: SanyMessageList(), isTlc174: false)
    XCTAssertTrue(checkSanyModuleLevels(module, check))
    XCTAssertTrue(check.messages.items.isEmpty)
    XCTAssertEqual(definition.fields.level, actionLevel)
  }

  func testAssumptionMustBeConstant() {
    let (module, variable) = makeModule()
    let prime = addBuiltin(
      "'", level: 2, arity: 1, maxLevels: [1], weights: [0], module: module, id: 3)
    let xPrime = application(.opDef(prime), [application(.opDecl(variable))], id: 4)
    let assume = AssumeNode(
      fields: createLevelFields(5), definition: nil, body: xPrime, location: location)
    module.topLevel = [.assume(assume)]
    let check = SanyLevelCheck(messages: SanyMessageList(), isTlc174: false)
    XCTAssertTrue(checkSanyModuleLevels(module, check))
    XCTAssertEqual(check.messages.items.count, 1)
    XCTAssertTrue(
      check.messages.items[0].text.contains("Level error: assumptions must be level 0 (Constant)"))
    if case .location(let messageLocation)? = check.messages.items[0].location {
      XCTAssertEqual(messageLocation, location)
    } else {
      XCTFail("Expected location")
    }
  }

  func testArgumentLevelExceedsMaximum() {
    let (module, variable) = makeModule()
    let box = addBuiltin(
      "[]", level: 3, arity: 1, maxLevels: [3], weights: [0], module: module, id: 3)
    let equal = addBuiltin(
      "=", level: 0, arity: 2, maxLevels: [2, 2], weights: [1, 1], module: module, id: 4)
    let boxed = application(.opDef(box), [application(.opDecl(variable))], id: 5)
    let numeral = ExprNode.numeral(
      NumeralNode(fields: createLevelFields(6), value: "1", location: location))
    let body = application(.opDef(equal), [boxed, numeral], id: 7)
    let definition = addDefinition("F", body: body, module: module, id: 8)
    let check = SanyLevelCheck(messages: SanyMessageList(), isTlc174: false)
    XCTAssertFalse(checkSanyModuleLevels(module, check))
    XCTAssertFalse(definition.fields.levelCorrect)
    XCTAssertEqual(
      check.messages.items.map { $0.text },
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
    let check = SanyLevelCheck(messages: SanyMessageList(), isTlc174: false)
    XCTAssertFalse(checkSanyModuleLevels(module, check))
    XCTAssertTrue(
      check.messages.items.contains { $0.text == "[] followed by action not of form [A]_v." })
  }

  func testMessageLocationFormatting() {
    XCTAssertEqual(formatSanyLocation(nil as SanyMessageLocation?), "Unknown location")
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
    let message = SanyMessage(location: nil, text: "t", isWarning: false, code: nil)
    addSanyMessage(&messages, message)
    addSanyMessage(&messages, message)
    XCTAssertEqual(messages.count, 1)
  }
}
