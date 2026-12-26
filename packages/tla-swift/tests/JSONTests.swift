import Foundation
import XCTest
@testable import TLA

final class JSONTests: XCTestCase {
  private func string(_ text: String) -> Value {
    .string(InternedString.get(text))
  }

  private func tuple(_ elements: [Value]) -> Value {
    .tuple(TupleValue(elements))
  }

  private func record(_ fields: [(String, Value)], isNormalized: Bool = false) -> Value {
    .record(
      RecordValue(
        names: fields.map { InternedString.get($0.0) },
        values: fields.map { $0.1 },
        isNormalized: isNormalized))
  }

  private func assertValuesEqual(
    _ actual: Value, _ expected: Value, file: StaticString = #filePath, line: UInt = #line
  ) {
    do {
      let equal = try actual.isEqual(to: expected)
      XCTAssertTrue(
        equal, "expected \(expected.printed), got \(actual.printed)", file: file, line: line)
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
    } catch let error as EvaluationError {
      XCTAssertEqual(error.message, message, file: file, line: line)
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
    } catch let error as EvaluationError {
      return error.message
    } catch {
      XCTFail("unexpected error: \(error)", file: file, line: line)
      return nil
    }
  }

  // MARK: - Serialization

  func testScalars() throws {
    XCTAssertEqual(try JSON.toJSON(.integer(0)), "0")
    XCTAssertEqual(try JSON.toJSON(.integer(-5)), "-5")
    XCTAssertEqual(try JSON.toJSON(.integer(Int32.max)), "2147483647")
    XCTAssertEqual(try JSON.toJSON(.integer(Int32.min)), "-2147483648")
    XCTAssertEqual(try JSON.toJSON(.bool(true)), "true")
    XCTAssertEqual(try JSON.toJSON(.bool(false)), "false")
    XCTAssertEqual(try JSON.toJSON(.model(ModelValue("mv"))), "\"mv\"")
    XCTAssertEqual(try JSON.toJSON(string("")), "\"\"")
  }

  func testStringEscaping() throws {
    XCTAssertEqual(try JSON.toJSON(string("a\"b\\c\nd\te")), "\"a\\\"b\\\\c\\nd\\te\"")
    XCTAssertEqual(try JSON.toJSON(string("\u{01}")), "\"\\u0001\"")
    XCTAssertEqual(try JSON.toJSON(string("\u{08}")), "\"\\b\"")
    XCTAssertEqual(try JSON.toJSON(string("\u{0C}")), "\"\\f\"")
    XCTAssertEqual(try JSON.toJSON(string("\r")), "\"\\r\"")
    XCTAssertEqual(try JSON.toJSON(string("\u{2028}")), "\"\\u2028\"")
    XCTAssertEqual(try JSON.toJSON(string("\u{2029}")), "\"\\u2029\"")
    XCTAssertEqual(try JSON.toJSON(string("<a>")), "\"<a>\"")
    XCTAssertEqual(try JSON.toJSON(string("é")), "\"é\"")
  }

  func testArraysSetsAndTuples() throws {
    let unsortedSet = Value.set(
      EnumeratedSet([.integer(3), .integer(1), .integer(2)], isNormalized: false))
    XCTAssertEqual(try JSON.toJSON(unsortedSet), "[1,2,3]")
    XCTAssertEqual(try JSON.toJSON(.interval(Interval(1, 3))), "[1,2,3]")
    XCTAssertEqual(try JSON.toJSON(.interval(Interval(3, 1))), "[]")
    XCTAssertEqual(try JSON.toJSON(.emptySet), "[]")
    XCTAssertEqual(try JSON.toJSON(.emptyTuple), "[]")
    XCTAssertEqual(try JSON.toJSON(tuple([.integer(1), string("a")])), "[1,\"a\"]")
    XCTAssertEqual(
      try JSON.toJSON(tuple([.integer(1), record([("a", .integer(2))])])),
      "[1,{\"a\":2}]")

    XCTAssertEqual(try JSON.toJSONArray(tuple([.integer(1), .integer(2)])), "[1,2]")
    XCTAssertEqual(try JSON.toJSONArray(unsortedSet), "[1,2,3]")
    XCTAssertEqual(try JSON.toJSONArray(.emptyTuple), "[]")
    assertThrows(
      { _ = try JSON.toJSONArray(record([("a", .integer(1))])) },
      message: "Cannot convert value: unsupported value type tlc2.value.impl.RecordValue")
  }

