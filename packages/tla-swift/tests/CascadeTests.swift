import XCTest

@testable import TLA

private final class StepRecorder {
  private let lock = NSLock()
  private var values: [Int] = []

  func append(_ value: Int) {
    lock.lock()
    values.append(value)
    lock.unlock()
  }

  var snapshot: [Int] {
    lock.lock()
    defer { lock.unlock() }
    return values
  }
}

final class CascadeTests: XCTestCase {
  func testSlotsLimitAndRelease() async {
    let slots = createSlots(1)
    await slots.take(.obligation)
    var acquired = false
    let waiter = Task {
      await slots.take(.spare)
      acquired = true
    }
    try? await Task.sleep(nanoseconds: 30_000_000)
    XCTAssertFalse(acquired)
    slots.release()
    await waiter.value
    XCTAssertTrue(acquired)
  }

  func testCascadeRunAndSpareStart() async throws {
    let recorder = StepRecorder()
    let slots = createSlots(2)
    let cascade = openCascade(
      CascadeOptions<Int, Int>(
        slots: slots,
        steps: [1, 2, 3],
        shouldStart: { _ in true },
        start: { step, _ in
          recorder.append(step)
          return step * 2
        }))
    let first = try await cascade.run(1)
    XCTAssertEqual(first, 2)
    try? await Task.sleep(nanoseconds: 700_000_000)
    cascade.close()
    XCTAssertEqual(Set(recorder.snapshot), Set([1, 2, 3]))
  }

  func testCascadeCloseAbortsSignal() async throws {
    let slots = createSlots(1)
    let cascade = openCascade(
      CascadeOptions<Int, Int>(
        slots: slots,
        steps: [1],
        shouldStart: { _ in false },
        start: { step, signal in
          try? await Task.sleep(nanoseconds: 100_000_000)
          if signal.aborted { throw TlaProverError("aborted") }
          return step
        }))
    let task = Task { try await cascade.run(1) }
    cascade.close()
    do {
      _ = try await task.value
      XCTFail("Expected abort")
    } catch {
      XCTAssertTrue(signalDescription(error).contains("aborted"), "\(error)")
    }
  }
}

private func signalDescription(_ error: Error) -> String {
  if let prover = error as? TlaProverError {
    return (try? prover.message) ?? String(describing: error)
  }
  return String(describing: error)
}
