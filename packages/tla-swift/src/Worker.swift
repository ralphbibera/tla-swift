/// tla-ts src/worker.ts
import Foundation

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#elseif canImport(Musl)
  import Musl
#endif

let checkStackMb = 8

private let parentPortKey = "tla.worker.parentPort"
private let defaultWorkerStackSize = checkStackMb * 1024 * 1024

func getHeapLimitMb() -> Int? { nil }

struct PortEvent<Message> {
  let data: Message
}

final class Port<Message>: @unchecked Sendable {
  // All queue, listener, and closed state is synchronized by condition (an NSCondition lock).
  private let condition = NSCondition()
  private var queue: [Message] = []
  private var listeners: [(id: Int, handler: (PortEvent<Message>) -> Void)] = []
  private var nextListenerId = 1
  private var isStarted = false
  private var isClosed = false
  weak var peer: Port<Message>?

  func postMessage(_ message: Message) {
    peer?.enqueue(message)
  }

  fileprivate func enqueue(_ message: Message) {
    condition.lock()
    if isClosed {
      condition.unlock()
      return
    }
    if isStarted && !listeners.isEmpty {
      let handlers = listeners.map(\.handler)
      condition.unlock()
      let event = PortEvent(data: message)
      for handler in handlers { handler(event) }
      return
    }
    queue.append(message)
    condition.signal()
    condition.unlock()
  }

  @discardableResult
  func addEventListener(
    _ type: String, _ listener: @escaping (PortEvent<Message>) -> Void
  ) -> Int {
    guard type == "message" else { return 0 }
    condition.lock()
    let id = nextListenerId
    nextListenerId += 1
    listeners.append((id: id, handler: listener))
    let pending = isStarted ? queue : []
    if isStarted { queue.removeAll() }
    condition.unlock()
    for message in pending {
      listener(PortEvent(data: message))
    }
    return id
  }

  func removeEventListener(_ id: Int) {
    condition.lock()
    listeners.removeAll { $0.id == id }
    condition.unlock()
  }

  func start() {
    condition.lock()
    isStarted = true
    let pending = queue
    let handlers = listeners.map(\.handler)
    if !handlers.isEmpty { queue.removeAll() }
    condition.unlock()
    if !handlers.isEmpty {
      for message in pending {
        let event = PortEvent(data: message)
        for handler in handlers { handler(event) }
      }
    }
  }

  func receive() -> Message? {
    condition.lock()
    defer { condition.unlock() }
    while queue.isEmpty && !isClosed {
      condition.wait()
    }
    if !queue.isEmpty { return queue.removeFirst() }
    return nil
  }

  func tryReceive() -> Message? {
    condition.lock()
    defer { condition.unlock() }
    if queue.isEmpty { return nil }
    return queue.removeFirst()
  }

  func close() {
    condition.lock()
    isClosed = true
    condition.broadcast()
    condition.unlock()
  }
}

final class MessageChannel<Message>: @unchecked Sendable {
  // Both ports synchronize independently via their own NSCondition.
  let port1: Port<Message>
  let port2: Port<Message>

  init() {
    port1 = Port<Message>()
    port2 = Port<Message>()
    port1.peer = port2
    port2.peer = port1
  }

  func close() {
    port1.close()
    port2.close()
  }
}

final class WorkerHandle: @unchecked Sendable {
  // Completion and termination flags are guarded by doneCondition; port/channel are thread-safe.
  private let doneCondition = NSCondition()
  private var isDone = false
  private var isTerminatedFlag = false
  private let sendMessage: (Any) -> Void
  private let closeChannels: () -> Void

  init(sendMessage: @escaping (Any) -> Void, closeChannels: @escaping () -> Void) {
    self.sendMessage = sendMessage
    self.closeChannels = closeChannels
  }

  var isTerminated: Bool {
    doneCondition.lock()
    let value = isTerminatedFlag
    doneCondition.unlock()
    return value
  }

  func postMessage(_ message: Any) {
    sendMessage(message)
  }