  func testRecords() throws {
    let ordered = record([("b", .integer(1)), ("a", .integer(2))])
    XCTAssertEqual(try JSON.toJSON(ordered), "{\"b\":1,\"a\":2}")
    let nested = record([("a", Value.set(EnumeratedSet([.integer(2), .integer(1)], isNormalized: false)))])
    XCTAssertEqual(try JSON.toJSON(nested), "{\"a\":[1,2]}")
    XCTAssertEqual(
      try JSON.toJSONObject(record([("a", .integer(1))])), "{\"a\":1}")
    XCTAssertEqual(
      try JSON.toJSONObject(tuple([string("x"), string("y")])),
      "{\"0\":\"x\",\"1\":\"y\"}")
    XCTAssertEqual(
      try JSON.toJSONObject(tuple([tuple([.integer(1)])])), "{\"0\":[1]}")
    assertThrows(
      { _ = try JSON.toJSONObject(.integer(1)) },
      message: "Cannot convert value: unsupported value type tlc2.value.impl.IntValue")
  }

  func testFunctions() throws {
    let outOfOrder = Value.function(
      FunctionValue(
        domain: [.integer(2), .integer(1)], values: [string("b"), string("a")],
        isNormalized: false))
    XCTAssertEqual(try JSON.toJSON(outOfOrder), "[\"a\",\"b\"]")

    let zeroBased = Value.function(
      FunctionValue(interval: Interval(0, 1), values: [.integer(0), .integer(1)]))
    XCTAssertEqual(try JSON.toJSON(zeroBased), "{\"0\":0,\"1\":1}")

    let gap = Value.function(
      FunctionValue(
        domain: [.integer(2), .integer(3)], values: [.integer(2), .integer(3)],
        isNormalized: true))
    XCTAssertEqual(try JSON.toJSON(gap), "{\"2\":2,\"3\":3}")

    let empty = Value.function(
      FunctionValue(domain: [], values: [], isNormalized: true))
    XCTAssertEqual(try JSON.toJSON(empty), "[]")
    XCTAssertEqual(try JSON.toJSONObject(empty), "[]")

    let boolKey = Value.function(
      FunctionValue(domain: [.bool(true)], values: [.integer(1)], isNormalized: true))
    XCTAssertEqual(try JSON.toJSON(boolKey), "{\"TRUE\":1}")

    let mixedKeys = Value.function(
      FunctionValue(
        domain: [.integer(1), .model(ModelValue("mv"))],
        values: [string("x"), string("y")], isNormalized: false))
    XCTAssertEqual(try JSON.toJSON(mixedKeys), "{\"1\":\"x\",\"mv\":\"y\"}")

    let tupleKey = Value.function(
      FunctionValue(
        domain: [tuple([.integer(1)])], values: [.integer(1)], isNormalized: true))
    XCTAssertEqual(try JSON.toJSON(tupleKey), "{\"<<1>>\":1}")

    let setKey = Value.function(
      FunctionValue(
        domain: [.set(EnumeratedSet([.integer(1)], isNormalized: true))],
        values: [.integer(1)], isNormalized: true))
    XCTAssertEqual(try JSON.toJSON(setKey), "{\"{1}\":1}")
  }

  func testUnsupportedValues() throws {
    assertThrows(
      { _ = try JSON.toJSON(.infinite(InfiniteSet(.naturals))) },
      message: "Cannot convert value: unsupported value type tlc2.value.impl.UserValue")
    assertThrows(
      { _ = try JSON.toJSON(tuple([.infinite(InfiniteSet(.naturals))])) },
      message: "Cannot convert value: unsupported value type tlc2.value.impl.UserValue")
    assertThrows(
      { _ = try JSON.toJSONArray(string("a")) },
      message: "Cannot convert value: unsupported value type tlc2.value.impl.StringValue")
  }

  // MARK: - Deserialization

  func testDecodeScalars() throws {
    assertValuesEqual(try JSON.fromJSON("7"), .integer(7))
    assertValuesEqual(try JSON.fromJSON("-5"), .integer(-5))
    assertValuesEqual(try JSON.fromJSON("2147483647"), .integer(2147483647))
    assertValuesEqual(try JSON.fromJSON("-2147483648"), .integer(Int32.min))
    assertValuesEqual(try JSON.fromJSON("true"), .bool(true))
    assertValuesEqual(try JSON.fromJSON("false"), .bool(false))
    assertValuesEqual(try JSON.fromJSON("\"s\""), string("s"))
    assertValuesEqual(try JSON.fromJSON("\"\\u0041\""), string("A"))
    assertValuesEqual(try JSON.fromJSON("\"\\u00e9\""), string("é"))
    assertValuesEqual(try JSON.fromJSON("\"a\\\"b\\\\c\\nd\\te\""), string("a\"b\\c\nd\te"))
  }

