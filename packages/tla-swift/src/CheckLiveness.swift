/// tla-ts src/check.ts

private func withCheckerExitCode(_ checker: LivenessChecker) -> LivenessChecker {
  checker.hasErrorExitCode = true
  return checker
}

func withLivenessExitCode(_ create: () throws -> LivenessChecker?) throws -> LivenessChecker? {
  try withErrorExitCode(create).map(withCheckerExitCode)
}

extension StateSearch {
  func setTlcFingerprint(_ index: Int, _ fingerprintState: ValueArray) throws {
    tlcFingerprints[index] = Int32(
      truncatingIfNeeded: try search.toTlcFingerprint(fingerprintState))
  }

  func initializeLiveness() throws {
    if !search.properties.liveness.isEmpty {
      try options.onProgress?(
        .livenessInitializing(
          isSymmetric: config.symmetry != nil, isConstrained: search.isConstrained))
    }
    liveness = try createLiveness()
    if liveness?.branches == 0 { throw createTautologyError() }
    runtime.isStarted = true
    isCanonicalizedFirst = search.isSymmetric || liveness != nil
  }

  func createLiveness() throws -> LivenessChecker? {
    let isStepTaken =
      coverage == nil && !search.isSymmetric && !search.isViewed && !search.isNextReplayed
    return try withLivenessExitCode {
      try withUnexpectedException {
        let graph = SearchGraph<ValueArray>(
          getFingerprint: { [weak self] successor in
            (self?.tlcFingerprints[successor.index]).map(Int.init) ?? 0
          },
          getLevel: { [weak self] index in
            guard let self, depths.indices.contains(index) else { return 0 }
            return depths[index]
          },
          isChargedSame: coverage == nil
            ? nil
            : { [weak self] left, right in
              guard let self else { return false }
              return try isEqualState(left, right, search.getTlcOrder())
            },
          fingerprintView: search.isViewRepeated ? search.fingerprintView : nil,
          forEachActionSuccessors: { [weak self] source, visit, replay in
            try self?.forEachLivenessActionSuccessors(source, visit, replay)
          },
          getGraphState: { [weak self, search] index, state, level in
            if let self { return try getStoredGraphState(index, state, level) }
            return try search.getGraphState(state, level)
          })
        return try createLivenessChecker(
          search.properties.liveness, search.spec.temporals, environment, graph,
          livenessDump?.createWriter, isStepTaken ? nextActions : nil)
      }
    }
  }

  func forEachLivenessActionSuccessors(
    _ sourceState: LiveSource<ValueArray>,
    _ onSuccessors: ([LiveSuccessor<ValueArray>]) throws -> Void,
    _ replay: Environment?
  ) throws {
    let state = sourceState.state
    var generated: [State] = []
    var generatedActions: [String?] = []
    func addGenerated(_ successor: State, _ action: String?) {
      generated.append(successor)
      generatedActions.append(action)
    }
    func visitSuccessor(_ successor: Successor) -> Bool {
      addGenerated(successor.state, successor.action)
      return false
    }
    // Deviation from TLC: TableauLiveChecker#addNextState checks the constraints, _Track among them, on the successors it generates again, so _POSSIBLE counts a witness again.
    func isInModel(_ successor: State) throws -> Bool {
      if let replay { return try search.isInReplayedModel(state, successor, replay) }
      return try search.satisfiesConstraints(successor, state)
        && search.satisfiesActionConstraints(state, successor)
    }
    let actionCount = coverage == nil ? nextActions.count : coverageActions.count
    for position in 0..<actionCount {
      generated.removeAll(keepingCapacity: true)
      generatedActions.removeAll(keepingCapacity: true)
      let livenessSource = current.livenessSource
      current.livenessSource = sourceState
      defer { current.livenessSource = livenessSource }
      if let coverage {
        // TLC's coverage counts the successors of each action the graph generates again.
        try walkCoveredSuccessors(
          coverage, coverageActions[position], state, replay ?? environment,
          { addGenerated($0, nil) }, addGenerated)
      } else if let replay {
        let action = nextActions[position]
        try walkSuccessors(
          ReplayAction(expression: action.expression, scope: action.scope),
          -1, state, replay, { addGenerated($0, nil) },
          { partial in
            addGenerated(partial, action.name)
            return true
          })
      } else {
        let action = nextActions[position]
        _ = try forEachSuccessor(
          action.expression, state, environment, visitSuccessor, action.scope,
          nil, nil, addGenerated)
      }
      for (item, successor) in generated.enumerated() {
        if !isComplete(successor) {
          if try isInModel(successor) {
            throw createIncompleteSuccessorError(successor, generatedActions[item], environment)
          }
          continue
        }
        if !search.isFingerprintedFirst { _ = try canonicalizeState(successor) }
        if try !isInModel(successor) { continue }
        let fingerprintState = try search.getFingerprintState(successor)
        if search.isFingerprintedFirst { _ = try canonicalizeState(successor) }
        let hash = try getStateHash(fingerprintState)
        let index = try findStateIndex(seenStates, hash, fingerprintState)
        let liveSuccessor = LiveSuccessor(
          index: index == -1 ? try getPendingIndex(hash, fingerprintState) : index, state: successor
        )
        current.livenessSource = livenessSource
        try onSuccessors([liveSuccessor])
        current.livenessSource = sourceState
      }
    }
  }

