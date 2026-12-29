/// tla-ts src/check.ts

func withErrorExitCode<Result>(_ run: () throws -> Result) throws -> Result {
  do {
    return try run()
  } catch {
    throw setExitCode(error, ExitStatus.error)
  }
}

extension StateSearch {
  func findCoveredIncompleteSuccessor(
    _ action: CoveredAction, _ state: ValueArray, _ incomplete: State
  ) throws -> State? {
    var generated: [State] = []
    let replay = ReplayAction(
      expression: action.action.expression, scope: action.action.scope, node: action.node)
    try walkSuccessors(
      replay, action.node, state, environment,
      { generated.append($0) },
      { partial in
        generated.append(partial.slice())
        return true
      })
    if let coverage { coverage.primary[action.node] += generated.count }
    // TLC's Tool#getState finds the search's incomplete successor with TLCStateMut#equals, which normalizes the sets it compares.
    return try generated.first { try isEqualState(incomplete, $0, search.getTlcOrder()) }
  }

  func findCoveredSuccessor(
    _ activeCoverage: Coverage, _ action: CoveredAction, _ state: ValueArray,
    _ isMatch: (Successor) throws -> Bool
  ) throws -> Successor? {
    var generated: [GeneratedSuccessor] = []
    let replay = ReplayAction(
      expression: action.action.expression, scope: action.action.scope, node: action.node)
    try walkSuccessors(
      replay, action.node, state, environment,
      { generated.append(.successor(Successor(state: $0, action: action.action.name))) },
      { partial in
        generated.append(
          .incomplete(
            createIncompleteSuccessorError(partial.slice(), action.action.name, self.environment)))
        return true
      })
    // TLC's Tool#getNextStates counts an action's successors only once it has generated them all.
    activeCoverage.primary[action.node] += generated.count
    return try findGeneratedMatch(generated, isMatch)
  }

  // TLC generates the successors of each action again, which its coverage counts.
  func findSuccessorAction(
    _ state: ValueArray, _ isMatch: (Successor) throws -> Bool
  ) throws -> SpecAction? {
    if let coverage {
      return try coverageActions.first {
        try findCoveredSuccessor(coverage, $0, state, isMatch) != nil
      }?.action
    }
    return try nextActions.first {
      try findMatchingSuccessor($0.expression, state, environment, isMatch, $0.scope) != nil
    }
  }

  // TLC's Tool#getState rebuilds a trace's states with each action's cost model, which their values keep.
  func findRebuiltSuccessor(
    _ state: ValueArray, _ isMatch: (Successor) throws -> Bool
  ) throws -> Successor? {
    if let coverage {
      return try runUncounted(coverage) {
        for action in coverageActions {
          if let successor = try findCoveredSuccessor(coverage, action, state, isMatch) {
            return successor
          }
        }
        return nil
      }
    }
    for action in nextActions {
      if let successor = try findMatchingSuccessor(
        action.expression, state, environment, isMatch, action.scope
      ) {
        return Successor(
          state: successor.state, action: successor.action ?? action.name,
          fingerprint: successor.fingerprint)
      }
    }
    return nil
  }

  func replayCoveredInitialStates(_ onState: @escaping (ValueArray) throws -> Void) throws {
    try replayInitialStates(
      coverageInits.map {
        ReplayAction(expression: $0.action.expression, scope: $0.action.scope, node: $0.node)
      }, environment, onState,
      { partial in
        throw setExitCode(
          TlaIllegalStateError(partial.items.map { Optional($0) }), ExitStatus.error)
      })
  }

