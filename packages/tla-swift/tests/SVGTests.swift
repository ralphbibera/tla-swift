import XCTest
@testable import TLA

final class SVGTests: XCTestCase {
  private func int(_ value: Int32) -> Value { .integer(value) }
  private func str(_ value: String) -> Value { .string(value) }
  private func tuple(_ values: [Value]) -> Value { .tuple(TupleValue(values)) }
  private func record(_ fields: [(String, Value)]) -> Value {
    .record(
      RecordValue(
        names: fields.map { InternedString.get($0.0) }, values: fields.map { $0.1 },
        isNormalized: false))
  }
  private func element(
    _ name: String = "g", attrs: Value = .tuple(TupleValue([])),
    children: Value = .tuple(TupleValue([])), innerText: String = ""
  ) -> Value {
    record([
      ("name", str(name)), ("attrs", attrs), ("children", children),
      ("innerText", str(innerText)),
    ])
  }
  private func run(_ name: String, _ arguments: [Value]) throws -> Value {
    try SVG.operators[name]!(BuiltinArguments(arguments))
  }
  private func message(_ expression: @autoclosure () throws -> Value) -> String {
    do {
      _ = try expression()
      return ""
    } catch let error as EvaluationError {
      return error.message
    } catch {
      return "\(error)"
    }
  }

  func testElementFormatting() throws {
    let attrs = record([("z_y", str("1")), ("b", str("2"))])
    XCTAssertEqual(
      try run("SVGElemToString", [element("g", attrs: attrs)]).description, "\"<g z-y='1' b='2'></g>\"")
    XCTAssertEqual(
      try run("SVGElemToString", [element("g", innerText: "<<1, <<2>>>> < >")]).description,
      "\"<g>&lt;&lt;1, &lt;&lt;2&gt;&gt;&gt;&gt; < ></g>\"")
    let children = tuple([
      element("a", innerText: "x"), element("b"),
    ])
    XCTAssertEqual(
      try run("SVGElemToString", [element("g", children: children, innerText: "t")]).description,
      "\"<g>t<a>x</a><b></b></g>\"")
    let functionChildren = record([("3", element("a")), ("1", element("b"))])
    XCTAssertEqual(
      try run("SVGElemToString", [element("g", children: functionChildren)]).description,
      "\"<g><a></a><b></b></g>\"")
  }

  func testInvalidElementsReportErrors() {
    XCTAssertTrue(message(try run("SVGElemToString", [tuple([])])).contains(
      "An SVG element must be a record. Value given is of type: tlc2.value.impl.TupleValue"))
    XCTAssertTrue(message(try run("SVGElemToString", [record([("name", str("g"))])])).contains(
      "Attempted to access nonexistent field 'attrs' of record"))
    XCTAssertTrue(message(try run("SVGElemToString", [element(attrs: tuple([int(1)]))])).contains(
      "Was unable to convert element to a record: <<1>>"))
    XCTAssertTrue(
      message(try run("SVGElemToString", [element(children: .emptySet)])).contains(
        "Was unable to convert element to a tuple or (function) record: {}"))
  }

  func testRingNetworkPoints() throws {
    XCTAssertEqual(
      try run("NodeOfRingNetwork", [int(10), int(10), int(5), int(3), int(4)]).description,
      "[x |-> 9, y |-> 5]")
    XCTAssertEqual(
      try run("NodeOfRingNetwork", [int(-3), int(-7), int(100), int(5), int(7)]).description,
      "[x |-> -25, y |-> -104]")
    XCTAssertEqual(
      try run("NodeOfRingNetwork", [int(0), int(0), int(100), int(1), int(0)]).description,
      "[x |-> 0, y |-> 0]")
    XCTAssertEqual(
      try run("NodeOfRingNetwork", [int(2_147_483_647), int(2), int(2_147_483_647), int(0), int(3)])
        .description,
      "[x |-> 2147483647, y |-> 2]")
  }

  func testPointOnLine() throws {
    let zero = record([("x", int(0)), ("y", int(0))])
    let negative = record([("x", int(-1)), ("y", int(-1))])
    XCTAssertEqual(
      try run("PointOnLine", [zero, negative, int(2)]).description, "[x |-> 0, y |-> 0]")
    let start = record([("x", int(2_000_000_000)), ("y", int(0))])
    let end = record([("x", int(-2_000_000_000)), ("y", int(0))])
    XCTAssertEqual(
      try run("PointOnLine", [start, end, int(2)]).description, "[x |-> 0, y |-> 0]")
    let from = record([("x", int(1)), ("y", int(2))])
    let to = record([("x", int(5)), ("y", int(0))])
    XCTAssertTrue(
      message(try run("PointOnLine", [from, to, int(0)])).contains(
        "The second argument of \\div is 0."))
    let missing = record([("x", int(5))])
    XCTAssertTrue(
      message(try run("PointOnLine", [from, missing, int(2)])).contains(
        "Attempted to access nonexistent field 'y' of record"))
  }
}
