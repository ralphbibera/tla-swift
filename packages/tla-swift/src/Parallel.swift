/// tla-ts src/parallel.ts
import Foundation

final class ParallelWorkerSlot: @unchecked Sendable {
  // Synchronizes work-stealing request, remaining count, and seqlock-free progress counters.
  private let condition = NSCondition()
  private var requestValue: Int32 = 0
  private var remainingValue: Int32 = 0
  private var generatedValue: Int64 = 0
  private var addedValue: Int64 = 0
  private var expandedValue: Int64 = 0

  func loadRequest() -> Int32 {
    condition.lock()
    let value = requestValue
    condition.unlock()
    return value
  }

  func storeRequest(_ value: Int32) {
    condition.lock()
    requestValue = value
    condition.broadcast()
    condition.unlock()
  }

  func compareExchangeRequest(expected: Int32, desired: Int32) -> Int32 {
    condition.lock()
    let previous = requestValue
    if previous == expected {
      requestValue = desired
      condition.broadcast()
    }
    condition.unlock()
    return previous
  }

  func waitForRequestChange(from current: Int32, isTerminated: () -> Bool) {
    condition.lock()
    while requestValue == current && !isTerminated() {
      condition.wait(until: Date(timeIntervalSinceNow: 0.05))
    }
    condition.unlock()
  }

  func wakeAll() {
    condition.lock()
    condition.broadcast()
    condition.unlock()
  }

  func loadRemaining() -> Int32 {
    condition.lock()
    let value = remainingValue
    condition.unlock()
    return value
  }

  func storeRemaining(_ value: Int32) {
    condition.lock()
    remainingValue = value
    condition.unlock()
  }

  func resetLevelCounters() {
    condition.lock()
    requestValue = 0
    generatedValue = 0
    addedValue = 0
    expandedValue = 0
    condition.unlock()
  }

  func publishCounts(generated: Int64, added: Int64, expanded: Int64) {
    condition.lock()
    generatedValue = generated
    addedValue = added
    expandedValue = expanded
    condition.unlock()
  }

  func loadCounts() -> (generated: Int64, added: Int64, expanded: Int64) {
    condition.lock()
    let result = (generated: generatedValue, added: addedValue, expanded: expandedValue)
    condition.unlock()
    return result
  }
}

struct ParallelStartMessage {
  let options: CheckOptions
  let config: ModelConfig
  let runtimeInvariants: [RuntimeInvariant]
  let modules: OrderedMap<String, String?>
  let classes: OrderedMap<String, [UInt8]?>
  let index: Int
  let ports: [Port<EncodedStates>?]
  let frontier: EncodedStates
  let fingerprints: SharedFingerprintBuffers
  let slots: [ParallelWorkerSlot]
}

struct ParallelLevelMessage {
  let workerIndex: Int
  let generated: Int
  let added: Int
  let outDegrees: [Int]
  let fingerprints: [Int64]
}

struct ParallelAbortMessage {
  let string: String?
}

enum ParallelWorkerMessage {
  case ready
  case abort(ParallelAbortMessage)
  case paused
  case level(ParallelLevelMessage)
}

enum ParallelCoordinatorMessage {
  case start(ParallelStartMessage)
  case level
  case resize(fingerprints: SharedFingerprintBuffers)
  case stop
}

private struct LevelStatistics {
  var generatedStates = 0
  var distinctStates = 0
  var queuedStates = 0
  var depth = 0
  var initialStates: InitialStates?
  var outDegrees = [Int](repeating: 0, count: outDegreeBuckets)
}

private final class ParallelBarrier: @unchecked Sendable {
  // Coordinates worker reports and abort/error delivery with the coordinator thread.
  private let condition = NSCondition()
  private var pendingCount = 0
  private var levels: [ParallelLevelMessage] = []
  private var abortMessage: ParallelAbortMessage?

  func prepare(expectedReports: Int) {
    condition.lock()
    pendingCount = expectedReports
    condition.unlock()
  }