  func testDecodeArraysAndObjects() throws {
    assertValuesEqual(try JSON.fromJSON("[]"), .emptyTuple)
    assertValuesEqual(try JSON.fromJSON("[1, 2]"), tuple([.integer(1), .integer(2)]))
    assertValuesEqual(
      try JSON.fromJSON("{\"a\": 1, \"b\": [true, \"x\"]}"),
      record([("a", .integer(1)), ("b", tuple([.bool(true), string("x")]))]))
    assertValuesEqual(
      try JSON.fromJSON("{\"a\": [1, {\"b\": []}]}"),
      record([("a", tuple([.integer(1), record([("b", .emptyTuple)])]))]))
    assertValuesEqual(try JSON.fromJSON("\"\""), string(""))
  }

  func testDecodeEmptyObjectAndDuplicateKeys() throws {
    guard case .record(let empty) = try JSON.fromJSON("{}") else {
      return XCTFail("empty object must be an empty record")
    }
    XCTAssertTrue(empty.names.isEmpty)
    XCTAssertTrue(empty.values.isEmpty)

    guard case .record(let duplicate) = try JSON.fromJSON("{\"a\": 1, \"a\": 2}") else {
      return XCTFail("object must be a record")
    }
    XCTAssertEqual(duplicate.names.map(\.text), ["a"])
    XCTAssertEqual(duplicate.values.count, 1)
    assertValuesEqual(duplicate.values[0], .integer(2))

    guard case .record(let ordered) = try JSON.fromJSON("{\"b\": 1, \"a\": 2}") else {
      return XCTFail("object must be a record")
    }
    XCTAssertEqual(ordered.names.map(\.text), ["b", "a"])
  }

  func testNullPolicy() throws {
    let message = "Cannot convert value: unsupported JSON value null"
    assertThrows({ _ = try JSON.fromJSON("null") }, message: message)
    assertThrows({ _ = try JSON.fromJSON("") }, message: message)
    assertThrows({ _ = try JSON.fromJSON(" \n\t ") }, message: message)
    assertThrows({ _ = try JSON.fromJSON("[1, null]") }, message: message)
    assertThrows({ _ = try JSON.fromJSON("{\"a\": null}") }, message: message)
  }

  func testNumberErrors() throws {
    assertThrows(
      { _ = try JSON.fromJSON("2147483648") },
      message: "Cannot convert value: expected a 32-bit integer JSON number, but found 2147483648")
    assertThrows(
      { _ = try JSON.fromJSON("-2147483649") },
      message: "Cannot convert value: expected a 32-bit integer JSON number, but found -2147483649")
    assertThrows(
      { _ = try JSON.fromJSON("1.5") },
      message: "Cannot convert value: expected a 32-bit integer JSON number, but found 1.5")
    assertThrows(
      { _ = try JSON.fromJSON("1.0") },
      message: "Cannot convert value: expected a 32-bit integer JSON number, but found 1.0")
    assertThrows(
      { _ = try JSON.fromJSON("1e2") },
      message: "Cannot convert value: expected a 32-bit integer JSON number, but found 1e2")
  }

  func testMalformedAndTrailingData() throws {
    assertThrows(
      { _ = try JSON.fromJSON("{\"a\":\n") },
      message: "java.io.EOFException: End of input at line 2 column 1 path $.a")
    let trailing = captureError { _ = try JSON.fromJSON("1 2") } ?? ""
    XCTAssertTrue(
      trailing.hasPrefix(
        "com.google.gson.stream.MalformedJsonException: Use JsonReader.setStrictness(Strictness.LENIENT) to accept malformed JSON at line 1 column 4 path $"
      ), trailing)
    XCTAssertTrue(
      trailing.contains(
        "See https://github.com/google/gson/blob/main/Troubleshooting.md#malformed-json"), trailing)
    let trailingComment = captureError { _ = try JSON.fromJSON("1 /* c */") } ?? ""
    XCTAssertTrue(
      trailingComment.hasPrefix(
        "com.google.gson.stream.MalformedJsonException: Use JsonReader.setStrictness(Strictness.LENIENT) to accept malformed JSON at line 1 column 4 path $"
      ), trailingComment)
    let unterminated = captureError { _ = try JSON.fromJSON("{\"a\": \"x") } ?? ""
    XCTAssertTrue(
      unterminated.hasPrefix(
        "com.google.gson.stream.MalformedJsonException: Unterminated string"), unterminated)
  }

