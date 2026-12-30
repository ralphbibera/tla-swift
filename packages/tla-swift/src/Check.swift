/// tla-ts src/check.ts

func withTrailingOutput(_ behavior: Behavior, _ lines: [OutputLine]) -> Behavior {
  if lines.isEmpty { return behavior }
  var behavior = behavior
  behavior.trailingOutput = lines
  return behavior
}

func withTrailingOutput(_ violation: Violation, _ lines: [OutputLine]) -> Violation {
  if lines.isEmpty { return violation }
  var violation = violation
  violation.trailingOutput = lines
  return violation
}

func toUnexpectedError(_ error: TlaEvaluationError) throws -> TlaEvaluationError {
  let prefix = try isEvalException(error) ? unexpectedEvalException : unexpectedException
  return TlaEvaluationError("\(prefix)\(try error.message)")
}

func isEqualState(_ left: State, _ right: State, _ order: [Int]) throws -> Bool {
  do {
    for index in order {
      let value = left.getAssigned(index)
      let other = right.getAssigned(index)
      if let value {
        guard let other, try isEqualLikeTlc(value, other) else { return false }
      } else if other != nil {
        return false
      }
    }
    return true
  } catch {
    if try !isSkippedComparison(error) { throw error }
    return false
  }
}

func findIncompleteStep<Action>(
  _ actions: [Action], _ findSuccessor: (Action) throws -> State?
) rethrows -> (action: Action, successor: State)? {
  for action in actions {
    if let successor = try findSuccessor(action) { return (action, successor) }
  }
  return nil
}

final class StopReplayError: Error {}

let stopReplay = StopReplayError()

func checkSequentially(_ options: CheckOptions, _ startedAt: Double, _ clock: Clock) throws
  -> CheckResult
{
  try withThreadStackLimit {
    let writeFile = getDumpWriteFile(options.files)
    let dumpWriter = try options.dump.map {
      try createStateWriter($0, writeFile, options.version)
    }
    let stateWriter = options.stateGraph.map { createGraphWriter($0, dumpWriter) } ?? dumpWriter
    let livenessDump: LivenessDump?
    if let dump = options.dump, dump.dot == true {
      livenessDump = createLivenessDump(dump, writeFile, options.version)
    } else {
      livenessDump = nil
    }
    let result = Result {
      do {
        return try searchStates(options, stateWriter, livenessDump, startedAt, clock)
      } catch {
        throw isStackOverflow(error) ? createStackOverflowError() : error
      }
    }
    // Deviation from TLC: it returns without closing the writers after a failed assumption or initial state, which loses what they buffered.
    try livenessDump?.close()
    try stateWriter?.close()
    let checked = try result.get()
    if options.referenceTrace != nil || options.swiftAsyncTrace != nil {
      if let trace = checked.violation?.trace {
        try applyContractTraceFormatting(trace, options)
      }
      if let trace = checked.additionalViolation?.trace {
        try applyContractTraceFormatting(trace, options)
      }
    }
    return checked
  }
}

let periodicStart: Double = 3000
let longSearchStates = 50_000
let counterTries = 100
let progressInterval: Double = 60_000
let livenessGrowth = 0.1
let livenessRatio = 0.2

private func searchStates(
  _ options: CheckOptions, _ stateWriter: StateWriter?, _ livenessDump: LivenessDump?,
  _ startedAt: Double, _ clock: Clock
) throws -> CheckResult {
  try StateSearch(options, stateWriter, livenessDump, startedAt, clock).run()
}

