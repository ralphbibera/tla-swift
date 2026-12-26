import XCTest
@testable import TLA

final class SanyGenerationTests: XCTestCase {
  private final class Messages {
    var items: [SanyMessage] = []
  }

  private func generation() -> (ModuleGeneration, Messages) {
    let messages = Messages()
    var nextId = 0
    let module = ModuleNode(
      id: 0, name: "M",
      location: SanyLocation(file: "M", beginLine: 1, beginColumn: 1, endLine: 1, endColumn: 1))
    let generation = ModuleGeneration(
      builtinsByName: [:], currentModule: module,
      addError: { location, text in
        messages.items.append(SanyMessage(location: location, text: text, isWarning: false))
      },
      addWarning: { location, text in
        messages.items.append(SanyMessage(location: location, text: text, isWarning: true))
      },
      nextId: {
        nextId += 1
        return nextId
      })
    generation.contexts = [module.context]
    return (generation, messages)
  }

  func testCreatesOperatorDefinitionsAndApplications() throws {
    let (generation, messages) = generation()
    let location = SanyLocation(
      file: "M", beginLine: 2, beginColumn: 1, endLine: 2, endColumn: 5)
    let definition = createOpDef(generation, name: "Op", location: location)
    let argument = createFormalParam(
      generation, name: "x", arity: 0, location: location, isAdded: false)
    definition.params = [argument]
    definition.arity = 1
    let value = createString(generation, value: "hi", location: location)
    let application = createOpAppl(
      generation, operator: .opDef(definition), operands: [.expr(value)], location: location)
    XCTAssertEqual(application.operator.name, "Op")
    XCTAssertEqual(application.operands.count, 1)
    XCTAssertTrue(messages.items.isEmpty)
  }

  func testDefEntryRejectsOneHeir() throws {
    let token = Token(
      kind: .number, text: "1", line: 1, column: 1, endLine: 1, endColumn: 1)
    let file = SourceFile(name: "M", source: "1", tokens: [token], lineOffsets: [0, 0])
    let expression = SyntaxExpression(
      kind: .number, location: SyntaxPoint(line: 1, column: 1))
    let errors = getDefEntryErrors(file, expression)
    XCTAssertEqual(errors.map(\.message), ["DEF clause entry should describe a defined operator."])
  }

  func testDuplicateSymbolReportsConflict() {
    let (generation, messages) = generation()
    let location = SanyLocation(
      file: "M", beginLine: 2, beginColumn: 1, endLine: 2, endColumn: 5)
    let first = createFormalParam(
      generation, name: "x", arity: 0, location: location, isAdded: true)
    _ = createFormalParam(
      generation, name: "x", arity: 1, location: location, isAdded: true)
    XCTAssertEqual(first.name, "x")
    XCTAssertTrue(messages.items.contains { $0.text.contains("Multiply-defined symbol 'x'") })
  }
}
