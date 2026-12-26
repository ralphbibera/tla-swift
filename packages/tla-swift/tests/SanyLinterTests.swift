import XCTest
@testable import TLA

final class SanyLinterTests: XCTestCase {
  private let location = SanyLocation(
    file: "M", beginLine: 1, beginColumn: 1, endLine: 1, endColumn: 2)

  private func makeRecord(
    field: String, value: ExprNode, operatorSymbol: SymbolNode, id: Int
  ) -> OpApplNode {
    let name = StringNode(id: id + 1, value: field, location: location)
    let pair = OpApplNode(
      id: id + 2, operator: operatorSymbol,
      operands: [.expr(.string(name)), .expr(value)],
      location: location)
    return OpApplNode(
      id: id, operator: operatorSymbol, operands: [.expr(.opAppl(pair))], location: location)
  }

  func testRecordFieldClash() {
    let module = ModuleNode(id: 1, name: "M", location: location)
    let definition = OpDefNode(id: 2, name: "foo", location: location, module: module)
    addToContext(module.context, .opDef(definition))
    let numeral = ExprNode.numeral(NumeralNode(id: 3, value: "1", location: location))
    module.records = [
      makeRecord(field: "foo", value: numeral, operatorSymbol: .opDef(definition), id: 4)
    ]
    let warnings = lintSanyModule(module)
    XCTAssertEqual(warnings.count, 1)
    XCTAssertTrue(warnings[0].isWarning)
    XCTAssertTrue(warnings[0].text.contains("The field name \"foo\""))
    XCTAssertTrue(warnings[0].text.contains("located at line 1, col 1 to line 1, col 2 of module M"))
  }

  func testRecordBuiltFromDeclarationIsExempt() {
    let module = ModuleNode(id: 1, name: "M", location: location)
    let definition = OpDefNode(id: 2, name: "foo", location: location, module: module)
    addToContext(module.context, .opDef(definition))
    let declaration = OpDeclNode(
      id: 3, name: "x", arity: 0, declKind: VARIABLE_DECL_KIND, location: location, module: module)
    addToContext(module.context, .opDecl(declaration))
    let reference = ExprNode.opAppl(
      OpApplNode(id: 4, operator: .opDecl(declaration), location: location))
    module.records = [
      makeRecord(field: "foo", value: reference, operatorSymbol: .opDef(definition), id: 5)
    ]
    XCTAssertEqual(lintSanyModule(module), [])
  }
}
