/// tla-ts src/successor-workers.ts
// Deviation from TLC: reports what one worker does, where TLC's workers can vary between runs.
// JS.tla WorkerProgram / WorkerValues / PlainRecord transfer helpers are omitted because Swift does not run JS.tla.
import Foundation

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#elseif canImport(Musl)
  import Musl
#endif

private let successorWindowPerWorker = 16
private let successorWorkerStackBytes = 16 * 1024 * 1024

private let localTimeIndex = 0
private let localStatesIndex = 1
private let overheadTimeIndex = 2
private let overheadStatesIndex = 3

func createExpansionCosts() -> [Double] {
  [0, 0, 0, 0]
}

func addLocalCost(_ costs: inout [Double], _ time: Int) {
  costs[localTimeIndex] += Double(time)
  costs[localStatesIndex] += 1
}

func addOverheadCost(_ costs: inout [Double], _ time: Int) {
  costs[overheadTimeIndex] += Double(time)
  costs[overheadStatesIndex] += 1
}

func getClaimLimit(_ costs: [Double], _ index: Int, _ window: Int, _ waiting: Int, _ workers: Int)
  -> Int
{
  if waiting < workers { return index }
  let overhead = costs[overheadTimeIndex] / costs[overheadStatesIndex]
  return overhead < costs[localTimeIndex] / costs[localStatesIndex] ? index + window : index + 2
}

func getThreadTime() -> Double {
  #if canImport(Darwin) || canImport(Glibc) || canImport(Musl)
    var spec = timespec(tv_sec: 0, tv_nsec: 0)
    if clock_gettime(CLOCK_THREAD_CPUTIME_ID, &spec) == 0 {
      return Double(spec.tv_sec) * 1_000_000 + Double(spec.tv_nsec) / 1_000
    }
  #endif
  return ProcessInfo.processInfo.systemUptime * 1_000_000
}

final class SuccessorPort: @unchecked Sendable {
  // Guarded by `lock` for cross-thread FIFO message passing.
  private let lock = NSLock()
  private var queue: [Any] = []
  weak var peer: SuccessorPort?

  func postMessage(_ message: Any) {
    guard let peer else { return }
    peer.enqueue(message)
  }

  private func enqueue(_ message: Any) {
    lock.lock()
    queue.append(message)
    lock.unlock()
  }

  func receiveMessage() -> Any? {
    lock.lock()
    defer { lock.unlock() }
    guard !queue.isEmpty else { return nil }
    return queue.removeFirst()
  }
}

func createSuccessorChannel() -> (port1: SuccessorPort, port2: SuccessorPort) {
  let first = SuccessorPort()
  let second = SuccessorPort()
  first.peer = second
  second.peer = first
  return (first, second)
}

final class SharedSeenSlots: @unchecked Sendable {
  // Guarded by `lock` so publishing grown seen-fingerprint tables is visible to workers safely.
  private let lock = NSLock()
  private var current: [Int32]

  init(_ slots: [Int32]) {
    current = slots
  }

  func snapshot() -> [Int32] {
    lock.lock()
    defer { lock.unlock() }
    return current
  }

  func update(_ slots: [Int32]) {
    lock.lock()
    current = slots
    lock.unlock()
  }
}

struct WorkerSettings {
  var seed: Int64?
  var fingerprintPolynomial: Int?
  var isLazyValueExpanded: Bool?
  var isViewPrinted: Bool?
  var maxSetSize: Int?
  var isTool: Bool?
  var traceSpec: TraceSpecOptions?
  var isSanyReported: Bool?
  var isSanyAccepted: Bool?
  var isWarningEnabled: Bool?
  var version: TlcVersion?
  var moduleOperators: [ModuleOperator]?
  var runtimeInvariants: [RuntimeInvariant]?
  var hasUserFile: Bool?
  var errorCodes: [Int]?
}

struct WorkerStart {
  let source: String
  let config: ModelConfig
  let settings: WorkerSettings
  let modules: [(name: String, text: String?)]
  let classes: [(name: String, bytes: [UInt8]?)]
  let strings: [String]
  let control: SuccessorControl
  let window: Int
  let seen: SharedSeenSlots
}

struct WorkerData {
  let start: WorkerStart
  let port: SuccessorPort
  let worker: Int
}

struct WorkerStartup {
  let strings: [String]
  let flags: Int
  let isRepeatSkipped: Bool
  let modules: [(name: String, text: String?)]
  let classes: [(name: String, bytes: [UInt8]?)]
}

