/// tla-ts src/parallel-worker.ts
import Foundation

private let lockedRequest: Int32 = -1
private let breakIntervalMs: Double = 100

private enum StopReason {
  case paused
  case violated
}

private enum ExpandOutcome {
  case done
  case paused
  case yielded
  case failed
}

private final class ParallelExpansion {
  var states: [ValueArray]
  var origin = 0
  var end: Int
  var handled = 0
  var isHandling = false
  var stop: StopReason?
  var added = 0
  var generated = 0
  var outDegrees = [Int](repeating: 0, count: outDegreeBuckets)
  var next: [ValueArray] = []
  var fingerprintStates: [ValueArray] = []
  var breakAt: Double
  let canonicalize: (ValueArray) throws -> ValueArray

  init(
    states: [ValueArray], breakAt: Double, canonicalize: @escaping (ValueArray) throws -> ValueArray
  ) {
    self.states = states
    self.end = states.count
    self.breakAt = breakAt
    self.canonicalize = canonicalize
  }
}

private func nowMs() -> Double {
  Date().timeIntervalSince1970 * 1000.0
}

func runParallelWorker(
  _ context: WorkerContext<ParallelCoordinatorMessage, ParallelWorkerMessage>
) {
  guard let first = context.incoming.receive() else { return }
  guard case .start(let start) = first else {
    context.outgoing.postMessage(.abort(ParallelAbortMessage(string: nil)))
    return
  }
  do {
    try executeParallelWorker(start, context)
  } catch {
    context.outgoing.postMessage(.abort(ParallelAbortMessage(string: nil)))
  }
}