  // Deviation from TLC: LiveWorker#printTrace rebuilds the lasso without ids, so Trace in Liveness#findViolatedProperties starts from the thread's current state and fails after stuttering or past depth 2.
  func getViolatedProperties(
    _ checker: LivenessChecker, _ path: [ValueArray], _ cycleStart: Int
  ) throws -> (result: [String], lines: [OutputLine]) {
    let searchLevel = runtime.getLevel
    let searchBehavior = runtime.getBehavior
    runtime.getLevel = { state in (path.firstIndex { $0 === state } ?? -1) + 1 }
    runtime.getBehavior = { state in
      let position = path.firstIndex { $0 === state } ?? -1
      return Array(path.prefix(position + 1))
    }
    defer {
      runtime.getLevel = searchLevel
      runtime.getBehavior = searchBehavior
    }
    return try output.captureOutput {
      try checker.getViolatedProperties(path, cycleStart) { error in
        let failure = try getUncaughtFailure(error)
        self.output.appendCapturedLine(
          .exception(
            FailureMessage(
              code: failure.code, message: failure.message, toolMessage: failure.toolMessage)))
      }
    }
  }

  func createPeriodicWork() -> PeriodicWork {
    PeriodicWork(
      at: clock.now() + periodicStart,
      checkedCounts: liveness?.getStateCounts().map { _ in 1 } ?? [],
      runtimeRatio: 0,
      coverageCount: (options.coverage ?? 0).rounded(.towardZero))
  }

  func getGraphStates(_ checker: any PeriodicGraph) -> Int {
    checker.getStateCounts().reduce(0, +)
  }

  func updateRuntimeRatio(_ periodic: PeriodicWork, _ delta: Double) {
    let totalRuntime = clock.now() - startedAt - progressInterval - delta
    let livenessRuntime = max(totalRuntime * periodic.runtimeRatio, 0)
    periodic.runtimeRatio = (delta + livenessRuntime) / (totalRuntime + progressInterval + delta)
  }

  func findPeriodicViolation(_ periodic: PeriodicWork, _ checker: any PeriodicGraph) throws
    -> Lasso?
  {
    let counts = checker.getStateCounts()
    let isGrown = counts.enumerated().contains { branch, count in
      let previous = periodic.checkedCounts[branch]
      return Double(count - previous) / Double(previous) > livenessGrowth
    }
    if periodic.runtimeRatio > livenessRatio || (!isGrown && config.periodic == nil) {
      updateRuntimeRatio(periodic, 0)
      return nil
    }
    // Here TLC checks below 0.2 and updates above it, so a ratio of exactly 0.2 stays.
    if periodic.runtimeRatio == livenessRatio { return nil }
    let checkedAt = clock.now()
    if isGrown {
      periodic.checkedCounts = counts
      try options.onProgress?(
        .livenessStarted(
          branches: checker.branches, isComplete: false, states: getGraphStates(checker),
          statistics: toStatistics(try createResult(.success))))
      if let lasso = try checker.findViolation() { return lasso }
      try options.onProgress?(.livenessFinished)
    }
    updateRuntimeRatio(periodic, clock.now() - checkedAt)
    return nil
  }

