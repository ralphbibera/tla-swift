import Foundation
import XCTest

@testable import TLA

final class JSONTests: XCTestCase {
  private let emptyTuple: Value = .object(createTuple(ValueArray()))

  private let files: FileSystem = {
    let fs = FileSystem()
    fs.readFile = { path in
      var isDirectory: ObjCBool = false
      guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) else {
        throw TlaFileError(path, "ENOENT", "No such file or directory")
      }
      if isDirectory.boolValue {
        throw TlaFileError(path, "EISDIR", "Is a directory")
      }
      return try Array(Data(contentsOf: URL(fileURLWithPath: path)))
    }
    fs.writeFile = { path, bytes in
      var isDirectory: ObjCBool = false
      if FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory),
        isDirectory.boolValue
      {
        throw TlaFileError(path, "EISDIR", "Is a directory")
      }
      try Data(bytes).write(to: URL(fileURLWithPath: path))
    }
    fs.makeDirectory = { path in
      try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
    }
    return fs
  }()

  private lazy var operators: [String: Builtin] = Dictionary(
    uniqueKeysWithValues: createJsonOperators(files, "tlc2.overrides.Json").map { ($0.name, $0) })

  private func string(_ text: String) -> Value {
    .string(TlaString.get(text))
  }

  private func tuple(_ elements: [Value]) -> Value {
    .object(createTuple(ValueArray(elements)))
  }

  private func record(_ fields: [(String, Value)], isNormalized: Bool = false) throws -> Value {
    let value = try createRecord(fields.map { (TlaString.get($0.0), $0.1) })
    if !isNormalized { value.flags &= ~valueDeeplyNormalized }
    return .object(value)
  }

  private func fn(_ domain: [Value], _ range: [Value], isNormalized: Bool = true) -> Value {
    let d = ValueArray(domain)
    let r = ValueArray(range)
    return .object(isNormalized ? createSortedFunction(d, r) : createUnsortedFunction(d, r))
  }

  private func call(_ name: String, _ args: [Value]) throws -> Value {
    guard let builtin = operators[name] else {
      XCTFail("Missing JSON operator \(name)")
      return .boolean(false)
    }
    return try builtin.evaluate(ValueArray(args), nil)
  }

  private func toJSON(_ value: Value) throws -> String {
    guard case .string(let text) = try call("ToJson", [value]) else {
      throw TlaEvaluationError("expected string")
    }
    return text.text
  }

  private func toJSONArray(_ value: Value) throws -> String {
    guard case .string(let text) = try call("ToJsonArray", [value]) else {
      throw TlaEvaluationError("expected string")
    }
    return text.text
  }

  private func toJSONObject(_ value: Value) throws -> String {
    guard case .string(let text) = try call("ToJsonObject", [value]) else {
      throw TlaEvaluationError("expected string")
    }
    return text.text
  }

  private func fromJSON(_ text: String) throws -> Value {
    let path = FileManager.default.temporaryDirectory
      .appendingPathComponent("json-test-\(UUID().uuidString).json").path
    defer { try? FileManager.default.removeItem(atPath: path) }
    try Data(text.utf8).write(to: URL(fileURLWithPath: path))
    return try call("JsonDeserialize", [string(path)])
  }

  private func fromJSONLines(_ text: String) throws -> Value {
    let path = FileManager.default.temporaryDirectory
      .appendingPathComponent("ndjson-test-\(UUID().uuidString).ndjson").path
    defer { try? FileManager.default.removeItem(atPath: path) }
    try Data(text.utf8).write(to: URL(fileURLWithPath: path))
    return try call("ndJsonDeserialize", [string(path)])
  }

  private func ndJSON(_ value: Value) throws -> String {
    let path = FileManager.default.temporaryDirectory
      .appendingPathComponent("ndjson-out-\(UUID().uuidString).ndjson").path
    defer { try? FileManager.default.removeItem(atPath: path) }
    _ = try call("ndJsonSerialize", [string(path), value])
    return String(decoding: try Data(contentsOf: URL(fileURLWithPath: path)), as: UTF8.self)
  }

  private func assertValuesEqual(
    _ actual: Value, _ expected: Value, file: StaticString = #filePath, line: UInt = #line
  ) {
    do {
      let equal = try isEqualLikeTlc(actual, expected)
      if !equal {
        XCTFail(
          "expected \(try formatValue(expected)), got \(try formatValue(actual))",
          file: file, line: line)
      }
    } catch {
      XCTFail("comparison threw \(error)", file: file, line: line)
    }
  }

  private func assertThrows(
    _ body: () throws -> Void, message: String, file: StaticString = #filePath, line: UInt = #line
  ) {
    do {
      try body()
      XCTFail("expected error: \(message)", file: file, line: line)
    } catch let error as TlaEvaluationError {
      let actual: String
      do {
        actual = try error.message
      } catch {
        XCTFail("unexpected error reading message: \(error)", file: file, line: line)
        return
      }
      let unwrapped: String
      if let range = actual.range(of: ",\nbut it produced the following error:\n") {
        unwrapped = String(actual[range.upperBound...])
      } else {
        unwrapped = actual
      }
      XCTAssertEqual(unwrapped, message, file: file, line: line)
    } catch {
      XCTFail("unexpected error: \(error)", file: file, line: line)
    }
  }

  private func captureError(
    _ body: () throws -> Void, file: StaticString = #filePath, line: UInt = #line
  ) -> String? {
    do {
      try body()
      XCTFail("expected an error", file: file, line: line)
      return nil
    } catch let error as TlaEvaluationError {
      do {
        let actual = try error.message
        if let range = actual.range(of: ",\nbut it produced the following error:\n") {
          return String(actual[range.upperBound...])
        }
        return actual
      } catch {
        XCTFail("unexpected error reading message: \(error)", file: file, line: line)
        return nil
      }
    } catch {
      XCTFail("unexpected error: \(error)", file: file, line: line)
      return nil
    }
  }

  // MARK: - Serialization

  func testScalars() throws {
    XCTAssertEqual(try toJSON(.number(0)), "0")
    XCTAssertEqual(try toJSON(.number(-5)), "-5")
    XCTAssertEqual(try toJSON(.number(Int(Int32.max))), "2147483647")
    XCTAssertEqual(try toJSON(.number(Int(Int32.min))), "-2147483648")
    XCTAssertEqual(try toJSON(.boolean(true)), "true")
    XCTAssertEqual(try toJSON(.boolean(false)), "false")
    XCTAssertEqual(try toJSON(.object(try createModelValue("mv"))), "\"mv\"")
    XCTAssertEqual(try toJSON(string("")), "\"\"")
  }

  func testStringEscaping() throws {
    XCTAssertEqual(try toJSON(string("a\"b\\c\nd\te")), "\"a\\\"b\\\\c\\nd\\te\"")
    XCTAssertEqual(try toJSON(string("\u{01}")), "\"\\u0001\"")
    XCTAssertEqual(try toJSON(string("\u{08}")), "\"\\b\"")
    XCTAssertEqual(try toJSON(string("\u{0C}")), "\"\\f\"")
    XCTAssertEqual(try toJSON(string("\r")), "\"\\r\"")
    XCTAssertEqual(try toJSON(string("\u{2028}")), "\"\\u2028\"")
    XCTAssertEqual(try toJSON(string("\u{2029}")), "\"\\u2029\"")
    XCTAssertEqual(try toJSON(string("<a>")), "\"<a>\"")
    XCTAssertEqual(try toJSON(string("é")), "\"é\"")
  }

  func testArraysSetsAndTuples() throws {
    let unsortedSet = Value.object(try createSet(ValueArray([.number(3), .number(1), .number(2)])))
    XCTAssertEqual(try toJSON(unsortedSet), "[1,2,3]")
    XCTAssertEqual(try toJSON(.object(IntervalValue(1, 3))), "[1,2,3]")
    XCTAssertEqual(try toJSON(.object(IntervalValue(3, 1))), "[]")
    XCTAssertEqual(try toJSON(.object(emptySet)), "[]")
    XCTAssertEqual(try toJSON(emptyTuple), "[]")
    XCTAssertEqual(try toJSON(tuple([.number(1), string("a")])), "[1,\"a\"]")
    XCTAssertEqual(
      try toJSON(tuple([.number(1), try record([("a", .number(2))])])),
      "[1,{\"a\":2}]")

    XCTAssertEqual(try toJSONArray(tuple([.number(1), .number(2)])), "[1,2]")
    XCTAssertEqual(try toJSONArray(unsortedSet), "[1,2,3]")
    XCTAssertEqual(try toJSONArray(emptyTuple), "[]")
    assertThrows(
      { _ = try toJSONArray(try record([("a", .number(1))])) },
      message: "Cannot convert value: unsupported value type tlc2.value.impl.RecordValue")
  }

  func testRecords() throws {
    let ordered = try record([("b", .number(1)), ("a", .number(2))])
    XCTAssertEqual(try toJSON(ordered), "{\"a\":2,\"b\":1}")
    let nested = try record([
      ("a", Value.object(try createSet(ValueArray([.number(2), .number(1)]))))
    ])
    XCTAssertEqual(try toJSON(nested), "{\"a\":[1,2]}")
    XCTAssertEqual(
      try toJSONObject(try record([("a", .number(1))])), "{\"a\":1}")
    XCTAssertEqual(
      try toJSONObject(tuple([string("x"), string("y")])),
      "{\"0\":\"x\",\"1\":\"y\"}")
    XCTAssertEqual(
      try toJSONObject(tuple([tuple([.number(1)])])), "{\"0\":[1]}")
    assertThrows(
      { _ = try toJSONObject(.number(1)) },
      message: "Cannot convert value: unsupported value type tlc2.value.impl.IntValue")
  }

  func testFunctions() throws {
    let outOfOrder = fn([.number(2), .number(1)], [string("b"), string("a")], isNormalized: false)
    XCTAssertEqual(try toJSON(outOfOrder), "{\"2\":\"b\",\"1\":\"a\"}")

    let zeroBased = fn([.number(0), .number(1)], [.number(0), .number(1)])
    XCTAssertEqual(try toJSON(zeroBased), "{\"0\":0,\"1\":1}")

    let gap = fn([.number(2), .number(3)], [.number(2), .number(3)])
    XCTAssertEqual(try toJSON(gap), "{\"2\":2,\"3\":3}")

    let empty = fn([], [])
    XCTAssertEqual(try toJSON(empty), "[]")
    XCTAssertEqual(try toJSONObject(empty), "[]")

    let boolKey = fn([.boolean(true)], [.number(1)])
    XCTAssertEqual(try toJSON(boolKey), "{\"TRUE\":1}")

    let mixedKeys = fn(
      [.number(1), .object(try createModelValue("mv"))], [string("x"), string("y")],
      isNormalized: false)
    XCTAssertEqual(try toJSON(mixedKeys), "{\"1\":\"x\",\"mv\":\"y\"}")

    let tupleKey = fn([tuple([.number(1)])], [.number(1)])
    XCTAssertEqual(try toJSON(tupleKey), "{\"<<1>>\":1}")

    let setKey = fn([.object(createSortedSet(ValueArray([.number(1)])))], [.number(1)])
    XCTAssertEqual(try toJSON(setKey), "{\"{1}\":1}")
  }

  func testUnsupportedValues() throws {
    assertThrows(
      { _ = try toJSON(.object(InfiniteSetValue(.nat))) },
      message: "Cannot convert value: unsupported value type tlc2.value.impl.UserValue")
    assertThrows(
      { _ = try toJSON(tuple([.object(InfiniteSetValue(.nat))])) },
      message: "Cannot convert value: unsupported value type tlc2.value.impl.UserValue")
    assertThrows(
      { _ = try toJSONArray(string("a")) },
      message: "Cannot convert value: unsupported value type tlc2.value.impl.StringValue")
  }

  // MARK: - Deserialization

  func testDecodeScalars() throws {
    assertValuesEqual(try fromJSON("7"), .number(7))
    assertValuesEqual(try fromJSON("-5"), .number(-5))
    assertValuesEqual(try fromJSON("2147483647"), .number(2_147_483_647))
    assertValuesEqual(try fromJSON("-2147483648"), .number(Int(Int32.min)))
    assertValuesEqual(try fromJSON("true"), .boolean(true))
    assertValuesEqual(try fromJSON("false"), .boolean(false))
    assertValuesEqual(try fromJSON("\"s\""), string("s"))
    assertValuesEqual(try fromJSON("\"\\u0041\""), string("A"))
    assertValuesEqual(try fromJSON("\"\\u00e9\""), string("é"))
    assertValuesEqual(try fromJSON("\"a\\\"b\\\\c\\nd\\te\""), string("a\"b\\c\nd\te"))
  }

  func testDecodeArraysAndObjects() throws {
    assertValuesEqual(try fromJSON("[]"), emptyTuple)
    assertValuesEqual(try fromJSON("[1, 2]"), tuple([.number(1), .number(2)]))
    assertValuesEqual(
      try fromJSON("{\"a\": 1, \"b\": [true, \"x\"]}"),
      try record([("a", .number(1)), ("b", tuple([.boolean(true), string("x")]))]))
    assertValuesEqual(
      try fromJSON("{\"a\": [1, {\"b\": []}]}"),
      try record([("a", tuple([.number(1), try record([("b", emptyTuple)])]))]))
    assertValuesEqual(try fromJSON("\"\""), string(""))
  }

  func testDecodeEmptyObjectAndDuplicateKeys() throws {
    guard case .object(let emptyObj) = try fromJSON("{}"), emptyObj.kind == .function else {
      return XCTFail("empty object must be an empty record")
    }
    XCTAssertEqual(emptyObj.asFunction.domain.length, 0)
    XCTAssertEqual(emptyObj.asFunction.range.length, 0)

    guard case .object(let dupObj) = try fromJSON("{\"a\": 1, \"a\": 2}"), dupObj.kind == .function
    else {
      return XCTFail("object must be a record")
    }
    XCTAssertEqual(try dupObj.asFunction.domain.items.map { try formatValue($0) }, ["\"a\""])
    XCTAssertEqual(dupObj.asFunction.range.length, 1)
    assertValuesEqual(dupObj.asFunction.range[0], .number(2))

    guard case .object(let ordObj) = try fromJSON("{\"b\": 1, \"a\": 2}"), ordObj.kind == .function
    else {
      return XCTFail("object must be a record")
    }
    XCTAssertEqual(
      try ordObj.asFunction.domain.items.map { try formatValue($0) }, ["\"a\"", "\"b\""])
    XCTAssertEqual(
      try ordObj.asFunction.writtenKeys?.items.map { try formatValue($0) }, ["\"b\"", "\"a\""])
  }

  func testNullPolicy() throws {
    let message = "Cannot convert value: unsupported JSON value null"
    assertThrows({ _ = try fromJSON("null") }, message: message)
    assertThrows({ _ = try fromJSON("") }, message: message)
    assertThrows({ _ = try fromJSON(" \n\t ") }, message: message)
    assertThrows({ _ = try fromJSON("[1, null]") }, message: message)
    assertThrows({ _ = try fromJSON("{\"a\": null}") }, message: message)
  }

  func testNumberErrors() throws {
    assertThrows(
      { _ = try fromJSON("2147483648") },
      message: "Cannot convert value: expected a 32-bit integer JSON number, but found 2147483648")
    assertThrows(
      { _ = try fromJSON("-2147483649") },
      message: "Cannot convert value: expected a 32-bit integer JSON number, but found -2147483649")
    assertThrows(
      { _ = try fromJSON("1.5") },
      message: "Cannot convert value: expected a 32-bit integer JSON number, but found 1.5")
    assertThrows(
      { _ = try fromJSON("1.0") },
      message: "Cannot convert value: expected a 32-bit integer JSON number, but found 1.0")
    assertThrows(
      { _ = try fromJSON("1e2") },
      message: "Cannot convert value: expected a 32-bit integer JSON number, but found 1e2")
  }

  func testMalformedAndTrailingData() throws {
    assertThrows(
      { _ = try fromJSON("{\"a\":\n") },
      message: "java.io.EOFException: End of input at line 2 column 1 path $.a")
    let trailing = captureError { _ = try fromJSON("1 2") } ?? ""
    XCTAssertTrue(
      trailing.hasPrefix(
        "com.google.gson.stream.MalformedJsonException: Use JsonReader.setStrictness(Strictness.LENIENT) to accept malformed JSON at line 1 column 4 path $"
      ), trailing)
    XCTAssertTrue(
      trailing.contains(
        "See https://github.com/google/gson/blob/main/Troubleshooting.md#malformed-json"), trailing)
    let trailingComment = captureError { _ = try fromJSON("1 /* c */") } ?? ""
    XCTAssertTrue(
      trailingComment.hasPrefix(
        "com.google.gson.stream.MalformedJsonException: Use JsonReader.setStrictness(Strictness.LENIENT) to accept malformed JSON at line 1 column 4 path $"
      ), trailingComment)
    let unterminated = captureError { _ = try fromJSON("{\"a\": \"x") } ?? ""
    XCTAssertTrue(
      unterminated.hasPrefix(
        "com.google.gson.stream.MalformedJsonException: Unterminated string"), unterminated)
  }

  func testLenientInputAndByteOrderMark() throws {
    assertValuesEqual(try fromJSON("/* c */ 1"), .number(1))
    let trailingComment = captureError { _ = try fromJSON("{\"a\": 1} // comment") } ?? ""
    XCTAssertTrue(
      trailingComment.hasPrefix(
        "com.google.gson.stream.MalformedJsonException: Use JsonReader.setStrictness(Strictness.LENIENT) to accept malformed JSON"
      ), trailingComment)
    assertValuesEqual(try fromJSON("{'a': 'b'}"), try record([("a", string("b"))]))
    assertValuesEqual(try fromJSON("{a: b}"), try record([("a", string("b"))]))
    assertValuesEqual(try fromJSON("TRUE"), .boolean(true))
    assertValuesEqual(try fromJSON("\u{FEFF}1"), .number(1))
    assertValuesEqual(try fromJSON(" \r\n\t1 \r\n "), .number(1))
  }

  // MARK: - Newline-delimited JSON

  func testNDJSONDecoding() throws {
    assertValuesEqual(try fromJSONLines(""), emptyTuple)
    assertValuesEqual(
      try fromJSONLines("1\n{\"a\":2}\n\n"),
      tuple([.number(1), try record([("a", .number(2))])]))
    assertValuesEqual(
      try fromJSONLines("1\r\n2\r\n"), tuple([.number(1), .number(2)]))
    assertValuesEqual(
      try fromJSONLines("  \n1\n\t \n"), tuple([.number(1)]))
    assertThrows(
      { _ = try fromJSONLines("1\nnull\n") },
      message: "Cannot convert value: unsupported JSON value null")
  }

  func testNDJSONEncoding() throws {
    XCTAssertEqual(
      try ndJSON(tuple([.number(1), try record([("a", .number(2))])])),
      "1\n{\"a\":2}\n")
    XCTAssertEqual(try ndJSON(emptyTuple), "")
    assertThrows(
      { _ = try ndJSON(.number(1)) },
      message: "The second argument of ndJsonSerialize should be a sequence, but instead it is:\n1")
    assertThrows(
      { _ = try ndJSON(try record([("a", .number(1))])) },
      message:
        "The second argument of ndJsonSerialize should be a sequence, but instead it is:\n[a |-> 1]"
    )
  }

  // MARK: - Files

  func testSerializeRejectsNonSequenceOrRecord() throws {
    assertThrows(
      { _ = try call("JsonSerialize", [string("unused.json"), .number(1)]) },
      message:
        "The second argument of JsonSerialize should be a sequence or record, but instead it is:\n1"
    )
    let function = fn([.number(2)], [.number(2)])
    assertThrows(
      { _ = try call("JsonSerialize", [string("unused.json"), function]) },
      message:
        "The second argument of JsonSerialize should be a sequence or record, but instead it is:\n(2 :> 2)"
    )
  }

  func testFileRoundTrips() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let jsonPath = directory.appendingPathComponent("sub/dir/out.json").path
    let value = try record([("a", .number(1))])
    assertValuesEqual(try call("JsonSerialize", [string(jsonPath), value]), .boolean(true))
    assertValuesEqual(try call("JsonDeserialize", [string(jsonPath)]), value)

    let ndjsonPath = directory.appendingPathComponent("sub/out.ndjson").path
    let sequence = tuple([.number(1), try record([("a", .number(2))])])
    assertValuesEqual(try call("ndJsonSerialize", [string(ndjsonPath), sequence]), .boolean(true))
    assertValuesEqual(try call("ndJsonDeserialize", [string(ndjsonPath)]), sequence)
  }

  func testFileErrors() throws {
    let missing = FileManager.default.temporaryDirectory
      .appendingPathComponent("missing-\(UUID().uuidString).json").path
    assertThrows(
      { _ = try call("JsonDeserialize", [string(missing)]) },
      message: "\(missing) (No such file or directory)")
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    assertThrows(
      { _ = try call("JsonSerialize", [string(directory.path), tuple([.number(1)])]) },
      message: "\(directory.path) (Is a directory)")
  }
}
