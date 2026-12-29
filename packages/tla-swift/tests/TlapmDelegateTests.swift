import XCTest

@testable import TLA

final class TlapmDelegateTests: XCTestCase {
  func testMissingTlapmReportsTheMissingBackend() async throws {
    let oldPath = ProcessInfo.processInfo.environment["PATH"]
    setenv("PATH", "", 1)
    defer { if let oldPath { setenv("PATH", oldPath, 1) } }
    await XCTAssertThrowsErrorAsync(
      try await proveWithTlapm(
        TlapmRequest(obligations: [], modules: OrderedMap(), rootName: "M"))
    ) { error in
      XCTAssertTrue(error is TlaMissingBackendError)
      let message = (error as? TlaError).map { try? $0.message } ?? nil
      XCTAssertTrue((message ?? "\(error)").contains("tlapm is not installed"), message ?? "")
      XCTAssertTrue((message ?? "\(error)").contains(tlapsWebsite), message ?? "")
    }
  }
}

private func XCTAssertThrowsErrorAsync<T>(
  _ expression: @autoclosure () async throws -> T,
  _ verify: (Error) -> Void,
  file: StaticString = #filePath,
  line: UInt = #line
) async {
  do {
    _ = try await expression()
    XCTFail("expected an error", file: file, line: line)
  } catch {
    verify(error)
  }
}
