/// tla-ts src/check.ts

extension StateSearch {
  func printOutput(_ lines: [OutputLine]) throws {
    for line in lines {
      if case .text(let text) = line {
        try output.print(text)
      } else if case .warning(let warning) = line {
        try runtime.warn(warning.code, warning.text)
      }
    }
  }

  func getDescription() throws -> SpecDescription {
    if let description { return description }
    let description = try getSpecDescription(
      config, environment, specification.instanceActions,
      getCheckerConfigStrings(Int64(runtime.seed)))
    self.description = description
    return description
  }

  func getCoverage() throws -> CoverageReport? {
    guard let coverage, coverage.relations.contains(where: { $0.kind == .next }) else { return nil }
    return try getCoverageReport(coverage, environment, search.getTlcOrder())
  }

  func createResult(
    _ status: CheckStatus, _ violation: Violation? = nil, _ failure: EvaluationFailure? = nil
  ) throws -> CheckResult {
    let trace = violation?.trace ?? failure?.trace ?? []
    let traceSpec = try getTraceSpec?(
      (trace.isEmpty ? continuedTrace : trace).map { try formatTraceSpecState(getStepState($0)) },
      status == .propertyViolation ? nil : violation?.loopStart)
    return CheckResult(
      status: status, violation: violation, failure: failure,
      generatedStates: runtime.generatedStates, distinctStates: runtime.distinctStates,
      queuedStates: runtime.queueSize,
      depth: runtime.generatedStates == 0 ? 0 : max(runtime.diameter, 1),
      initialStates: computedInitialStates, outDegrees: nil, fingerprintDistance: nil,
      traceSpec: traceSpec, coverage: try getCoverage())
  }

  func toStatistics(_ result: CheckResult) -> SearchStatistics {
    SearchStatistics(
      generatedStates: result.generatedStates,
      distinctStates: result.distinctStates,
      queuedStates: result.queuedStates,
      depth: result.depth,
      coverage: result.coverage)
  }

  func getOutDegreeBucket() -> Int { min(newStateCount, outDegreeBuckets - 1) }

  func getPartialOutDegrees() -> [Int] {
    let bucket = getOutDegreeBucket()
    return outDegrees.enumerated().map { $0.offset == bucket ? $0.element + 1 : $0.element }
  }

  func getFailureOutDegrees() -> [Int] { is174 ? outDegrees : getPartialOutDegrees() }

  func withOutDegrees(_ result: CheckResult, _ degrees: [Int]? = nil) -> CheckResult {
    var result = result
    result.violationOutDegrees = degrees ?? outDegrees
    return result
  }

  func createSuccess() throws -> CheckResult {
    var result = try createResult(.success)
    result.outDegrees = outDegrees
    if options.isFingerprintDistanceSkipped != true {
      result.fingerprintDistance = try getFingerprintDistance(
        runtime.distinctStates, runtime.generatedStates
      ) { visit in
        var fingerprints = try search.getStoredFingerprints(
          exploredStates.isEmpty ? states : states + exploredStates,
          exploredStates.isEmpty
            ? fingerprintStates.items
            : fingerprintStates.items + exploredFingerprintStates.items
        ).map { Int64(bitPattern: $0) }
        try visit(&fingerprints)
      }
    }
    return result
  }

  func findViolatedAssumption() throws -> Violation? {
    try findAssumptionViolation(specification.assumptions, environment)
  }

  func getStepState(_ step: TraceStep) -> StateRecord { tracedSteps.get(step)?.state ?? step.state }

  // TLC's Worker#doPostCondition and LiveCheck bind CounterExample to the alias of each state, while its initial states and lassos keep the states.
  func getStepAlias(_ step: TraceStep) -> StateRecord { tracedSteps.get(step)?.alias ?? step.state }

  func getStepAction(_ step: TraceStep) throws -> Value {
    if let action = tracedSteps.get(step)?.action { return .object(try toActionValue(action)) }
    return .object(try createActionRecord(step.action))
  }