  func findPeriodicResult(_ name: String) throws -> CheckResult? {
    do {
      if try search.findFalsePeriodic() == nil { return nil }
    } catch {
      guard let error = error as? TlaEvaluationError else { throw error }
      return try createFailureResult(
        setExitCode(toUnexpectedError(error), ExitStatus.error), Behavior(trace: []))
    }
    return try createResult(.periodicViolation, Violation(name: name, trace: []))
  }

  func runPeriodicWork() throws -> CheckResult? {
    runtime.setEveryWorkerRegister = setEveryWorkerRegister
    defer { runtime.setEveryWorkerRegister = nil }
    let lasso = isPeriodic ? try liveness.flatMap { try findPeriodicViolation(periodic, $0) } : nil
    if let liveness, let lasso { return try reportLasso(liveness, lasso) }
    if let periodicName = config.periodic, let periodicResult = try findPeriodicResult(periodicName)
    {
      return periodicResult
    }
    try reportProgress(periodic)
    return nil
  }

  func reportProgress(_ periodic: PeriodicWork) throws {
    let isCoverageDue = options.coverage != nil && periodic.coverageCount == 0
    periodic.coverageCount =
      isCoverageDue ? (options.coverage ?? 0).rounded(.towardZero) : periodic.coverageCount - 1
    var statistics = toStatistics(try createResult(.success))
    // TLC reports progress while its worker expands the next state, which has left the queue.
    statistics.queuedStates = max(statistics.queuedStates - 1, 0)
    if !isCoverageDue { statistics.coverage = nil }
    try options.onProgress?(.progress(statistics: statistics))
    periodic.at = clock.now() + progressInterval
  }

  func runFinalLiveness() throws -> CheckResult? {
    let finalLiveness = options.livenessCheck == .off ? nil : liveness
    if let finalLiveness {
      try options.onProgress?(
        .livenessStarted(
          branches: finalLiveness.branches, isComplete: true,
          states: getGraphStates(finalLiveness),
          statistics: toStatistics(try createResult(.success))))
    } else if liveness != nil {
      try options.onProgress?(
        .livenessSkipped(statistics: toStatistics(try createResult(.success))))
    }
    if let finalLiveness, let lasso = try finalLiveness.findViolation() {
      return try reportLasso(finalLiveness, lasso)
    }
    if finalLiveness != nil { try options.onProgress?(.livenessFinished) }
    return nil
  }

  func traceLasso(
    _ checker: LivenessChecker, _ steps: [Successor], _ path: [Int], _ cycleStart: Int,
    _ loopStart: Int? = nil
  ) throws -> (behavior: Behavior, properties: [String]) {
    var properties: [String] = []
    let behavior = try traces.toTrace(
      steps, path,
      TraceOptions(
        loopStart: loopStart, known: 0,
        onAliased: {
          let attributed = try self.getViolatedProperties(
            checker, steps.map(\.state), cycleStart)
          properties = attributed.result
          return attributed.lines
        }))
    return (behavior, properties)
  }

  func addLiveState(
    _ index: Int, _ liveSuccessors: [LiveSuccessor<ValueArray>], _ sourceState: GraphState?,
    _ isExpanded: Bool
  ) throws -> CheckResult? {
    if liveness != nil, let sourceState { try stateWriter?.writeStuttering(sourceState) }
    guard let liveness,
      let accepted = try liveness.addState(index, states[index], liveSuccessors, nil, isExpanded)
    else { return nil }
    return try reportAcceptedPath(accepted, liveness)
  }

