import XCTest

@testable import conformance

final class TranscriptDifferenceTests: XCTestCase {
  func testReportsTheFirstDifferingLine() {
    XCTAssertNil(getTranscriptDifference("a\nb", "a\nb"))
    XCTAssertEqual(getTranscriptDifference("a\nb", "a\nc"), "Transcript line 2\n- b\n+ c")
    XCTAssertEqual(getTranscriptDifference("a", "a\nb"), "Transcript line 2\n- <end>\n+ b")
  }

  func testComparesBytesRatherThanCanonicalCharacters() {
    XCTAssertNotNil(getTranscriptDifference("\u{E9}", "e\u{301}"))
  }
}