func extendStringOrder(_ strings: [String]) -> Bool {
  let ranked = getRankedStrings()
  if ranked.count > strings.count { return false }
  for rank in 0..<ranked.count {
    if ranked[rank].text != strings[rank] { return false }
  }
  for rank in ranked.count..<strings.count {
    rankString(TlaString.get(strings[rank]))
  }
  return true
}

final class ObjectTable {
  let epoch: Int
  let base: ObjectBase

  init(epoch: Int, seeds: Seeds = Seeds(objects: [], numbers: [:])) {
    self.epoch = epoch
    base = ObjectBase(seeds: seeds, objects: [], numbers: [:])
  }

  var seeds: Seeds { base.seeds }
  var objects: [AnyObject] { base.objects }
  var numbers: [ObjectIdentifier: Int] { base.numbers }
}

private let maxTableObjects = 1 << 21

func createObjectTable(_ epoch: Int, _ seeds: Seeds = Seeds(objects: [], numbers: [:]))
  -> ObjectTable
{
  ObjectTable(epoch: epoch, seeds: seeds)
}

func addTableObjects(_ table: ObjectTable, _ objects: [AnyObject]) {
  for object in objects {
    table.base.numbers[ObjectIdentifier(object)] =
      table.base.seeds.objects.count + table.base.objects.count
    table.base.objects.append(object)
  }
}

struct WorkerUpdate {
  let first: Int
  let epoch: Int
  let states: [EncodedStates]
  let levels: [Int]
  let strings: [String]
  let flags: Int
  let seen: [Int32]?
}

struct WorkerResult {
  let index: Int
  let epoch: Int
  let overhead: Double
  let successors: [EncodedStates?]?
  let hashes: [Int32]?
  let fingerprints: [Int32]?
  let actions: [String?]
  let strings: [String]
  let marks: [Int]
  let flags: Int
}

enum WorkerMessage {
  case expanded(WorkerResult)
  case withheld(definition: String)
}

final class SuccessorList {
  var states: [ValueArray?] = []
  var repeats: [Int] = []
  var hashes: [Int32] = []
  var fingerprints: [Int32] = []
  private let seen: [Int32]
  private let isRepeatSkipped: Bool
  private var firstAt: [Int32: Int] = [:]
  private let fingerprint = FingerprintArray(2)

  init(seen: [Int32], isRepeatSkipped: Bool) {
    self.seen = seen
    self.isRepeatSkipped = isRepeatSkipped
  }

  func add(_ state: ValueArray) throws {
    let position = states.count
    for index in 0..<state.length {
      if try getFingerprintError(state[index]) != nil {
        states.append(state)
        repeats.append(-1)
        hashes.append(-1)
        fingerprints.append(0)
        fingerprints.append(0)
        return
      }
    }
    let hash = try getStateHash(state)
    try writeStateFingerprint(state, fingerprint)
    let first = fingerprint.items[0]
    let second = fingerprint.items[1]
    hashes.append(hash)
    fingerprints.append(first)
    fingerprints.append(second)
    if hasSeenFingerprint(seen, hash, first, second) {
      states.append(nil)
      repeats.append(-1)
      return
    }
    let earlier = isRepeatSkipped ? firstAt[hash] : nil
    let isRepeat: Bool
    if let earlier {
      isRepeat = fingerprints[2 * earlier] == first && fingerprints[2 * earlier + 1] == second
    } else {
      isRepeat = false
    }
    states.append(isRepeat ? nil : state)
    repeats.append(isRepeat ? earlier ?? -1 : -1)
    if earlier == nil {
      firstAt[hash] = position
    }
  }
}

func createSuccessorList(_ seen: [Int32], _ isRepeatSkipped: Bool) throws -> SuccessorList {
  SuccessorList(seen: seen, isRepeatSkipped: isRepeatSkipped)
}

typealias IsSeenSuccessor = (_ hash: Int32, _ first: Int32, _ second: Int32) -> Bool

struct SuccessorWorkers {
  let take:
    (_ index: Int, _ isSeen: IsSeenSuccessor?) throws -> (
      (_ onSuccessor: (Successor) throws -> Bool, _ onSeen: () throws -> Void) throws -> Int
    )?
  let addSeen: (_ hash: Int32, _ first: Int32, _ second: Int32) -> Void
  let stop: () throws -> Void
}

struct SuccessorLaunch {
  let start:
    (
      _ isRepeatSkipped: Bool,
      _ modules: [(name: String, text: String?)],
      _ classes: [(name: String, bytes: [UInt8]?)],
      _ seeds: Seeds,
      _ states: [ValueArray],
      _ levels: [Int],
      _ first: Int
    ) throws -> SuccessorWorkers
  let stop: () -> Void
}

