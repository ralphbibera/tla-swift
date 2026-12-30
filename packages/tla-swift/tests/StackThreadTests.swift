import Foundation
import XCTest

import class TLA.Port

@testable import TLA

final class StackThreadTests: XCTestCase {
  func testConfigureCheckAndResetEngineStackLimit() throws {
    let previous = engineStackLimit
    defer { engineStackLimit = previous }

    resetEngineStackLimit()
    XCTAssertEqual(engineStackLimit, 0)
    XCTAssertNoThrow(try checkEngineStack())

    configureEngineStackLimit(stackSize: 1024 * 1024, guardMargin: 512 * 1024)
    XCTAssertGreaterThan(engineStackLimit, 0)
    XCTAssertNoThrow(try checkEngineStack())

    engineStackLimit = UInt.max
    XCTAssertThrowsError(try checkEngineStack()) { error in
      XCTAssertTrue(error is EngineStackOverflow)
    }

    resetEngineStackLimit()
    XCTAssertEqual(engineStackLimit, 0)
    XCTAssertNoThrow(try checkEngineStack())
  }

  func testConfigureEngineStackLimitClampsUnderflowToZero() {
    let previous = engineStackLimit
    defer { engineStackLimit = previous }

    configureEngineStackLimit(stackSize: 128, guardMargin: 256)
    XCTAssertEqual(engineStackLimit, 0)
    XCTAssertNoThrow(try checkEngineStack())
  }

  func testSpawnWorkersConfiguresStackSizeAndLimit() throws {
    struct Report: Sendable {
      let stackSize: Int
      let limit: UInt
      let hasParentPort: Bool
      let checkSucceeded: Bool
      let isMainThread: Bool
    }

    let previous = engineStackLimit
    defer { engineStackLimit = previous }
    resetEngineStackLimit()

    let lock = NSLock()
    var reports: [Report] = []
    var workerErrors: [String] = []
    let done = expectation(description: "worker reports stack settings")

    let minimumStackSize = checkStackMb * 1024 * 1024
    let workers: [WorkerHandle] = try spawnWorkers(
      [
        { (report: Report) in
          lock.lock()
          reports.append(report)
          lock.unlock()
          done.fulfill()
        }
      ],
      { error in
        lock.lock()
        workerErrors.append(String(describing: error))
        lock.unlock()
        done.fulfill()
      },
      stackSize: 1024
    ) { (context: WorkerContext<Int, Report>) in
      let checkSucceeded: Bool
      do {
        try checkEngineStack()
        checkSucceeded = true
      } catch {
        checkSucceeded = false
      }
      let parentPort: Port<Int>? = getParentPort()
      context.outgoing.postMessage(
        Report(
          stackSize: Thread.current.stackSize,
          limit: engineStackLimit,
          hasParentPort: parentPort != nil,
          checkSucceeded: checkSucceeded,
          isMainThread: Thread.isMainThread
        ))
    }
    defer {
      for worker in workers { worker.terminate() }
    }

    wait(for: [done], timeout: 10)
    XCTAssertTrue(workerErrors.isEmpty, "worker errors: \(workerErrors)")
    XCTAssertEqual(reports.count, 1)
    let report = reports[0]
    XCTAssertGreaterThanOrEqual(report.stackSize, minimumStackSize)
    XCTAssertGreaterThan(report.limit, 0)
    XCTAssertTrue(report.hasParentPort)
    XCTAssertTrue(report.checkSucceeded)
    XCTAssertFalse(report.isMainThread)
    XCTAssertEqual(engineStackLimit, 0)
  }

  func testSpawnWorkersHonorsLargerRequestedStackSize() throws {
    let requested = (checkStackMb + 2) * 1024 * 1024
    let lock = NSLock()
    var observedStackSize = 0
    var observedLimit: UInt = 0
    var workerErrors: [String] = []
    let done = expectation(description: "worker reports custom stack size")

    let workers: [WorkerHandle] = try spawnWorkers(
      [
        { (report: (Int, UInt)) in
          lock.lock()
          observedStackSize = report.0
          observedLimit = report.1
          lock.unlock()
          done.fulfill()
        }
      ],
      { error in
        lock.lock()
        workerErrors.append(String(describing: error))
        lock.unlock()
        done.fulfill()
      },
      stackSize: requested
    ) { (context: WorkerContext<Int, (Int, UInt)>) in
      context.outgoing.postMessage((Thread.current.stackSize, engineStackLimit))
    }
    defer {
      for worker in workers { worker.terminate() }
    }

    wait(for: [done], timeout: 10)
    XCTAssertTrue(workerErrors.isEmpty, "worker errors: \(workerErrors)")
    XCTAssertEqual(observedStackSize, requested)
    XCTAssertGreaterThan(observedLimit, 0)
  }
}
