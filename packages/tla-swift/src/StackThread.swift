import Foundation

enum LargeStackThread {
  static let stackSize = 1024 * 1024 * 1024
  static let margin = 1024 * 1024
  static let workerKey = "tlaSwift.largeStackWorker"
  static let startKey = "tlaSwift.stackStart"

  static var isWorker: Bool {
    Thread.current.threadDictionary[workerKey] != nil
  }

  static var startAddress: UInt? {
    (Thread.current.threadDictionary[startKey] as? NSNumber).map { UInt($0.uint64Value) }
  }
}

private final class LargeStackResult<Value> {
  var value: Value?
}

@available(macOS 15.0, *)
final class LargeStackExecutor: TaskExecutor, SerialExecutor, @unchecked Sendable {
  static let shared = LargeStackExecutor()

  private let condition = NSCondition()
  private var jobs: [UnsafeMutablePointer<ExecutorJob>] = []

  private init() {
    let thread = Thread { [self] in
      Thread.current.threadDictionary[LargeStackThread.workerKey] = true
      var marker = 0
      let start = withUnsafeMutablePointer(to: &marker) { UInt(bitPattern: $0) }
      Thread.current.threadDictionary[LargeStackThread.startKey] = NSNumber(value: start)
      run()
    }
    thread.stackSize = LargeStackThread.stackSize
    thread.start()
  }

  func asUnownedSerialExecutor() -> UnownedSerialExecutor {
    UnownedSerialExecutor(ordinary: self)
  }

  var isMainExecutor: Bool { false }
  var isInline: Bool { false }

  func enqueue(_ job: consuming ExecutorJob) {
    let slot = UnsafeMutablePointer<ExecutorJob>.allocate(capacity: 1)
    slot.initialize(to: job)
    condition.lock()
    jobs.append(slot)
    condition.signal()
    condition.unlock()
  }

  private func run() {
    condition.lock()
    defer { condition.unlock() }
    while true {
      while jobs.isEmpty { condition.wait() }
      let slot = jobs.removeFirst()
      condition.unlock()
      let job = slot.move()
      slot.deallocate()
      job.runSynchronously(on: asUnownedSerialExecutor())
      condition.lock()
    }
  }
}

func runWithLargeStack<Value>(
  session: CheckSession, _ work: @escaping () -> Value
) -> Value {
  if LargeStackThread.isWorker {
    return CheckSession.$current.withValue(session, operation: work)
  }
  let box = LargeStackResult<Value>()
  let semaphore = DispatchSemaphore(value: 0)
  let thread = Thread {
    Thread.current.threadDictionary[LargeStackThread.workerKey] = true
    var marker = 0
    let start = withUnsafeMutablePointer(to: &marker) { UInt(bitPattern: $0) }
    Thread.current.threadDictionary[LargeStackThread.startKey] = NSNumber(value: start)
    box.value = CheckSession.$current.withValue(session, operation: work)
    semaphore.signal()
  }
  thread.stackSize = LargeStackThread.stackSize
  thread.start()
  semaphore.wait()
  return box.value!
}
