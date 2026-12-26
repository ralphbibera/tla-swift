import XCTest
@testable import TLA

final class TraceExportTests: XCTestCase {
  private func makeModule(_ name: String, _ variables: [String]) -> (Module, [Symbol]) {
    let module = Module(name: name)
    var symbols: [Symbol] = []
    for (index, variable) in variables.enumerated() {
      let symbol = Symbol(variable, .variable, at: .unknown)
      symbol.index = index
      module.variables.append(symbol)
      symbols.append(symbol)
    }
    return (module, symbols)
  }

  private func state(_ values: [Value], _ variables: [Symbol]) -> State {
    let state = State(count: variables.count)
    for (variable, value) in zip(variables, values) {
      state.assign(value, to: variable)
    }
    return state
  }

  private func location(
    _ module: String, _ beginLine: Int, _ beginColumn: Int, _ endLine: Int, _ endColumn: Int
  ) -> Location {
    Location(
      module: module, beginLine: beginLine, beginColumn: beginColumn, endLine: endLine,
      endColumn: endColumn)
  }

  private func action(
    _ module: String, _ name: String, at location: Location, parameters: [String] = [],
    values: [Value] = []
  ) -> Action {
    let symbols = parameters.map { Symbol($0, .parameter, at: .unknown) }
    let expression = Expression(.apply, [], at: location)
    let definition = OperatorDefinition(
      name: name, parameters: symbols, body: expression, location: location, module: module,
      isLocal: false)
    var context: Context?
    for (symbol, value) in zip(symbols, values).reversed() {
      context = Context(symbol, .value(value), context)
    }
    return Action(expression, context, definition)
  }

  private func record(_ fields: [(String, Value)]) -> Value {
    .record(
      RecordValue(
        names: fields.map { InternedString.get($0.0) }, values: fields.map { $0.1 },
        isNormalized: false))
  }

  private func sequence(_ values: [Value]) -> Value { .tuple(TupleValue(values)) }

  // MARK: JSON

  func testJSONMatchesTLCForBasicTrace() throws {
    let (module, variables) = makeModule("ExportModel", ["x"])
    let next = location("ExportModel", 5, 9, 5, 27)
    let steps = [
      TraceExportStep(state: state([.integer(0)], variables)),
      TraceExportStep(
        state: state([.integer(1)], variables), action: action("ExportModel", "Next", at: next)),
      TraceExportStep(
        state: state([.integer(2)], variables), action: action("ExportModel", "Next", at: next)),
    ]
    let expected = #"{"counterexample":{"action":[[[1,{"x":0}],{"name":"Next","location":{"beginLine":5,"beginColumn":9,"endLine":5,"endColumn":27,"module":"ExportModel"}},[2,{"x":1}]],[[2,{"x":1}],{"name":"Next","location":{"beginLine":5,"beginColumn":9,"endLine":5,"endColumn":27,"module":"ExportModel"}},[3,{"x":2}]]],"state":[[1,{"x":0}],[2,{"x":1}],[3,{"x":2}]]},"vars":["x"]}"#
    XCTAssertEqual(try TraceExport(module: module, steps: steps).json(), expected)
  }

  func testJSONIncludesActionContextAndParameters() throws {
    let (module, variables) = makeModule("ActionModel", ["x"])
    let stepLocation = location("ActionModel", 5, 12, 5, 30)
    let steps = [
      TraceExportStep(state: state([.integer(0)], variables)),
      TraceExportStep(
        state: state([.integer(1)], variables),
        action: action(
          "ActionModel", "Step", at: stepLocation, parameters: ["v"], values: [.integer(0)])),
      TraceExportStep(
        state: state([.integer(2)], variables),
        action: action(
          "ActionModel", "Step", at: stepLocation, parameters: ["v"], values: [.integer(1)])),
    ]
    let expected = #"{"counterexample":{"action":[[[1,{"x":0}],{"name":"Step","location":{"beginLine":5,"beginColumn":12,"endLine":5,"endColumn":30,"module":"ActionModel"},"context":{"v":0},"parameters":["v"]},[2,{"x":1}]],[[2,{"x":1}],{"name":"Step","location":{"beginLine":5,"beginColumn":12,"endLine":5,"endColumn":30,"module":"ActionModel"},"context":{"v":1},"parameters":["v"]},[3,{"x":2}]]],"state":[[1,{"x":0}],[2,{"x":1}],[3,{"x":2}]]},"vars":["x"]}"#
    XCTAssertEqual(try TraceExport(module: module, steps: steps).json(), expected)
  }