  func createReplayedStates(
    _ tracing: TracingEnvironment
  ) throws -> (ValueArray) throws -> (isUnseen: Bool, fingerprintState: ValueArray) {
    var replayed = unstoredFingerprint.map { [$0] } ?? []
    let viewTracing = createViewTracingEnvironment(tracing)
    let viewOrder = search.isViewed ? [0] : try search.getTlcOrder()
    func getViewTracedState(_ state: ValueArray) throws -> ValueArray {
      try self.search.getViewState(state, viewTracing)
    }
    func getReplayedViewState(_ state: ValueArray) throws -> ValueArray {
      do {
        return try getViewTracedState(state)
      } catch {
        if let fingerprint = viewTracing.callStack?.fingerprint, let callStack = tracing.callStack {
          callStack.expressions.removeAll()
          callStack.isFrozen = true
          callStack.fingerprint = fingerprint
        }
        if viewTracing.callStack?.isFrozen != true, let error = error as? TlaEvaluationError,
          let callStack = tracing.callStack
        {
          throw try traceFingerprintFailure(
            error, { try getViewTracedState($0) }, state, callStack, self.coverage)
        }
        throw error
      }
    }
    return { state in
      let viewState = try getReplayedViewState(state)
      if let callStack = tracing.callStack {
        try fingerprintReplayed(viewState, viewOrder, callStack)
      }
      let fingerprintState = try self.search.toFingerprintState(viewState)
      let hash = try getStateHash(fingerprintState)
      let isSeen =
        try findStateIndex(self.seenStates, hash, fingerprintState) != -1
        || self.isExplored(hash, fingerprintState)
        || replayed.contains { try isSameState($0, fingerprintState) }
      if isSeen { return (false, fingerprintState) }
      replayed.append(fingerprintState)
      self.runtime.distinctStates += 1
      return (true, fingerprintState)
    }
  }

  func replayInit() throws -> ReplayFailure? {
    var replayedCount = 0
    var deferred: [any Error] = []
    var frozenDepth = 0
    return try getReplayFailure(environment) { tracing in
      let addReplayed = try createReplayedStates(tracing)
      // TLC's ModelChecker sets numberOfInitialStates to 0 before it replays the initial predicate.
      runtime.generatedStates = 0
      runtime.initialStates = 0
      let inits: [ReplayAction]
      if coverage != nil {
        inits = coverageInits.map {
          ReplayAction(expression: $0.action.expression, scope: $0.action.scope, node: $0.node)
        }
      } else {
        inits = try getDescription().inits.map {
          ReplayAction(expression: $0.expression, scope: $0.scope)
        }
      }
      try replayInitialStates(inits, tracing) { state in
        try reportInitialStatesProgress(replayedCount) {
          self.output.appendCapturedLine(.initialStatesProgress($0))
        }
        replayedCount += 1
        self.runtime.generatedStates = replayedCount
        self.runtime.initialStates = replayedCount
        self.current.candidate = state
        self.current.candidateLevel = 1
        if !deferred.isEmpty { return }
        do {
          func addFingerprint() throws {
            if try !addReplayed(state).isUnseen { return }
            try self.stateWriter?.writeInitialState(self.search.getGraphState(state, 1))
            self.runtime.queueSize += 1
            try self.liveness?.addInitialState(self.runtime.distinctStates - 1, state, tracing)
          }
          try self.search.checkReplayedInitialState(state, tracing, addFingerprint) { violation in
            let behavior = try self.traces.toTrace(
              [Successor(state: state, action: nil)], [], TraceOptions(aliasEnvironment: tracing))
            guard let traced = behavior.trace.first, let callStack = tracing.callStack else {
              return
            }
            for line in traced.aliasOutput ?? [] { self.output.appendCapturedLine(line) }
            self.output.appendCapturedLine(
              .initialStateViolation(
                InitialStateViolation(
                  status: violation.status, name: violation.name, state: traced.state,
                  text: try formatReplayed(traced.state, callStack))))
            if self.options.isContinued != true || violation.status != .invariantViolation {
              throw stopReplay
            }
          }
        } catch {
          let isFingerprintFailure =
            error is TlaEvaluationError && tracing.callStack?.fingerprint != nil
          if !isFingerprintFailure && !isStackOverflow(error) && !(error is TlaSetBoundError) {
            throw error
          }
          deferred.append(error)
          if let callStack = tracing.callStack, callStack.isFrozen {
            frozenDepth = callStack.expressions.count
          } else {
            frozenDepth = 0
          }
        }
      }
      guard let failure = deferred.first else { return }
      // Deviation from TLC: DoInitFunctor keeps enumerating initial states past a FingerprintException, and CallStack#pop stops popping once frozen, so TLC prints the frames of every later test of a set filter.
      if let callStack = tracing.callStack {
        callStack.expressions = Array(callStack.expressions.prefix(frozenDepth))
      }
      throw failure
    }
  }

