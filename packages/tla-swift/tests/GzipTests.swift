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
        contentsOf: Array("The quick brown fox jumps over the lazy dog. TLA+ trace values compress well. ".utf8))
    }
    return result
  }

  func testReadsSystemGzipAtLevels1And9() throws {
    let expected = systemGzip()
    for encoded in [level1, level9] {
      let bytes = [UInt8](Data(base64Encoded: encoded)!)
      XCTAssertEqual(try Gzip.gunzip(bytes, source: "file x"), expected)
    }
  }

  func testWritesValidGzipAndReadsBack() throws {
    let compressed = try Gzip.compress(payload)
    XCTAssertEqual(try Gzip.gunzip(compressed, source: "file x"), payload)
    let empty = try Gzip.compress([])
    XCTAssertEqual(try Gzip.gunzip(empty, source: "file x"), [])
  }

  func testReadsMultipleMembersAndSkipsTrailingBytes() throws {
    let one = try Gzip.compress(Array("first ".utf8))
    let two = try Gzip.compress(Array("second".utf8))
    var combined = one + two
    combined.append(contentsOf: [1, 2, 3])
    XCTAssertEqual(try Gzip.gunzip(combined, source: "file x"), Array("first second".utf8))
  }

  func testBadInputThrowsNamedErrors() throws {
    XCTAssertThrowsError(try Gzip.gunzip([1, 2, 3], source: "file x")) { error in
      XCTAssertEqual((error as? GzipError)?.message, "Not in GZIP format")
    }
    let compressed = try Gzip.compress(Array("some compressed data".utf8))
    XCTAssertThrowsError(try Gzip.gunzip(Array(compressed.dropLast()), source: "file x")) { error in
      XCTAssertNotNil(error as? GzipError)
    }
    var corrupted = compressed
    corrupted[10] ^= 0xff
    XCTAssertThrowsError(try Gzip.gunzip(corrupted, source: "file x")) { error in
      XCTAssertNotNil(error as? GzipError)
    }
  }
}
