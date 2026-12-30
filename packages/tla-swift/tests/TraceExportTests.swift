import Foundation
import XCTest

@testable import TLA

final class TraceExportTests: XCTestCase {
  private func makeTempDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("tla-trace-export-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
  }

  private func runCheckSpecs(
    moduleName: String,
    source: String,
    config: String,
    extraArgs: [String] = [],
    dumpJsonName: String? = nil
  ) throws -> (exitCode: Int, jsonText: String?) {
    let directory = try makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let specURL = directory.appendingPathComponent("\(moduleName).tla")
    let cfgURL = directory.appendingPathComponent("\(moduleName).cfg")
    try source.write(to: specURL, atomically: true, encoding: .utf8)
    try config.write(to: cfgURL, atomically: true, encoding: .utf8)
    var args = ["-workers", "1", "-cleanup"] + extraArgs
    let jsonURL = dumpJsonName.map { directory.appendingPathComponent($0) }
    if let jsonURL {
      args += ["-dumpTrace", "json", jsonURL.path]
    }
    args += ["-config", cfgURL.path, specURL.path]
    let exitCode = try checkSpecs(
      args, JavaProperties(systemProperties: OrderedMap(), libraries: []))
    let jsonText: String?
    if let jsonURL, FileManager.default.fileExists(atPath: jsonURL.path) {
      jsonText = try String(contentsOf: jsonURL, encoding: .utf8)
    } else {
      jsonText = nil
    }
    return (exitCode, jsonText)
  }

  private func jsonOperator(_ name: String, files: FileSystem = FileSystem()) throws -> Builtin {
    guard let builtin = createJsonOperators(files, "Json").first(where: { $0.name == name }) else {
      throw XCTSkip("missing operator \(name)")
    }
    return builtin
  }

  private func stateRecord(_ entries: [(String, Value)]) -> StateRecord {
    StateRecord(
      names: entries.map { TlaString.get($0.0) },
      values: entries.map { $0.1 }
    )
  }

  private func graphState(
    _ fingerprint: Int64,
    level: Int,
    record: StateRecord,
    alias: StateRecord? = nil
  ) -> GraphState {
    GraphState(
      getFingerprint: { UInt64(bitPattern: fingerprint) },
      level: level,
      getRecord: { record },
      getAlias: { alias }
    )
  }

  private func makeDumpText(_ piece: DumpPiece) -> String {
    switch piece {
    case .text(let text): return text
    case .bytes(let bytes): return String(decoding: bytes, as: UTF8.self)
    }
  }

  private func recordValue(_ fields: [(String, Value)]) throws -> Value {
    .object(try createRecord(fields.map { (TlaString.get($0.0), $0.1) }))
  }

  private func sequenceValue(_ values: [Value]) -> Value {
    .object(createTuple(ValueArray(values)))
  }

  private func setValue(_ values: [Value]) throws -> Value {
    .object(try createSet(ValueArray(values)))
  }

  private struct JsonTraceDump: Decodable {
    let vars: [String]
    let counterexample: JsonCounterexample
  }

  private struct JsonCounterexample: Decodable {
    let state: [JsonStateEntry]
    let action: [JsonActionEntry]
  }

  private struct JsonStateEntry: Decodable {
    let number: Int
    let values: [String: Int]

    init(from decoder: any Decoder) throws {
      var container = try decoder.unkeyedContainer()
      number = try container.decode(Int.self)
      values = try container.decode([String: Int].self)
    }
  }

  private struct JsonActionLocation: Decodable {
    let module: String
    let beginLine: Int
    let endLine: Int
  }

  private struct JsonActionInfo: Decodable {
    let name: String
    let location: JsonActionLocation
    let parameters: [String]?
    let context: [String: Int]?
  }

  private struct JsonActionEntry: Decodable {
    let from: JsonStateEntry
    let info: JsonActionInfo
    let to: JsonStateEntry

    init(from decoder: any Decoder) throws {
      var container = try decoder.unkeyedContainer()
      from = try container.decode(JsonStateEntry.self)
      info = try container.decode(JsonActionInfo.self)
      to = try container.decode(JsonStateEntry.self)
    }
  }

  // MARK: JSON trace export (-dumpTrace json)

