/// tla-ts src/prover/cascade.ts
import Foundation

private let spareDelayMs = 500

enum SlotUse {
  case obligation
  case spare
}

// Mutable free count and waiter queues are guarded by lock.
final class CascadeSlots: @unchecked Sendable {
  private let lock = NSLock()
  private var free: Int
  private var waitingObligation: [CheckedContinuation<Void, Never>] = []
  private var waitingSpare: [CheckedContinuation<Void, Never>] = []

  init(count: Int) {
    free = count
  }

  func take(_ use: SlotUse) async {
    await withCheckedContinuation { continuation in
      lock.lock()
      if free > 0 {
        free -= 1
        lock.unlock()
        continuation.resume()
      } else {
        switch use {
        case .obligation: waitingObligation.append(continuation)
        case .spare: waitingSpare.append(continuation)
        }
        lock.unlock()
      }
    }
  }

  func release() {
    lock.lock()
    let next: CheckedContinuation<Void, Never>?
    if !waitingObligation.isEmpty {
      next = waitingObligation.removeFirst()
    } else if !waitingSpare.isEmpty {
      next = waitingSpare.removeFirst()
    } else {
      free += 1
      next = nil
    }
    lock.unlock()
    next?.resume()
  }
}

func createSlots(_ count: Int) -> CascadeSlots {
  CascadeSlots(count: count)
}

// Guarded by lock.
final class CascadeSignal: @unchecked Sendable {
  private let lock = NSLock()
  private var isAborted = false
  private var nextObserver = 0
  private var observers: [Int: () -> Void] = [:]

  var aborted: Bool {
    lock.lock()
    defer { lock.unlock() }
    return isAborted
  }

  init() {}

  @discardableResult
  func observe(_ handler: @escaping () -> Void) -> Int {
    lock.lock()
    if isAborted {
      lock.unlock()
      handler()
      return 0
    }
    nextObserver += 1
    let token = nextObserver
    observers[token] = handler
    lock.unlock()
    return token
  }

  func removeObserver(_ token: Int) {
    lock.lock()
    observers.removeValue(forKey: token)
    lock.unlock()
  }

  func abort() {
    lock.lock()
    guard !isAborted else {
      lock.unlock()
      return
    }
    isAborted = true
    let handlers = Array(observers.values)
    observers.removeAll()
    lock.unlock()
    for handler in handlers { handler() }
  }

  func throwIfAborted() throws {
    if aborted { throw TlaProverError("This operation was aborted") }
  }
}

struct CascadeOptions<Step: Hashable & Sendable, Value: Sendable> {
  let slots: CascadeSlots
  let steps: [Step]
  let shouldStart: (Step) -> Bool
  let start: (Step, CascadeSignal) async throws -> Value
}

private final class StartedStep<Value: Sendable> {
  let result: Task<Value, Error>
  var isHoldingSlot: Bool

  init(result: Task<Value, Error>, isHoldingSlot: Bool) {
    self.result = result
    self.isHoldingSlot = isHoldingSlot
  }
}

final class Cascade<Step: Hashable & Sendable, Value: Sendable> {
  private let options: CascadeOptions<Step, Value>
  private let signal = CascadeSignal()
  private let lock = NSLock()
  private var started: [Step: StartedStep<Value>] = [:]
  private var timer: Task<Void, Never>?

  init(_ options: CascadeOptions<Step, Value>) {
    self.options = options
    // HACK: most proofs end sooner, and starting another prover for each would slow the rest down.
    timer = Task { [weak self] in
      do {
        try await Task.sleep(nanoseconds: UInt64(spareDelayMs) * 1_000_000)
      } catch {
        return
      }
      guard !Task.isCancelled, let self else { return }
      await self.startSpares()
    }
  }

  private func start(_ step: Step, isHoldingSlot: Bool) -> StartedStep<Value> {
    let startedStep = StartedStep(
      result: Task { try await options.start(step, signal) }, isHoldingSlot: isHoldingSlot)
    lock.lock()
    started[step] = startedStep
    lock.unlock()
    return startedStep
  }

  private func getOrStart(_ step: Step) -> StartedStep<Value> {
    lock.lock()
    if let existing = started[step] {
      lock.unlock()
      return existing
    }
    lock.unlock()
    return start(step, isHoldingSlot: false)
  }

  private func freeSlot(_ step: StartedStep<Value>) {
    lock.lock()
    let shouldRelease = step.isHoldingSlot
    step.isHoldingSlot = false
    lock.unlock()
    if shouldRelease { options.slots.release() }
  }

  private func isStepStarted(_ step: Step) -> Bool {
    lock.lock()
    defer { lock.unlock() }
    return started[step] != nil
  }

  private func startSpares() async {
    for step in options.steps.dropFirst() {
      await options.slots.take(.spare)
      if signal.aborted {
        options.slots.release()
        return
      }
      if isStepStarted(step) || !options.shouldStart(step) {
        options.slots.release()
      } else {
        let spare = start(step, isHoldingSlot: true)
        Task { [weak self] in
          _ = await spare.result.result
          self?.freeSlot(spare)
        }
      }
    }
  }

  func run(_ step: Step) async throws -> Value {
    let running = getOrStart(step)
    freeSlot(running)
    return try await running.result.value
  }

  func close() {
    timer?.cancel()
    signal.abort()
  }
}

func openCascade<Step: Hashable & Sendable, Value: Sendable>(
  _ options: CascadeOptions<Step, Value>
) -> Cascade<Step, Value> {
  Cascade(options)
}
