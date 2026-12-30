import XCTest

@testable import TLA

final class MD5Tests: XCTestCase {
  func testKnownVectors() {
    XCTAssertEqual(getMd5(""), "d41d8cd98f00b204e9800998ecf8427e")
    XCTAssertEqual(getMd5("a"), "0cc175b9c0f1b6a831c399e269772661")
    XCTAssertEqual(getMd5("abc"), "900150983cd24fb0d6963f7d28e17f72")
    XCTAssertEqual(getMd5("message digest"), "f96b697d7cb7938d525a2f31aaf161d0")
  }

  func testMultiBlockAndUTF8() {
    XCTAssertEqual(
      getMd5("The quick brown fox jumps over the lazy dog"),
      "9e107d9d372bb6826bd81d3542a419d6")
    XCTAssertEqual(getMd5("é"), "66ddcd97cfdeabb2f6fb8a999b4bc76f")
  }
}
