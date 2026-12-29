/// tla-ts src/simulate.ts
import Foundation

struct SimulationOptions {
  var check: CheckOptions
  var traceDepth: Int
  var traceCount: BigInteger?
  var aril: BigInteger
  var isGenerating: Bool
  var scheduler: TlcScheduler
  /// TLC's -difftrace, which also drops the steps of a printed behavior that repeat a fingerprint.
  var isDiffTrace: Bool? = nil
  /// TLC's -simulate stats=basic|full, which writes the graph of the actions the behaviors take to <root>_actions.dot through writeFile.
  var actionStatistics: ActionStatistics? = nil
  /// TLC's -simulate file=, which writes each behavior that ends without an error to <file>_0_<n> through writeFile.
  var behaviorFile: String? = nil
  var shownNames: OrderedMap<String, String>? = nil
  var onSimulation: (SimulationOutput) throws -> Void
  var clock: Clock? = nil
}

struct SimulationStatistics {
  var generatedStates: Int
  var traces: Int
  var levelMean: Int
  var levelM2: Double
  var seed: Int64
  var aril: BigInteger
}

enum SimulationOutput {
  case message(code: Int, level: MessageLevel, message: String, toolMessage: String)
  case behavior(
    trace: [TraceStep], levels: [Int], printedStates: [String], printFailure: String?,
    trailingOutput: [OutputLine])
  case errorState(state: StateRecord, level: Int)
  case coverage(coverage: CoverageReport)
  case traceSpec(text: String)
  case progress(statistics: SimulationStatistics)
  case summary(statistics: SimulationStatistics)
}

final class TraceNode {
  let state: ValueArray
  let action: SpecAction
  var predecessor: TraceNode?
  var level: Int
  var deferred: ((ValueArray) throws -> Void)?
  var incomplete: State?

  init(_ state: ValueArray, _ action: SpecAction, _ predecessor: TraceNode?, _ level: Int) {
    self.state = state
    self.action = action
    self.predecessor = predecessor
    self.level = level
  }
}

struct TraceError {
  var code: Int
  var message: String
  var toolMessage: String
  var node: TraceNode
  var isException: Bool
  var isSummarized: Bool
}

struct LivenessError {
  var trace: TraceError
  var violation: Violation
  var failures: [FailureMessage]
  var counterExample: Value
  var traceSpec: String?
}

enum WorkerError {
  case trace(TraceError)
  case liveness(LivenessError)

  var trace: TraceError {
    switch self {
    case .trace(let trace): return trace
    case .liveness(let error): return error.trace
    }
  }
}

final class SimulationWorker: WorkerRegisters {
  let id: Int
  let random: JavaRandom
  let getRandom: () -> JavaRandom
  let scheduler: Scheduler
  var traceCount = 0
  var traceId = 0
  var isRunning = true
  var registers: OrderedMap<Int, Value>
  var namedRegisters: OrderedMap<String, Value>
  var possibleCounts: OrderedMap<String, Int>

  init(
    _ id: Int, _ random: JavaRandom, _ getRandom: @escaping () -> JavaRandom,
    _ scheduler: Scheduler, _ runtime: CheckerRuntime
  ) {
    self.id = id
    self.random = random
    self.getRandom = getRandom
    self.scheduler = scheduler
    registers = runtime.registers
    namedRegisters = runtime.namedRegisters
    possibleCounts = runtime.possibleCounts
  }
}

let simulationFatalCodes: Set<Int> = [
  MessageCode.invariantEvaluationFailed,
  MessageCode.actionPropertyEvaluationFailed,
  MessageCode.incompleteSuccessor,
]

// TLC's worker keeps simulating after an error until its main thread stops it, about 150 states later.
let stopDelayStates = 150
let reportClockSteps = 100
let simulationInfiniteDepth = 2_147_483_647
private let rlAlpha = 0.3
private let rlGamma = 0.7
private let rlReward = -10

func isIdentical(_ left: Value, _ right: Value) -> Bool { left === right }