final class StateSearch {
  let options: CheckOptions
  let stateWriter: StateWriter?
  let livenessDump: LivenessDump?
  let startedAt: Double
  let clock: Clock
  let config: ModelConfig
  let output: OutputCapture
  let specification: Specification
  let environment: Environment
  let coverage: Coverage?
  let runtime: CheckerRuntime
  let is174: Bool
  var description: SpecDescription?
  var computedInitialStates: InitialStates?
  let getTraceSpec: (([OrderedMap<String, String>], Int?) throws -> String?)?
  // Deviation from TLC: under -continue, its recorder appends every trace it prints to one trace spec, which is no behavior of the spec, so tla-swift writes the last trace's.
  var continuedTrace: [TraceStep] = []
  var outDegrees = [Int](repeating: 0, count: outDegreeBuckets)
  var newStateCount = 0
  let search: Search
  let hasPostconditions: Bool
  let tracedSteps = WeakMap<TraceStep, TracedStep>()
  let violatingStates: WeakSet<ValueArray>?
  // Deviation from TLC: -continue ends with the status of the first violation, not a success.
  var continuedStatus: CheckStatus?
  let fingerprintOrder: [Int]
  var nextActions: [SpecAction] = []
  var coverageInits: [CoveredAction] = []
  var coverageActions: [CoveredAction] = []
  var tlcFingerprints = [Int: Int32]()
  var storedTlcFingerprints = [Int: UInt64]()
  let isStoredFingerprintReused: Bool
  var liveness: LivenessChecker?
  var isCanonicalizedFirst = false
  var states: [ValueArray] = []
  let fingerprintStates = StateList()
  var parents: [Int] = []
  var actions: [String?] = []
  var stepActions: [SpecAction?] = []
  var depths: [Int] = []
  var hasExcludedState = false
  var didEmitInitialStatesStarted = false
  var didEmitInitialStatesComputed = false
  let seenStates: StateTable
  var exploredStates: [ValueArray] = []
  let exploredFingerprintStates = StateList()
  var exploredTable: StateTable?
  let pendingFingerprintStates = StateList()
  var pendingStates: StateTable?
  // TLC's states keep their own values, and coverage charges the cost model each value carries.
  let kept = KeptValues()
  var canonicalizer: ((ValueArray) throws -> ValueArray)?
  // TLC's TLCGet("level") is 0 in the initial predicate and 1 in an initial state, also as TLC rebuilds one for a trace while it explores another state.
  var rebuiltInitLevel = -1
  var unstoredFingerprint: ValueArray?
  let current = SearchPosition(
    index: -1, isExpanding: false, candidate: nil, candidateLevel: 0,
    livenessSource: nil, rebuilt: nil)
  let isTraceRebuilt: Bool
  var traces: TraceBuilder!
  var outcome: CheckResult?
  var coveredNode = -1
  var isNamingEdges = false
  var isNextSplit = false
  var isPeriodic = false
  var hasPeriodicWork = false
  var periodic: PeriodicWork!
  var idleWorker: IdleWorker?
  var counterTriesRemaining = 0

  init(
    _ options: CheckOptions, _ stateWriter: StateWriter?, _ livenessDump: LivenessDump?,
    _ startedAt: Double, _ clock: Clock
  ) throws {
    self.options = options
    self.stateWriter = stateWriter
    self.livenessDump = livenessDump
    self.startedAt = startedAt
    self.clock = clock
    let config = try getModelConfig(options)
    self.config = config
    let output = createOutputCapture(options.onPrint ?? logStdout)
    self.output = output
    let created = try createCheckEnvironment(config, options, output.print)
    let specification = created.specification
    self.specification = specification
    specification.environment.runtime.pause = options.onPause
    try reportStartup(specification, config, options.onProgress)
    output.captureMessages(specification.environment.runtime, options.settings.errorCodes ?? [])
    let environment = getCoverageEnvironment(
      specification.environment, options.coverage == nil ? nil : 0)
    self.environment = environment
    coverage = environment.coverage
    let runtime = environment.runtime
    self.runtime = runtime
    is174 = runtime.version == .v174
    getTraceSpec = createTraceSpecWriter(
      options.traceSpec, specification.rootName, config, environment)
    let search = try createSearch(
      config, environment, created, options.onProgress, specification.moduleOperators,
      specification.linkTraceOperator)
    self.search = search
    hasPostconditions =
      !config.postconditions.isEmpty || !config.possible.isEmpty
      || (options.moduleOperators ?? []).contains { $0.kind == .postcondition }
      || options.traceSpec?.traceFile != nil
    violatingStates = options.isContinued == true ? WeakSet<ValueArray>() : nil
    fingerprintOrder = try search.getFingerprintOrder()
    isStoredFingerprintReused = !search.isSymmetric && !search.isViewRepeated
    seenStates = createStateTable(fingerprintStates)
    isTraceRebuilt = coverage != nil || search.isTraceRebuildShown
  }