  func checkTracePostconditions(
    _ trace: [TraceStep], _ loop: CounterExampleLoop?, _ getState: (TraceStep) -> StateRecord,
    _ isConsole: Bool = true
  ) throws -> (unwitnessed: Postcondition?, postcondition: Postcondition?, lines: [OutputLine]) {
    if hasPostconditions {
      let actions = try trace.dropFirst().map(getStepAction)
      runtime.counterExample = .object(
        try createCounterExample(runtime, trace.map(getState), actions, loop, isConsole))
    }
    let unwitnessed = try search.findUnwitnessedPossible()
    let checked =
      unwitnessed != nil
      ? (result: nil as Postcondition?, lines: [] as [OutputLine])
      : try output.captureOutput { try search.findPostconditionViolation(true) }
    return (unwitnessed, checked.result, checked.lines)
  }

  func reportViolation(
    _ status: CheckStatus, _ violation: Violation, _ getState: ((TraceStep) -> StateRecord)? = nil,
    _ getLoopAction: (() throws -> Value)? = nil
  ) throws -> CheckResult {
    let loop: CounterExampleLoop?
    if let start = violation.loopStart, let getLoopAction {
      loop = CounterExampleLoop(start: start, action: try getLoopAction())
    } else {
      loop = nil
    }
    let checked = try checkTracePostconditions(violation.trace, loop, getState ?? getStepAlias)
    var violation = violation
    if !checked.lines.isEmpty { violation.postconditionOutput = checked.lines }
    if let unwitnessed = checked.unwitnessed { violation.unwitnessed = unwitnessed }
    if let postcondition = checked.postcondition { violation.postcondition = postcondition }
    return try createResult(status, violation)
  }

  func reportContinuedViolation(_ status: CheckStatus, _ violation: Violation) throws {
    if continuedStatus == nil { continuedStatus = status }
    continuedTrace = violation.trace
    var violation = violation
    violation.loopStart = nil
    try options.onProgress?(.violation(ViolationProgress(status: status, violation: violation)))
  }

  func checkFailedTrace(
    _ behavior: Behavior, _ counterExample: CounterExampleOptions? = nil
  ) throws -> (behavior: Behavior, postcondition: Postcondition?) {
    guard let counterExample else { return (behavior, nil) }
    let checked = try checkTracePostconditions(
      behavior.trace, nil, getStepAlias, counterExample.isConsole)
    var behavior = behavior
    behavior.traceOutput = (behavior.traceOutput ?? []) + checked.lines
    return (behavior, checked.unwitnessed ?? checked.postcondition)
  }

  func createFailureResult(
    _ failed: any Error, _ behavior: Behavior, _ failureOptions: FailureOptions = FailureOptions(),
    _ postcondition: Postcondition? = nil
  ) throws -> CheckResult {
    // TLC enters an argument's LazyValue where the argument was written, which only the replay mirrors.
    let error: any Error
    if isStackOverflow(failed) {
      error = TlaStackOverflowError()
    } else if let failed = failed as? TlaOutOfMemoryError {
      error = setExitCode(TlaEvaluationError(try failed.message, cause: failed), ExitStatus.error)
    } else if failed is TlaBoundValueError, failureOptions.phase != .liveness,
      let replayError = failureOptions.replayError
    {
      error = replayError
    } else {
      error = failed
    }
    guard let error = error as? TlaEvaluationError else { throw error }
    let message = try getFailureMessage(
      error, failureOptions.phase != nil && failureOptions.phase != .initial)
    let initialState =
      error is TlaModuleError ? nil : try failureOptions.initialState.map(search.toRecord)
    let failure = EvaluationFailure(
      code: message.code, message: message.message, toolMessage: message.toolMessage,
      trace: behavior.trace, traceOutput: behavior.traceOutput,
      initialState: initialState, exitCode: try getFailureExitCode(error, failureOptions, is174),
      callStack: failureOptions.callStack, liveCallStack: failureOptions.liveCallStack,
      fingerprint: failureOptions.fingerprint,
      traceFailure: failureOptions.traceFailure ?? behavior.traceFailure,
      postcondition: postcondition, trailingOutput: behavior.trailingOutput)
    var result = try createResult(.error, nil, failure)
    result.outDegrees = failureOptions.outDegrees
    return result
  }

