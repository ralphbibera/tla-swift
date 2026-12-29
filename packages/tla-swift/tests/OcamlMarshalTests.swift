import XCTest

@testable import TLA

final class OcamlMarshalTests: XCTestCase {
  private func assertSame(
    _ actual: OcamlValue, _ expected: OcamlValue, file: StaticString = #filePath,
    line: UInt = #line
  ) {
    switch (actual, expected) {
    case (.number(let left), .number(let right)):
      XCTAssertEqual(left, right, file: file, line: line)
    case (.string(let left), .string(let right)):
      XCTAssertEqual(left, right, file: file, line: line)
    case (.float(let left), .float(let right)):
      XCTAssertEqual(left, right, file: file, line: line)
    case (.block(let left), .block(let right)):
      XCTAssertEqual(left.tag, right.tag, file: file, line: line)
      XCTAssertEqual(left.fields.count, right.fields.count, file: file, line: line)
      for (first, second) in zip(left.fields, right.fields) {
        assertSame(first, second, file: file, line: line)
      }
    default:
      XCTFail("Different OCaml values", file: file, line: line)
    }
  }

  func testSmallIntegerAndStringEncoding() throws {
    XCTAssertEqual(
      writeMarshaled(.number(5)),
      [
        0x84, 0x95, 0xa6, 0xbe, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0x45,
      ])
    XCTAssertEqual(
      writeMarshaled(.string("a")),
      [
        0x84, 0x95, 0xa6, 0xbe, 0, 0, 0, 2, 0, 0, 0, 1, 0, 0, 0, 2, 0, 0, 0, 2, 0x21, 0x61,
      ])
    let decoded = try readMarshaled(writeMarshaled(.string("a")), 0)
    assertSame(decoded.value, .string("a"))
    XCTAssertEqual(decoded.next, 22)
  }

  func testNestedBlockAndFloatRoundTrip() throws {
    let value = OcamlValue.block(
      createBlock(
        0,
        [
          .number(1), .string("abc"), .float(1.5),
          .block(createBlock(17, [.number(300), .string(String(repeating: "x", count: 300))])),
        ]))
    let encoded = writeMarshaled(value)
    let decoded = try readMarshaled(encoded, 0)
    assertSame(decoded.value, value)
    XCTAssertEqual(decoded.next, encoded.count)
  }

  func testCorruptedFingerprintFile() {
    XCTAssertThrowsError(try readMarshaled([], 0)) { error in
      XCTAssertEqual(try? (error as? TlaProofError)?.message, "corrupted fingerprint file")
    }
    var bytes = writeMarshaled(.number(1))
    bytes[0] = 0
    XCTAssertThrowsError(try readMarshaled(bytes, 0))
    bytes = writeMarshaled(.number(1))
    bytes.removeLast()
    XCTAssertThrowsError(try readMarshaled(bytes, 0))
  }
}
