/// tla-ts src/simulate.ts
import Foundation

enum SimulatedTrace {
  case failure(WorkerError)
  case stopped
}

enum PredecessorComparison {
  case repeated
  case distinct
  case failure(WorkerError)
}

extension Simulation {
  func toRecord(_ state: State) throws -> StateRecord {
    try search.toRecord(state)
  }

  func getTraceStep(_ node: TraceNode, _ successor: TraceNode? = nil) throws -> TraceStep {
    let successor = successor ?? node
    let isInitial = node.level == 1
    let action = is174 && isInitial ? nil : node.action
    let label = try action.map {
      try getActionLabel($0, ActionLabel(version: options.check.version, isInitial: isInitial))
    }
    let state = node.incomplete ?? node.state
    let record: StateRecord
    if let alias = config.alias {
      record = try search.evaluateAlias(alias, state, successor.incomplete ?? successor.state)
    } else {
      record = try toRecord(state)
    }
    return TraceStep(action: action?.name, label: label, state: record)
  }

  func toTraceSteps(_ trace: [TraceNode]) throws -> [TraceStep] {
    try trace.enumerated().map { position, node in
      try getTraceStep(node, position + 1 < trace.count ? trace[position + 1] : nil)
    }
  }

  func getCounterExample(
    _ trace: [TraceNode], _ steps: [TraceStep]? = nil, _ loop: CounterExampleLoop? = nil
  ) throws -> Value {
    let steps = try steps ?? toTraceSteps(trace)
    let states = steps.map(\.state)
    let actions: [Value] = try trace.dropFirst().map { .object(try toActionValue($0.action)) }
    return .object(try createCounterExample(runtime, states, actions, loop))
  }

  // TLC's Simulator binds CounterExample to an initial state that violates an invariant, not to its alias.
  func getInitialCounterExample(_ node: TraceNode) throws -> Value {
    .object(try createCounterExample(runtime, [toRecord(node.state)], [], nil))
  }

  func toWorkerError(_ code: Int, _ text: String, _ node: TraceNode) -> TraceError {
    TraceError(
      code: code, message: text, toolMessage: text, node: node, isException: false,
      isSummarized: true)
  }

  func getSuccessors(
    _ current: TraceNode, _ index: Int
  ) throws -> (successors: [TraceNode], error: WorkerError?) {
    let action = nextActions[index]
    let coveredAction = covered?.actions[index]
    var keptSuccessors: [TraceNode] = []
    generator?.kept = 0
    var failure: WorkerError?
    runtime.deferred = nil
    evaluatedAction = action
    evaluatedNode = current
    func visit(_ successor: Successor) throws -> Bool {
      let node = toNode(successor.state, action, current)
      node.deferred = runtime.deferred
      runtime.deferred = nil
      statistics.generatedStates &+= 1
      do {
        if let violated = try search.findViolatedInvariant(node.state, .state(current.state)) {
          failure = .trace(
            toWorkerError(
              MessageCode.invariantViolatedBehavior,
              "Invariant \(getShownName(violated.name)) is violated.", node))
          return true
        }
        if let property = try search.findViolatedActionProperty(current.state, node.state) {
          failure = .trace(
            toWorkerError(
              MessageCode.actionPropertyViolatedBehavior,
              "Action property \(getShownName(property.name)) is violated.", node))
          return true
        }
      } catch let error as TlaHeadedError {
        let text = try getFailureMessage(error, true)
        var record = toWorkerError(text.code, text.message, node)
        record.toolMessage = text.toolMessage
        failure = .trace(record)
        return true
      }
      if try shouldCheckCandidates && !satisfiesConstraints(node.state, current.state) {
        return false
      }
      if keptSuccessors.count == getSetBound() { throw TlaTooManyStatesError() }
      if let coverage, let coveredAction, !is174 { coverage.secondary[coveredAction.node] &+= 1 }
      keptSuccessors.append(node)
      generator?.kept &+= 1
      return false
    }
    do {
      if let coverage, let coveredAction {
        try walkCoveredSuccessors(
          coverage, coveredAction, current.state, environment,
          { state in
            if try visit(Successor(state: state, action: action.name)) { throw stopWalk }
          },
          nil, generator)
      } else {
        _ = try forEachSuccessor(
          action.expression, current.state, environment, visit, action.scope, generator)
      }
    } catch {
      if let stopped = error as? StopWalkError, stopped === stopWalk {
        return (keptSuccessors, failure)
      }
      guard let error = error as? TlaIncompleteSuccessorError else { throw error }
      let incomplete = stateFromUnassigned(error.state)
      let node = try toNode(getTraceState(incomplete), action, current)
      node.incomplete = incomplete
      let text = getIncompleteSuccessorMessage(
        error.variables, action.name, nextActions.count, options.check.version)
      return (keptSuccessors, .trace(toWorkerError(MessageCode.incompleteSuccessor, text, node)))
    }
    return (keptSuccessors, failure)
  }