  func record(_ message: ParallelWorkerMessage) {
    condition.lock()
    switch message {
    case .abort(let abort):
      if abortMessage == nil { abortMessage = abort }
      pendingCount = 0
      condition.broadcast()
    case .level(let level):
      levels.append(level)
      pendingCount = max(0, pendingCount - 1)
      if pendingCount == 0 { condition.broadcast() }
    case .ready, .paused:
      pendingCount = max(0, pendingCount - 1)
      if pendingCount == 0 { condition.broadcast() }
    }
    condition.unlock()
  }

  func recordError(_ error: any Error) {
    condition.lock()
    if abortMessage == nil { abortMessage = ParallelAbortMessage(string: nil) }
    pendingCount = 0
    condition.broadcast()
    condition.unlock()
  }

  func wait(onProgress: ((Date) throws -> Date?)?) throws -> ParallelAbortMessage? {
    var nextProgressAt =
      onProgress != nil ? Date(timeIntervalSinceNow: periodicStart / 1000.0) : nil
    while true {
      condition.lock()
      if let abort = abortMessage {
        condition.unlock()
        return abort
      }
      if pendingCount == 0 {
        condition.unlock()
        return nil
      }
      if let deadline = nextProgressAt {
        let reached = !condition.wait(until: deadline)
        condition.unlock()
        if reached, let onProgress {
          nextProgressAt = try onProgress(deadline)
        }
      } else {
        condition.wait()
        condition.unlock()
      }
    }
  }

  func takeLevels(workerCount: Int) -> [ParallelLevelMessage] {
    condition.lock()
    let collected = levels
    levels.removeAll(keepingCapacity: true)
    condition.unlock()
    if collected.count <= 1 { return collected }
    var ordered: [ParallelLevelMessage] = []
    ordered.reserveCapacity(collected.count)
    for workerIndex in 0..<workerCount {
      if let item = collected.first(where: { $0.workerIndex == workerIndex }) {
        ordered.append(item)
      }
    }
    return ordered
  }

  func levelCount() -> Int {
    condition.lock()
    let count = levels.count
    condition.unlock()
    return count
  }
}

func parallelCheck(_ options: CheckOptions) throws -> CheckResult {
  let clock = Clock { floor(Date().timeIntervalSince1970 * 1000) }
  return try parallelCheckWithClock(options, clock)
}

func parallelCheckWithClock(_ options: CheckOptions, _ clock: Clock) throws -> CheckResult {
  let startedAt = clock.now()
  let workerCount = options.workers ?? 1
  let config = try getModelConfig(options)
  let isSequential =
    workerCount < 2
    || options.dump != nil
    || options.stateGraph != nil
    || options.coverage != nil
    || options.maxStoredValues != nil
    || options.isContinued == true
    || config.view != nil
    || config.periodic != nil
    || !config.postconditions.isEmpty
    || !config.possible.isEmpty
    || !(options.moduleOperators?.isEmpty ?? true)
  if isSequential {
    if workerCount >= 2 {
      try options.onProgress?(.oneWorker)
    }
    return try checkSequentially(options, startedAt, clock)
  }
  return try checkWithWorkers(config, options, startedAt, clock)
}

private func getProgressKey(_ progress: CheckProgress) -> String {
  switch progress {
  case .parsed: return "parsed"
  case .constantLevelInvariant(let name): return "constant-level-invariant \(name)"
  case .stateLevelProperty(let name): return "state-level-property \(name)"
  case .livenessInitializing: return "liveness-initializing"
  case .livenessPrepared: return "liveness-prepared"
  case .initialStatesStarted: return "initial-states-started"
  case .initialStatesProgress(let progress): return "initial-states-progress \(progress.count)"
  case .initialStatesComputed: return "initial-states-computed"
  case .progress: return ""
  case .livenessStarted: return "liveness-started"
  case .livenessFinished: return "liveness-finished"
  case .livenessSkipped: return "liveness-skipped"
  case .sequentialFallback(let string): return "sequential-fallback \(string)"
  case .oneWorker: return "one-worker"
  case .warning(let warning): return "warning \(warning.text)"
  case .violation: return "violation"
  case .failure: return "failure"
  case .javaOverride: return "java-override"
  }
}