func launchSuccessorWorkers(
  source: String,
  config: ModelConfig,
  settings: WorkerSettings,
  modules: [(name: String, text: String?)],
  classes: [(name: String, bytes: [UInt8]?)],
  count: Int
) -> SuccessorLaunch? {
  guard count > 0 else { return nil }
  let window = successorWindowPerWorker * count
  let control = SuccessorControl(workerCount: count)
  for worker in 0..<count {
    control.store(getClaimWord(worker), -1)
  }
  let seen = createSeenFingerprints()
  let sharedSeen = SharedSeenSlots(seen.slots)
  var channels: [(port1: SuccessorPort, port2: SuccessorPort)] = []
  channels.reserveCapacity(count)
  for _ in 0..<count {
    channels.append(createSuccessorChannel())
  }
  let ports = channels.map(\.port1)
  let workerPorts = channels.map(\.port2)
  let start = WorkerStart(
    source: source,
    config: config,
    settings: settings,
    modules: modules,
    classes: classes,
    strings: getRankedStrings().map(\.text),
    control: control,
    window: window,
    seen: sharedSeen
  )
  let threads = runSuccessorSupervisor(
    SupervisorData(start: start, ports: workerPorts, stackSizeBytes: successorWorkerStackBytes)
  )
  let stop: () -> Void = {
    control.store(successorControlStopped, 1)
    control.notify(successorControlSignal)
    control.notify(successorControlStarted)
    for thread in threads {
      thread.cancel()
    }
  }
  return SuccessorLaunch(
    start: { isRepeatSkipped, startupModules, startupClasses, seeds, states, levels, first in
      let message = WorkerStartup(
        strings: getRankedStrings().map(\.text),
        flags: getValueFlags(),
        isRepeatSkipped: isRepeatSkipped,
        modules: startupModules,
        classes: startupClasses
      )
      for port in ports {
        port.postMessage(message)
      }
      control.store(successorControlClaim, Int32(first))
      control.store(successorControlPublished, Int32(first))
      control.store(successorControlLimit, Int32(first))
      control.notify(successorControlStarted)
      return try startSuccessorWorkers(
        control: control,
        window: window,
        seen: seen,
        sharedSeen: sharedSeen,
        ports: ports,
        stop: stop,
        seeds: seeds,
        states: states,
        levels: levels,
        first: first
      )
    },
    stop: stop
  )
}