  func getCompletedTrace(_ last: TraceNode) throws -> [TraceNode] {
    if is174 { return try getTrace(last.level > traceDepth ? last.predecessor : last) }
    return try getTrace(last, search.getTlcOrder())
  }

  // TLC's StatePrinter fingerprints each state it prints through the VIEW. With an ALIAS, that state is the one RecordValue#toState builds at the initial level.
  func fingerprintPrinted(_ node: TraceNode, _ printed: StateRecord) throws {
    // TLC fingerprints only a state with every variable assigned, and an alias through the variables it binds.
    let fields = simulationRecordMap(printed)
    if node.incomplete != nil || !environment.variables.allSatisfy(fields.has) { return }
    let state =
      config.alias == nil ? node.state : ValueArray(environment.variables.compactMap(fields.get))
    if state !== node.state {
      let original = TraceNode(state, node.action, node.predecessor, 1)
      original.deferred = node.deferred
      original.incomplete = node.incomplete
      walkedNodes.set(ObjectIdentifier(state), original)
    }
    do {
      try search.fingerprintView(state)
    } catch is TlaEvaluationError {
      return
    }
  }

  func printLasso(_ lasso: [TraceNode], _ steps: [TraceStep]) throws -> [TraceStep] {
    try steps.enumerated().map { position, step in
      let node = lasso[position]
      let base =
        try options.isDiffTrace == true && position > 0
        ? getDiffBase(step.state, steps[position - 1].state) : nil
      let printed = capture.captureOutput { () -> String? in
        do {
          let text = try formatState(step.state, base, node.level)
          try fingerprintPrinted(node, step.state)
          // TLC's MCState formats the state itself, also when StatePrinter prints its ALIAS.
          _ = try formatState(toRecord(node.state), nil, node.level)
          return text
        } catch {
          return nil
        }
      }
      guard let result = printed.result else { return step }
      let hasOutput = !printed.lines.isEmpty
      let step = step
      if hasOutput || options.check.coverage != nil { step.text = result }
      if hasOutput { step.aliasOutput = printed.lines }
      return step
    }
  }

  func getTemporalViolation(_ last: TraceNode) throws -> WorkerError? {
    guard let livenessChecks else { return nil }
    // Deviation from TLC: 1.7.4 reads past an empty trace at depth zero, so check the initial state.
    let trace = try walkTrace(is174 && traceDepth == 0 ? [last] : getCompletedTrace(last))
    let found: TraceViolation?
    do {
      found = try livenessChecks.findTraceViolation(
        trace.map(\.state), runtime.getFingerprint,
        search.isViewRepeated ? search.fingerprintView : nil)
    } catch {
      throw setExitCode(error, ExitStatus.error)
    }
    // TLC's workers share LiveCheck1's errorFound, so a worker that finds a violation after another's carries on.
    guard let found, !hasLivenessViolation else { return nil }
    hasLivenessViolation = true
    let back = found.backPosition.flatMap { trace.indices.contains($0) ? trace[$0] : nil }
    let lasso = found.positions.map { trace[$0] }
    let loopStart = back != nil ? found.cyclePosition - 1 : lasso.count - 1
    // Deviation from TLC: LiveCheck1#printErrorTrace can throw a NullPointerException on an ALIAS.
    let steps = try printLasso(lasso, toTraceSteps(lasso))
    // TLC's LiveCheck1#printErrorTrace fingerprints the last state, and the one the cycle goes back to.
    let closing = try capture.captureOutput {
      let position = lasso.count - 1
      if position < found.cyclePosition {
        try search.fingerprintView(lasso[position].state)
      } else {
        try fingerprintPrinted(lasso[position], steps[position].state)
      }
      if back != nil { try search.fingerprintView(lasso[loopStart].state) }
    }
    let loopAction: Value = .object(
      try back.map { try toActionValue($0.action) } ?? createActionRecord(nil))
    var error = toWorkerError(MessageCode.temporalPropertyViolated, "", last)
    error.isException = true
    let violation = try Violation(
      name: found.properties.first ?? "", properties: found.properties, trace: steps,
      traceOutput: closing.lines.isEmpty ? nil : closing.lines, loopStart: loopStart,
      loopLabel: back.map {
        try getActionLabel(
          $0.action, ActionLabel(version: options.check.version, isInitial: $0.level == 1))
      })
    let failures = try found.failures.map {
      let failure = try toException($0, last).trace
      return FailureMessage(
        code: failure.code, message: failure.message, toolMessage: failure.toolMessage)
    }
    let counterExample = try getCounterExample(
      lasso, steps, CounterExampleLoop(start: loopStart, action: loopAction))
    let traceSpec = try prepared.getTraceSpec?(
      lasso.map { try formatTraceSpecState(toRecord($0.state)) }, loopStart)
    return .liveness(
      LivenessError(
        trace: error, violation: violation, failures: failures, counterExample: counterExample,
        traceSpec: traceSpec))
  }

