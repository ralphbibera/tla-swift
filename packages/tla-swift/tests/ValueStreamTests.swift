import XCTest

@testable import TLA

final class ValueStreamTests: XCTestCase {
  private func makeOps() -> (
    store: () -> [String: [UInt8]],
    setBytes: (String, [UInt8]) -> Void,
    serialize: (Value, String, Bool) throws -> Void,
    deserialize: (String, Bool) throws -> Value
  ) {
    var filesMap: [String: [UInt8]] = [:]
    let files = FileSystem()
    files.readFile = { path in filesMap[path] }
    files.writeFile = { path, bytes in filesMap[path] = bytes }
    let operators = createValueFileOperators(files)
    guard let serOp = operators.first(where: { $0.name == "IOSerialize" }),
      let deserOp = operators.first(where: { $0.name == "IODeserialize" })
    else {
      XCTFail("Missing IOSerialize/IODeserialize operators")
      return (
        store: { filesMap },
        setBytes: { _, _ in },
        serialize: { _, _, _ in throw TlaEvaluationError("Missing IOSerialize") },
        deserialize: { _, _ in throw TlaEvaluationError("Missing IODeserialize") }
      )
    }
    return (
      store: { filesMap },
      setBytes: { path, bytes in filesMap[path] = bytes },
      serialize: { value, path, compressed in
        _ = try serOp.evaluate(
          ValueArray([value, .string(TlaString.get(path)), .boolean(compressed)]), nil)
      },
      deserialize: { path, compressed in
        try deserOp.evaluate(
          ValueArray([.string(TlaString.get(path)), .boolean(compressed)]), nil)
      }
    )
  }

  private func bytes(_ hex: String) throws -> [UInt8] {
    let compact = hex.replacingOccurrences(of: " ", with: "")
    var result: [UInt8] = []
    var index = compact.startIndex
    while index < compact.endIndex {
      let next = compact.index(index, offsetBy: 2)
      guard let byte = UInt8(compact[index..<next], radix: 16) else {
        throw TlaEvaluationError("Invalid hex byte")
      }
      result.append(byte)
      index = next
    }
    return result
  }

  func testReadsTlcBytes() throws {
    _ = resetStringOrder()
    let ops = makeOps()
    ops.setBytes("seven", try bytes("01 00000007"))
    XCTAssertEqual(try formatValue(try ops.deserialize("seven", false)), "7")
    ops.setBytes("set", try bytes("05 fffffffd 01 00000003 01 00000001 01 00000002"))
    XCTAssertEqual(try formatValue(try ops.deserialize("set", false)), "{1, 2, 3}")
    ops.setBytes("fn", try bytes("09 0002 02 01 00000001 01 00000002 01 00000005 01 00000006"))
    XCTAssertEqual(try formatValue(try ops.deserialize("fn", false)), "(1 :> 2 @@ 5 :> 6)")
    ops.setBytes("tuple", try bytes("09 0002 00 00000001 00000002 01 00000002 01 00000004"))
    XCTAssertEqual(try formatValue(try ops.deserialize("tuple", false)), "<<2, 4>>")
  }

  func testRoundTripsValuesAndGzip() throws {
    _ = resetStringOrder()
    let ops = makeOps()
    let value = Value.object(
      createTuple(
        ValueArray([
          .boolean(true),
          .number(-5),
          .string(TlaString.get("abc")),
          .object(try createSet(ValueArray([.number(3), .number(1)]))),
          .object(IntervalValue(1, 3)),
          .object(
            try createRecord([
              (TlaString.get("b"), .number(1)),
              (TlaString.get("a"), .string(TlaString.get("z"))),
            ])),
          .object(try createFunction([(.number(5), .number(2))])),
          .object(emptySet),
        ])))
    let expected = try formatValue(value)
    try ops.serialize(value, "raw", false)
    XCTAssertEqual(try formatValue(try ops.deserialize("raw", false)), expected)
    try ops.serialize(value, "gz", true)
    XCTAssertEqual(try formatValue(try ops.deserialize("gz", true)), expected)
  }

  func testMalformedInputReportsCutShortAndGzipErrors() throws {
    _ = resetStringOrder()
    let ops = makeOps()
    ops.setBytes("value", try bytes("01 0000"))
    XCTAssertThrowsError(try ops.deserialize("value", false)) { error in
      XCTAssertEqual(
        (error as? TlaEvaluationError).map { try? $0.message } ?? nil,
        "The file value is cut short.")
    }
    ops.setBytes("seven", try bytes("01 00000007"))
    XCTAssertThrowsError(try ops.deserialize("seven", true)) { error in
      let message = (error as? TlaEvaluationError).map { try? $0.message } ?? nil
      XCTAssertTrue(
        message?.contains("tlc2.overrides.IOUtils.ioDeserialize") == true, message ?? "")
      XCTAssertTrue(message?.hasSuffix("\nNot in GZIP format") == true, message ?? "")
    }
    let gz = try zlib.gzipSync(try bytes("01 00000007"))
    ops.setBytes("trailing", gz + [1, 2, 3])
    XCTAssertEqual(try formatValue(try ops.deserialize("trailing", true)), "7")
  }
}