  // Deviation from TLC: ModelChecker's main-thread replay throws a NullPointerException in TLCExt#getTrace, so TLC blames a constraint that reads Trace.
  // Deviation from TLC: that replay collects each action's successors in a StateVec that -maxSetSize bounds, so TLC prints the frames where the list overflows under the message of the error it replays.
  // TLC replays an error on its main thread, whose generator for random values goes on from the initial states.
  func replayNext(_ index: Int) throws -> ReplayFailure? {
    try runtime.runWithStartupRandom {
      try getReplayFailure(environment) { tracing in
        let state = states[index]
        let sourceState =
          stateWriter == nil ? nil : try getStoredGraphState(index, state, depths[index])
        let addReplayed = try createReplayedStates(tracing)
        guard let callStack = tracing.callStack else { return }
        let addLiveSuccessor =
          search.properties.liveness.isEmpty
          ? nil : try createReplayedSuccessorSet(callStack, search.getTlcOrder())
        let actions =
          coverage != nil
          ? coverageActions.map {
            (
              name: $0.action.name,
              action: $0.action,
              node: Optional($0.node),
              replay: ReplayAction(
                expression: $0.action.expression, scope: $0.action.scope, node: $0.node)
            )
          }
          : nextActions.map {
            (
              name: $0.name,
              action: $0,
              node: nil as Int?,
              replay: ReplayAction(expression: $0.expression, scope: $0.scope)
            )
          }
        if actions.contains(where: { isLiteralAction($0.replay) }) { return }
        for action in actions {
          func checkSuccessors(_ successors: [ValueArray]) throws {
            for next in successors {
              func addFingerprint() throws -> Bool {
                let replayed = try addReplayed(next)
                if let coverage, let node = action.node, replayed.isUnseen {
                  coverage.secondary[node] += 1
                }
                if let sourceState {
                  try stateWriter?.writeSuccessor(
                    sourceState, search.getGraphState(next, depths[index] + 1),
                    !replayed.isUnseen, isNamingEdges ? try getGraphAction(action.action) : nil)
                }
                try addLiveSuccessor?(
                  next, try search.toTlcFingerprint(replayed.fingerprintState))
                return replayed.isUnseen
              }
              let distinctStates = runtime.distinctStates
              let isGoingOn = try search.checkReplayedSuccessor(
                state, next, tracing, addFingerprint
              ) { violation in
                if self.options.isContinued != true { return false }
                let behavior = try self.getViolationTrace(
                  index, Successor(state: next, action: action.name), true)
                self.output.appendCapturedLine(
                  .violation(
                    ViolationProgress(
                      status: violation.status,
                      violation: Violation(
                        name: violation.name,
                        trace: behavior.trace, traceOutput: behavior.traceOutput,
                        trailingOutput: behavior.trailingOutput,
                        traceFailure: behavior.traceFailure))))
                return true
              }
              if !isGoingOn { throw stopReplay }
              runtime.queueSize += runtime.distinctStates - distinctStates
            }
          }
          var flushed = 0
          let successors = try getReplayedSuccessors(action.replay, state, tracing) { successors in
            let frames = callStack.expressions
            callStack.expressions.removeAll()
            try checkSuccessors(successors)
            callStack.expressions.append(contentsOf: frames)
            flushed = successors.count
          }
          try checkSuccessors(Array(successors.dropFirst(flushed)))
        }
      }
    }
  }

