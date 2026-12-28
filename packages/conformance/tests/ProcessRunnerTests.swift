import Foundation
import XCTest

@testable import conformance

final class ProcessRunnerTests: XCTestCase {
  func testChildSeesEOFWithAnOpenInputPipe() throws {
    let input = Pipe()
    let saved = dup(STDIN_FILENO)
    guard saved >= 0 else { return XCTFail("Cannot save stdin") }
    defer {
      _ = dup2(saved, STDIN_FILENO)
      close(saved)
    }
    XCTAssertEqual(dup2(input.fileHandleForReading.fileDescriptor, STDIN_FILENO), STDIN_FILENO)
    let result = try withExtendedLifetime(input) {
      try runProcess(
        executable: URL(fileURLWithPath: "/bin/cat"), arguments: [],
        directory: FileManager.default.temporaryDirectory, timeout: 2)
    }
    XCTAssertFalse(result.timedOut)
    XCTAssertNil(result.signal)
    XCTAssertEqual(result.exitCode, 0)
    XCTAssertTrue(result.stdout.isEmpty)
  }
}