  // Deviation from TLC: Worker#doPostCondition throws an ArrayIndexOutOfBoundsException at an incomplete successor, where tla-swift checks the postconditions with the successor in CounterExample.
  func reportIncompleteSuccessor(
    _ index: Int, _ error: TlaIncompleteSuccessorError,
    _ liveSuccessors: [LiveSuccessor<ValueArray>]
  ) throws -> CheckResult {
    runtime.generatedStates += 1
    let incompleteState = stateFromUnassigned(error.state)
    let found = try output.captureOutput {
      () throws -> (
        step: (action: SpecAction, successor: State)?, failed: TlaEvaluationError?
      ) in
      do {
        if coverage != nil {
          let step = try findIncompleteStep(coverageActions) {
            try findCoveredIncompleteSuccessor($0, states[index], incompleteState)
          }
          return (step.map { ($0.action.action, $0.successor) }, nil)
        }
        let step = try findIncompleteStep(nextActions) {
          try findIncompleteSuccessor($0.expression, states[index], environment, $0.scope)
        }
        return (step, nil)
      } catch let innerError as TlaEvaluationError {
        return (nil, innerError)
      }
    }
    let action = found.result.step?.action
    let successor = found.result.step?.successor
    let actionName = action?.name ?? error.action
    let message = getIncompleteSuccessorMessage(
      error.variables, actionName, nextActions.count, options.version)
    let live = try output.captureOutput { try addFailedLiveState(index, liveSuccessors) }
    let stateTrace = try traces.getStateTrace(
      index, TraceOptions(incomplete: incompleteState, isPrintedOnly: true))
    var trace = stateTrace.trace
    let traceFailure =
      try stateTrace.traceFailure
      ?? found.result.failed.map { try getTraceFailure($0, found.lines) }
    // Deviation from TLC: printTrace throws an NPE for a successor with a function of Nat.
    if let successor {
      for position in 0..<successor.length {
        if let value = successor.getAssigned(position) { _ = try getValueHash(value) }
      }
    }
    if traceFailure == nil {
      let step = TraceStepFields(
        action: actionName,
        label: try action.map { try getActionLabel($0, ActionLabel(version: options.version)) },
        output: found.lines)
      trace.append(
        try traces.getIncompleteStep(successor ?? incompleteState, trace.count + 1, step, action))
    }
    let checked = try checkFailedTrace(
      withTrailingOutput(Behavior(trace: trace), live.lines), CounterExampleOptions(isConsole: true)
    )
    let callStack: [Expression]?
    switch live.result {
    case .checked(let stack): callStack = stack
    case .overflowed: callStack = nil
    }
    var failure = try createFailureResult(
      error, checked.behavior, FailureOptions(callStack: callStack, traceFailure: traceFailure),
      checked.postcondition)
    failure.failure?.code = MessageCode.incompleteSuccessor
    failure.failure?.message = message
    failure.failure?.toolMessage = message
    failure.failure?.exitCode = ExitStatus.specEvaluationFailure
    let incomplete = withOutDegrees(failure)
    if case .overflowed = live.result { return try reportFailureThenOverflow(incomplete, index) }
    return incomplete
  }

  func checkFinalPostconditions(_ successOutDegrees: [Int]) throws -> CheckResult? {
    let missingPostcondition = specification.moduleOperators.first {
      $0.kind == .postcondition && $0.key == nil
    }
    if let missingPostcondition {
      return try createFailureResult(
        createMissingOperatorError(missingPostcondition), Behavior(trace: []))
    }
    do {
      guard let postcondition = try search.findPostconditionViolation() else { return nil }
      return try createResult(
        .postconditionViolation,
        Violation(
          name: postcondition.name, trace: [], message: postcondition.message,
          counts: postcondition.counts, postcondition: postcondition))
    } catch {
      if !isVirtualMachineError(error) { throw error }
      // TLC's ModelChecker#modelCheck catches no Error around Tool#checkPostCondition, so its finally prints a success's statistics before TLC#process reports the error.
      var failed = try createFailureResult(
        error, Behavior(trace: []),
        FailureOptions(phase: .next, outDegrees: successOutDegrees))
      failed.failure?.statistics = .first
      return failed
    }
  }