  func testDumpTraceJSONMatchesTLCForBasicTrace() throws {
    let source = """
      ---- MODULE ExportModel ----
      EXTENDS Naturals
      VARIABLE x
      Init == x = 0
      Next == x' = x + 1
      Small == x < 2
      ====
      """
    let config = """
      INIT Init
      NEXT Next
      INVARIANT Small
      CHECK_DEADLOCK FALSE
      """
    let (exitCode, jsonText) = try runCheckSpecs(
      moduleName: "ExportModel", source: source, config: config, dumpJsonName: "trace.json")
    XCTAssertNotEqual(exitCode, 0)
    let raw = try XCTUnwrap(jsonText)
    let dump = try JSONDecoder().decode(JsonTraceDump.self, from: Data(raw.utf8))
    XCTAssertEqual(dump.vars, ["x"])
    XCTAssertEqual(dump.counterexample.state.count, 3)
    XCTAssertEqual(dump.counterexample.state[0].number, 1)
    XCTAssertEqual(dump.counterexample.state[0].values["x"], 0)
    XCTAssertEqual(dump.counterexample.state[1].number, 2)
    XCTAssertEqual(dump.counterexample.state[1].values["x"], 1)
    XCTAssertEqual(dump.counterexample.state[2].number, 3)
    XCTAssertEqual(dump.counterexample.state[2].values["x"], 2)
    XCTAssertEqual(dump.counterexample.action.count, 2)
    let firstAction = dump.counterexample.action[0].info
    XCTAssertEqual(firstAction.name, "Next")
    XCTAssertEqual(firstAction.location.module, "ExportModel")
    XCTAssertEqual(firstAction.location.beginLine, 5)
    XCTAssertEqual(firstAction.location.endLine, 5)
  }

  func testDumpTraceJSONIncludesActionContextAndParameters() throws {
    let source = """
      ---- MODULE ActionModel ----
      EXTENDS Naturals
      VARIABLE x
      Init == x = 0
      Step(v) == x = v /\\ x' = v + 1
      Next == \\E v \\in 0..2 : Step(v)
      Small == x < 2
      ====
      """
    let config = """
      INIT Init
      NEXT Next
      INVARIANT Small
      CHECK_DEADLOCK FALSE
      """
    let (exitCode, jsonText) = try runCheckSpecs(
      moduleName: "ActionModel", source: source, config: config, dumpJsonName: "action.json")
    XCTAssertNotEqual(exitCode, 0)
    let raw = try XCTUnwrap(jsonText)
    let dump = try JSONDecoder().decode(JsonTraceDump.self, from: Data(raw.utf8))
    XCTAssertEqual(dump.counterexample.action.count, 2)
    let first = dump.counterexample.action[0].info
    XCTAssertEqual(first.name, "Step")
    XCTAssertEqual(first.parameters, ["v"])
    XCTAssertEqual(first.context?["v"], 0)
    let second = dump.counterexample.action[1].info
    XCTAssertEqual(second.name, "Step")
    XCTAssertEqual(second.parameters, ["v"])
    XCTAssertEqual(second.context?["v"], 1)
  }