  func testJSONNestedValuesAndEscaping() throws {
    let (module, variables) = makeModule("NestedModel", ["s"])
    let value = record([
      ("text", .string("quote\"slash\\line\n")),
      ("set", .set(EnumeratedSet([.integer(3), .integer(1), .integer(2)], isNormalized: false))),
      ("seq", sequence([.bool(true), .string("é😀")])),
      (
        "fn",
        .function(
          FunctionValue(
            interval: Interval(1, 2), values: [.integer(5), .integer(10)]))
      ),
      ("rec", record([("b", .string("a\"b")), ("a", .bool(false))])),
    ])
    let steps = [TraceExportStep(state: state([value], variables))]
    let expected = #"{"counterexample":{"action":[],"state":[[1,{"s":{"text":"quote\"slash\\line\n","set":[1,2,3],"seq":[true,"é😀"],"fn":[5,10],"rec":{"b":"a\"b","a":false}}}]]},"vars":["s"]}"#
    XCTAssertEqual(try TraceExport(module: module, steps: steps).json(), expected)
  }

  func testJSONUsesTLCScalarAndVariableOrder() throws {
    let (module, variables) = makeModule("OrderedModel", ["z", "a"])
    let steps = [
      TraceExportStep(state: state([.integer(1), .integer(2)], variables))
    ]
    let export = TraceExport(module: module, steps: steps, stateOrder: [variables[1], variables[0]])
    let expected = #"{"counterexample":{"action":[],"state":[[1,{"a":2,"z":1}]]},"vars":["z","a"]}"#
    XCTAssertEqual(try export.json(), expected)
  }

  func testJSONEscapesControlCharactersAndLineSeparators() throws {
    let (module, variables) = makeModule("LineSeparatorModel", ["s"])
    let steps = [
      TraceExportStep(
        state: state([.string("a\u{2028}b\u{2029}c\u{1}d")], variables))
    ]
    let expected = #"{"counterexample":{"action":[],"state":[[1,{"s":"a\u2028b\u2029c\u0001d"}]]},"vars":["s"]}"#
    XCTAssertEqual(try TraceExport(module: module, steps: steps).json(), expected)
  }

  func testJSONSerializesModelValuesAsStrings() throws {
    let (module, variables) = makeModule("ModelValueModel", ["v"])
    let steps = [TraceExportStep(state: state([.model(ModelValue("red"))], variables))]
    let expected = #"{"counterexample":{"action":[],"state":[[1,{"v":"red"}]]},"vars":["v"]}"#
    XCTAssertEqual(try TraceExport(module: module, steps: steps).json(), expected)
  }

  func testJSONLoopEdgeClosesLasso() throws {
    let (module, variables) = makeModule("LoopModel", ["x"])
    let next = location("LoopModel", 4, 8, 4, 24)
    let steps = [
      TraceExportStep(state: state([.integer(0)], variables)),
      TraceExportStep(
        state: state([.integer(1)], variables), action: action("LoopModel", "Next", at: next)),
    ]
    let export = TraceExport(
      module: module, steps: steps, loopStart: 1,
      loopAction: action("LoopModel", "Next", at: next))
    let expected = #"{"counterexample":{"action":[[[1,{"x":0}],{"name":"Next","location":{"beginLine":4,"beginColumn":8,"endLine":4,"endColumn":24,"module":"LoopModel"}},[2,{"x":1}]],[[2,{"x":1}],{"name":"Next","location":{"beginLine":4,"beginColumn":8,"endLine":4,"endColumn":24,"module":"LoopModel"}},[1,{"x":0}]]],"state":[[1,{"x":0}],[2,{"x":1}]]},"vars":["x"]}"#
    XCTAssertEqual(try export.json(), expected)
  }

  func testJSONUnnamedActionFallback() throws {
    let (module, variables) = makeModule("UnnamedModel", ["x"])
    let steps = [
      TraceExportStep(state: state([.integer(0)], variables)),
      TraceExportStep(state: state([.integer(1)], variables)),
    ]
    let expected = #"{"counterexample":{"action":[[[1,{"x":0}],{"name":"UnnamedAction","location":{"beginLine":0,"beginColumn":0,"endLine":0,"endColumn":0,"module":""}},[2,{"x":1}]]],"state":[[1,{"x":0}],[2,{"x":1}]]},"vars":["x"]}"#
    XCTAssertEqual(try TraceExport(module: module, steps: steps).json(), expected)
  }

