import XCTest
@testable import TLA

final class StackThreadTests: XCTestCase {
  func testLargeStackExecutorRunsTasksOnWorkerThread() async throws {
    guard #available(macOS 15.0, *) else { return }
    let isWorker = await Task(executorPreference: LargeStackExecutor.shared) {
      LargeStackThread.isWorker && LargeStackThread.startAddress != nil
    }.value
    XCTAssertTrue(isWorker)
  }
}