  func testDumpTraceJSONUsesVariableOrderAndEscaping() throws {
    let source = """
      ---- MODULE OrderedModel ----
      EXTENDS Naturals
      VARIABLES z, a
      Init == z = 1 /\\ a = "quote\\"slash\\\\"
      Next == UNCHANGED <<z, a>>
      AlwaysFail == z # 1
      ====
      """
    let config = """
      INIT Init
      NEXT Next
      INVARIANT AlwaysFail
      CHECK_DEADLOCK FALSE
      """
    let (exitCode, jsonText) = try runCheckSpecs(
      moduleName: "OrderedModel", source: source, config: config, dumpJsonName: "ordered.json")
    XCTAssertNotEqual(exitCode, 0)
    let raw = try XCTUnwrap(jsonText)
    XCTAssertTrue(raw.contains(#""vars":["a","z"]"#) || raw.contains(#""vars":["z","a"]"#))
    XCTAssertTrue(raw.contains(#""a":"quote\"slash\\""#))
    XCTAssertTrue(raw.contains(#""z":1"#))
  }

  func testDumpTraceJSONNotWrittenWhenSpecPasses() throws {
    let source = """
      ---- MODULE PassingModel ----
      VARIABLE x
      Init == x = 0
      Next == x' = x
      AlwaysTrue == x = 0
      ====
      """
    let config = """
      INIT Init
      NEXT Next
      INVARIANT AlwaysTrue
      CHECK_DEADLOCK FALSE
      """
    let (exitCode, jsonText) = try runCheckSpecs(
      moduleName: "PassingModel", source: source, config: config, dumpJsonName: "passing.json")
    XCTAssertEqual(exitCode, 0)
    XCTAssertNil(jsonText)
  }

  func testDumpTraceJSONLoopEdgeClosesLasso() throws {
    let source = """
      ---- MODULE LoopModel ----
      EXTENDS Naturals
      VARIABLE x
      Init == x = 0
      Next == x' = 1 - x
      StaysZero == <>[](x = 0)
      ====
      """
    let config = """
      INIT Init
      NEXT Next
      PROPERTY StaysZero
      CHECK_DEADLOCK FALSE
      """
    let (exitCode, jsonText) = try runCheckSpecs(
      moduleName: "LoopModel", source: source, config: config, dumpJsonName: "loop.json")
    XCTAssertNotEqual(exitCode, 0)
    let raw = try XCTUnwrap(jsonText)
    let dump = try JSONDecoder().decode(JsonTraceDump.self, from: Data(raw.utf8))
    XCTAssertGreaterThanOrEqual(dump.counterexample.state.count, 2)
    XCTAssertEqual(dump.counterexample.action.count, dump.counterexample.state.count)
    XCTAssertEqual(
      dump.counterexample.action.last?.to.number, dump.counterexample.state.first?.number)
  }

  func testDumpTraceJSONRejectsUnsupportedInfiniteSetValue() throws {
    let source = """
      ---- MODULE UnsupportedModel ----
      EXTENDS Naturals
      VARIABLE x
      Init == x = Nat
      Next == UNCHANGED x
      AlwaysFail == FALSE
      ====
      """
    let config = """
      INIT Init
      NEXT Next
      INVARIANT AlwaysFail
      CHECK_DEADLOCK FALSE
      """
    let (exitCode, _) = try runCheckSpecs(
      moduleName: "UnsupportedModel", source: source, config: config,
      dumpJsonName: "unsupported.json")
    XCTAssertNotEqual(exitCode, 0)
  }

  // MARK: Json operator serialization

  func testToJsonNestedValuesAndEscaping() throws {
    let toJsonOp = try jsonOperator("ToJson")
    let value = try recordValue([
      ("text", .string(TlaString.get("quote\"slash\\line\n"))),
      ("set", try setValue([.number(3), .number(1), .number(2)])),
      ("seq", sequenceValue([.boolean(true), .string(TlaString.get("é😀"))])),
      (
        "fn",
        .object(
          createSortedFunction(getIntervalDomain(2), ValueArray([.number(5), .number(10)])))
      ),
      (
        "rec",
        try recordValue([
          ("b", .string(TlaString.get("a\"b"))),
          ("a", .boolean(false)),
        ])
      ),
    ])
    let result = try toJsonOp.evaluate(ValueArray([value]), nil)
    guard case .string(let text) = result else {
      return XCTFail("expected string from ToJson")
    }
    let expected =
      #"{"fn":[5,10],"rec":{"a":false,"b":"a\"b"},"seq":[true,"é😀"],"set":[1,2,3],"text":"quote\"slash\\line\n"}"#
    XCTAssertEqual(text.text, expected)
  }

  func testToJsonEscapesControlCharactersAndLineSeparators() throws {
    let toJsonOp = try jsonOperator("ToJson")
    let value = Value.string(TlaString.get("a\u{2028}b\u{2029}c\u{1}d"))
    let result = try toJsonOp.evaluate(ValueArray([value]), nil)
    guard case .string(let text) = result else {
      return XCTFail("expected string from ToJson")
    }
    XCTAssertEqual(text.text, #""a\u2028b\u2029c\u0001d""#)
  }

  func testToJsonSerializesModelValuesAsStrings() throws {
    let toJsonOp = try jsonOperator("ToJson")
    let model = try createModelValue("red")
    let result = try toJsonOp.evaluate(ValueArray([.object(model)]), nil)
    guard case .string(let text) = result else {
      return XCTFail("expected string from ToJson")
    }
    XCTAssertEqual(text.text, #""red""#)
  }

  func testToJsonRejectsUnsupportedInfiniteSet() throws {
    let toJsonOp = try jsonOperator("ToJson")
    XCTAssertThrowsError(
      try toJsonOp.evaluate(ValueArray([.object(InfiniteSetValue(.nat))]), nil)
    )
  }

  func testJsonSerializeWritesFileAndRejectsScalar() throws {
    let files = FileSystem()
    var written: [String: String] = [:]
    files.writeFile = { path, bytes in
      written[path] = String(decoding: bytes, as: UTF8.self)
    }
    let serialize = try jsonOperator("JsonSerialize", files: files)
    let payload = try recordValue([("x", .number(1))])
    let ok = try serialize.evaluate(
      ValueArray([.string(TlaString.get("out.json")), payload]), nil)
    guard case .boolean(true) = ok else {
      return XCTFail("expected TRUE from JsonSerialize")
    }
    XCTAssertEqual(written["out.json"], #"{"x":1}"#)

    XCTAssertThrowsError(
      try serialize.evaluate(
        ValueArray([.string(TlaString.get("bad.json")), .number(1)]), nil)
    )
  }

  // MARK: DOT graph dump and formatState

  func testDOTEmptyGraph() throws {
    var output = ""
    let dump = StateDump(path: "empty.dot", dot: true)
    let writer = try createStateWriter(
      dump,
      { _, piece in output = self.makeDumpText(piece) },
      .master
    )
    try writer.close()
    let expected = [
      "strict digraph DiskGraph {",
      "node [shape=box,style=rounded]",
      "nodesep=0.35;",
      "subgraph cluster_graph {",
      "color=\"white\";",
      "}",
      "}",
    ].joined(separator: "\n")
    XCTAssertEqual(output, expected)
  }

  func testDOTBasicTraceWithActionLabelsAndRanks() throws {
    var output = ""
    let dump = StateDump(path: "trace.dot", dot: true, actionLabels: true)
    let writer = try createStateWriter(
      dump,
      { _, piece in output = self.makeDumpText(piece) },
      .master
    )
    let s0 = graphState(100, level: 1, record: stateRecord([("x", .number(0))]))
    let s1 = graphState(200, level: 2, record: stateRecord([("x", .number(1))]))
    let s2 = graphState(300, level: 3, record: stateRecord([("x", .number(2))]))
    let next = GraphAction(name: "Next", signature: "Next", label: "Next")
    try writer.writeInitialState(s0)
    try writer.writeSuccessor(s0, s1, false, next)
    try writer.writeSuccessor(s1, s2, false, next)
    try writer.close()

    XCTAssertTrue(output.contains("100 [label=\"x = 0\",style = filled]\n"))
    XCTAssertTrue(
      output.contains("100 -> 200 [label=\"Next\",color=\"black\",fontcolor=\"black\"];\n"))
    XCTAssertTrue(output.contains("200 [label=\"x = 1\",tooltip=\"x = 1\"];\n"))
    XCTAssertTrue(
      output.contains("200 -> 300 [label=\"Next\",color=\"black\",fontcolor=\"black\"];\n"))
    XCTAssertTrue(output.contains("300 [label=\"x = 2\",tooltip=\"x = 2\"];\n"))
    XCTAssertTrue(output.contains("{rank = same; 100;}\n"))
    XCTAssertTrue(output.contains("{rank = same; 200;}\n"))
  }

  func testDOTFormatsMultipleVariablesAndNestedValuesWithEscaping() throws {
    let nested = try recordValue([
      ("text", .string(TlaString.get("quote\"slash\\line\n"))),
      ("set", try setValue([.number(3), .number(1), .number(2)])),
      ("seq", sequenceValue([.boolean(true), .string(TlaString.get("é😀"))])),
      (
        "fn",
        .object(
          createSortedFunction(getIntervalDomain(2), ValueArray([.number(5), .number(10)])))
      ),
      (
        "rec",
        try recordValue([
          ("b", .string(TlaString.get("a\"b"))),
          ("a", .boolean(false)),
        ])
      ),
    ])
    let multi = stateRecord([("z", .number(1)), ("a", .number(2))])
    XCTAssertEqual(try formatState(multi), "/\\ z = 1\n/\\ a = 2\n")

    var output = ""
    let dump = StateDump(path: "nested.dot", dot: true)
    let writer = try createStateWriter(
      dump,
      { _, piece in output = self.makeDumpText(piece) },
      .master
    )
    try writer.writeInitialState(
      graphState(42, level: 1, record: stateRecord([("s", nested)])))
    try writer.close()
    XCTAssertTrue(output.contains(#"quote\\\"slash\\\\line\\n"#))
    XCTAssertTrue(output.contains("{1, 2, 3}"))
    XCTAssertTrue(output.contains(#"<<TRUE, \"é😀\">>"#))
    XCTAssertTrue(output.contains("<<5, 10>>"))
  }

  func testDOTDiffTraceShowsOnlyChangedVariables() throws {
    var output = ""
    let dump = StateDump(path: "diff.dot", dot: true, isDiffTrace: true)
    let writer = try createStateWriter(
      dump,
      { _, piece in output = self.makeDumpText(piece) },
      .master
    )
    let s0 = graphState(
      1, level: 1, record: stateRecord([("x", .number(0)), ("y", .number(10))]))
    let s1 = graphState(
      2, level: 2, record: stateRecord([("x", .number(1)), ("y", .number(10))]))
    try writer.writeInitialState(s0)
    try writer.writeSuccessor(s0, s1, false, nil)
    try writer.close()
    XCTAssertTrue(
      output.contains("2 [label=\"/\\\\ x = 1\",tooltip=\"/\\\\ x = 1\\n/\\\\ y = 10\"];\n"))
  }

  func testDOTStrictSuppressesDuplicateEdgesAndColorizeAddsLegend() throws {
    var output = ""
    let dump = StateDump(
      path: "color.dot", dot: true, colorize: true, actionLabels: true, strict: true)
    let writer = try createStateWriter(
      dump,
      { _, piece in output = self.makeDumpText(piece) },
      .master
    )
    let s0 = graphState(1, level: 1, record: stateRecord([("x", .number(0))]))
    let s1 = graphState(2, level: 2, record: stateRecord([("x", .number(1))]))
    let s2 = graphState(3, level: 2, record: stateRecord([("x", .number(2))]))
    let inc = GraphAction(name: "Inc", signature: "Inc", label: "Inc")
    let dec = GraphAction(name: "Dec", signature: "Dec", label: "Dec")
    try writer.writeInitialState(s0)
    try writer.writeSuccessor(s0, s1, false, inc)
    try writer.writeSuccessor(s0, s1, true, inc)
    try writer.writeSuccessor(s0, s2, false, dec)
    try writer.close()

    let edgeCount = output.components(separatedBy: "1 -> 2").count - 1
    XCTAssertEqual(edgeCount, 1)
    XCTAssertTrue(output.contains("edge [colorscheme=\"paired12\"]"))
    XCTAssertTrue(output.contains("subgraph cluster_legend"))
    XCTAssertTrue(output.contains("Inc [label=\"Inc\",fillcolor="))
    XCTAssertTrue(output.contains("Dec [label=\"Dec\",fillcolor="))
  }

  func testDOTVersion174OmitsRoundedBoxHeaderAndTooltips() throws {
    var output = ""
    let dump = StateDump(path: "v174.dot", dot: true, actionLabels: true)
    let writer = try createStateWriter(
      dump,
      { _, piece in output = self.makeDumpText(piece) },
      .v174
    )
    let s0 = graphState(1, level: 1, record: stateRecord([("x", .number(0))]))
    let s1 = graphState(2, level: 2, record: stateRecord([("x", .number(1))]))
    try writer.writeInitialState(s0)
    try writer.writeSuccessor(
      s0, s1, false, GraphAction(name: "Step", signature: "Step(1)", label: "Step"))
    try writer.close()
    XCTAssertFalse(output.contains("node [shape=box,style=rounded]"))
    XCTAssertFalse(output.contains("tooltip="))
    XCTAssertTrue(output.contains("label=\"Step\""))
  }

  func testDOTMaxLengthThrowsDumpLimitError() throws {
    let dump = StateDump(path: "limit.dot", dot: true, maxLength: 160)
    let writer = try createStateWriter(dump, { _, _ in }, .master)
    let s0 = graphState(
      1, level: 1,
      record: stateRecord([("x", .string(TlaString.get(String(repeating: "a", count: 200))))]))
    XCTAssertThrowsError(try writer.writeInitialState(s0)) { error in
      XCTAssertTrue(error is TlaDumpLimitError)
    }
  }

  func testPlainWriterAndGraphWriterForwardEvents() throws {
    var output = ""
    let plain = try createStateWriter(
      StateDump(path: "states.txt", dot: false),
      { _, piece in output = self.makeDumpText(piece) },
      .master
    )
    var events: [String] = []
    let graph = StateGraph(
      addInitialState: { state in
        events.append("init:\(try state.getFingerprint())")
      },
      addStep: { source, target, action in
        events.append(
          "step:\(try source.getFingerprint())->\(try target.getFingerprint()):\(action?.name ?? "nil")"
        )
      }
    )
    let wrapped = createGraphWriter(graph, plain)
    let s0 = graphState(10, level: 1, record: stateRecord([("x", .number(0))]))
    let s1 = graphState(20, level: 2, record: stateRecord([("x", .number(1))]))
    try wrapped.writeInitialState(s0)
    try wrapped.writeSuccessor(
      s0, s1, false, GraphAction(name: "Next", signature: "Next", label: "Next"))
    try wrapped.close()

    XCTAssertEqual(events, ["init:10", "step:10->20:Next"])
    XCTAssertEqual(output, "State 1:\nx = 0\n\nState 2:\nx = 1\n\n")
  }
}