  func testLenientInputAndByteOrderMark() throws {
    assertValuesEqual(try JSON.fromJSON("/* c */ 1"), .integer(1))
    let trailingComment = captureError { _ = try JSON.fromJSON("{\"a\": 1} // comment") } ?? ""
    XCTAssertTrue(
      trailingComment.hasPrefix(
        "com.google.gson.stream.MalformedJsonException: Use JsonReader.setStrictness(Strictness.LENIENT) to accept malformed JSON"
      ), trailingComment)
    assertValuesEqual(try JSON.fromJSON("{'a': 'b'}"), record([("a", string("b"))]))
    assertValuesEqual(try JSON.fromJSON("{a: b}"), record([("a", string("b"))]))
    assertValuesEqual(try JSON.fromJSON("TRUE"), .bool(true))
    assertValuesEqual(try JSON.fromJSON("\u{FEFF}1"), .integer(1))
    assertValuesEqual(try JSON.fromJSON(" \r\n\t1 \r\n "), .integer(1))
  }

  // MARK: - Newline-delimited JSON

  func testNDJSONDecoding() throws {
    assertValuesEqual(try JSON.fromJSONLines(""), .emptyTuple)
    assertValuesEqual(
      try JSON.fromJSONLines("1\n{\"a\":2}\n\n"),
      tuple([.integer(1), record([("a", .integer(2))])]))
    assertValuesEqual(
      try JSON.fromJSONLines("1\r\n2\r\n"), tuple([.integer(1), .integer(2)]))
    assertValuesEqual(
      try JSON.fromJSONLines("  \n1\n\t \n"), tuple([.integer(1)]))
    assertThrows(
      { _ = try JSON.fromJSONLines("1\nnull\n") },
      message: "Cannot convert value: unsupported JSON value null")
  }

  func testNDJSONEncoding() throws {
    XCTAssertEqual(
      try JSON.ndJSON(tuple([.integer(1), record([("a", .integer(2))])])),
      "1\n{\"a\":2}\n")
    XCTAssertEqual(try JSON.ndJSON(.emptyTuple), "")
    assertThrows(
      { _ = try JSON.ndJSON(.integer(1)) },
      message: "The second argument of ndJsonSerialize should be a sequence, but instead it is:\n1")
    assertThrows(
      { _ = try JSON.ndJSON(record([("a", .integer(1))])) },
      message:
        "The second argument of ndJsonSerialize should be a sequence, but instead it is:\n[a |-> 1]"
    )
  }

  // MARK: - Files

  func testSerializeRejectsNonSequenceOrRecord() throws {
    assertThrows(
      { _ = try JSON.serialize("unused.json", .integer(1)) },
      message: "The second argument of JsonSerialize should be a sequence or record, but instead it is:\n1"
    )
    let function = Value.function(
      FunctionValue(domain: [.integer(2)], values: [.integer(2)], isNormalized: true))
    assertThrows(
      { _ = try JSON.serialize("unused.json", function) },
      message:
        "The second argument of JsonSerialize should be a sequence or record, but instead it is:\n(2 :> 2)"
    )
  }

  func testFileRoundTrips() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let jsonPath = directory.appendingPathComponent("sub/dir/out.json").path
    let value = record([("a", .integer(1))])
    assertValuesEqual(try JSON.serialize(jsonPath, value), .bool(true))
    assertValuesEqual(try JSON.deserialize(jsonPath), value)

    let ndjsonPath = directory.appendingPathComponent("sub/out.ndjson").path
    let sequence = tuple([.integer(1), record([("a", .integer(2))])])
    assertValuesEqual(try JSON.serializeLines(ndjsonPath, sequence), .bool(true))
    assertValuesEqual(try JSON.deserializeLines(ndjsonPath), sequence)
  }

  func testFileErrors() throws {
    let missing = FileManager.default.temporaryDirectory
      .appendingPathComponent("missing-\(UUID().uuidString).json").path
    assertThrows(
      { _ = try JSON.deserialize(missing) },
      message: "\(missing) (No such file or directory)")
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    assertThrows(
      { _ = try JSON.serialize(directory.path, tuple([.integer(1)])) },
      message: "\(directory.path) (Is a directory)")
  }
}
