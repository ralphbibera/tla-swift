import XCTest

@testable import TLA

final class JarTests: XCTestCase {
  func testReadsStoredAndDeflatedEntries() throws {
    let bytes: [UInt8] = [
      80, 75, 3, 4, 20, 0, 0, 0, 0, 0, 0, 0, 33, 0, 11, 249, 67, 86, 6, 0, 0, 0, 6, 0, 0, 0, 10, 0,
      0, 0, 115, 116, 111, 114, 101, 100, 46, 116, 120, 116, 115, 116, 111, 114, 101, 100, 80, 75,
      3, 4, 20, 0, 0, 0, 8, 0, 0, 0, 33, 0, 243, 49, 162, 13, 14, 0, 0, 0, 88, 2, 0, 0, 12, 0, 0, 0,
      100, 101, 102, 108, 97, 116, 101, 100, 46, 116, 120, 116, 203, 72, 205, 201, 201, 87, 200, 24,
      37, 71, 73, 170, 146, 0, 80, 75, 1, 2, 20, 3, 20, 0, 0, 0, 0, 0, 0, 0, 33, 0, 11, 249, 67, 86,
      6, 0, 0, 0, 6, 0, 0, 0, 10, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 128, 1, 0, 0, 0, 0, 115, 116,
      111, 114, 101, 100, 46, 116, 120, 116, 80, 75, 1, 2, 20, 3, 20, 0, 0, 0, 8, 0, 0, 0, 33, 0,
      243, 49, 162, 13, 14, 0, 0, 0, 88, 2, 0, 0, 12, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 128, 1, 46,
      0, 0, 0, 100, 101, 102, 108, 97, 116, 101, 100, 46, 116, 120, 116, 80, 75, 5, 6, 0, 0, 0, 0,
      2, 0, 2, 0, 114, 0, 0, 0, 102, 0, 0, 0, 0, 0,
    ]
    let path = NSTemporaryDirectory() + "test-jar-\(UUID().uuidString).jar"
    try Data(bytes).write(to: URL(fileURLWithPath: path))
    defer { try? FileManager.default.removeItem(atPath: path) }
    XCTAssertEqual(try getJarEntryNames(path, ""), ["stored.txt", "deflated.txt"])
    XCTAssertEqual(try readJarEntry(path, "stored.txt"), Array("stored".utf8))
    guard let deflated = try readJarEntry(path, "deflated.txt") else {
      return XCTFail("missing deflated.txt")
    }
    let text = String(decoding: deflated, as: UTF8.self)
    XCTAssertEqual(text, String(repeating: "hello ", count: 100))
  }
}
