import XCTest
@testable import TLA

final class TraceSpecTests: XCTestCase {
  func testStateMappingFormatsValues() {
    let mapped = formatTraceSpecState([("x", .integer(2)), ("s", .string("a"))])
    XCTAssertEqual(mapped.map(\.0), ["x", "s"])
    XCTAssertEqual(mapped.map(\.1), ["2", "\"a\""])
  }

  func testSingleStateTraceWritesNothing() {
    let input = TraceSpecInput(
      module: "M_te", specName: "M",
      states: [[("x", "0")]])
    XCTAssertNil(writeTraceSpec(input))
  }

  func testTwoStateTraceContainsExpectedSections() {
    let input = TraceSpecInput(
      module: "te_out", specName: "M",
      states: [[("x", "0")], [("x", "1")]])
    guard let text = writeTraceSpec(input) else {
      XCTFail("Expected a trace spec")
      return
    }
    XCTAssertTrue(text.hasPrefix("---- MODULE te_out ----\nEXTENDS "))
    XCTAssertTrue(text.contains("_inv ==\n    ~(\n        TLCGet(\"level\") = Len(_TETrace)\n        /\\\n        x = (1)\n    )"))
    XCTAssertTrue(text.contains("        /\\ x  = _TETrace[i].x\n        /\\ x' = _TETrace[j].x\n\n\\* Uncomment the ASSUME"))
    XCTAssertTrue(text.contains("trace == \n    <<\n    ([x |-> 0]),\n    ([x |-> 1])\n    >>\n----\n"))
    XCTAssertTrue(text.contains("\nCONSTANT\n    _TETrace <- _trace\n\nALIAS\n    _expression\n"))
    XCTAssertTrue(text.contains("\\* Generated on "))
  }

  func testLassoAddsLoopConstantsAndView() {
    let input = TraceSpecInput(
      module: "te", specName: "M",
      states: [[("x", "0")], [("x", "1")]],
      loopStart: 0)
    guard let text = writeTraceSpec(input) else {
      XCTFail("Expected a trace spec")
      return
    }
    XCTAssertTrue(text.contains("_TTraceLassoStart = 1\n"))
    XCTAssertTrue(text.contains("_TTraceLassoEnd = 2\n"))
    XCTAssertTrue(text.contains("\nPROPERTY\n    _prop\n"))
    XCTAssertTrue(text.contains("\nVIEW\n    _view\n"))
  }

  func testBinaryTraceIsGzip() throws {
    let module = Module(name: "M")
    let variable = Symbol("x", .variable, at: .unknown)
    variable.index = 0
    module.variables.append(variable)
    let state = State(count: 1)
    state.assign(.integer(0), to: variable)
    let data = try writeTraceBinary(
      steps: [(state, nil)], module: module, moduleName: "te")
    XCTAssertEqual(Array(data.prefix(2)), [0x1f, 0x8b])
  }
}