private func checkWithWorkers(
  _ config: ModelConfig, _ options: CheckOptions, _ startedAt: Double, _ clock: Clock
) throws -> CheckResult {
  var printedCount = 0
  var reported: [String: Int] = [:]
  var reportedStatistics: SearchStatistics?
  let rawPrint = options.onPrint ?? logStdout
  func applyAttempt(to base: CheckOptions) -> CheckOptions {
    var printCount = 0
    var counts: [String: Int] = [:]
    var copy = base
    copy.onPrint = { text in
      printCount += 1
      if printCount <= printedCount { return }
      printedCount = printCount
      rawPrint(text)
    }
    if let onProgress = options.onProgress {
      copy.onProgress = { progress in
        if case .progress(let statistics) = progress {
          if let previous = reportedStatistics,
            statistics.generatedStates < previous.generatedStates
              || statistics.distinctStates < previous.distinctStates
          {
            return
          }
          reportedStatistics = statistics
        } else {
          let key = getProgressKey(progress)
          let count = (counts[key] ?? 0) + 1
          counts[key] = count
          if count <= (reported[key] ?? 0) { return }
          reported[key] = count
        }
        try onProgress(progress)
      }
    }
    return copy
  }
  let attemptOptions = applyAttempt(to: options)
  let fallBack: (String?) throws -> CheckResult = { createdString in
    if let createdString {
      try options.onProgress?(.sequentialFallback(string: createdString))
    }
    return try checkSequentially(applyAttempt(to: options), startedAt, clock)
  }
  let workerCount = options.workers ?? 1
  let printFn = attemptOptions.onPrint ?? logStdout
  let report = attemptOptions.onProgress
  let modules = OrderedMap<String, String?>()
  let classes = OrderedMap<String, [UInt8]?>()
  var envOptions = options
  envOptions.loadModule = { name in
    let source = try options.loadModule?(name)
    modules.set(name, source)
    return source
  }
  envOptions.loadClass = { name in
    let bytes = try options.loadClass?(name)
    classes.set(name, bytes)
    return bytes
  }
  envOptions.moduleOperators = nil
  let created = try createCheckEnvironment(config, envOptions, printFn)
  freezeStringOrder()
  let specification = created.specification
  try reportStartup(specification, config, report)
  let environment = specification.environment
  let search = try createSearch(config, environment, created, report, [])
  let description = try getSpecDescription(
    config, environment, specification.instanceActions,
    getCheckerConfigStrings(Int64(environment.runtime.seed)))
  if try findAssumptionViolation(specification.assumptions, environment) != nil {
    return try fallBack(nil)
  }
  func requireNoInitialState() throws {
    guard let initial = search.spec.`init`, try !search.isImpure() else { return }
    let states = try getInitialStates(initial, environment, search.spec.scope)
    if try states.contains(where: { try search.satisfiesConstraints($0) }) {
      throw createMissedStateError()
    }
  }
  switch try runTypedParallelIfEligible(
    options: attemptOptions, config: config, search: search, workers: workerCount)
  {
  case .finished(let result):
    if result.distinctStates == 0 { try requireNoInitialState() }
    return result
  case .sequential(let isShared):
    if !isShared { try report?(.oneWorker) }
    return try fallBack(nil)
  case .declined: break
  }
  guard let initExpression = search.spec.`init`, search.spec.next != nil else {
    return try fallBack(nil)
  }
  if try !search.properties.liveness.isEmpty || description.isNextOverlapping || search.isImpure() {
    try report?(.oneWorker)
    return try fallBack(nil)
  }

  var sharedFingerprints = createSharedFingerprints()
  let fingerprint = FingerprintArray(2)
  let frontiers = try (0..<workerCount).map { _ in try createStateEncoder() }
  var statistics = LevelStatistics()
  var tlcFingerprints: [[Int64]] = []

  func createSuccess() throws -> CheckResult {
    let distance: Int64?
    if options.isFingerprintDistanceSkipped == true {
      distance = nil
    } else {
      distance = try getFingerprintDistance(
        statistics.distinctStates, statistics.generatedStates
      ) { visit in
        var all: [Int64] = []
        all.reserveCapacity(statistics.distinctStates)
        for level in tlcFingerprints { all.append(contentsOf: level) }
        try visit(&all)
      }
    }
    return CheckResult(
      status: .success,
      violation: nil,
      failure: nil,
      generatedStates: statistics.generatedStates,
      distinctStates: statistics.distinctStates,
      queuedStates: statistics.queuedStates,
      depth: statistics.depth,
      initialStates: statistics.initialStates,
      outDegrees: statistics.outDegrees,
      fingerprintDistance: distance,
      traceSpec: nil,
      coverage: nil)
  }

  func seedInitialStates(_ initial: Expression) throws -> Bool {
    let canonicalize = createCanonicalizer()
    var seeded: [ValueArray] = []
    var isSeeded = true
    try forEachInitialState(
      initial, environment,
      { state in
        if let report {
          try reportInitialStatesProgress(statistics.generatedStates) { progress in
            try report(.initialStatesProgress(progress))
          }
        }
        statistics.generatedStates += 1
        let isInModel = try search.satisfiesConstraints(state)
        if isInModel {
          if !search.isFingerprintedFirst { _ = try canonicalize(state) }
          try writeStateFingerprint(search.getFingerprintState(state), fingerprint)
          if search.isFingerprintedFirst { _ = try canonicalize(state) }
          if isSharedFingerprintsFull(sharedFingerprints) {
            sharedFingerprints = growSharedFingerprints(sharedFingerprints)
          }
          if !insertSharedFingerprint(
            sharedFingerprints, fingerprint.items[0], fingerprint.items[1])
          {
            return false
          }
        }
        let violatedInvariant = try search.findViolatedInvariant(state) != nil
        let failedInit =
          try !violatedInvariant && search.findFailedInitialPredicate(state) != nil
        let isEncoded =
          try violatedInvariant || failedInit || !isInModel
          || frontiers[seeded.count % workerCount].encode(state)
        isSeeded = !violatedInvariant && !failedInit && isEncoded
        if !isSeeded || !isInModel { return !isSeeded }
        seeded.append(state)
        statistics.distinctStates += 1
        return false
      },
      search.spec.scope,
      search.spec.initPredicates)
    let fps = try seeded.map { Int64(bitPattern: try environment.runtime.getFingerprint($0)) }
    tlcFingerprints.append(fps)
    return isSeeded
  }

  try report?(.initialStatesStarted)
  do {
    if try !seedInitialStates(initExpression) { return try fallBack(nil) }
  } catch is TlaEvaluationError {
    return try fallBack(nil)
  }
  if let unordered = getUnorderedString() { return try fallBack(unordered.text) }
  statistics.depth = statistics.generatedStates == 0 ? 0 : 1
  statistics.initialStates = InitialStates(
    generated: statistics.generatedStates, distinct: statistics.distinctStates)
  try report?(.initialStatesComputed(initialStates: statistics.initialStates!))
  if statistics.distinctStates == 0 {
    try requireNoInitialState()
    return try createSuccess()
  }
  statistics.queuedStates = statistics.distinctStates

  var abort: ParallelAbortMessage?
  do {
    let barrier = ParallelBarrier()
    barrier.prepare(expectedReports: workerCount)
    let slots = (0..<workerCount).map { _ in ParallelWorkerSlot() }
    let listeners: [(ParallelWorkerMessage) -> Void] = (0..<workerCount).map { _ in
      { message in barrier.record(message) }
    }
    var workers: [WorkerHandle] = []
    var peerChannels: [MessageChannel<EncodedStates>] = []
    setEngineMultiThreaded(true)
    defer {
      for worker in workers {
        worker.postMessage(ParallelCoordinatorMessage.stop)
      }
      for channel in peerChannels { channel.close() }
      for slot in slots { slot.wakeAll() }
      for worker in workers { worker.terminate() }
      setEngineMultiThreaded(false)
    }
    workers = try spawnWorkers(
      listeners,
      { error in barrier.recordError(error) }
    ) { (context: WorkerContext<ParallelCoordinatorMessage, ParallelWorkerMessage>) in
      runParallelWorker(context)
    }

    var workerPorts = [[Port<EncodedStates>?]](
      repeating: [Port<EncodedStates>?](repeating: nil, count: workerCount),
      count: workerCount)
    for index in 0..<workerCount {
      for peer in (index + 1)..<workerCount {
        let channel = MessageChannel<EncodedStates>()
        peerChannels.append(channel)
        workerPorts[index][peer] = channel.port1
        workerPorts[peer][index] = channel.port2
      }
    }

    let reportProgress: ((Date) throws -> Date?)? = report.map { onProgress in
      { _ in
        var generated = 0
        var added = 0
        var expanded = 0
        for slot in slots {
          let counts = slot.loadCounts()
          generated += Int(counts.generated)
          added += Int(counts.added)
          expanded += Int(counts.expanded)
        }
        try onProgress(
          .progress(
            statistics: SearchStatistics(
              generatedStates: statistics.generatedStates + generated,
              distinctStates: statistics.distinctStates + added,
              // TLC reports progress while each worker expands a state that has left the queue.
              queuedStates: max(statistics.queuedStates + added - expanded - workerCount, 0),
              depth: added > 0 ? statistics.depth + 1 : statistics.depth,
              coverage: nil)))
        return Date(timeIntervalSinceNow: progressInterval / 1000.0)
      }
    }

    for index in 0..<workerCount {
      let start = ParallelStartMessage(
        options: options,
        config: config,
        runtimeInvariants: specification.runtimeInvariants,
        modules: modules,
        classes: classes,
        index: index,
        ports: workerPorts[index],
        frontier: frontiers[index].finish(),
        fingerprints: getSharedFingerprintBuffers(sharedFingerprints),
        slots: slots)
      workers[index].postMessage(ParallelCoordinatorMessage.start(start))
    }

    abort = try barrier.wait(onProgress: reportProgress)
    while abort == nil {
      for slot in slots { slot.resetLevelCounters() }
      barrier.prepare(expectedReports: workerCount - barrier.levelCount())
      for worker in workers { worker.postMessage(ParallelCoordinatorMessage.level) }
      abort = try barrier.wait(onProgress: reportProgress)
      while abort == nil && barrier.levelCount() < workerCount {
        sharedFingerprints = growSharedFingerprints(sharedFingerprints)
        barrier.prepare(expectedReports: workerCount - barrier.levelCount())
        let resize = ParallelCoordinatorMessage.resize(
          fingerprints: getSharedFingerprintBuffers(sharedFingerprints))
        for worker in workers { worker.postMessage(resize) }
        abort = try barrier.wait(onProgress: reportProgress)
      }
      if abort != nil { break }
      let levels = barrier.takeLevels(workerCount: workerCount)
      var added = 0
      var generated = 0
      for message in levels {
        added += message.added
        generated += message.generated
        let count = min(message.outDegrees.count, statistics.outDegrees.count)
        for degree in 0..<count {
          statistics.outDegrees[degree] += message.outDegrees[degree]
        }
        tlcFingerprints.append(message.fingerprints)
      }
      statistics.generatedStates += generated
      statistics.distinctStates += added
      statistics.queuedStates = added
      if added == 0 { break }
      statistics.depth += 1
    }
  }

  if let abort {
    return try fallBack(abort.string)
  }
  return try createSuccess()
}