// TLC's SimulationWorker#getTrace drops a step its TLCState#equals finds stuttering, which sorts the records it compares.
func isRepeatedState(_ state: ValueArray, _ predecessor: ValueArray, _ order: [Int]) throws -> Bool
{
  for index in order {
    guard index >= 0, index < state.length, index < predecessor.length else { return false }
    // Deviation from TLC: TLCState#equals fails on values it can't compare, such as a filter of Nat, so TLC's simulation reports that failure in place of the violation, or hangs. Such a value equals only itself here.
    if try !computeOnFailure(valuesEqual, isIdentical, state[index], predecessor[index]) {
      return false
    }
  }
  return true
}

func getTrace(_ last: TraceNode?, _ order: [Int]? = nil) throws -> [TraceNode] {
  var trace: [TraceNode] = []
  var node = last
  while let current = node {
    let predecessor = current.predecessor
    node = predecessor
    if let order, let predecessor, try isRepeatedState(current.state, predecessor.state, order) {
      continue
    }
    trace.append(current)
  }
  trace.reverse()
  guard order != nil else { return trace }
  for index in trace.indices {
    let node = trace[index]
    node.predecessor = index > 0 ? trace[index - 1] : nil
    node.level = index + 1
  }
  return trace
}

private func createScheduler(
  _ scheduler: TlcScheduler, _ nextActions: [SpecAction], _ random: JavaRandom,
  _ getFingerprint: @escaping (ValueArray) throws -> UInt64,
  _ getReward: @escaping (TraceNode) throws -> Int
) -> Scheduler {
  Scheduler(scheduler, nextActions, random, getFingerprint, getReward)
}

final class Scheduler {
  private enum QualityKey: Hashable {
    case action(ObjectIdentifier)
    case fingerprint(UInt64)
  }

  private let scheduler: TlcScheduler
  private let nextActions: [SpecAction]
  private let random: JavaRandom
  private let getFingerprint: (ValueArray) throws -> UInt64
  private let getReward: (TraceNode) throws -> Int
  private let qualities: [OrderedMap<QualityKey, Double>]

  init(
    _ scheduler: TlcScheduler, _ nextActions: [SpecAction], _ random: JavaRandom,
    _ getFingerprint: @escaping (ValueArray) throws -> UInt64,
    _ getReward: @escaping (TraceNode) throws -> Int
  ) {
    self.scheduler = scheduler
    self.nextActions = nextActions
    self.random = random
    self.getFingerprint = getFingerprint
    self.getReward = getReward
    qualities = nextActions.map { _ in OrderedMap() }
  }

  private func getQualityKey(_ node: TraceNode) throws -> QualityKey {
    if scheduler == .rlaction { return .action(ObjectIdentifier(node.action)) }
    return .fingerprint(try getFingerprint(node.state))
  }

  func getNextActionIndex(_ node: TraceNode) throws -> Int {
    if scheduler == .random {
      return Int(floor(random.nextDouble() * Double(nextActions.count)))
    }
    let key = try getQualityKey(node)
    for quality in qualities where !quality.has(key) { quality.set(key, 0) }
    let weights = qualities.map { exp($0.get(key) ?? 0) }
    let total = weights.reduce(0, +)
    let ranked = try ArraySort.sort(
      weights.enumerated().map { (index: $0.0, weight: $0.1 / total) }
    ) {
      let difference = $1.weight - $0.weight
      return difference < 0 ? -1 : difference > 0 ? 1 : 0
    }
    let threshold = random.nextDouble()
    var cumulativeWeight = 0.0
    let chosen = ranked.enumerated().first { position, item in
      cumulativeWeight = position == 0 ? item.weight : cumulativeWeight + item.weight
      return cumulativeWeight >= threshold
    }
    return chosen?.element.index ?? ranked.last?.index ?? 0
  }

  func markDisabled(_ index: Int, _ node: TraceNode) throws {
    if scheduler == .random { return }
    // TLC's rlaction scheduler stores the reward, then overwrites it as the rl scheduler does.
    if scheduler == .rlaction { _ = try getReward(node) }
    qualities[index].set(try getQualityKey(node), -Double.greatestFiniteMagnitude)
  }

