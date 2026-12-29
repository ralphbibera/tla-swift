import XCTest

@testable import TLA

final class TraceSpecTests: XCTestCase {
  func testStateMappingFormatsValues() throws {
    let state = StateRecord(
      names: [TlaString.get("x"), TlaString.get("s")],
      values: [.number(2), .string(TlaString.get("a"))])
    let mapped = try formatTraceSpecState(state)
    XCTAssertEqual(mapped.entries.map(\.key), ["x", "s"])
    XCTAssertEqual(mapped.entries.map(\.value), ["2", "\"a\""])
  }

  func testSingleStateTraceWritesNothing() throws {
    let input = TraceSpecInput(
      module: "M_te", specName: "M", rawConstants: [],
      states: [OrderedMap([("x", "0")])], loopStart: nil, modelValues: [],
      isDefined: { _ in false })
    XCTAssertNil(try writeTraceSpec(input))
  }

  func testTwoStateTraceContainsExpectedSections() throws {
    let input = TraceSpecInput(
      module: "te_out", specName: "M", rawConstants: [],
      states: [OrderedMap([("x", "0")]), OrderedMap([("x", "1")])],
      loopStart: nil, modelValues: [], isDefined: { _ in false })
    guard let text = try writeTraceSpec(input) else {
      XCTFail("Expected a trace spec")
      return
    }
    XCTAssertTrue(text.hasPrefix("---- MODULE te_out ----\nEXTENDS "))
    XCTAssertTrue(
      text.contains(
        "_inv ==\n    ~(\n        TLCGet(\"level\") = Len(_TETrace)\n        /\\\n        x = (1)\n    )"
      ))
    XCTAssertTrue(
      text.contains(
        "        /\\ x  = _TETrace[i].x\n        /\\ x' = _TETrace[j].x\n\n\\* Uncomment the ASSUME"
      ))
    XCTAssertTrue(
      text.contains("trace == \n    <<\n    ([x |-> 0]),\n    ([x |-> 1])\n    >>\n----\n"))
    XCTAssertTrue(text.contains("\nCONSTANT\n    _TETrace <- _trace\n\nALIAS\n    _expression\n"))
    XCTAssertTrue(text.contains("\\* Generated on "))
  }

  func testLassoAddsLoopConstantsAndView() throws {
    let input = TraceSpecInput(
      module: "te", specName: "M", rawConstants: [],
      states: [OrderedMap([("x", "0")]), OrderedMap([("x", "1")])],
      loopStart: 0, modelValues: [], isDefined: { _ in false })
    guard let text = try writeTraceSpec(input) else {
      XCTFail("Expected a trace spec")
      return
    }
    XCTAssertTrue(text.contains("_TTraceLassoStart = 1\n"))
    XCTAssertTrue(text.contains("_TTraceLassoEnd = 2\n"))
    XCTAssertTrue(text.contains("\nPROPERTY\n    _prop\n"))
    XCTAssertTrue(text.contains("\nVIEW\n    _view\n"))
  }

  func testBinaryTraceIsGzip() throws {
    let source = """
      ---- MODULE M ----
      EXTENDS Naturals
      VARIABLE x
      Init == x = 0
      Next == x' = x + 1
      Inv == x = 0
      ====
      """
    var written: [String: [UInt8]] = [:]
    var options = CheckOptions(
      source: .text(source), config: .text("INIT Init\nNEXT Next\nINVARIANT Inv"))
    options.loadModule = { $0 == "M" ? source : nil }
    options.traceSpec = TraceSpecOptions(module: "te", traceFile: "te.bin")
    options.files.writeFile = { path, bytes in written[path] = bytes }
    _ = try checkSequentially(options, 0, Clock { 0 })
    guard let data = written["te.bin"] else {
      XCTFail("Expected te.bin to be written")
      return
    }
    XCTAssertEqual(Array(data.prefix(2)), [0x1f, 0x8b])
  }
}