  func run() throws -> CheckResult {
    runtime.getSpecification = { [weak self] in
      guard let self else { return .object(try createRecord([])) }
      return try getSpecificationValue(self.getDescription(), self.config, self.environment)
    }
    // Tool's constructor splits the next-state relation into actions before TLC checks anything.
    nextActions = try getDescription().actions
    let covered = try coverage.map { try addActionCoverage($0, environment, getDescription()) }
    coverageInits = covered?.inits ?? []
    coverageActions = covered?.actions ?? []
    runtime.getSuccessorAction = { [weak self] state, next in
      guard let self else { return nil }
      return try self.findSuccessorAction(state) { successor in
        try (0..<successor.state.length).allSatisfy { position in
          try isSameValue(successor.state[position], next[position])
        }
      }
    }
    try initializeLiveness()
    try initializeTraces()
    installStateRuntime()

    if let liveness {
      try options.onProgress?(.livenessPrepared(branches: liveness.branches))
    }
    if let assumptionViolation = try findViolatedAssumption() {
      return try createResult(.assumptionViolation, assumptionViolation)
    }
    if let typed = try runTypedTierIfEligible(search: self) { return typed }
    if !didEmitInitialStatesStarted {
      try options.onProgress?(.initialStatesStarted)
    }

    isPeriodic = liveness != nil && (options.livenessCheck ?? .default) == .default
    if let initialOutcome = try runInitialStates() { return initialOutcome }

    computedInitialStates = InitialStates(
      generated: runtime.initialStates, distinct: runtime.distinctStates)
    if !didEmitInitialStatesComputed {
      try options.onProgress?(.initialStatesComputed(initialStates: computedInitialStates!))
    }

    guard let next = search.spec.next else {
      if !states.isEmpty {
        throw TlaEvaluationError("No next state actions defined to generate successor states from.")
      }
      return try createSuccess()
    }
    isNamingEdges =
      options.stateGraph != nil
      || (options.dump?.dot == true
        && (options.dump?.actionLabels == true || options.dump?.colorize == true))
    isNextSplit =
      try isNamingEdges || search.isNextReplayed || liveness?.isTakingSteps == true
      || getDescription().isNextOverlapping
    hasPeriodicWork = isPeriodic || config.periodic != nil || options.onProgress != nil
    periodic = createPeriodicWork()

    // TLC's workers race, so tla-swift expands every state on the first worker, and the other workers keep the registers that TLC's main thread sets in every worker.
    let idle = IdleWorker(
      registers: runtime.registers.copy(),
      namedRegisters: runtime.namedRegisters.copy(),
      possibleCounts: runtime.possibleCounts.copy())
    idleWorker = idle
    runtime.idleWorker = idle

    counterTriesRemaining =
      ((environment.runtimeModules.size > 0 && !environment.runtimeModules.has("ESNative"))
        || options.isSwiftModel)
        && !isNextSplit
        && coverage == nil
        && stateWriter == nil
        && liveness == nil
        && !search.isConstrained
        && !search.isSymmetric
        && !search.isViewed
        && !hasPostconditions
        && options.isContinued != true
        && config.properties.isEmpty
        && (options.settings.runtimeInvariants ?? []).isEmpty
        && config.periodic == nil
      ? counterTries : 0

    if let searched = try searchQueue(next) { return searched }

    current.index = -1
    current.candidate = nil
    runtime.setEveryWorkerRegister = setEveryWorkerRegister
    if let livenessResult = try runFinalLiveness() { return livenessResult }
    return try checkFinalPostconditions(outDegrees)
      ?? (continuedStatus.map { try withOutDegrees(createResult($0)) } ?? createSuccess())
  }

  // TLC's periodic work, liveness checks and postconditions run on threads that aren't workers, where TLCGetSet#TLCSet sets every worker's register.
  func setEveryWorkerRegister(_ key: Value, _ value: Value) throws {
    var workers: [any WorkerRegisters] = [runtime]
    if let idleWorker { workers.append(idleWorker) }
    for worker in workers {
      if case .number(let register) = key {
        worker.registers.set(register, value)
      } else if case .string(let name) = key {
        worker.namedRegisters.set(name.text, value)
      }
    }
  }