  func learnTrace(_ last: TraceNode) throws {
    var node = last
    while let predecessor = node.predecessor {
      let key = try getQualityKey(node)
      let minQuality = -Double.greatestFiniteMagnitude
      let maxQuality = qualities.reduce(minQuality) { max($0, $1.get(key) ?? minQuality) }
      if let index = nextActions.firstIndex(where: { $0 === node.action }) {
        let quality = qualities[index]
        let predecessorKey = try getQualityKey(predecessor)
        let reward = Double(try getReward(node))
        let value =
          (1 - rlAlpha) * (quality.get(predecessorKey) ?? 0)
          + rlAlpha * (reward + rlGamma * maxQuality)
        quality.set(predecessorKey, value)
      }
      node = predecessor
    }
  }
}

func simulate(_ options: SimulationOptions) throws -> Int {
  try Simulation(options).run()
}

final class Simulation {
  let options: SimulationOptions
  let output: (SimulationOutput) throws -> Void
  let clock: () -> Double
  let onPrint: (String) -> Void
  let capture: OutputCapture
  let prepared: PreparedSearch
  let config: ModelConfig
  let environment: Environment
  let runtime: CheckerRuntime
  let search: Search
  let is174: Bool
  let seed: Int64
  let traceDepth: Int
  let traceLimit: BigInteger
  let random: JavaRandom
  var statistics: SimulationStatistics
  var evaluatedNode: TraceNode?
  var walkedNodes = OrderedMap<ObjectIdentifier, TraceNode>()
  let description: SpecDescription
  let initActions: [SpecAction]
  let nextActions: [SpecAction]
  var workers: [SimulationWorker] = []
  var worker: SimulationWorker? {
    workers.indices.contains(workerIndex) ? workers[workerIndex] : nil
  }
  var workerIndex = 0
  var actionFlow: ActionFlow?
  let coverage: Coverage?
  var covered: (inits: [CoveredAction], actions: [CoveredAction])?
  // TLC's Simulator computes the initial states, prints the behaviors and checks the postcondition on its own thread, where TLCGet("diameter") is 0.
  var isOnWorker = false
  var evaluatedAction: SpecAction?
  var livenessChecks: LivenessChecks?
  let shouldCheckCandidates: Bool
  var initialStates: [TraceNode] = []
  var currentNode: TraceNode?
  var reportAt: Double = 0
  var stepsUntilClock = reportClockSteps
  var coverageCount: Double
  var isReporterDead = false
  var periodicStatus = ExitStatus.success
  var stoppedStates: Int?
  var flushedErrorCount = 0
  var flushFailureStatus: Int?
  let reporterRandom: JavaRandom
  var generator: SuccessorGenerator?
  var hasLivenessViolation = false
  var getSimulatorRandom: (() throws -> JavaRandom)?
  var errors: [WorkerError] = []