  func simulateTrace() throws -> SimulatedTrace? {
    guard let worker else { return nil }
    let workerRandom = worker.random
    let scheduler = worker.scheduler
    var current = initialStates[Int(floor(workerRandom.nextDouble() * Double(initialStates.count)))]
    currentNode = current
    var isInModel = try !is174 || satisfiesConstraints(current.state)
    var currentActionId = initActions.count - 1
    var depth = 0
    while depth < traceDepth && isInModel {
      if runtime.isStopped { return .stopped }
      stepsUntilClock -= 1
      if try stepsUntilClock == 0 && isStoppedByReport() { return .stopped }
      var actionIndex = try scheduler.getNextActionIndex(current)
      let prime = nextPrime(workerRandom)
      var successors: [TraceNode] = []
      for _ in nextActions {
        let result = try getSuccessors(current, actionIndex)
        evaluatedAction = nil
        // Deviation from TLC: TLCSet("exit") interrupts TLC's SimulationWorker, whose BlockingQueue#put then drops a violation found in the same step.
        if let error = result.error { return .failure(error) }
        successors = result.successors
        if !successors.isEmpty { break }
        try scheduler.markDisabled(actionIndex, current)
        actionIndex = (actionIndex + prime) % nextActions.count
      }
      if successors.isEmpty {
        if config.checkDeadlock {
          return .failure(
            .trace(toWorkerError(MessageCode.deadlockReached, "Deadlock reached.", current)))
        }
        break
      }
      let successor = successors[Int(floor(workerRandom.nextDouble() * Double(successors.count)))]
      evaluatedNode = successor
      if is174 { isInModel = try satisfiesConstraints(successor.state, current.state) }
      // TLC's SimulationWorker runs TLCDefer's callable before the successor becomes the current state, so a failing callable leaves it out of the trace.
      try successor.deferred?(successor.state)
      current = successor
      currentNode = current
      if let flow = actionFlow {
        let nextActionId = initActions.count + actionIndex
        let index = currentActionId * flow.actions.count + nextActionId
        actionFlow?.actionStats[index] += 1
        currentActionId = nextActionId
      }
      depth += 1
    }
    if runtime.isStopped { return .stopped }
    if let violation = try getTemporalViolation(current) { return .failure(violation) }
    let length = min(traceDepth, current.level)
    let delta = length - statistics.levelMean
    statistics.levelMean += delta / max(statistics.traces, 1)
    // Deviation from TLC: it packs m2 into the high 32 bits of one AtomicLong, so its variance wraps once m2 reaches 2^32.
    statistics.levelM2 += Double(delta) * Double(length - statistics.levelMean)
    // Deviation from TLC: it learns after a liveness check or file= drops the stuttering steps, and RLSimulationWorker#postTrace then walks past the initial state into a NullPointerException.
    if options.scheduler == .rl { try scheduler.learnTrace(current) }
    if let behaviorFile = options.behaviorFile {
      let fileName = "\(behaviorFile)_\(worker.id)_\(worker.traceCount)"
      let states = try getCompletedTrace(current).enumerated().map { index, node in
        let label =
          try is174
          ? ""
          : "\\* <\(getActionLabel(node.action, ActionLabel(version: options.check.version)))>\n"
        let text = try formatState(toRecord(node.state), nil, node.level)
        return "\(label)STATE_\(index + 1) == \n\(text)\n\n"
      }
      try writeOutputFile(
        fileName,
        "---------------- MODULE \(fileName) -----------------\n\(states.joined())=================================================\n"
      )
    }
    return nil
  }

