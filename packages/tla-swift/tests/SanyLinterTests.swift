import XCTest

@testable import TLA

final class SanyLinterTests: XCTestCase {
  private let location = SanyLocation(
    file: "M", beginLine: 1, beginColumn: 1, endLine: 1, endColumn: 2)

  private func makeModule(id: Int, name: String) -> ModuleNode {
    ModuleNode(
      id: id, name: name, location: location, extendees: [], context: createContext(),
      constantDecls: nil, variableDecls: nil, opDefs: nil, thmOrAssDefs: nil, topLevel: [],
      definitions: [], opDefsInRecursiveSection: [], isLevelChecked: false, levelCorrect: true,
      argLevelParams: OrderedMap(), levelConstraints: OrderedMap(),
      argLevelConstraints: OrderedMap(), records: [])
  }

  private func makeOpDef(id: Int, name: String, module: ModuleNode) -> OpDefNode {
    OpDefNode(
      fields: createLevelFields(id), defKind: .userDefined, name: name, arity: 0, params: [],
      body: nil, isLocal: false, location: location, module: module, source: nil, preComments: [],
      isDefined: true, inRecursive: false, inRecursiveSection: false, recursiveSection: -1,
      letInLevel: 0, weights: [], isLeibnizArg: nil, isLeibniz: true, opLevelCond: nil,
      maxLevels: [], minMaxLevel: nil, labels: OrderedMap(), step: nil)
  }

  private func makeRecord(
    field: String, value: ExprNode, operatorSymbol: SymbolNode, id: Int
  ) -> OpApplNode {
    let name = StringNode(fields: createLevelFields(id + 1), value: field, location: location)
    let pair = OpApplNode(
      fields: createLevelFields(id + 2), operator: operatorSymbol,
      operands: [ExprNode.string(name).asExprOrOpArgNode, value.asExprOrOpArgNode],
      unbounded: nil, bounded: nil, tupleOrs: nil, ranges: [], location: location)
    return OpApplNode(
      fields: createLevelFields(id), operator: operatorSymbol,
      operands: [ExprNode.opAppl(pair).asExprOrOpArgNode],
      unbounded: nil, bounded: nil, tupleOrs: nil, ranges: [], location: location)
  }

  func testRecordFieldClash() {
    let module = makeModule(id: 1, name: "M")
    let definition = makeOpDef(id: 2, name: "foo", module: module)
    addToContext(module.context, .opDef(definition))
    let numeral = ExprNode.numeral(
      NumeralNode(fields: createLevelFields(3), value: "1", location: location))
    module.records = [
      makeRecord(field: "foo", value: numeral, operatorSymbol: .opDef(definition), id: 4)
    ]
    let warnings = lintSanyModule(module)
    XCTAssertEqual(warnings.count, 1)
    XCTAssertTrue(warnings[0].isWarning)
    XCTAssertTrue(warnings[0].text.contains("The field name \"foo\""))
    XCTAssertTrue(
      warnings[0].text.contains("located at line 1, col 1 to line 1, col 2 of module M"))
  }

  func testRecordBuiltFromDeclarationIsExempt() {
    let module = makeModule(id: 1, name: "M")
    let definition = makeOpDef(id: 2, name: "foo", module: module)
    addToContext(module.context, .opDef(definition))
    let declaration = OpDeclNode(
      fields: createLevelFields(3), name: "x", arity: 0, declKind: variableDeclKind,
      location: location, module: module)
    addToContext(module.context, .opDecl(declaration))
    let reference = ExprNode.opAppl(
      OpApplNode(
        fields: createLevelFields(4), operator: .opDecl(declaration), operands: [],
        unbounded: nil, bounded: nil, tupleOrs: nil, ranges: [], location: location))
    module.records = [
      makeRecord(field: "foo", value: reference, operatorSymbol: .opDef(definition), id: 5)
    ]
    XCTAssertTrue(lintSanyModule(module).isEmpty)
  }
}
