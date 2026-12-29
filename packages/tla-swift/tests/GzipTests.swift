import XCTest

@testable import TLA

final class GzipTests: XCTestCase {
  private var payload: [UInt8] { systemGzip() }

  private let level1 =
    "H4sIAAAAAAAEA+2Wyw2AMAxDV/EdiR24c2SBUsK3EOiH3/R0DuRzrByi2H7NKDjSZBe0Xq8Nvd6Y07oH6CkeMY+deR90OpRo6qpA9MYKTuOSBFhddy8h4BLnsoDbeDd+CL3ADGFashfYpyQHMhLZ8kcU/QH7CJdHMAwAAA=="
  private let level9 =
    "H4sIAAAAAAACA+3MuQ2AMBBE0VYmR6IHckIaMGY5DQs+uKrHdaCJ/9drRsGRJrug9Xpt6PXGnNY9QE/xiDk78z7odCjR1FWB6I0VnMYlCbC67l5CwCXO5YEaNWrUqFGjRo0aNWo/0j77CJdHMAwAAA=="

  private func systemGzip() -> [UInt8] {
    var result: [UInt8] = []
    for _ in 0..<40 {
      result.append(
        contentsOf: Array(
          "The quick brown fox jumps over the lazy dog. TLA+ trace values compress well. ".utf8))
    }
    return result
  }

  private func readUInt32LE(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
    UInt32(bytes[offset])
      | (UInt32(bytes[offset + 1]) << 8)
      | (UInt32(bytes[offset + 2]) << 16)
      | (UInt32(bytes[offset + 3]) << 24)
  }

  private func gunzipMember(_ bytes: [UInt8]) throws -> [UInt8] {
    XCTAssertGreaterThanOrEqual(bytes.count, 18)
    XCTAssertEqual(Array(bytes.prefix(3)), [0x1f, 0x8b, 0x08])
    let output = try nodeZlib.inflateRaw(Array(bytes[10..<(bytes.count - 8)])).output
    XCTAssertEqual(readUInt32LE(bytes, bytes.count - 8), nodeZlib.crc32(output, 0))
    XCTAssertEqual(readUInt32LE(bytes, bytes.count - 4), UInt32(truncatingIfNeeded: output.count))
    return output
  }

  func testReadsSystemGzipAtLevels1And9() throws {
    let expected = systemGzip()
    for encoded in [level1, level9] {
      guard let data = Data(base64Encoded: encoded) else {
        return XCTFail("invalid base64 fixture")
      }
      let bytes = [UInt8](data)
      XCTAssertEqual(try gunzipMember(bytes), expected)
    }
  }

  func testWritesValidGzipAndReadsBack() throws {
    let compressed = try nodeZlib.gzipSync(payload)
    XCTAssertEqual(try gunzipMember(compressed), payload)
    let empty = try nodeZlib.gzipSync([])
    XCTAssertEqual(try gunzipMember(empty), [])

    let files = FileSystem()
    var store: [String: [UInt8]] = [:]
    files.readFile = { store[$0] }
    files.writeFile = { store[$0] = $1 }
    let operators = createValueFileOperators(files)
    let value = Value.string(TlaString.get(String(decoding: payload, as: UTF8.self)))
    _ = try operators[0].evaluate(
      ValueArray([value, .string(TlaString.get("x")), .boolean(true)]), nil)
    let decoded = try operators[1].evaluate(
      ValueArray([.string(TlaString.get("x")), .boolean(true)]), nil)
    XCTAssertTrue(decoded === value)
  }

  func testReadsMultipleMembersAndSkipsTrailingBytes() throws {
    let files = FileSystem()
    var store: [String: [UInt8]] = [:]
    files.readFile = { store[$0] }
    files.writeFile = { store[$0] = $1 }
    let operators = createValueFileOperators(files)
    let value = Value.string(TlaString.get("first second"))
    _ = try operators[0].evaluate(
      ValueArray([value, .string(TlaString.get("raw")), .boolean(false)]), nil)
    guard let raw = store["raw"] else { return XCTFail("missing raw value") }
    let split = raw.count / 2
    let one = try nodeZlib.gzipSync(Array(raw[..<split]))
    let two = try nodeZlib.gzipSync(Array(raw[split...]))
    var combined = one + two
    combined.append(contentsOf: [1, 2, 3])
    store["x"] = combined
    let decoded = try operators[1].evaluate(
      ValueArray([.string(TlaString.get("x")), .boolean(true)]), nil)
    XCTAssertTrue(decoded === value)
  }

  func testBadInputThrowsNamedErrors() throws {
    let files = FileSystem()
    var store: [String: [UInt8]] = ["x": [1, 2, 3]]
    files.readFile = { store[$0] }
    files.writeFile = { store[$0] = $1 }
    let deserialize = createValueFileOperators(files)[1]
    do {
      _ = try deserialize.evaluate(ValueArray([.string(TlaString.get("x")), .boolean(true)]), nil)
      XCTFail("expected TlaEvaluationError")
    } catch let error as TlaEvaluationError {
      let message = try error.message
      XCTAssertTrue(message.contains("tlc2.overrides.IOUtils.ioDeserialize"), message)
      XCTAssertTrue(message.hasSuffix("\nNot in GZIP format"), message)
    }
    let compressed = try nodeZlib.gzipSync(Array("some compressed data".utf8))
    store["x"] = Array(compressed.dropLast())
    XCTAssertThrowsError(
      try deserialize.evaluate(ValueArray([.string(TlaString.get("x")), .boolean(true)]), nil)
    ) { error in
      XCTAssertNotNil(error as? TlaEvaluationError)
    }
    var corrupted = compressed
    corrupted[10] ^= 0xff
    store["x"] = corrupted
    XCTAssertThrowsError(
      try deserialize.evaluate(ValueArray([.string(TlaString.get("x")), .boolean(true)]), nil)
    ) { error in
      XCTAssertNotNil(error as? TlaEvaluationError)
    }
  }
}