  func reportAcceptedPath(_ accepted: [Int], _ liveness: LivenessChecker) throws -> CheckResult {
    // Deviation from TLC: LiveCheck#printErrorTrace sets printedLivenessErrorStack before it rebuilds the behavior, so Worker#doNextCheckLiveness drops a failure to rebuild it and TLC reports no error.
    let steps = try traces.getPathSteps(accepted)
    let traced = try traceLasso(liveness, steps, accepted, steps.count - 1)
    // Deviation from TLC: under -continue, TLC's LiveCheck throws an InvariantViolatedException after it reports the property, which its Worker reports as unexpected.
    return try reportViolation(
      .propertyViolation,
      Violation(
        name: traced.properties.first ?? "", properties: traced.properties,
        trace: traced.behavior.trace, traceOutput: traced.behavior.traceOutput,
        trailingOutput: traced.behavior.trailingOutput,
        traceFailure: traced.behavior.traceFailure))
  }

  func reportLiveFailure(
    _ error: any Error, _ index: Int, _ liveSuccessors: [LiveSuccessor<ValueArray>]
  ) throws -> CheckResult {
    if isVirtualMachineError(error) { return try reportVirtualMachineError(error, index) }
    if is174, let error = error as? TlaEvaluationError {
      return try createFailureResult(
        setExitCode(toUnexpectedError(error), ExitStatus.error), Behavior(trace: []),
        FailureOptions(outDegrees: getFailureOutDegrees()))
    }
    // Deviation from TLC: ModelChecker#doNextFailed prints no message for the FingerprintException that TupleValue#equals throws when Worker#doNextCheckLiveness compares a subscript, where tla-swift reports the comparison's error.
    let liveCallStack = try getLiveCallStack(index, liveSuccessors)
    let behavior = try traces.getStateTrace(index, TraceOptions(isPrintedOnly: true))
    current.isExpanding = true
    let replayed = try output.captureOutput { try replayNext(index) }
    current.isExpanding = false
    let replayFailure = replayed.result
    var failureOptions = FailureOptions(phase: .liveness, liveCallStack: liveCallStack)
    if let replayFailure {
      if let fingerprint = replayFailure.fingerprint {
        failureOptions.fingerprint = fingerprint
      } else {
        failureOptions.callStack = replayFailure.callStack
        failureOptions.replayError = replayFailure.replayError
      }
    } else {
      failureOptions.outDegrees = getFailureOutDegrees()
    }
    return try createFailureResult(
      error, withTrailingOutput(behavior, replayed.lines), failureOptions)
  }

  func addReportedLiveState(
    _ index: Int, _ liveSuccessors: [LiveSuccessor<ValueArray>], _ sourceState: GraphState?,
    _ isExpanded: Bool
  ) throws -> (result: LiveStateReport, lines: [OutputLine]) {
    try output.captureOutput { () throws -> LiveStateReport in
      do {
        return .added(
          additional: try addLiveState(index, liveSuccessors, sourceState, isExpanded)?.violation)
      } catch {
        // Deviation from TLC: under -continue, ModelChecker#modelCheckImpl replays the state for the call stack of the failure, which reports its deadlock again, where tla-swift reports it once.
        if options.isContinued == true {
          return .continued(failure: try reportLiveFailure(error, index, liveSuccessors))
        }
        // TLC's ModelChecker#doNextFailed prints nothing for a StackOverflowError or an OutOfMemoryError once an error state is set.
        if isVirtualMachineError(error) { return .failed(callStack: nil) }
        guard error is TlaEvaluationError else { throw error }
        return .failed(callStack: try getLiveCallStack(index, liveSuccessors))
      }
    }
  }