  // Deviation from TLC: Worker#doNextCheckLiveness doesn't catch a FingerprintException from its rerun, so TLC prints the behavior without the failure.
  func getLiveCallStack(_ index: Int, _ liveSuccessors: [LiveSuccessor<ValueArray>]) throws
    -> [Expression]?
  {
    guard let liveness, !is174 else { return nil }
    let replay = try getReplayFailure(environment) { tracing in
      _ = try liveness.addState(index, states[index], liveSuccessors, tracing)
    }
    guard let replay, !replay.callStack.isEmpty, replay.fingerprint == nil else { return nil }
    return replay.callStack
  }

  func addFailedLiveState(_ index: Int, _ liveSuccessors: [LiveSuccessor<ValueArray>]) throws
    -> FailedLiveState
  {
    if liveness != nil, let stateWriter {
      try stateWriter.writeStuttering(getStoredGraphState(index, states[index], depths[index]))
    }
    do {
      _ = try liveness?.addState(index, states[index], liveSuccessors)
      return .checked(callStack: nil)
    } catch {
      // TLC's setErrState refuses a StackOverflowError after the first error, except under -continue.
      if isStackOverflow(error) {
        return options.isContinued == true ? .overflowed : .checked(callStack: nil)
      }
      guard error is TlaEvaluationError else { throw error }
      // TLC fails to fingerprint an incomplete successor with an exception Worker#doNextCheckLiveness doesn't rerun for a call stack.
      if error is TlaIncompleteSuccessorError { return .checked(callStack: nil) }
      return .checked(callStack: try getLiveCallStack(index, liveSuccessors))
    }
  }

  func replayFailedNext(_ index: Int, _ liveSuccessors: [LiveSuccessor<ValueArray>]) throws -> (
    result: FailureOptions, lines: [OutputLine], isOverflowed: Bool
  ) {
    let live = try output.captureOutput { try addFailedLiveState(index, liveSuccessors) }
    switch live.result {
    case .overflowed:
      return (FailureOptions(), live.lines, true)
    case .checked(let callStack):
      if let callStack {
        return (FailureOptions(phase: .behaviorGraph, callStack: callStack), live.lines, false)
      }
    }
    let replay = try output.captureOutput { try replayNext(index) }
    var result = FailureOptions()
    if let replayFailure = replay.result {
      result.callStack = replayFailure.callStack
      result.fingerprint = replayFailure.fingerprint
      result.replayError = replayFailure.replayError
    } else if !is174 {
      result.outDegrees = getFailureOutDegrees()
    }
    return (result, live.lines + replay.lines, false)
  }

  func replayFailedSuccessor(_ index: Int, _ liveSuccessors: [LiveSuccessor<ValueArray>]) throws
    -> (
      result: FailureOptions, lines: [OutputLine], isOverflowed: Bool
    )
  {
    if is174 {
      let replay = try output.captureOutput { try replayNext(index) }
      var result = FailureOptions()
      if let replayFailure = replay.result {
        result.callStack = replayFailure.callStack
        result.fingerprint = replayFailure.fingerprint
        result.replayError = replayFailure.replayError
      }
      return (result, replay.lines, false)
    }
    return try replayFailedNext(index, liveSuccessors)
  }

  func reportFailureThenOverflow(_ first: CheckResult, _ index: Int) throws -> CheckResult {
    if let failure = first.failure { try options.onProgress?(.failure(failure: failure)) }
    return try reportVirtualMachineError(createStackOverflowError(), index)
  }

  // TLC runs the split actions, which bind a literal argument to its value instead of a LazyValue.
  func getSplitFailure(_ error: any Error, _ index: Int) throws -> any Error {
    guard coverage == nil, !isNextSplit, try getDescription().hasLiteralArgument,
      error is TlaEvaluationError
    else {
      return error
    }
    return try output.captureOutput { () -> any Error in
      do {
        for action in nextActions {
          _ = try forEachSuccessor(
            action.expression, states[index], environment, { _ in false }, action.scope)
        }
        return error
      } catch let innerError as TlaEvaluationError {
        return innerError
      } catch {
        return error
      }
    }.result
  }
}