  func reportInitialFailure(_ error: any Error, _ state: ValueArray? = nil) throws -> CheckResult {
    func skipReplay() throws -> CheckResult {
      try createFailureResult(
        error, Behavior(trace: []),
        FailureOptions(phase: .initial, initialState: state, isReplaySkipped: true))
    }
    // Deviation from TLC: a TypeScript check doesn't rerun Init to print TLC's nested positions, which point into generated modules, and exits as that rerun would.
    if environment.runtimeModules.size > 0 { return try skipReplay() }
    // TLC's ModelChecker#doInit prints the initial state before it replays Init, which charges a lazy set's coverage again, and a state it can't print ends the run there.
    if let state, !(error is TlaModuleError) {
      do {
        _ = try output.captureOutput {
          for index in 0..<state.length { _ = try formatValue(state[index]) }
        }
      } catch is TlaEvaluationError {
        return try skipReplay()
      }
    }
    let replay = try output.captureOutput { try replayInit() }
    var failureOptions = FailureOptions(phase: .initial, initialState: state)
    if let replayFailure = replay.result {
      failureOptions.callStack = replayFailure.callStack
      failureOptions.fingerprint = replayFailure.fingerprint
      failureOptions.replayError = replayFailure.replayError
    }
    return try createFailureResult(
      error, withTrailingOutput(Behavior(trace: []), replay.lines), failureOptions)
  }

  func getNextFailureTrace(
    _ index: Int, _ counterExample: CounterExampleOptions? = nil
  ) throws -> (behavior: Behavior, postcondition: Postcondition?) {
    try checkFailedTrace(
      traces.getStateTrace(index, TraceOptions(isPrintedOnly: counterExample == nil)),
      counterExample)
  }

  // Deviation from TLC: 1.7.4's Worker reports a StackOverflowError or an OutOfMemoryError as an unexpected exception with a Java stack trace and no behavior, where tla-swift prints TLC's message for it and the behavior.
  func reportVirtualMachineError(
    _ error: any Error, _ index: Int, _ counterExample: CounterExampleOptions? = nil
  ) throws -> CheckResult {
    let checked = try getNextFailureTrace(index, counterExample)
    let replay = is174 ? try output.captureOutput { try replayNext(index) } : nil
    var failureOptions = FailureOptions(phase: .next)
    if let replay {
      if let replayFailure = replay.result {
        failureOptions.callStack = replayFailure.callStack
        failureOptions.fingerprint = replayFailure.fingerprint
        failureOptions.replayError = replayFailure.replayError
      } else {
        failureOptions.outDegrees = getFailureOutDegrees()
      }
    }
    return try createFailureResult(
      isStackOverflow(error) ? createStackOverflowError() : error,
      replay.map { withTrailingOutput(checked.behavior, $0.lines) } ?? checked.behavior,
      failureOptions, checked.postcondition)
  }

  // Deviation from TLC: under -continue it reports a failure twice, or as a deadlock.
  func reportNextStateFailure(
    _ error: any Error, _ index: Int, _ liveSuccessors: [LiveSuccessor<ValueArray>],
    _ generated: Int
  ) throws -> CheckResult {
    // TLC's Worker goes on to find a state without successors deadlocked after it fails, which checks the postconditions.
    let counterExample =
      config.checkDeadlock && runtime.generatedStates == generated
      ? CounterExampleOptions(isConsole: false) : nil
    if isVirtualMachineError(error) {
      return try reportVirtualMachineError(error, index, counterExample)
    }
    let checked = try getNextFailureTrace(index, counterExample)
    let replay = try replayFailedNext(index, liveSuccessors)
    var failureOptions = replay.result
    if failureOptions.phase == nil { failureOptions.phase = .next }
    let failure = try createFailureResult(
      withNextStateExitCode(error),
      withTrailingOutput(checked.behavior, replay.lines),
      failureOptions, checked.postcondition)
    return replay.isOverflowed ? try reportFailureThenOverflow(failure, index) : failure
  }
}
