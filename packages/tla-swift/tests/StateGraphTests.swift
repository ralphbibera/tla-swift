import Foundation
import XCTest

@testable import TLA

final class StateGraphTests: XCTestCase {
  private func temporaryDirectory() throws -> URL {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("state-graph-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
    return directory
  }

  private func record(_ fields: [(String, Value)]) -> StateRecord {
    StateRecord(
      names: fields.map { TlaString.get($0.0) },
      values: fields.map { $0.1 })
  }

  private func state(
    _ level: Int, _ fingerprint: UInt64, _ fields: [(String, Value)]
  ) -> GraphState {
    let rec = record(fields)
    return GraphState(
      getFingerprint: { fingerprint },
      level: level,
      getRecord: { rec },
      getAlias: { nil })
  }

  private func text(_ url: URL) -> String {
    (try? String(contentsOf: url, encoding: .utf8)) ?? ""
  }

  private func writePiece(_ path: String, _ piece: DumpPiece) throws {
    let data: Data
    switch piece {
    case .text(let text): data = Data(text.utf8)
    case .bytes(let bytes): data = Data(bytes)
    }
    try data.write(to: URL(fileURLWithPath: path))
  }

  private func writer(
    _ dump: StateDump
  ) throws -> StateWriter {
    try createStateWriter(dump, writePiece, .master)
  }

  func testPlainWriterWritesEachUnseenState() throws {
    let directory = try temporaryDirectory()
    let path = directory.appendingPathComponent("states.dump").path
    let dump = StateDump(path: path)
    let writer = try writer(dump)
    let first = state(1, 1, [("x", .number(0))])
    let second = state(2, 2, [("x", .number(1))])
    try writer.writeInitialState(first)
    try writer.writeSuccessor(first, second, false, nil)
    try writer.writeSuccessor(first, second, true, nil)
    try writer.writeStuttering(second)
    try writer.writeConstrained(first, second, nil, "c")
    try writer.close()
    XCTAssertEqual(
      text(URL(fileURLWithPath: path)),
      "State 1:\nx = 0\n\nState 2:\nx = 1\n\nState 3:\nx = 1\n\n")
  }

  func testDotWriterOptionsAndSnapshot() throws {
    let directory = try temporaryDirectory()
    let path = directory.appendingPathComponent("states.dot").path
    var dump = StateDump(path: path)
    dump.dot = true
    dump.colorize = true
    dump.actionLabels = true
    dump.snapshot = true
    dump.strict = true
    let writer = try writer(dump)
    let first = state(1, 1, [("x", .number(0))])
    let second = state(2, 2, [("x", .number(1))])
    let action = GraphAction(name: "Next", signature: "Next", label: "Next")
    let other = GraphAction(name: "Step", signature: "Step", label: "Step")
    try writer.writeInitialState(first)
    try writer.writeSuccessor(first, second, false, action)
    try writer.writeSuccessor(first, second, true, action)
    try writer.writeSuccessor(second, first, true, other)
    try writer.writeStuttering(second)
    try writer.close()
    let output = text(URL(fileURLWithPath: path))
    XCTAssertTrue(
      output.hasPrefix(
        "strict digraph DiskGraph {\nnode [shape=box,style=rounded]\nedge [colorscheme=\"paired12\"]\nnodesep=0.35;\nsubgraph cluster_graph {\ncolor=\"white\";\n"
      ))
    XCTAssertTrue(output.contains("1 [label=\"x = 0\",style = filled]\n"))
    XCTAssertTrue(output.contains("1 -> 2 [label=\"Next\",color=\"2\",fontcolor=\"2\"];\n"))
    XCTAssertTrue(output.contains("2 -> 1 [label=\"Step\",color=\"3\",fontcolor=\"3\"];\n"))
    XCTAssertTrue(output.contains("2 [label=\"x = 1\",tooltip=\"x = 1\"];\n"))
    XCTAssertTrue(output.contains("{rank = same; 1;}\n{rank = same; 2;}\n"), output)
    XCTAssertTrue(
      output.contains(
        "subgraph cluster_legend {graph[style=bold];label = \"Next State Actions\" style=\"solid\"\nnode [ labeljust=\"l\",colorscheme=\"paired12\",style=filled,shape=record ]\n"
      ))
    XCTAssertTrue(output.contains("Next [label=\"Next\",fillcolor=2]\n"))
    XCTAssertTrue(output.contains("Step [label=\"Step\",fillcolor=3]\n"))
    XCTAssertTrue(output.hasSuffix("}}"))
    XCTAssertEqual(output.filter { $0 == "1" }.count >= 2, true)
    // The strict writer drops the duplicate edge and the self stuttering edge.
    XCTAssertEqual(output.components(separatedBy: "1 -> 2").count - 1, 1)
    XCTAssertEqual(output.components(separatedBy: "2 -> 1").count - 1, 1)
    let snapshot = text(directory.appendingPathComponent("states_snapshot.dot"))
    XCTAssertEqual(snapshot, output)
  }

  func testDotWriterStutteringOption() throws {
    let directory = try temporaryDirectory()
    let path = directory.appendingPathComponent("states.dot").path
    var dump = StateDump(path: path)
    dump.dot = true
    dump.stuttering = true
    let writer = try writer(dump)
    let state = state(1, 3, [("x", .number(0))])
    try writer.writeInitialState(state)
    try writer.writeStuttering(state)
    try writer.close()
    let output = text(URL(fileURLWithPath: path))
    XCTAssertTrue(output.contains("3 [label=\"x = 0\",style = filled]\n"))
    XCTAssertTrue(output.contains("3 -> 3 [style=\"dashed\",color=\"lightgray\"];\n"))
  }

  func testFormatStateDiffsChangedFields() throws {
    let previous = record([("x", .number(0)), ("y", .number(1))])
    let current = record([("x", .number(0)), ("y", .number(2))])
    XCTAssertEqual(try formatState(current), "/\\ x = 0\n/\\ y = 2\n")
    XCTAssertEqual(try formatState(current, previous), "/\\ y = 2\n")
  }

  func testLivenessDumpTableauAndGraph() throws {
    let directory = try temporaryDirectory()
    let path = directory.appendingPathComponent("states.dot").path
    var dump = StateDump(path: path)
    dump.dot = true
    let liveness = createLivenessDump(dump, writePiece, .master)
    let tableau = try liveness.createWriter(true)
    let stateA = state(1, 7, [("x", .number(0))])
    let stateB = state(2, 8, [("x", .number(1))])
    try tableau.writeInitialState(stateA, 1)
    try tableau.writeSuccessor(
      stateA, 1, stateB, 0, "[t]", false, false)
    try tableau.writeSuccessor(
      stateA, 1, stateB, 1, "", true, true)
    let graph = try liveness.createWriter(false)
    try graph.writeInitialState(stateA, 0)
    try graph.writeSuccessor(stateA, 0, stateB, 0, "", false, false)
    try liveness.close()
    let output = text(directory.appendingPathComponent("states_liveness.dot"))
    XCTAssertTrue(output.contains("\"7.1\" [style = filled] [label=\"x = 0\n#7.1#\"]\n"), output)
    XCTAssertTrue(output.contains("\"7.1\" -> \"8.0\" [label=\"[t]\"];\n"), output)
    XCTAssertTrue(output.contains("\"8.0\" [label=\"x = 1\n#8.0#\"];\n"), output)
    XCTAssertTrue(output.contains("\"7.1\" -> \"8.1\" [style=\"dotted\"];\n"), output)
    XCTAssertTrue(output.contains("7 -> 8;\n"), output)
    XCTAssertTrue(output.contains("}\n}\ndigraph DiskGraph {\n"), output)
  }
}