  func runInitialStates() throws -> CheckResult? {
    guard let initial = search.spec.`init` else { return nil }
    var overflowState: ValueArray?
    var isOutOfMemory = false
    let tooManyInit = EvaluationFailure(
      code: MessageCode.outOfMemoryTooManyInit,
      message: tooManyInitMessage,
      toolMessage: tooManyInitMessage,
      trace: [],
      initialState: nil,
      exitCode: ExitStatus.error,
      callStack: nil)
    do {
      func onInitialState(_ state: ValueArray) throws -> Bool {
        try reportInitialStatesProgress(runtime.initialStates, onInitialProgress)
        if overflowState != nil {
          runtime.generatedStates += 1
          runtime.initialStates += 1
          return false
        }
        do {
          outcome = try visitInitialState(state)
        } catch {
          // TLC's DoInitFunctor prints an OutOfMemoryError and goes on to the next initial state.
          if error is TlaOutOfMemoryError {
            try options.onProgress?(.failure(failure: tooManyInit))
            isOutOfMemory = true
          } else if isStackOverflow(error) {
            overflowState = state
          } else {
            outcome = try reportInitialFailure(error, state)
          }
        }
        return outcome != nil
      }
      if coverage != nil {
        do {
          try replayCoveredInitialStates { state in
            if try onInitialState(state) { throw stopWalk }
          }
        } catch {
          if (error as AnyObject) !== stopWalk { throw error }
        }
      } else {
        try forEachInitialState(
          initial, environment, onInitialState, search.spec.scope, search.spec.initPredicates)
      }
      if let overflowState {
        outcome = try reportInitialFailure(createStackOverflowError(), overflowState)
      }
    } catch {
      if let illegalError = error as? TlaIllegalStateError {
        try reportInitialStatesProgress(runtime.initialStates, onInitialProgress)
        runtime.generatedStates += 1
        runtime.initialStates += 1
        let illegalState = stateFromUnassigned(illegalError.state)
        let state = try getTraceState(illegalState)
        // Deviation from TLC: CounterExample holds a Java null for an unassigned variable and leaks a NullPointerException, where tla-swift binds the model value null.
        let checked = try checkTracePostconditions(
          [TraceStep(action: nil, label: nil, state: try search.toRecord(state))],
          nil, getStepState)
        let postcondition = checked.unwitnessed ?? checked.postcondition
        var illegal = try createFailureResult(
          illegalError, Behavior(trace: [], traceOutput: checked.lines),
          FailureOptions(initialState: illegalState))
        illegal.failure?.statistics = .omitted
        if let postcondition { illegal.failure?.postcondition = postcondition }
        return illegal
      }
      return try reportInitialFailure(error)
    }
    if isOutOfMemory && outcome == nil {
      var failure = tooManyInit
      failure.statistics = .omitted
      return try createResult(.error, nil, failure)
    }
    return outcome
  }

  var onInitialProgress: ((InitialStatesProgress) throws -> Void)? {
    options.onProgress.map { onProgress in { try onProgress(.initialStatesProgress($0)) } }
  }

  func findFirstCounter(_ parent: ValueArray, _ first: Int) throws -> StateCounter? {
    for index in first..<states.count {
      if let counter = try findCounter(parent, states[index], isSwiftModel: options.isSwiftModel) {
        return counter
      }
    }
    return nil
  }

  func runProof(
    _ counter: StateCounter, _ first: Int,
    _ expand:
      @escaping (
        [ValueArray], [Int], Int, (Int32, Int32, Int32) -> Bool, (Successor?) throws -> Void
      ) throws -> Int
  ) throws -> CounterProof {
    let rankedCount = getRankedCount()
    let proved = try output.captureOutput { () throws -> CounterProof in
      defer { truncateStringOrder(rankedCount) }
      return try proveCounter(
        counter,
        CounterSearch(
          roots: states.dropFirst(first).enumerated().map { offset, state in
            (state: state, level: depths[first + offset])
          },
          expand: expand,
          isViolated: { [weak self] state in
            guard let self else { return false }
            return try self.search.findViolatedInvariant(state) != nil
          },
          isDeadlockChecked: config.checkDeadlock,
          isSwiftModel: options.isSwiftModel))
    }
    return proved.lines.isEmpty ? proved.result : .unproved
  }