  func testEmptyTrace() throws {
    let (module, _) = makeModule("EmptyModel", ["x"])
    let export = TraceExport(module: module, steps: [])
    XCTAssertEqual(
      try export.json(),
      #"{"counterexample":{"action":[],"state":[]},"vars":["x"]}"#)
    XCTAssertEqual(try export.dot(), "digraph MyGraph {}")
  }

  // MARK: DOT

  func testDOTMatchesTLCForBasicTrace() throws {
    let (module, variables) = makeModule("ExportModel", ["x"])
    let next = location("ExportModel", 5, 9, 5, 27)
    let steps = [
      TraceExportStep(state: state([.integer(0)], variables)),
      TraceExportStep(
        state: state([.integer(1)], variables), action: action("ExportModel", "Next", at: next)),
      TraceExportStep(
        state: state([.integer(2)], variables), action: action("ExportModel", "Next", at: next)),
    ]
    let expected = #"digraph MyGraph {1883440534516013748[label="0\n"];4443823620796560082[label="1\n"];-5202377567316465109[label="2\n"];1883440534516013748->4443823620796560082[label="Next"];4443823620796560082->-5202377567316465109[label="Next"];}"#
    XCTAssertEqual(try TraceExport(module: module, steps: steps).dot(), expected)
  }

  func testDOTFingerprintAndLabelOrderForMultipleVariables() throws {
    try CheckSession.$current.withValue(CheckSession(reporter: Reporter { _ in })) {
      let (module, variables) = makeModule("OrderedModel", ["z", "a"])
      let steps = [TraceExportStep(state: state([.integer(1), .integer(2)], variables))]
      let expected = #"digraph MyGraph {-715773503164359230[label="2\n1\n"];}"#
      XCTAssertEqual(try TraceExport(module: module, steps: steps).dot(), expected)
    }
  }

  func testDOTLabelsNestedValuesLikeTLC() throws {
    let (module, variables) = makeModule("NestedModel", ["s"])
    let value = record([
      ("text", .string("quote\"slash\\line\n")),
      ("set", .set(EnumeratedSet([.integer(3), .integer(1), .integer(2)], isNormalized: false))),
      ("seq", sequence([.bool(true), .string("é😀")])),
      (
        "fn",
        .function(
          FunctionValue(
            interval: Interval(1, 2), values: [.integer(5), .integer(10)]))
      ),
      ("rec", record([("b", .string("a\"b")), ("a", .bool(false))])),
    ])
    let data = state([value], variables)
    let expected = #""[text |-> \"quote\\\"slash\\\\line\\n\", set |-> {1, 2, 3}, seq |-> <<TRUE, \"é😀\">>, fn |-> <<5, 10>>, rec |-> [b |-> \"a\\\"b\", a |-> FALSE]]\n""#
    XCTAssertEqual(try TraceExport.dotNodeLabel(for: data, variables: variables), expected)
    let dot = try TraceExport(module: module, steps: [TraceExportStep(state: data)]).dot()
    XCTAssertFalse(dot.isEmpty)
  }

  // MARK: Negative and edge cases

  func testJSONRejectsUnsupportedValue() {
    let (module, variables) = makeModule("UnsupportedModel", ["x"])
    let steps = [
      TraceExportStep(state: state([.infinite(InfiniteSet(.naturals))], variables))
    ]
    XCTAssertThrowsError(try TraceExport(module: module, steps: steps).json()) { error in
      XCTAssertEqual(error as? TraceExportError, TraceExportError.unsupportedValue("Nat"))
    }
  }

  func testDOTRejectsUnsupportedValue() {
    let (module, variables) = makeModule("UnsupportedModel", ["x"])
    let steps = [
      TraceExportStep(state: state([.infinite(InfiniteSet(.naturals))], variables))
    ]
    XCTAssertThrowsError(try TraceExport(module: module, steps: steps).dot()) { error in
      XCTAssertTrue(error is EvaluationError)
    }
  }

  func testJSONRejectsMissingVariableValue() {
    let (module, variables) = makeModule("MissingModel", ["x"])
    let steps = [TraceExportStep(state: State(count: variables.count))]
    XCTAssertThrowsError(try TraceExport(module: module, steps: steps).json()) { error in
      XCTAssertEqual(error as? TraceExportError, TraceExportError.missingVariable("x"))
    }
  }

  func testRejectsInvalidFingerprintPolynomial() {
    let (module, variables) = makeModule("PolynomialModel", ["x"])
    let steps = [TraceExportStep(state: state([.integer(0)], variables))]
    let export = TraceExport(module: module, steps: steps, fingerprintPolynomial: 131)
    XCTAssertThrowsError(try export.dot()) { error in
      XCTAssertEqual(error as? TraceExportError, TraceExportError.invalidFingerprintPolynomial(131))
    }
  }

  func testRejectsInvalidLoopStart() {
    let (module, variables) = makeModule("LoopRangeModel", ["x"])
    let steps = [TraceExportStep(state: state([.integer(0)], variables))]
    let export = TraceExport(module: module, steps: steps, loopStart: 2)
    XCTAssertThrowsError(try export.json()) { error in
      XCTAssertEqual(error as? TraceExportError, TraceExportError.invalidLoopStart(2))
    }
    XCTAssertThrowsError(try export.dot()) { error in
      XCTAssertEqual(error as? TraceExportError, TraceExportError.invalidLoopStart(2))
    }
  }
}