  init(_ options: SimulationOptions) throws {
    self.options = options
    output = options.onSimulation
    clock = options.clock?.now ?? { floor(Date().timeIntervalSince1970 * 1000) }
    onPrint = options.check.onPrint ?? logStdout
    capture = try createOutputCapture(onPrint)
    var check = options.check
    check.onPrint = capture.print
    let seed = check.seed ?? 0
    let aril = options.aril.clamped
    prepared = try prepareSearch(
      check,
      [
        options.isGenerating ? "generate" : "simulate", String(seed), String(aril),
        options.scheduler.rawValue,
      ])
    config = prepared.config
    environment = prepared.environment
    runtime = environment.runtime
    capture.captureMessages(runtime, check.settings.errorCodes ?? [])
    search = prepared.search
    is174 = check.version == .v174
    self.seed = seed
    traceDepth = options.traceDepth == -1 ? simulationInfiniteDepth : options.traceDepth
    traceLimit = options.traceCount ?? BigInteger(Int.max)
    random = createJavaRandom(UInt64(bitPattern: Int64(seed)))
    var index = BigInteger(0)
    let one = BigInteger(1)
    while index < options.aril {
      _ = random.nextDouble()
      index = index.adding(one)
    }
    statistics = SimulationStatistics(
      generatedStates: 0, traces: 0, levelMean: 0, levelM2: 0, seed: seed, aril: options.aril)
    description = try prepared.getDescription()
    initActions = description.inits
    nextActions = description.actions
    coverage = environment.coverage
    shouldCheckCandidates = !is174 && (search.isConstrained || !config.possible.isEmpty)
    coverageCount = (check.coverage ?? 0).rounded(.towardZero)
    reporterRandom = createJavaRandom(UInt64(bitPattern: Int64(seed)))
    for id in 0..<max(0, check.workers ?? 1) {
      let workerRandom = createJavaRandom(UInt64(bitPattern: Int64(random.nextLong())))
      let enumerableRandom = createJavaRandom(UInt64(bitPattern: Int64(seed)))
      let scheduler = createScheduler(
        options.scheduler, nextActions, workerRandom, runtime.getFingerprint
      ) { [weak self] node in
        guard let self else { return rlReward }
        self.evaluatedNode = node
        return try self.search.getReward(node.predecessor?.state, node.state, rlReward)
      }
      workers.append(SimulationWorker(id, workerRandom, { enumerableRandom }, scheduler, runtime))
    }
    if let statistics = options.actionStatistics {
      let actions = initActions + nextActions
      actionFlow = ActionFlow(
        statistics: statistics, actions: actions, initCount: initActions.count,
        actionStats: Array(repeating: 0, count: actions.count * actions.count))
    }
  }

  func getShownName(_ name: String) -> String { options.shownNames?.get(name) ?? name }

  func reportMessage(
    _ code: Int, _ text: String, _ toolText: String? = nil, _ level: MessageLevel = .error
  ) throws {
    try output(.message(code: code, level: level, message: text, toolMessage: toolText ?? text))
  }

  func reportCoverage() throws {
    if let report = try prepared.getCoverage() { try output(.coverage(coverage: report)) }
  }

  func getNode(_ state: State) -> TraceNode? {
    if state === evaluatedNode?.state { return evaluatedNode }
    if state === evaluatedNode?.predecessor?.state { return evaluatedNode?.predecessor }
    return walkedNodes.get(ObjectIdentifier(state))
  }

  @discardableResult func walkTrace(_ trace: [TraceNode]) -> [TraceNode] {
    walkedNodes = OrderedMap(trace.map { (ObjectIdentifier($0.state), $0) })
    return trace
  }

  // TLC opens both files with FileUtil#newBFOS, which prints a failure before it rethrows it.
  func writeOutputFile(_ path: String, _ content: String) throws {
    do {
      try options.check.files.writeFile?(path, Array(content.utf8))
    } catch {
      if error is TlaFileError { onPrint("Error: Unable to write to file \(path)") }
      throw error
    }
  }

  func reportReporterDied() throws {
    try reportMessage(MessageCode.reporterDied, "Progress report thread died.", nil, .tlcBug)
  }

  func writeActionFlowGraph() throws -> Bool {
    guard let actionFlow else { return true }
    do {
      try writeOutputFile(
        "\(prepared.specification.rootName)_actions.dot", getActionFlowGraph(actionFlow))
      return true
    } catch is TlaFileError {
      try reportReporterDied()
      return false
    }
  }

  func printSummary() throws {
    try reportCoverage()
    _ = try writeActionFlowGraph()
    try output(.summary(statistics: statistics))
  }

  // TLC's Simulator sets a register of every worker and reads the first worker's.
  func useRegisters(_ id: Int) {
    guard workers.indices.contains(id) else { return }
    let worker = workers[id]
    runtime.registers = worker.registers
    runtime.namedRegisters = worker.namedRegisters
    runtime.possibleCounts = worker.possibleCounts
  }