  func getStutteringWarning() -> EvaluationWarning? {
    let book =
      "(compare Chapter 8, page 87ff of Specifying Systems at https://lamport.azurewebsites.net/tla/book.html)."
    guard let name = config.specification else {
      return EvaluationWarning(
        code: MessageCode.noSpecificationButProperty,
        text:
          "The stuttering counterexample above may be caused by the absence of a behavior specification (SPECIFICATION). Only INIT and NEXT have been provided, so TLC permits infinite stuttering. To rule out such counterexamples, use SPECIFICATION Spec, with Spec asserting a suitable fairness constraint \(book)"
      )
    }
    let definition = getDefinition(getRootKey(name, environment), environment)
    if !search.spec.temporals.isEmpty { return nil }
    guard let definition else { return nil }
    // Liveness#printStutteringCounterExampleWarning locates the root's OpDefNode, which SANY builds on the INSTANCE that substitutes into the definition.
    let definitionRange =
      getInstanceFrame(definition.body)?.location.range ?? definition.location.range
    guard let definitionRange else { return nil }
    return EvaluationWarning(
      code: MessageCode.noFairnessButProperty,
      text:
        "The stuttering counterexample above may be caused by the absence of a fairness constraint in the behavior specification \(name) defined at \(formatRange(definitionRange)). To rule out such counterexamples, conjoin a suitable fairness constraint to \(name) \(book)"
    )
  }

  func toLivenessFailure(_ error: TlaEvaluationError) throws -> TlaEvaluationError {
    setExitCode(try toUnexpectedError(error), ExitStatus.abort)
  }

  func getLassoSteps(_ path: [Int]) throws -> [Successor] {
    do {
      return try traces.getPathSteps(path)
    } catch let error as TlaEvaluationError {
      throw try toLivenessFailure(error)
    }
  }

  // Deviation from TLC: LiveWorker#printTrace rebuilds a lasso's states with no worker id, so Trace in the next-state relation fails past the initial state with an ArrayIndexOutOfBoundsException.
  func reportLasso(_ checker: LivenessChecker, _ lasso: Lasso) throws -> CheckResult {
    let path = lasso.prefix + lasso.cycle
    let loopStart = lasso.prefix.count
    let steps = try getLassoSteps(path)
    let traced = try traceLasso(checker, steps, path, loopStart, loopStart)
    let properties = traced.properties
    let trace = traced.behavior.trace
    let cycleStart = path[loopStart]
    let cycleEnd = path[path.count - 1]
    let lastState = steps[steps.count - 1].state
    let isStuttering = cycleStart == cycleEnd
    func reportUnrecoveredLoop(_ traceOutput: [OutputLine], _ error: TlaEvaluationError) throws
      -> Never
    {
      try options.onProgress?(
        .violation(
          ViolationProgress(
            status: .propertyViolation,
            violation: Violation(
              name: properties.first ?? "", properties: properties, trace: trace,
              traceOutput: traceOutput, loopStart: nil))))
      throw try toLivenessFailure(error)
    }
    func findLoop() throws -> (result: SpecAction?, lines: [OutputLine]) {
      do {
        return try output.captureOutput {
          try traces.findStepAction(
            cycleEnd, lastState, steps.count, fingerprintStates.items[cycleStart],
            StepSearch(isHeld: false)
          ).action
        }
      } catch let error as TlaEvaluationError {
        try reportUnrecoveredLoop([], error)
      }
    }
    let loop =
      isStuttering ? (result: nil as SpecAction?, lines: [] as [OutputLine]) : try findLoop()
    let back =
      isStuttering || loop.result != nil
      ? nil
      : try traces.findSuccessorWithFingerprint(lastState, cycleEnd, steps.count, cycleStart)
    if !isStuttering && loop.result == nil && back == nil {
      try reportUnrecoveredLoop(loop.lines, TlaEvaluationError(nextRecoveryFailure))
    }
    return try reportViolation(
      .livenessViolation,
      Violation(
        name: properties.first ?? "", properties: properties, trace: trace,
        traceOutput: loop.lines, loopStart: loopStart,
        loopLabel: try loop.result.map {
          try getActionLabel($0, ActionLabel(version: options.version))
        },
        warning: isStuttering && lasso.isCycleConstrained ? getStutteringWarning() : nil),
      getStepState,
      {
        if isStuttering { return try self.getStepAction(trace[trace.count - 1]) }
        if let action = loop.result { return .object(try toActionValue(action)) }
        return .object(try createActionRecord(back?.action))
      })
  }
}
