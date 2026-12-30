import XCTest

@testable import TLA

final class SVGTests: XCTestCase {
  private func int(_ value: Int) -> Value { .number(value) }
  private func str(_ value: String) -> Value { .string(rankString(TlaString.get(value))) }
  private func tuple(_ values: [Value]) -> Value { .object(createTuple(ValueArray(values))) }
  private func record(_ fields: [(String, Value)]) throws -> Value {
    .object(try createTlcRecord(fields.map { (rankString(TlaString.get($0.0)), $0.1) }))
  }
  private func element(
    _ name: String = "g", attrs: Value = .object(createTuple(ValueArray())),
    children: Value = .object(createTuple(ValueArray())), innerText: String = ""
  ) throws -> Value {
    try record([
      ("name", str(name)), ("attrs", attrs), ("children", children),
      ("innerText", str(innerText)),
    ])
  }
  private func run(_ name: String, _ arguments: [Value]) throws -> Value {
    guard let builtin = svgOperators.first(where: { $0.name == name }) else {
      throw TlaEvaluationError("Unknown SVG operator: \(name)")
    }
    return try builtin.evaluate(ValueArray(arguments), nil)
  }
  private func message(_ expression: @autoclosure () throws -> Value) -> String {
    do {
      _ = try expression()
      return ""
    } catch let error as TlaEvaluationError {
      return (try? error.message) ?? ""
    } catch {
      return "\(error)"
    }
  }

  func testElementFormatting() throws {
    let attrs = try record([("z_y", str("1")), ("b", str("2"))])
    XCTAssertEqual(
      try formatValue(run("SVGElemToString", [element("g", attrs: attrs)])),
      "\"<g z-y='1' b='2'></g>\"")
    XCTAssertEqual(
      try formatValue(run("SVGElemToString", [element("g", innerText: "<<1, <<2>>>> < >")])),
      "\"<g>&lt;&lt;1, &lt;&lt;2&gt;&gt;&gt;&gt; < ></g>\"")
    let children = tuple([
      try element("a", innerText: "x"), try element("b"),
    ])
    XCTAssertEqual(
      try formatValue(run("SVGElemToString", [element("g", children: children, innerText: "t")])),
      "\"<g>t<a>x</a><b></b></g>\"")
    let functionChildren = try record([("3", element("a")), ("1", element("b"))])
    XCTAssertEqual(
      try formatValue(run("SVGElemToString", [element("g", children: functionChildren)])),
      "\"<g><a></a><b></b></g>\"")
  }

  func testInvalidElementsReportErrors() throws {
    XCTAssertTrue(
      message(try run("SVGElemToString", [tuple([])])).contains(
        "An SVG element must be a record. Value given is of type: tlc2.value.impl.TupleValue"))
    XCTAssertTrue(
      message(try run("SVGElemToString", [record([("name", str("g"))])])).contains(
        "Attempted to access nonexistent field 'attrs' of record"))
    XCTAssertTrue(
      message(try run("SVGElemToString", [element(attrs: tuple([int(1)]))])).contains(
        "Was unable to convert element to a record: <<1>>"))
    XCTAssertTrue(
      message(try run("SVGElemToString", [element(children: .object(emptySet))])).contains(
        "Was unable to convert element to a tuple or (function) record: {}"))
  }

  func testRingNetworkPoints() throws {
    XCTAssertEqual(
      try formatValue(run("NodeOfRingNetwork", [int(10), int(10), int(5), int(3), int(4)])),
      "[x |-> 9, y |-> 5]")
    XCTAssertEqual(
      try formatValue(run("NodeOfRingNetwork", [int(-3), int(-7), int(100), int(5), int(7)])),
      "[x |-> -25, y |-> -104]")
    XCTAssertEqual(
      try formatValue(run("NodeOfRingNetwork", [int(0), int(0), int(100), int(1), int(0)])),
      "[x |-> 0, y |-> 0]")
    XCTAssertEqual(
      try formatValue(
        run("NodeOfRingNetwork", [int(2_147_483_647), int(2), int(2_147_483_647), int(0), int(3)])),
      "[x |-> 2147483647, y |-> 2]")
  }

  func testPointOnLine() throws {
    let zero = try record([("x", int(0)), ("y", int(0))])
    let negative = try record([("x", int(-1)), ("y", int(-1))])
    XCTAssertEqual(
      try formatValue(run("PointOnLine", [zero, negative, int(2)])), "[x |-> 0, y |-> 0]")
    let start = try record([("x", int(2_000_000_000)), ("y", int(0))])
    let end = try record([("x", int(-2_000_000_000)), ("y", int(0))])
    XCTAssertEqual(
      try formatValue(run("PointOnLine", [start, end, int(2)])), "[x |-> 0, y |-> 0]")
    let from = try record([("x", int(1)), ("y", int(2))])
    let to = try record([("x", int(5)), ("y", int(0))])
    XCTAssertTrue(
      message(try run("PointOnLine", [from, to, int(0)])).contains(
        "The second argument of \\div is 0."))
    let missing = try record([("x", int(5))])
    XCTAssertTrue(
      message(try run("PointOnLine", [from, missing, int(2)])).contains(
        "Attempted to access nonexistent field 'y' of record"))
  }
}