  func setEveryWorkerRegister(_ key: Value, _ value: Value) {
    for worker in workers {
      switch key {
      case .number(let index): worker.registers.set(index, value)
      case .string(let name): worker.namedRegisters.set(name.text, value)
      default: break
      }
    }
  }

  func getSimulationValue(_ key: String, _ state: State?) throws -> Value? {
    let node = state.flatMap(getNode)
    switch key {
    case "level":
      return is174 ? .number(isOnWorker ? currentNode?.level ?? 0 : 0) : nil
    case "diameter":
      return .number(isOnWorker ? (worker?.traceCount ?? 0) + 1 : 0)
    case "generated", "distinct", "queue":
      throw TlaModuleError("TLCGet(\(key)) was undefined.")
    case "action":
      return try (node?.action ?? evaluatedAction).map { .object(try toActionValue($0)) }
    case "all":
      return workers.count > 1 ? .object(try getRegisterFunction(workers.map(\.registers))) : nil
    case "all:named":
      return workers.count > 1
        ? .object(try getRegisterFunction(workers.map { try getNamedRegisters($0) })) : nil
    case "config":
      let count = traceLimit.multiplied(by: workers.count)
      let lowBits = count.remainder(dividingBy: .powerOfTwo(32)).clamped
      return .object(
        try createTlcRecord([
          (.get("mode"), .string(.get(options.isGenerating ? "generate" : "simulate"))),
          (.get("depth"), .number(traceDepth == simulationInfiniteDepth ? -1 : traceDepth)),
          (.get("traces"), .number(Int(Int32(truncatingIfNeeded: lowBits)))),
          (.get("deadlock"), .boolean(config.checkDeadlock)),
          (.get("seed"), .string(.get(String(seed)))),
          // Deviation from TLC: Simulator#createConfig runs before Simulator#simulate reads the aril, so TLC reports "0" under any -aril.
          (.get("aril"), .string(.get(String(options.aril.clamped)))),
          (.get("worker"), .number(workers.count)),
          (.get("install"), .string(.get("unknown"))),
          (.get("sched"), .string(.get(options.scheduler.rawValue))),
        ]))
    case "stats":
      return try getSimulationStats(node)
    default: return nil
    }
  }

  func getSimulationStats(_ node: TraceNode?) throws -> Value {
    let actions = OrderedMap<String, Int>()
    var step = node
    while let current = step, current.level > 1 {
      let name = current.action.name
      actions.set(name, (actions.get(name) ?? 0) + 1)
      step = current.predecessor
    }
    // TLC's SimulationWorker counts the actions of a behavior in a HashMap.
    let names = getHashMapOrder(actions.entries.map(\.key)) { getJavaHashCode(.get($0)) }
    let counts: [(TlaString, Value)] = names.map { (.get($0), .number(actions.get($0) ?? 0)) }
    let behavior = try createTlcRecord([
      (.get("actions"), .object(try createTlcRecord(counts))),
      (.get("id"), .number(worker?.traceId ?? 0)),
    ])
    let duration = Int(
      floor((floor(Date().timeIntervalSince1970 * 1000) - Double(runtime.startedAt)) / 1000))
    let variance = Int(floor(statistics.levelM2 / Double(statistics.traces + 1) + 0.5))
    return .object(
      try createTlcRecord([
        (.get("traces"), .number(statistics.traces)),
        (.get("duration"), .number(duration)),
        (.get("generated"), .number(statistics.generatedStates)),
        (.get("behavior"), .object(behavior)),
        (.get("worker"), .number(isOnWorker ? worker?.id ?? 0 : 0)),
        (.get("distinct"), .number(-1)),
        (.get("distinctvalues"), .number(-1)),
        (.get("retries"), .number(-1)),
        (.get("actions"), .object(try createRecord([]))),
        (.get("levelmean"), .number(statistics.levelMean)),
        (.get("levelvariance"), .number(variance)),
      ]))
  }

