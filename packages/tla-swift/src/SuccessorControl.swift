/// tla-ts src/successor-control.ts
import Foundation

let successorControlClaim = 0
let successorControlPublished = 1
let successorControlLimit = 2
let successorControlSignal = 3
let successorControlResults = 4
let successorControlStopped = 5
let successorControlStarted = 6
private let successorControlFirstWorker = 7

let successorWorkerReady: Int32 = 1
let successorWorkerGone: Int32 = 2

func getControlLength(_ count: Int) -> Int {
  successorControlFirstWorker + 2 * count
}

func getStatusWord(_ worker: Int) -> Int {
  successorControlFirstWorker + 2 * worker
}

func getClaimWord(_ worker: Int) -> Int {
  successorControlFirstWorker + 2 * worker + 1
}

func notify(_ control: inout [Int32], _ word: Int) {
  guard word >= 0 && word < control.count else { return }
  control[word] &+= 1
}

final class SuccessorControl: @unchecked Sendable {
  // Guarded by `condition` for synchronized cross-thread load, store, compareExchange, and wait/broadcast.
  private let condition = NSCondition()
  private var words: [Int32]

  init(workerCount: Int) {
    words = [Int32](repeating: 0, count: getControlLength(workerCount))
  }

  func load(_ word: Int) -> Int32 {
    condition.lock()
    defer { condition.unlock() }
    guard word >= 0 && word < words.count else { return 0 }
    return words[word]
  }

  func store(_ word: Int, _ value: Int32) {
    condition.lock()
    defer { condition.unlock() }
    guard word >= 0 && word < words.count else { return }
    words[word] = value
  }

  func compareExchange(_ word: Int, expected: Int32, replacement: Int32) -> Int32 {
    condition.lock()
    defer { condition.unlock() }
    guard word >= 0 && word < words.count else { return 0 }
    let current = words[word]
    if current == expected {
      words[word] = replacement
    }
    return current
  }

  func notify(_ word: Int) {
    condition.lock()
    defer { condition.unlock() }
    guard word >= 0 && word < words.count else { return }
    words[word] &+= 1
    condition.broadcast()
  }

  func wait(_ word: Int, expected: Int32) {
    condition.lock()
    defer { condition.unlock() }
    guard word >= 0 && word < words.count else { return }
    if words[word] == expected {
      condition.wait()
    }
  }
}