  func toException(_ error: any Error, _ node: TraceNode) throws -> WorkerError {
    let failure = try getUncaughtFailure(toEvaluationError(error))
    return .trace(
      TraceError(
        code: failure.code, message: failure.message, toolMessage: failure.toolMessage, node: node,
        isException: true, isSummarized: failure.isSummarized))
  }

  func isUnfingerprintable(_ viewState: ValueArray) throws -> Bool {
    try viewState.some { try getFingerprintError($0) != nil }
  }

  // Deviation from TLC: Simulator#printBehavior compares fingerprints, so a state or VIEW whose value such as Nat can't be fingerprinted crashes TLC under -difftrace.
  func isRepeatedFingerprint(_ current: ValueArray, _ last: ValueArray) throws -> Bool {
    let currentView = try search.getViewState(current)
    let lastView = try search.getViewState(last)
    if try !isUnfingerprintable(currentView) && !isUnfingerprintable(lastView) {
      return try search.getViewFingerprint(currentView) == search.getViewFingerprint(lastView)
    }
    return try currentView.enumerated().allSatisfy { index, value in
      guard index < lastView.length else { return false }
      return try computeOnFailure(valuesEqual, isIdentical, value, lastView[index])
    }
  }

  func compareWithPredecessor(
    _ node: TraceNode, _ predecessor: TraceNode
  ) throws -> (result: PredecessorComparison, lines: [OutputLine]) {
    try capture.captureOutput {
      do {
        // Deviation from TLC: TLCStateMut#fingerPrint throws a NullPointerException on the incomplete state of a successor error.
        return try node.incomplete == nil && isRepeatedFingerprint(node.state, predecessor.state)
          ? .repeated : .distinct
      } catch {
        return .failure(try toException(error, node))
      }
    }
  }

  // TLC's Simulator#printBehavior fingerprints each step's states, which evaluates the VIEW, as it reaches the step under -difftrace.
  func printBehavior(_ trace: [TraceNode]) throws -> (failure: WorkerError?, omitted: Int) {
    if traceDepth == simulationInfiniteDepth, let last = trace.last {
      // TLC prints the error state of an unbounded behavior alone, as TLCState#toString does, without the alias.
      try output(.errorState(state: toRecord(last.incomplete ?? last.state), level: last.level))
      return (nil, 0)
    }
    var steps: [TraceStep] = []
    var levels: [Int] = []
    var printedStates: [String] = []
    var traceSpecStates: [OrderedMap<String, String>] = []
    var compared: [OutputLine] = []
    var printFailure: String?
    var failure: WorkerError?
    for (position, node) in trace.enumerated() {
      let isStopped = printFailure != nil || failure != nil
      if options.isDiffTrace == true && position > 0 {
        let comparison = try compareWithPredecessor(node, trace[position - 1])
        if !isStopped { compared.append(contentsOf: comparison.lines) }
        if case .failure(let error) = comparison.result {
          if failure == nil { failure = error }
          break
        }
        if case .repeated = comparison.result { continue }
      }
      levels.append(node.level)
      if isStopped {
        if prepared.getTraceSpec != nil {
          traceSpecStates.append(try formatTraceSpecState(toRecord(node.state)))
        }
        continue
      }
      let evaluated = try capture.captureOutput {
        try getTraceStep(node, position + 1 < trace.count ? trace[position + 1] : nil)
      }
      let step = evaluated.result
      let printed = try capture.captureOutput {
        do {
          let base =
            try options.isDiffTrace == true
            ? steps.last.map { try getDiffBase(step.state, $0.state) } : nil
          let text = try formatState(step.state, base, node.level)
          try fingerprintPrinted(node, step.state)
          // TLC's MCState formats the state itself, also when StatePrinter prints its ALIAS.
          _ = try formatState(toRecord(node.incomplete ?? node.state), nil, node.level)
          printedStates.append(text)
        } catch {
          if isTraceStateFailure(error) {
            failure = try toException(error, node)
          } else {
            printFailure = try getTracePrintFailure(error)
          }
        }
      }
      let preceding = compared + evaluated.lines + printed.lines
      compared = []
      if !preceding.isEmpty { step.aliasOutput = preceding }
      steps.append(step)
      if prepared.getTraceSpec != nil {
        traceSpecStates.append(try formatTraceSpecState(toRecord(node.state)))
      }
    }
    try output(
      .behavior(
        trace: steps, levels: levels, printedStates: printedStates, printFailure: printFailure,
        trailingOutput: compared))
    if let traceSpec = try prepared.getTraceSpec?(traceSpecStates, nil) {
      try output(.traceSpec(text: traceSpec))
    }
    return (failure, trace.count - levels.count)
  }