private func startSuccessorWorkers(
  control: SuccessorControl,
  window: Int,
  seen: SeenFingerprints,
  sharedSeen: SharedSeenSlots,
  ports: [SuccessorPort],
  stop: @escaping () -> Void,
  seeds: Seeds,
  states: [ValueArray],
  levels: [Int],
  first: Int
) throws -> SuccessorWorkers {
  let count = ports.count
  var sentSeenCount = seen.slots.count
  let decode = try createStateDecoder(first < states.count ? states[first].length : 0)
  var results: [Int: WorkerResult] = [:]
  var table = createObjectTable(0, seeds)
  var previousTable: ObjectTable?
  var published = first
  var rankedCount = getRankedCount()
  var flags = getValueFlags()
  var isStopped = false
  var costs = createExpansionCosts()
  var takenAt = 0.0
  var isTakenLocally = false

  func publish(_ index: Int, _ limit: Int) throws {
    let from = max(published, index)
    let end = min(states.count, limit)
    let strings = getRankedStrings(rankedCount).map(\.text)
    let isFlagged = getValueFlags() != flags
    let isSeenGrown = seen.slots.count != sentSeenCount
    if end <= from && strings.isEmpty && !isFlagged && !isSeenGrown { return }
    let seenSnapshot: [Int32]?
    if isSeenGrown {
      sentSeenCount = seen.slots.count
      sharedSeen.update(seen.slots)
      seenSnapshot = seen.slots
    } else {
      seenSnapshot = nil
    }
    rankedCount += strings.count
    flags = getValueFlags()
    if table.objects.count >= maxTableObjects {
      previousTable = table
      table = createObjectTable(table.epoch + 1, seeds)
    }
    var encodedStates: [EncodedStates] = []
    var encodedLevels: [Int] = []
    for position in from..<end {
      let encoder = try createStateEncoder()
      if try encoder.encode(states[position], table.base) {
        addTableObjects(table, encoder.getObjects())
      }
      encodedStates.append(encoder.finish())
      encodedLevels.append(levels[position])
    }
    let update = WorkerUpdate(
      first: from,
      epoch: table.epoch,
      states: encodedStates,
      levels: encodedLevels,
      strings: strings,
      flags: flags,
      seen: seenSnapshot
    )
    for port in ports {
      port.postMessage(update)
    }
    published = max(published, end)
    control.store(successorControlPublished, Int32(published))
  }

  func drain() throws {
    for port in ports {
      while let raw = port.receiveMessage() {
        guard let message = raw as? WorkerMessage else { continue }
        switch message {
        case .withheld(let definition):
          throw TlaWithheldValueError(definition)
        case .expanded(let result):
          results[result.index] = result
        }
      }
    }
  }

  func findOwner(_ index: Int) -> Int {
    let target = Int32(index)
    for worker in 0..<count {
      if control.load(getClaimWord(worker)) == target { return worker }
    }
    return -1
  }

  func getResult(_ index: Int, _ isWaited: Bool) throws -> WorkerResult? {
    let target = Int32(index)
    while true {
      let resultCount = control.load(successorControlResults)
      try drain()
      if let result = results.removeValue(forKey: index) {
        return result
      }
      if control.compareExchange(successorControlClaim, expected: target, replacement: target + 1)
        == target
      {
        return nil
      }
      let owner = findOwner(index)
      if owner == -1 { continue }
      if !isWaited { return nil }
      if control.load(getStatusWord(owner)) == successorWorkerGone {
        try drain()
        return results.removeValue(forKey: index)
      }
      control.wait(successorControlResults, expected: resultCount)
    }
  }

  return SuccessorWorkers(
    take: { index, isSeen in
      if isStopped { return nil }
      if isTakenLocally {
        addLocalCost(&costs, Int(getThreadTime() - takenAt))
      }
      let limit = getClaimLimit(costs, index, window, states.count - index, count)
      if limit > index {
        try publish(index, limit)
        control.store(successorControlLimit, Int32(limit))
        control.notify(successorControlSignal)
      }
      let result = try getResult(index, limit == index || limit == index + window)
      if let result, result.successors != nil {
        addOverheadCost(&costs, Int(result.overhead))
      }
      takenAt = getThreadTime()
      isTakenLocally = result == nil
      let staleKeys = results.keys.filter { $0 < index }.sorted()
      for staleKey in staleKeys {
        if let stale = results.removeValue(forKey: staleKey), stale.successors != nil {
          addOverheadCost(&costs, Int(stale.overhead))
        }
      }
      guard let result, let successors = result.successors, result.flags == getValueFlags() else {
        return nil
      }
      let base: ObjectTable?
      if result.epoch == table.epoch {
        base = table
      } else if result.epoch == previousTable?.epoch {
        base = previousTable
      } else {
        base = nil
      }
      guard let base else { return nil }
      let hashes = result.hashes
      let fingerprints = result.fingerprints
      func isSeenAt(_ position: Int) -> Bool {
        guard let isSeen,
          let hashes,
          let fingerprints,
          position < hashes.count,
          hashes[position] != -1,
          2 * position + 1 < fingerprints.count
        else {
          return false
        }
        return isSeen(hashes[position], fingerprints[2 * position], fingerprints[2 * position + 1])
      }
      for position in 0..<successors.count {
        if successors[position] == nil && !isSeenAt(position) { return nil }
      }
      return { onSuccessor, onSeen in
        var ranked = 0
        func rankUntil(_ mark: Int) {
          let bound = min(mark, result.strings.count)
          while ranked < bound {
            rankString(TlaString.get(result.strings[ranked]))
            ranked += 1
          }
        }
        for position in 0..<successors.count {
          rankUntil(position < result.marks.count ? result.marks[position] : result.strings.count)
          if isSeenAt(position) {
            try onSeen()
            continue
          }
          guard let encoded = successors[position] else {
            try onSeen()
            continue
          }
          var objectLists: [[AnyObject]] = []
          let decoded = try decode(encoded, base.base, &objectLists)
          guard let state = decoded.first else {
            try onSeen()
            continue
          }
          let hash: Int32
          if let hashes, position < hashes.count {
            hash = hashes[position]
          } else {
            hash = -1
          }
          let fp: [Int32]?
          if let fingerprints, hash != -1, 2 * position + 1 < fingerprints.count {
            fp = [fingerprints[2 * position], fingerprints[2 * position + 1]]
          } else {
            fp = nil
          }
          let action = position < result.actions.count ? result.actions[position] : nil
          let isStoppedThere = try onSuccessor(
            Successor(state: state, action: action, fingerprint: fp)
          )
          if isStoppedThere { return position + 1 }
        }
        rankUntil(result.strings.count)
        return successors.count
      }
    },
    addSeen: { hash, firstWord, secondWord in
      addSeenFingerprint(seen, hash, firstWord, secondWord)
    },
    stop: {
      if isStopped { return }
      isStopped = true
      stop()
      try drain()
    }
  )
}
