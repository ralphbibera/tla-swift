import XCTest

@testable import TLA

final class ActionGraphTests: XCTestCase {
  private func action(
    _ name: String?, _ line: Int, _ context: [(String, Value)] = []
  ) -> SpecAction {
    let start = Point(line: line, column: 1)
    let end = Point(line: line, column: 2)
    let location = Point(
      line: line, column: 1, range: SourceRange(module: "M", start: start, end: end))
    return SpecAction(
      name: name ?? unnamedAction,
      location: location,
      head: nil,
      body: nil,
      parameters: [],
      context: context,
      expression: Expression(kind: .identifier, location: location),
      scope: nil)
  }

  func testBasicActionGraph() throws {
    let flow = ActionFlow(
      statistics: .basic,
      actions: [action("Init", 1), action("Next", 2)],
      initCount: 1,
      actionStats: [0, 1, 0, 1])
    XCTAssertEqual(
      try getActionFlowGraph(flow),
      """
      digraph ActionGraph {
      nodesep=0.35;
      subgraph cluster_legend {
      label = "Coverage";
      node [shape=point] {
      d0 [style = invis];
      d1 [style = invis];
      p0 [style = invis];
      p0 [style = invis];
      }
      d0 -> d1 [label=unseen, color="green", style=dotted]
      p0 -> p1 [label=seen]
      }
      0 [shape=box,label="Init",style = filled]
      1 [shape=box,label="Next"]
      0 -> 1[penwidth=0.11];
      1 -> 1[penwidth=0.11];
      }
      """)
  }

  func testFullActionGraphClustersByContext() throws {
    let flow = ActionFlow(
      statistics: .full,
      actions: [
        action("Init", 1, [("n", .number(1))]),
        action("Next", 2, [("n", .number(1))]),
      ],
      initCount: 1,
      actionStats: [0, 0, 1, 0])
    let output = try getActionFlowGraph(flow)
    XCTAssertTrue(output.hasPrefix("digraph ActionGraph {\nnodesep=0.35;"))
    XCTAssertTrue(output.contains("subgraph cluster_"))
    XCTAssertTrue(output.contains("label=\"[n->1]\"\n"))
    XCTAssertTrue(output.contains("0 [shape=box,label=\"Init\",style = filled]\n"))
    XCTAssertTrue(output.contains("1 -> 0[penwidth=0.11];\n"))
    XCTAssertTrue(output.hasSuffix(";\n}"))
  }

  func testUnnamedActionLabelAndReduce() throws {
    let unnamed = action(nil, 3)
    let named = action("Step", 4)
    let flow = ActionFlow(
      statistics: .basic, actions: [unnamed, named], initCount: 0,
      actionStats: [1, 0, 0, 0])
    let output = try getActionFlowGraph(flow)
    XCTAssertTrue(
      output.contains(
        "0 [shape=box,label=\"<Action line 3, col 1 to line 3, col 2 of module M>\"]\n"))
    XCTAssertTrue(output.contains("0 -> 0[penwidth=0.11];\n"))
    XCTAssertTrue(output.contains("0 -> 1[color=\"green\",style=dotted];\n"))
  }
}