  func printError(_ error: WorkerError) throws -> Int? {
    if case .liveness(let error) = error {
      for failure in error.failures {
        try reportMessage(failure.code, failure.message, failure.toolMessage)
      }
      try options.check.onProgress?(
        .violation(ViolationProgress(status: .livenessViolation, violation: error.violation)))
      if error.trace.isSummarized { try printSummary() }
      if let traceSpec = error.traceSpec { try output(.traceSpec(text: traceSpec)) }
      return nil
    }
    let error = error.trace
    try reportMessage(error.code, error.message, error.toolMessage)
    let trace = try walkTrace(getTrace(error.node, search.getTlcOrder()))
    // Deviation from TLC: StatePrinter fingerprints each state it prints, so a state whose VIEW, function or value such as Nat fails to fingerprint crashes TLC without -difftrace too.
    let printed = try printBehavior(trace)
    if let failure = printed.failure?.trace {
      try reportMessage(failure.code, failure.message, failure.toolMessage)
      return getMessageExitStatus(failure.code)
    }
    if printed.omitted > 0 {
      try reportMessage(
        MessageCode.general,
        "difftrace requested: Shortened behavior by omitting finite stuttering (\(printed.omitted) states), which is an artifact of simulation mode.\n",
        nil, .none)
    }
    if error.isSummarized { try printSummary() }
    return nil
  }

  func startTrace(_ started: SimulationWorker) {
    statistics.traces &+= 1
    started.traceId = statistics.traces
  }

