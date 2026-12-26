import XCTest
@testable import TLA

final class ValueStreamTests: XCTestCase {
  private func withSession<T>(_ body: () throws -> T) rethrows -> T {
    try CheckSession.$current.withValue(CheckSession(reporter: Reporter { _ in })) {
      try body()
    }
  }

  private func bytes(_ hex: String) -> [UInt8] {
    let compact = hex.replacingOccurrences(of: " ", with: "")
    var result: [UInt8] = []
    var index = compact.startIndex
    while index < compact.endIndex {
      let next = compact.index(index, offsetBy: 2)
      result.append(UInt8(compact[index..<next], radix: 16)!)
      index = next
    }
    return result
  }

  private func deserialize(_ bytes: [UInt8]) throws -> Value {
    try ValueStream.deserialize(ValueStream.InflatedStream(data: bytes, failure: nil), source: "file value")
  }

  func testReadsTlcBytes() throws {
    try withSession {
      XCTAssertEqual(try deserialize(bytes("01 00000007")).description, "7")
      XCTAssertEqual(
        try deserialize(bytes("05 fffffffd 01 00000003 01 00000001 01 00000002")).description,
        "{1, 2, 3}")
      XCTAssertEqual(
        try deserialize(
          bytes("09 0002 02 01 00000001 01 00000002 01 00000005 01 00000006")
        ).description, "(1 :> 2 @@ 5 :> 6)")
      XCTAssertEqual(
        try deserialize(
          bytes("09 0002 00 00000001 00000002 01 00000002 01 00000004")
        ).description, "<<2, 4>>")
    }
  }

  func testRoundTripsValuesAndGzip() throws {
    try withSession {
      let value = Value.tuple(TupleValue([
        .bool(true), .integer(-5), .string("abc"),
        .set(EnumeratedSet([.integer(3), .integer(1)], isNormalized: false)),
        .interval(Interval(1, 3)),
        .record(RecordValue(
          names: [InternedString.get("b"), InternedString.get("a")],
          values: [.integer(1), .string("z")], isNormalized: false)),
        .function(FunctionValue(domain: [.integer(5)], values: [.integer(2)], isNormalized: true)),
        .emptySet,
      ]))
      let raw = try ValueStream.serialize(value)
      XCTAssertEqual(try deserialize(raw).description, value.description)
      let compressed = try ValueStream.gzip(raw)
      let inflated = try ValueStream.gunzipLikeJava(compressed, source: "file value")
      XCTAssertNil(inflated.failure)
      XCTAssertEqual(try ValueStream.deserialize(inflated, source: "file value").description, value.description)
    }
  }

  func testMalformedInputReportsCutShortAndGzipErrors() throws {
    try withSession {
      XCTAssertThrowsError(try deserialize(bytes("01 0000"))) { error in
        XCTAssertEqual((error as? EvaluationError)?.message, "The file value is cut short.")
      }
      XCTAssertThrowsError(try ValueStream.gunzipLikeJava(bytes("01 00000007"), source: "file seven")) { error in
        XCTAssertEqual((error as? EvaluationError)?.message, "Not in GZIP format")
      }
      let gz = try ValueStream.gzip(bytes("01 00000007"))
      let trailing = gz + [1, 2, 3]
      let stream = try ValueStream.gunzipLikeJava(trailing, source: "file value")
      XCTAssertNil(stream.failure)
      XCTAssertEqual(try ValueStream.deserialize(stream, source: "file value").description, "7")
    }
  }
}