  func runTrial(_ counter: StateCounter, _ first: Int, _ next: Expression) throws -> CounterProof {
    let tried = OrderedMap<ObjectIdentifier, OrderedMap<String, [Value]>>()
    let calls = nextActions.filter { action in
      let key = ObjectIdentifier(action.expression)
      var isUntried = !tried.has(key)
      let triedValues = tried.get(key) ?? OrderedMap<String, [Value]>()
      tried.set(key, triedValues)
      for (name, value) in action.context {
        var values = triedValues.get(name) ?? []
        if !values.contains(where: { $0 === value }) {
          isUntried = true
          values.append(value)
          triedValues.set(name, values)
        }
      }
      return isUntried
    }
    return try runProof(counter, first) { [weak self] unknownStates, _, position, _, onSuccessor in
      guard let self else { return 0 }
      var count = 0
      for call in calls {
        count += try forEachSuccessor(
          call.expression, unknownStates[position], self.environment,
          { successor in
            try onSuccessor(successor)
            return false
          }, call.scope)
      }
      return count
    }
  }

  func proveEndlessCounter(_ counter: StateCounter, _ first: Int, _ next: Expression) throws
    -> CounterProof
  {
    if case .unproved = try runTrial(counter, first, next) { return .unproved }
    return try runProof(counter, first) { [weak self] unknownStates, _, position, _, onSuccessor in
      guard let self else { return 0 }
      return try forEachSuccessor(
        next, unknownStates[position], self.environment,
        { successor in
          try onSuccessor(successor)
          return false
        }, self.search.spec.scope)
    }
  }

  func replayCounterFault(_ first: Int, _ fault: CounterFault, _ next: Expression) throws
    -> CheckResult
  {
    var index = first + fault.root
    for step in fault.steps {
      let state = states[index]
      var position = 0
      var taken: Successor?
      _ = try forEachSuccessor(
        next, state, environment,
        { successor in
          if position == step { taken = successor }
          let isTarget = position == step
          position += 1
          return isTarget
        }, search.spec.scope)
      guard let taken else { throw TlaCounterProofError() }
      let existing = try lookUpSuccessor(state, taken).existing
      if existing == -1, let stopped = try visitSuccessor(index, taken, SharedList(), nil, nil) {
        return stopped
      }
      index = existing == -1 ? states.count - 1 : existing
    }
    guard let faulted = try expandQueued(index, next) else { throw TlaCounterProofError() }
    return faulted
  }

  func searchQueue(_ next: Expression) throws -> CheckResult? {
    var index = 0
    while index < states.count && !runtime.isStopped {
      let generated = runtime.generatedStates
      outcome = try expandQueued(index, next)
      if let outcome { return outcome }
      outDegrees[getOutDegreeBucket()] += 1
      let isCounterThreshold =
        options.isSwiftModel
        ? runtime.generatedStates >= swiftCountedStates
        : (runtime.generatedStates - generated >= countedSuccessors
          || runtime.generatedStates >= countedStates)
      if counterTriesRemaining > 0 && newStateCount > 0 && isCounterThreshold {
        counterTriesRemaining -= 1
        if let counter = try findFirstCounter(states[index], states.count - newStateCount) {
          counterTriesRemaining = 0
          let isSound =
            !options.isSwiftModel || !counter.path.isEmpty
            || isPlainCounterSound(counter, environment, search.invariants, next)
          if isSound {
            let proof = try proveEndlessCounter(counter, index + 1, next)
            if case .proved(let fault) = proof {
              if let fault { return try replayCounterFault(index + 1, fault, next) }
              try options.onProgress?(
                .endlessCounter(
                  EndlessCounter(
                    name: try getCounterName(
                      states[index], counter,
                      variableNames: options.isSwiftModel ? environment.variables : []),
                    isCountingUp: counter.step > 0))
              )
              return try createResult(.success)
            }
          }
        }
      }
      newStateCount = 0
      if hasPeriodicWork && clock.now() >= periodic.at {
        if let periodicOutcome = try runPeriodicWork() { return periodicOutcome }
      }
      index += 1
    }
    return nil
  }
}