  func getBehavior(_ state: ValueArray) throws -> [ValueArray] {
    guard let node = getNode(state) else { return [state] }
    let trace = try getTrace(node, search.getTlcOrder())
    if walkedNodes.get(ObjectIdentifier(state)) !== node { walkTrace(trace) }
    return trace.map(\.state)
  }

  func reportPostcondition() throws -> Postcondition? {
    try reportPostconditionViolation(search, onPrint) { try self.reportMessage($0, $1, $2) }
  }

  func toNode(_ state: ValueArray, _ action: SpecAction, _ predecessor: TraceNode?) -> TraceNode {
    let node = TraceNode(state, action, predecessor, (predecessor?.level ?? 0) + 1)
    evaluatedNode = node
    return node
  }

  func satisfiesConstraints(_ state: ValueArray, _ previous: ValueArray? = nil) throws -> Bool {
    if try !search.satisfiesConstraints(state, previous) { return false }
    try search.trackStatePossible(state)
    guard let previous else { return true }
    if try !search.satisfiesActionConstraints(previous, state) { return false }
    try search.trackActionPossible(previous, state)
    return true
  }

  // Deviation from TLC: Simulator#simulate reads the aril after the initial states, so its summary of one that fails says "aril 0" under any -aril.
  func reportInitialException(_ error: any Error, _ state: ValueArray?) throws -> Int {
    let failure = try toEvaluationError(error)
    // Simulator#simulate catches only Exception around the initial states, so TLC#process reports a StackOverflowError alone.
    if failure is TlaStackOverflowError {
      try reportMessage(MessageCode.stackOverflow, failure.message)
      return ExitStatus.error
    }
    guard let state else {
      let prefix = try getUnexpectedPrefix(failure)
      try reportMessage(
        MessageCode.general, "\(prefix)\(failure.message)",
        "\(prefix)\(formatErrorMessage(failure))")
      try printSummary()
      return ExitStatus.error
    }
    let text = try getFailureMessage(failure, false)
    let initial = "While working on the initial state:\n\(try formatErrorState(toRecord(state)))"
    try reportMessage(
      MessageCode.initialState, "\(text.message)\n\(initial)", "\(text.toolMessage)\n\(initial)")
    try printSummary()
    return getMessageExitStatus(MessageCode.initialState)
  }

  func collectInitial() throws -> Int? {
    let generated: [State]
    do {
      if let covered {
        var collected: [State] = []
        let addGenerated: (State) throws -> Bool = { state in
          if collected.count == getSetBound() { throw TlaTooManyStatesError() }
          collected.append(state)
          return false
        }
        try replayInitialStates(
          covered.inits.map {
            ReplayAction(expression: $0.action.expression, scope: $0.action.scope, node: $0.node)
          },
          environment, { _ = try addGenerated($0) }, { try addGenerated($0.slice()) })
        generated = collected
      } else {
        generated = try collectInitialStates(search.spec, environment, initActions)
      }
    } catch {
      return try reportInitialException(error, nil)
    }
    statistics.generatedStates = generated.count
    try reportMessage(
      MessageCode.computingInitProgress, "Computed \(generated.count) initial states...", nil, .none
    )
    var generatedNodes: [TraceNode]? = !is174 && search.isConstrained ? [] : nil
    for state in generated {
      if !isComplete(state) {
        let text = try formatErrorState(toRecord(state))
        try reportMessage(
          MessageCode.initialStateIncomplete,
          "State is not completely specified by the initial predicate:\n\(text)")
        return ExitStatus.error
      }
      do {
        guard let initAction = initActions.last else { continue }
        let node = toNode(state, initAction, nil)
        if let violated = try search.findViolatedInvariant(state) {
          let alias = try getTraceStep(node).state
          let text = try formatInitialState(alias)
          try reportMessage(
            MessageCode.invariantViolatedInitial,
            "Invariant \(getShownName(violated.name)) is violated by the initial state:\n\(text)")
          runtime.counterExample = try getInitialCounterExample(node)
          _ = try reportPostcondition()
          return ExitStatus.safetyViolation
        }
        generatedNodes?.append(node)
        if try !shouldCheckCandidates || satisfiesConstraints(state) { initialStates.append(node) }
      } catch {
        return try reportInitialException(error, state)
      }
    }
    if generated.isEmpty {
      try reportMessage(
        MessageCode.noInitialStates, "There is no state satisfying the initial state predicate.")
      return ExitStatus.error
    }
    if initialStates.isEmpty {
      try reportMessage(
        MessageCode.noInitialStatesInModel,
        "There is no state satisfying the initial state predicate and the state-constraint(s).")
      return ExitStatus.error
    }
    // Deviation from TLC: its simulator checks no implied init, tla-swift checks them after TLC's own checks of the initial states, without counting their coverage.
    for node in generatedNodes ?? initialStates {
      evaluatedNode = node
      do {
        if let predicate = try search.findFailedInitialPredicate(node.state, false) {
          let alias = try getTraceStep(node).state
          let text = try formatInitialState(alias)
          try reportMessage(
            MessageCode.propertyViolatedInitial,
            "Property \(getShownName(predicate.name)) is violated by the initial state:\n\(text)")
          runtime.counterExample = try getInitialCounterExample(node)
          _ = try reportPostcondition()
          return ExitStatus.livenessViolation
        }
      } catch {
        return try reportInitialException(error, node.state)
      }
    }
    if !is174 {
      try reportMessage(
        MessageCode.initGenerated1,
        "Finished computing initial states: \(initialStates.count) distinct state generated at \(formatTlcDate(Date())).",
        nil, .none)
    }
    // TLC's Simulator deep-normalizes the initial states, which sorts their records.
    try withProcessException {
      for node in initialStates { for item in node.state { try normalizeDeeply(item) } }
    }
    return nil
  }