  func run() throws -> Int {
    if let coverage { covered = try addActionCoverage(coverage, environment, description) }
    runtime.getSuccessorAction = { [weak self] _, _ in self?.evaluatedAction }
    runtime.getLevel = { [weak self] in self?.getNode($0)?.level ?? 0 }
    runtime.getSimulationValue = { [weak self] in try self?.getSimulationValue($0, $1) }
    runtime.isStarted = true
    runtime.getBehavior = { [weak self] in try self?.getBehavior($0) ?? [$0] }
    do {
      livenessChecks = try withUnexpectedException {
        try createLivenessChecks(search.properties.liveness, search.spec.temporals, environment)
      }
    } catch {
      throw setExitCode(error, ExitStatus.error)
    }
    if let branches = livenessChecks?.solutions.count, branches > 0 {
      try options.check.onProgress?(.livenessPrepared(branches: branches))
    }
    if let status = try reportAssumptionViolation(
      prepared.specification.assumptions, environment,
      {
        try self.reportMessage($0, $1, $2)
      })
    {
      return status
    }
    if let status = try collectInitial() { return status }
    currentNode = initialStates.first
    reportAt = clock() + Double(progressInterval)
    stepsUntilClock = reportClockSteps
    getSimulatorRandom = runtime.getOtherRandom
    if let first = workers.first {
      for worker in workers.dropFirst() {
        worker.registers = first.registers.copy()
        worker.namedRegisters = first.namedRegisters.copy()
        worker.possibleCounts = first.possibleCounts.copy()
      }
      let initialCounts = first.possibleCounts.copy()
      runtime.sumPossibleCounts = { [weak self] in
        let totals = first.possibleCounts.copy()
        for worker in self?.workers.dropFirst() ?? [] {
          for (name, count) in worker.possibleCounts.entries {
            // Deviation from TLC: _Possible#counts adds the Simulator's counts of the initial states once per worker, as each worker starts from a copy.
            totals.set(name, (totals.get(name) ?? 0) + count - (initialCounts.get(name) ?? 0))
          }
        }
        return totals
      }
    }
    let isContinued = options.check.isContinued ?? false
    isOnWorker = true
    var runningWorkers = workers.count
    // TLC's workers race, so tla-swift starts every worker's first behavior and then finishes one behavior per worker in turn, as workers of the same speed would.
    for item in workers { startTrace(item) }
    while let worker {
      runtime.getOtherRandom = worker.getRandom
      useRegisters(worker.id)
      if options.isGenerating { generator = SuccessorGenerator(random: worker.random, kept: 0) }
      let outcome: SimulatedTrace?
      do {
        outcome = try simulateTrace()
      } catch {
        // Deviation from TLC: SimulationWorker catches only Exception, so a StackOverflowError kills its thread and Simulator waits forever for its result.
        guard let currentNode else { throw error }
        outcome = .failure(try toException(error, currentNode))
      }
      if case .stopped? = outcome { break }
      worker.traceCount &+= 1
      let failure: TraceError?
      if case .failure(let error)? = outcome {
        errors.append(error)
        failure = error.trace
      } else {
        failure = nil
      }
      worker.isRunning = failure?.isException != true && BigInteger(worker.traceCount) < traceLimit
      if worker.isRunning { startTrace(worker) } else { runningWorkers -= 1 }
      if runningWorkers == 0 { break }
      let isStopping =
        failure.map {
          $0.isException || !isContinued || simulationFatalCodes.contains($0.code)
        } ?? false
      if isStopping && stoppedStates == nil { stoppedStates = statistics.generatedStates }
      if let stoppedStates, statistics.generatedStates &- stoppedStates >= stopDelayStates { break }
      repeat {
        workerIndex = (workerIndex + 1) % workers.count
      } while !workers[workerIndex].isRunning
    }
    isOnWorker = false
    runtime.getOtherRandom = getSimulatorRandom
    useRegisters(0)
    runtime.setEveryWorkerRegister = { [weak self] in self?.setEveryWorkerRegister($0, $1) }
    if let flushFailureStatus { return flushFailureStatus }
    let printed = errors.firstIndex {
      $0.trace.isException || !isContinued || simulationFatalCodes.contains($0.trace.code)
    }
    let reported = printed.map { Array(errors.prefix($0 + 1)) } ?? errors
    let trailing = errors.dropFirst(printed.map { $0 + 1 } ?? 0).first {
      if case .liveness = $0 { return true }
      return false
    }
    // TLC's LiveCheck1 prints the violation a worker finds after the error the Simulator reported, without the Simulator's summary.
    var printedErrors = reported
    if case .liveness(var trailing)? = trailing {
      trailing.trace.isSummarized = false
      printedErrors.append(.liveness(trailing))
    }
    for error in printedErrors.dropFirst(flushedErrorCount) {
      if let status = try printError(error) { return status }
    }
    let last = reported.last
    let decisive = printed == nil ? reported.first : last
    let errorStatus = decisive.map { getMessageExitStatus($0.trace.code) } ?? ExitStatus.success
    if let last {
      switch last {
      case .liveness(let error):
        runtime.counterExample = error.counterExample
      case .trace(let error):
        runtime.counterExample = try getCounterExample(
          walkTrace(getTrace(error.node, search.getTlcOrder())))
      }
    }
    let postcondition = try reportPostcondition()
    let postconditionStatus =
      postcondition.map { getMessageExitStatus($0.code) } ?? ExitStatus.success
    // Deviation from TLC: under -continue, Simulator#simulate keeps the worker's last result, a success, so TLC exits 0 after a violation and prints the summary again; tla-swift exits with the first violation's status unless a postcondition or _POSSIBLE fails, as check() does.
    let status =
      printed == nil && postcondition != nil
      ? postconditionStatus : max(errorStatus, postconditionStatus)
    if !isReporterDead { try reportProgress() }
    if !is174 && status == ExitStatus.success { try printSummary() }
    // Deviation from TLC: its ProgressReport stops on a FALSE _PERIODIC and dies when _PERIODIC fails to evaluate, yet TLC exits 0; tla-swift exits as model checking does.
    return status == ExitStatus.success ? periodicStatus : status
  }
}

private func simulationRecordMap(_ record: StateRecord) -> OrderedMap<String, Value> {
  OrderedMap(zip(record.names, record.values).map { ($0.0.text, $0.1) })
}

func toEvaluationError(_ error: any Error) throws -> TlaEvaluationError {
  if isStackOverflow(error) { return TlaStackOverflowError() }
  guard let error = error as? TlaEvaluationError else { throw error }
  return error
}
