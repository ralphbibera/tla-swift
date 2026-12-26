import Foundation

/// Thrown to discard the parallel attempt and run the check on one thread again.
struct ParallelAbort: Error {}

/// Expands each breadth-first level in chunks on several threads and merges them in order.
final class ParallelSearch: @unchecked Sendable {
  private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    func set() {
      lock.lock()
      value = true
      lock.unlock()
    }

    var isSet: Bool {
      lock.lock()
      defer { lock.unlock() }
      return value
    }
  }

  private struct Worker: @unchecked Sendable {
    let specification: Specification
    let session: CheckSession
    let printed: Flag
  }

  private final class Output: @unchecked Sendable {
    private let lock = NSLock()
    private var plans: [Int: [[State]]] = [:]
    private var failed = false

    func record(_ index: Int, _ plan: [[State]]) {
      lock.lock()
      plans[index] = plan
      lock.unlock()
    }

    func fail() {
      lock.lock()
      failed = true
      lock.unlock()
    }

    func result() -> (plans: [Int: [[State]]], failed: Bool) {
      lock.lock()
      defer { lock.unlock() }
      return (plans, failed)
    }
  }

  private static let impureOperators: Set<String> = [
    "Print", "PrintT", "RandomSubset", "RandomSetOfSubsets", "RandomElement", "JavaTime",
    "TLCSet", "TLCGet", "TLCGetOr", "TLCEval",
  ]

  private let workers: [Worker]
  private let table: StringTable

  private init(workers: [Worker], table: StringTable) {
    self.workers = workers
    self.table = table
  }

  static func make(_ checker: Checker) -> ParallelSearch? {
    guard checker.parallelSearchEligible, let factory = checker.parallelSearchFactory else {
      return nil
    }
    let session = CheckSession.current
    let count = checker.parallelSearchWorkers
    var workers: [Worker] = []
    for _ in 0..<count {
      let printed = Flag()
      let reporter = Reporter { _ in printed.set() }
      let workerSession = CheckSession(
        reporter: reporter, seed: session.seed, strings: session.strings)
      do {
        let specification = try CheckSession.$current.withValue(workerSession) { try factory() }
        if isImpure(specification) { return nil }
        workers.append(
          Worker(specification: specification, session: workerSession, printed: printed))
      } catch {
        return nil
      }
    }
    session.freezeStringOrder()
    return ParallelSearch(workers: workers, table: session.strings)
  }

  /// Whether a check can print, draw random values or touch TLC registers.
  private static func isImpure(_ specification: Specification) -> Bool {
    var visited: Set<ObjectIdentifier> = []
    func visit(_ expression: Expression) -> Bool {
      guard visited.insert(ObjectIdentifier(expression)).inserted else { return false }
      if let name = expression.symbol?.name, impureOperators.contains(name) { return true }
      if expression.parts.contains(where: { impureOperators.contains($0.name) }) { return true }
      if let definition = expression.symbol?.definition, visit(definition.body) { return true }
      if expression.arguments.contains(where: visit) { return true }
      if expression.bounds.contains(where: { $0.domain.map(visit) ?? false }) { return true }
      if let other = expression.other, visit(other) { return true }
      for update in expression.updates {
        if update.path.contains(where: visit) || visit(update.value) { return true }
      }
      return false
    }
    for action in specification.initial + specification.actions where visit(action.expression) {
      return true
    }
    for checks in [
      specification.invariants, specification.impliedInitials, specification.impliedActions,
    ] {
      for (_, action) in checks where visit(action.expression) { return true }
    }
    for definition in specification.constraints + specification.actionConstraints
    where visit(definition.body) {
      return true
    }
    return false
  }

  private static func expandState(
    _ state: State, _ specification: Specification
  ) throws -> [[State]] {
    var plan: [[State]] = []
    for action in specification.actions {
      var successors: [State] = []
      try specification.evaluator.forEachSuccessor(of: state, action) { successor in
        successors.append(successor)
        return true
      }
      plan.append(successors)
    }
    return plan
  }

  /// Expands the states of one level and returns each state's successors in the original order.
  func expandLevel(_ range: Range<Int>, states: [State]) throws -> [[[State]]] {
    let count = workers.count
    let indices = Array(range)
    if count <= 1 || indices.count <= 1 {
      do {
        return try zip(indices, states).map { _, state in
          try Self.expandState(state, workers[0].specification)
        }
      } catch {
        throw ParallelAbort()
      }
    }
    let outputs = (0..<count).map { _ in Output() }
    let semaphore = DispatchSemaphore(value: 0)
    for workerIndex in 0..<count {
      let worker = workers[workerIndex]
      let output = outputs[workerIndex]
      let thread = Thread {
        CheckSession.$current.withValue(worker.session) {
          for position in stride(from: workerIndex, to: indices.count, by: count) {
            let index = indices[position]
            do {
              let plan = try Self.expandState(states[position], worker.specification)
              output.record(index, plan)
            } catch {
              output.fail()
            }
          }
        }
        semaphore.signal()
      }
      thread.stackSize = 16 << 20
      thread.start()
    }
    for _ in 0..<count { semaphore.wait() }
    if table.unorderedString != nil { throw ParallelAbort() }
    if workers.contains(where: { $0.printed.isSet }) { throw ParallelAbort() }
    var plans: [[[State]]] = []
    plans.reserveCapacity(indices.count)
    for (position, index) in indices.enumerated() {
      let result = outputs[position % count].result()
      if result.failed { throw ParallelAbort() }
      guard let plan = result.plans[index] else { throw ParallelAbort() }
      plans.append(plan)
    }
    return plans
  }
}