  func reportProgress() throws {
    try output(.progress(statistics: statistics))
    if coverageCount > 1 {
      coverageCount -= 1
    } else {
      try reportCoverage()
      coverageCount = (options.check.coverage ?? 0).rounded(.towardZero)
    }
    isReporterDead = try !writeActionFlowGraph()
    if isReporterDead { return }
    let wasOnWorker = isOnWorker
    let getWorkerRandom = runtime.getOtherRandom
    isOnWorker = false
    runtime.getOtherRandom = { [reporterRandom] in reporterRandom }
    useRegisters(0)
    runtime.setEveryWorkerRegister = { [weak self] in self?.setEveryWorkerRegister($0, $1) }
    do {
      if let periodic = try search.findFalsePeriodic() {
        try reportMessage(
          MessageCode.assumptionFalse, "Assumption \(describeNode(periodic)) is false.")
        periodicStatus = ExitStatus.assumptionViolation
      }
    } catch is TlaEvaluationError {
      try reportReporterDied()
      isReporterDead = true
      periodicStatus = ExitStatus.error
    }
    isOnWorker = wasOnWorker
    runtime.getOtherRandom = getWorkerRandom
    if !wasOnWorker { return }
    if let worker { useRegisters(worker.id) }
    runtime.setEveryWorkerRegister = nil
  }

  func isStoppedByReport() throws -> Bool {
    stepsUntilClock = reportClockSteps
    if isReporterDead || stoppedStates != nil || clock() < reportAt { return false }
    if flushedErrorCount < errors.count {
      isOnWorker = false
      runtime.getOtherRandom = getSimulatorRandom
      useRegisters(0)
      runtime.setEveryWorkerRegister = { [weak self] in self?.setEveryWorkerRegister($0, $1) }
      while flushedErrorCount < errors.count {
        let index = flushedErrorCount
        flushedErrorCount += 1
        flushFailureStatus = try printError(errors[index])
        if flushFailureStatus != nil { return true }
      }
      isOnWorker = true
      runtime.getOtherRandom = worker?.getRandom
      if let worker { useRegisters(worker.id) }
      runtime.setEveryWorkerRegister = nil
    }
    try reportProgress()
    reportAt = clock() + Double(progressInterval)
    return periodicStatus == ExitStatus.assumptionViolation
  }
}