  func markDone() {
    doneCondition.lock()
    isDone = true
    doneCondition.broadcast()
    doneCondition.unlock()
  }

  func terminate() {
    doneCondition.lock()
    isTerminatedFlag = true
    doneCondition.unlock()
    closeChannels()
    doneCondition.lock()
    while !isDone {
      doneCondition.wait()
    }
    doneCondition.unlock()
  }
}

struct WorkerThreads {
  func createChannel<Message>() -> MessageChannel<Message> {
    MessageChannel<Message>()
  }

  func receiveMessageOnPort<Message>(_ port: Port<Message>) -> PortEvent<Message>? {
    port.tryReceive().map { PortEvent(data: $0) }
  }
}

func getWorkerThreads() -> WorkerThreads? { WorkerThreads() }

func isWorkerSupported() -> Bool { true }

enum WorkerThreadError: Error, CustomStringConvertible {
  case missingWorkerEntry
  case invalidMessageType

  var description: String {
    switch self {
    case .missingWorkerEntry: return "Worker entry closure is not configured."
    case .invalidMessageType: return "Worker received a message of an unexpected type."
    }
  }
}

final class WorkerContext<Incoming, Outgoing>: @unchecked Sendable {
  // Wraps thread-safe parent ports and cancellation check.
  let incoming: Port<Incoming>
  let outgoing: Port<Outgoing>
  let isTerminated: () -> Bool

  init(incoming: Port<Incoming>, outgoing: Port<Outgoing>, isTerminated: @escaping () -> Bool) {
    self.incoming = incoming
    self.outgoing = outgoing
    self.isTerminated = isTerminated
  }
}

func spawnWorkers<Message>(
  _ listeners: [(Message) -> Void],
  _ onError: @escaping (any Error) -> Void
) throws -> [WorkerHandle] {
  throw WorkerThreadError.missingWorkerEntry
}

func spawnWorkers<Incoming, Outgoing>(
  _ listeners: [(Outgoing) -> Void],
  _ onError: @escaping (any Error) -> Void,
  stackSize: Int = defaultWorkerStackSize,
  _ entry: @escaping (WorkerContext<Incoming, Outgoing>) throws -> Void
) throws -> [WorkerHandle] {
  var workers: [WorkerHandle] = []
  workers.reserveCapacity(listeners.count)
  do {
    for onMessage in listeners {
      let toWorker = MessageChannel<Incoming>()
      let toParent = MessageChannel<Outgoing>()
      _ = toParent.port2.addEventListener("message") { event in
        onMessage(event.data)
      }
      toParent.port2.start()
      let handle = WorkerHandle(
        sendMessage: { message in
          if let typed = message as? Incoming {
            toWorker.port1.postMessage(typed)
          } else {
            onError(WorkerThreadError.invalidMessageType)
          }
        },
        closeChannels: {
          toWorker.close()
          toParent.close()
        })
      let context = WorkerContext(
        incoming: toWorker.port2,
        outgoing: toParent.port1,
        isTerminated: { handle.isTerminated })
      let workerStackSize = max(stackSize, defaultWorkerStackSize)
      let thread = Thread {
        configureEngineStackLimit(
          stackSize: workerStackSize, guardMargin: UInt(workerStackSize) / 2)
        Thread.current.threadDictionary[parentPortKey] = toWorker.port2
        defer {
          Thread.current.threadDictionary.removeObject(forKey: parentPortKey)
          resetEngineStackLimit()
          handle.markDone()
        }
        do {
          try entry(context)
        } catch {
          onError(error)
        }
      }
      thread.stackSize = workerStackSize
      workers.append(handle)
      thread.start()
    }
    return workers
  } catch {
    for worker in workers { worker.terminate() }
    throw error
  }
}

func getParentPort<Message>() -> Port<Message>? {
  Thread.current.threadDictionary[parentPortKey] as? Port<Message>
}

func createBreak() throws -> () throws -> Void {
  { _ = sched_yield() }
}

private let entryKeys = ["mainModule"]

func listProcessKeys() -> [String] { entryKeys }