private func executeParallelWorker(
  _ start: ParallelStartMessage,
  _ context: WorkerContext<ParallelCoordinatorMessage, ParallelWorkerMessage>
) throws {
  let parent = context.outgoing
  var workerOptions = start.options
  workerOptions.loadModule = { name in start.modules.get(name) ?? nil }
  workerOptions.loadClass = { name in start.classes.get(name) ?? nil }
  let created = try createCheckEnvironment(
    start.config, workerOptions, { _ in }, shouldResetStringOrder: false)
  let specification = created.specification
  let environment = specification.environment
  try evaluateStartupDefinitions(specification.startupModules, environment)
  let search = try createSearch(start.config, environment, created, nil, [])
  guard let nextAction = search.spec.next else {
    parent.postMessage(.abort(ParallelAbortMessage(string: nil)))
    return
  }
  let workerIndex = start.index
  let slots = start.slots
  let mySlot = slots[workerIndex]
  var sharedFingerprints = createSharedFingerprintsFromBuffers(start.fingerprints)
  let usedBatch = SharedUsedBatch()
  let generatedStates = search.isSymmetric ? createFingerprintTable() : nil
  let isCanonicalizedFirst = search.isSymmetric && !search.isFingerprintedFirst
  let fingerprint = FingerprintArray(2)
  let decode = try createStateDecoder(environment.variables.count)
  let initCanonicalizer = createCanonicalizer()
  var initialObjects: [[AnyObject]] = []
  var frontier = try decode(start.frontier, nil, &initialObjects).map {
    try initCanonicalizer($0)
  }
  var isDrawnAfterNext = false
  var isWarned = false
  environment.runtime.warn = { _, _ in
    isWarned = true
  }
  let takeBreak = try createBreak()

  func answerRequest(_ expansion: ParallelExpansion, _ nextRequest: Int32) throws {
    let request = mySlot.loadRequest()
    let thief = Int(request) - 1
    let given = max(0, (expansion.end - expansion.origin - 1) / 2)
    let encoder = try createStateEncoder()
    var isEncoded =
      given > 0 && thief >= 0 && thief < start.ports.count && start.ports[thief] != nil
    if isEncoded {
      let split = expansion.end - given
      for index in split..<expansion.end {
        if try !encoder.encode(expansion.states[index]) {
          isEncoded = false
          break
        }
      }
      if isEncoded { expansion.end = split }
    }
    let loot = isEncoded ? encoder.finish() : EncodedStates(words: [], strings: [], count: 0)
    if thief >= 0 && thief < start.ports.count {
      start.ports[thief]?.postMessage(loot)
    }
    mySlot.storeRequest(nextRequest)
  }

  func lockRequests(_ expansion: ParallelExpansion) throws {
    mySlot.storeRemaining(0)
    if mySlot.compareExchangeRequest(expected: 0, desired: lockedRequest) == 0 { return }
    try answerRequest(expansion, lockedRequest)
  }

  func unlockRequests(_ expansion: ParallelExpansion) {
    mySlot.storeRemaining(Int32(max(0, expansion.end - expansion.origin)))
    mySlot.storeRequest(0)
  }

  func acceptSuccessor(
    _ expansion: ParallelExpansion, _ state: ValueArray, _ successor: ValueArray
  ) throws
    -> Bool
  {
    if try search.findViolatedActionProperty(state, successor) != nil { return false }
    if try !search.satisfiesActionConstraints(state, successor) {
      // TLC checks the invariants of every successor it has not seen, even outside the model.
      return try search.findViolatedInvariant(successor, .state(state)) == nil
    }
    if let generatedStates {
      try writeStateFingerprint(successor, fingerprint)
      if !generatedStates.insert(fingerprint.items[0], fingerprint.items[1]) { return true }
    }
    if isCanonicalizedFirst { _ = try expansion.canonicalize(successor) }
    let fingerprintState = try search.getFingerprintState(successor)
    try writeStateFingerprint(fingerprintState, fingerprint)
    if !insertSharedFingerprint(
      sharedFingerprints, fingerprint.items[0], fingerprint.items[1], usedBatch)
    {
      return true
    }
    if !isCanonicalizedFirst { _ = try expansion.canonicalize(successor) }
    if try search.findViolatedInvariant(successor, .state(state)) != nil { return false }
    if try !search.satisfiesConstraints(successor, state) { return true }
    expansion.next.append(successor)
    expansion.fingerprintStates.append(fingerprintState)
    expansion.added += 1
    return true
  }

  func expand(_ expansion: ParallelExpansion) throws -> ExpandOutcome {
    while expansion.origin < expansion.end {
      if context.isTerminated() { return .failed }
      if nowMs() >= expansion.breakAt { return .yielded }
      if mySlot.loadRequest() > 0 { try answerRequest(expansion, 0) }
      mySlot.storeRemaining(Int32(max(0, expansion.end - expansion.origin - 1)))
      let state = expansion.states[expansion.origin]
      var position = 0
      let generated = try forEachSuccessor(
        nextAction,
        state,
        environment,
        { successor in
          if position < expansion.handled {
            position += 1
            return false
          }
          position += 1
          if isSharedFingerprintsFull(sharedFingerprints, usedBatch.count) {
            expansion.stop = .paused
            return true
          }
          expansion.isHandling = true
          let isAccepted = try acceptSuccessor(expansion, state, successor.state)
          expansion.isHandling = false
          expansion.handled += 1
          if !isAccepted { expansion.stop = .violated }
          return !isAccepted
        },
        search.spec.scope)
      if expansion.stop == .paused {
        expansion.stop = nil
        // TLC's TLCStateRandom reseeds when it draws for another state object, so the copy draws the same values again.
        expansion.states[expansion.origin] = state.slice()
        return .paused
      }
      if expansion.stop == .violated || (generated == 0 && start.config.checkDeadlock) {
        return .failed
      }
      expansion.generated += generated
      expansion.outDegrees[min(expansion.added, outDegreeBuckets - 1)] += 1
      expansion.handled = 0
      expansion.added = 0
      expansion.origin += 1
    }
    return .done
  }

  func steal(_ expansion: ParallelExpansion) throws -> Bool {
    var skipped = [Bool](repeating: false, count: start.ports.count)
    while !context.isTerminated() {
      var victim: Int?
      var bestRemaining: Int32 = 0
      for index in 0..<start.ports.count {
        guard start.ports[index] != nil, !skipped[index] else { continue }
        let rem = slots[index].loadRemaining()
        if rem < 2 { continue }
        if victim == nil || rem > bestRemaining {
          victim = index
          bestRemaining = rem
        }
      }
      guard let target = victim else { return false }
      let victimSlot = slots[target]
      let request = victimSlot.compareExchangeRequest(expected: 0, desired: Int32(workerIndex + 1))
      if request == lockedRequest {
        skipped[target] = true
        continue
      }
      if request > 0 {
        victimSlot.waitForRequestChange(from: request, isTerminated: context.isTerminated)
        continue
      }
      guard let port = start.ports[target], let loot = port.receive() else {
        return false
      }
      if loot.count == 0 {
        skipped[target] = true
        continue
      }
      var lootObjects: [[AnyObject]] = []
      expansion.states = try decode(loot, nil, &lootObjects).map {
        try expansion.canonicalize($0)
      }
      expansion.origin = 0
      expansion.end = expansion.states.count
      unlockRequests(expansion)
      return true
    }
    return false
  }

  func publishCounts(_ expansion: ParallelExpansion) {
    let expanded = expansion.outDegrees.reduce(0, +)
    mySlot.publishCounts(
      generated: Int64(expansion.generated),
      added: Int64(expansion.next.count),
      expanded: Int64(expanded))
  }

  func runLevel() throws -> ParallelWorkerMessage {
    let expansion = ParallelExpansion(
      states: frontier,
      breakAt: nowMs() + breakIntervalMs,
      canonicalize: createCanonicalizer())
    environment.runtime.getCurrentState = {
      if expansion.isHandling { isDrawnAfterNext = true }
      guard expansion.origin >= 0 && expansion.origin < expansion.states.count else { return nil }
      return expansion.states[expansion.origin]
    }
    while true {
      let status = try expand(expansion)
      if status == .failed { return .abort(ParallelAbortMessage(string: nil)) }
      if status == .yielded {
        publishCounts(expansion)
        try takeBreak()
        expansion.breakAt = nowMs() + breakIntervalMs
        continue
      }
      try lockRequests(expansion)
      if status == .paused {
        flushSharedFingerprints(sharedFingerprints, usedBatch)
        parent.postMessage(.paused)
        guard let message = context.incoming.receive() else {
          return .abort(ParallelAbortMessage(string: nil))
        }
        guard case .resize(let buffers) = message else {
          return .abort(ParallelAbortMessage(string: nil))
        }
        sharedFingerprints = createSharedFingerprintsFromBuffers(buffers)
        unlockRequests(expansion)
        continue
      }
      if try !steal(expansion) { break }
    }
    flushSharedFingerprints(sharedFingerprints, usedBatch)
    publishCounts(expansion)
    if isDrawnAfterNext || isWarned {
      return .abort(ParallelAbortMessage(string: nil))
    }
    if let unordered = getUnorderedString() {
      return .abort(ParallelAbortMessage(string: unordered.text))
    }
    frontier = expansion.next
    mySlot.storeRemaining(Int32(frontier.count))
    let stored = try search.getStoredFingerprints(expansion.next, expansion.fingerprintStates)
    return .level(
      ParallelLevelMessage(
        workerIndex: workerIndex,
        generated: expansion.generated,
        added: expansion.next.count,
        outDegrees: expansion.outDegrees,
        fingerprints: stored.map { Int64(bitPattern: $0) }))
  }

  mySlot.storeRemaining(Int32(frontier.count))
  parent.postMessage(.ready)

  while !context.isTerminated() {
    guard let message = context.incoming.receive() else { return }
    switch message {
    case .level:
      let report = try runLevel()
      parent.postMessage(report)
      if case .abort = report { return }
    case .resize(let buffers):
      sharedFingerprints = createSharedFingerprintsFromBuffers(buffers)
    case .stop:
      return
    case .start:
      parent.postMessage(.abort(ParallelAbortMessage(string: nil)))
      return
    }
  }
}
