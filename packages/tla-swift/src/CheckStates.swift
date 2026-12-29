/// tla-ts src/check.ts

extension StateSearch {
  func isExplored(_ hash: Int32, _ fingerprintState: ValueArray) throws -> Bool {
    guard let exploredTable else { return false }
    return try findStateIndex(exploredTable, hash, fingerprintState) != -1
  }

  func getPendingIndex(_ hash: Int32, _ fingerprintState: ValueArray) throws -> Int {
    let pendingStates = self.pendingStates ?? createStateTable(pendingFingerprintStates)
    self.pendingStates = pendingStates
    let found = try findStateIndex(pendingStates, hash, fingerprintState)
    let position = found == -1 ? pendingFingerprintStates.items.count : found
    if found == -1 {
      markSeenState(pendingStates, hash, position)
      pendingFingerprintStates.items.append(fingerprintState)
      try setTlcFingerprint(-2 - position, fingerprintState)
    }
    return -2 - position
  }

  func createStateCanonicalizer() -> (ValueArray) throws -> ValueArray {
    createCanonicalizer(search.isViewed, kept)
  }

  func canonicalizeState(_ state: ValueArray) throws -> ValueArray {
    if coverage != nil { return state }
    let shouldDeferCanonicalize =
      options.maxStoredValues == nil && !search.isViewed && !isCanonicalizedFirst
    if shouldDeferCanonicalize && states.count < 512 { return state }
    let canonicalize: (ValueArray) throws -> ValueArray
    if let canonicalizer {
      canonicalize = canonicalizer
    } else {
      canonicalize = createStateCanonicalizer()
      canonicalizer = canonicalize
      if shouldDeferCanonicalize {
        for earlier in states { _ = try canonicalize(earlier) }
      }
    }
    return try canonicalize(state)
  }

  func checkStored(_ count: Int, _ distinctStates: Int) throws {
    if let limit = options.maxStoredValues, count > limit {
      throw TlaStoreLimitError(limit, distinctStates)
    }
  }

  func rebuildInit<Result>(_ rebuild: () throws -> Result) rethrows -> Result {
    rebuiltInitLevel = 0
    defer { rebuiltInitLevel = -1 }
    return try rebuild()
  }

  func getReplayedInitialStates() throws -> [ValueArray] {
    var initialStates: [ValueArray] = []
    try replayCoveredInitialStates { initialStates.append($0) }
    return initialStates
  }

  func findRebuiltInitialState(
    _ isMatch: (ValueArray) throws -> Bool
  ) throws -> ValueArray? {
    guard let initial = search.spec.`init` else { return nil }
    return try runUncounted(coverage) {
      try rebuildInit {
        let initialStates =
          coverage != nil
          ? try getReplayedInitialStates()
          : try getInitialStates(initial, environment, search.spec.scope)
        rebuiltInitLevel = 1
        return try initialStates.first(where: isMatch)
      }
    }
  }

  func forEachSpecInitialState(_ onState: @escaping (ValueArray) throws -> Void) throws {
    func onRebuiltState(_ state: ValueArray) throws {
      rebuiltInitLevel = 1
      try onState(state)
      rebuiltInitLevel = 0
    }
    try rebuildInit {
      if coverage != nil {
        try replayCoveredInitialStates(onRebuiltState)
        return
      }
      guard let initial = search.spec.`init` else { return }
      try forEachInitialState(
        initial, environment,
        { state in
          try onRebuiltState(state)
          return false
        }, search.spec.scope)
    }
  }

  func countDistinctState() { runtime.distinctStates = states.count + exploredStates.count + 1 }

  func addState(
    _ state: ValueArray, _ fingerprintState: ValueArray, _ parent: Int, _ action: String?,
    _ specAction: SpecAction? = nil
  ) throws {
    let depth = parent == -1 ? 1 : depths[parent] + 1
    kept.count += state.length + 1
    states.append(state)
    fingerprintStates.items.append(
      fingerprintState === state ? state : try canonicalizeState(fingerprintState))
    parents.append(parent)
    actions.append(action)
    stepActions.append(specAction)
    depths.append(depth)
  }

  func initializeTraces() throws {
    traces = try createTraceBuilder(
      TraceContext(
        config: config, options: options, environment: environment, search: search,
        current: current,
        states: { self.states }, fingerprintStates: fingerprintStates,
        parents: { self.parents },
        actions: { self.actions }, stepActions: { self.stepActions },
        nextActions: nextActions,
        tracedSteps: tracedSteps, isTraceRebuilt: isTraceRebuilt,
        // With a VIEW, TLC first evaluates a filter in a state's variables when it prints the state.
        isTraceEffectFree: search.isTraceEffectFree
          && !(search.isViewed && search.isTraceRebuildShown),
        hasExcludedState: { self.hasExcludedState }, hasPostconditions: hasPostconditions,
        output: output, printOutput: printOutput,
        forEachInitialState: forEachSpecInitialState,
        findRebuiltInitialState: findRebuiltInitialState,
        findRebuiltSuccessor: findRebuiltSuccessor,
        findSuccessorAction: findSuccessorAction))
  }

  func getPath(_ index: Int) -> [ValueArray] {
    var path: [ValueArray] = []
    var position = index
    while states.indices.contains(position) {
      path.append(states[position])
      position = parents[position]
    }
    return path.reversed()
  }

  func getTracedParent(_ state: ValueArray, _ index: Int) throws -> Int {
    if index != -1 { return parents[index] }
    if current.index == -1 { return -1 }
    let isWritten: Bool
    if state === current.candidate, let unstoredFingerprint {
      isWritten =
        try findStateIndex(
          seenStates, getStateHash(unstoredFingerprint), unstoredFingerprint) == -1
    } else {
      isWritten = false
    }
    return isWritten ? current.index : parents[current.index]
  }

  func findWrittenIndex(_ state: ValueArray) -> Int {
    if let source = current.livenessSource, states.indices.contains(source.index),
      state === states[source.index]
    {
      return source.index
    }
    if current.index != -1 && state === states[current.index] { return current.index }
    for position in max(states.count - newStateCount, 0)..<states.count {
      if states[position] === state { return position }
    }
    return -1
  }

  func installStateRuntime() {
    // TLC adds a successor's fingerprint to its set before it checks the invariants of the successor.
    runtime.isSeen = { [weak self] state in
      guard let self else { return false }
      let fingerprintState = try search.getFingerprintState(state)
      let hash = try getStateHash(fingerprintState)
      if try findStateIndex(seenStates, hash, fingerprintState) != -1
        || isExplored(hash, fingerprintState)
      {
        return true
      }
      return try unstoredFingerprint.map { try isSameState($0, fingerprintState) } ?? false
    }
    runtime.markExplored = { [weak self] state in
      guard let self else { return }
      let fingerprintState = try search.getFingerprintState(state)
      let exploredTable = self.exploredTable ?? createStateTable(exploredFingerprintStates)
      self.exploredTable = exploredTable
      markSeenState(exploredTable, try getStateHash(fingerprintState), exploredStates.count)
      exploredStates.append(state)
      exploredFingerprintStates.items.append(fingerprintState)
      runtime.distinctStates += 1
    }
    // Deviation from TLC: ConcurrentTLCTrace#getTrace seeds RandomElement from the current state's fingerprint, so a VIEW that reads Trace makes TLC recurse until its stack overflows.
    runtime.getBehavior = { [weak self] state in
      guard let self else { return [state] }
      if rebuiltInitLevel != -1 { return [state] }
      let index: Int
      if state === current.candidate {
        index = -1
      } else if current.isExpanding && state === current.rebuilt?.state {
        index = current.index
      } else {
        index = findWrittenIndex(state)
      }
      if isTraceRebuilt { try traces.rebuildPath(getTracedParent(state, index)) }
      return index == -1 ? getPath(current.index) + [state] : getPath(index)
    }
    runtime.getCurrentState = { [weak self] in
      guard let self else { return nil }
      return current.rebuilt?.state ?? (current.index == -1 ? nil : states[current.index])
    }
    runtime.setLivenessSource = { [weak self] in self?.current.livenessSource = $0 }
    runtime.getLevel = { [weak self] state in
      guard let self else { return 0 }
      let sourceState = current.livenessSource
      if is174 {
        let explored = sourceState?.index ?? (current.isExpanding ? current.index : -1)
        return depths.indices.contains(explored) ? depths[explored] : 0
      }
      if rebuiltInitLevel != -1 { return rebuiltInitLevel }
      if let rebuilt = current.rebuilt {
        return state === rebuilt.state ? rebuilt.level : rebuilt.level + 1
      }
      if let sourceState {
        return state === sourceState.state ? sourceState.level : sourceState.level + 1
      }
      if state === current.candidate { return current.candidateLevel }
      if current.index == -1 { return 0 }
      if state === states[current.index] { return depths[current.index] }
      return current.isExpanding ? depths[current.index] + 1 : 0
    }
  }

  func getGraphAction(_ action: SpecAction) throws -> GraphAction {
    GraphAction(
      name: action.name, signature: try getActionSignature(action),
      label: try getActionLabel(action, ActionLabel(version: options.version)))
  }

  // TLC's DoInitFunctor builds the message of a violation before it prints it, so a state it can't print fails the initial state.
  func traceInitialViolation(_ state: ValueArray) throws -> Behavior {
    let behavior = try traces.toTrace([Successor(state: state, action: nil)], [])
    guard let step = behavior.trace.first else { return behavior }
    let printed = try output.captureOutput {
      () throws -> (text: String?, error: TlaEvaluationError?) in
      do {
        return (try formatInitialState(step.state), nil)
      } catch let error as TlaEvaluationError {
        return (nil, error)
      }
    }
    let aliasOutput = (step.aliasOutput ?? []) + printed.lines
    if let error = printed.result.error {
      try printOutput(aliasOutput)
      throw error
    }
    if coverage != nil || !printed.lines.isEmpty { step.text = printed.result.text }
    if !aliasOutput.isEmpty { step.aliasOutput = aliasOutput }
    return behavior
  }

  func getStoredGraphState(
    _ stateIndex: Int, _ state: ValueArray, _ level: Int, _ fingerprintState: ValueArray? = nil
  ) throws -> GraphState {
    if !isStoredFingerprintReused || stateIndex < 0 {
      return try search.getGraphState(state, level)
    }
    let fingerprint: UInt64
    if let cached = storedTlcFingerprints[stateIndex] {
      fingerprint = cached
    } else {
      fingerprint =
        try fingerprintState.map(search.toTlcFingerprint) ?? runtime.getFingerprint(state)
      storedTlcFingerprints[stateIndex] = fingerprint
    }
    return try search.getGraphState(state, level, fingerprint)
  }

  func visitInitialState(_ state: ValueArray) throws -> CheckResult? {
    runtime.generatedStates += 1
    runtime.initialStates += 1
    current.candidate = state
    current.candidateLevel = 1
    let isInModel = try search.satisfiesConstraints(state)
    // TLC fingerprints only a state in the model, which sorts its records in place.
    if isInModel && isCanonicalizedFirst && !search.isFingerprintedFirst {
      _ = try canonicalizeState(state)
    }
    let fingerprintState = isInModel ? try search.getFingerprintState(state) : state
    if isInModel && search.isFingerprintedFirst { _ = try canonicalizeState(state) }
    let hash = isInModel ? try getModelStateHash(fingerprintState, fingerprintOrder) : 0
    if isInModel {
      // Deviation from TLC: ModelChecker's DoInitFunctor sets every worker's _Possible counts, so with -workers N _Possible#counts counts an initial state's witness N times.
      try search.trackStatePossible(state)
      if hash == -1 { try fingerprintModelState(fingerprintState, fingerprintOrder) }
    }
    if try isInModel && findStateIndex(seenStates, hash, fingerprintState) != -1 { return nil }
    unstoredFingerprint = isInModel ? fingerprintState : nil
    if isInModel {
      countDistinctState()
      try stateWriter?.writeInitialState(
        getStoredGraphState(states.count, state, 1, fingerprintState))
      runtime.diameter = max(runtime.diameter, 1)
      runtime.queueSize += 1
      if let liveness {
        try setTlcFingerprint(states.count, fingerprintState)
        try liveness.addInitialState(states.count, state)
      }
    }
    if let violatingStates {
      try search.forEachViolatedInvariant(state) { invariant in
        violatingStates.add(state)
        let behavior = try self.traceInitialViolation(state)
        try self.reportContinuedViolation(
          .invariantViolation,
          Violation(
            name: invariant.name, trace: behavior.trace, traceOutput: behavior.traceOutput,
            trailingOutput: behavior.trailingOutput, traceFailure: behavior.traceFailure))
      }
    }
    let violated = violatingStates == nil ? try search.findViolatedInvariant(state) : nil
    if let violated {
      let behavior = try traceInitialViolation(state)
      return try reportViolation(
        .invariantViolation,
        Violation(
          name: violated.name, trace: behavior.trace, traceOutput: behavior.traceOutput,
          trailingOutput: behavior.trailingOutput, traceFailure: behavior.traceFailure),
        getStepState)
    }
    if let failedPredicate = try search.findFailedInitialPredicate(state) {
      let behavior = try traceInitialViolation(state)
      return try reportViolation(
        .livenessViolation,
        Violation(
          name: failedPredicate.name, trace: behavior.trace, traceOutput: behavior.traceOutput,
          trailingOutput: behavior.trailingOutput, traceFailure: behavior.traceFailure),
        getStepState)
    }
    if !isInModel {
      hasExcludedState = true
      return nil
    }
    if !isCanonicalizedFirst { _ = try canonicalizeState(state) }
    markSeenState(seenStates, hash, states.count)
    try addState(state, fingerprintState, -1, nil)
    return nil
  }

  func lookUpSuccessor(
    _ state: ValueArray, _ successor: Successor
  ) throws -> (
    fingerprintState: ValueArray, hash: Int32, isInModel: Bool, existing: Int, isSeen: Bool
  ) {
    let isStateInModel = try search.satisfiesConstraints(successor.state, state)
    if isStateInModel { try search.trackStatePossible(successor.state) }
    let isInModel = try isStateInModel && search.satisfiesActionConstraints(state, successor.state)
    if isInModel && isCanonicalizedFirst && !search.isFingerprintedFirst {
      _ = try canonicalizeState(successor.state)
    }
    let fingerprintState =
      isInModel ? try search.getFingerprintState(successor.state) : successor.state
    if isInModel && search.isFingerprintedFirst { _ = try canonicalizeState(successor.state) }
    let hash = isInModel ? try getModelStateHash(fingerprintState, fingerprintOrder) : 0
    if isInModel {
      try search.trackActionPossible(state, successor.state)
      if hash == -1 { try fingerprintModelState(fingerprintState, fingerprintOrder) }
    }
    let existing = isInModel ? try findStateIndex(seenStates, hash, fingerprintState) : -1
    let isSeen = try existing != -1 || (isInModel && isExplored(hash, fingerprintState))
    return (fingerprintState, hash, isInModel, existing, isSeen)
  }

  // Deviation from TLC: under -continue, TLC reports failing to rebuild the violating step as a failure of the invariant.
  func getViolationTrace(
    _ index: Int, _ successor: Successor, _ isSuccessorWritten: Bool,
    _ specAction: SpecAction? = nil
  ) throws -> Behavior {
    try options.isContinued == true
      ? traces.getTrace(index, successor, TraceOptions(isPrintedOnly: true, isCurrentKept: true))
      : traces.getTrace(
        index, successor,
        TraceOptions(
          isRebuildFailureKept: true, isSuccessorWritten: isSuccessorWritten, specAction: specAction
        ))
  }

  func visitSuccessor(
    _ index: Int, _ successor: Successor, _ liveSuccessors: SharedList<LiveSuccessor<ValueArray>>,
    _ sourceState: GraphState?, _ action: SpecAction?
  ) throws -> CheckResult? {
    let state = states[index]
    runtime.generatedStates += 1
    current.candidate = successor.state
    current.candidateLevel = depths[index] + 1
    if let action, let liveness, liveness.isTakingSteps {
      try liveness.takeStep(state, successor.state, action)
    }
    let found = try lookUpSuccessor(state, successor)
    if !found.isInModel { hasExcludedState = true }
    let isNew = found.isInModel && !found.isSeen
    if isNew { countDistinctState() }
    if let sourceState, found.isInModel {
      let nextGraphState: GraphState
      if found.existing != -1 {
        nextGraphState = try getStoredGraphState(found.existing, successor.state, depths[index] + 1)
      } else if !found.isSeen {
        nextGraphState = try getStoredGraphState(
          states.count, successor.state, depths[index] + 1, found.fingerprintState)
      } else {
        nextGraphState = try search.getGraphState(successor.state, depths[index] + 1)
      }
      try stateWriter?.writeSuccessor(
        sourceState, nextGraphState, found.isSeen, action.map(getGraphAction))
    }
    if let sourceState, !found.isInModel, options.dump?.constrained == true {
      let excluded = try search.getGraphState(successor.state, depths[index] + 1)
      for constraint in try search.getExcludingConstraints(state, successor.state) {
        try stateWriter?.writeConstrained(
          sourceState, excluded, action.map(getGraphAction), constraint)
      }
    }
    if found.existing != -1, liveness != nil {
      let stored = states[found.existing]
      // TLC's Worker hands the liveness checker the step it generated back to the expanded state, so Trace and TLCGet("level") read it as one step further.
      let isStored =
        found.existing != index
        && stored.length == successor.state.length
        && (0..<stored.length).allSatisfy { position in
          stored[position] === successor.state[position]
        }
      liveSuccessors.items.append(
        LiveSuccessor(
          index: found.existing, state: isStored ? stored : successor.state, action: action))
    }
    if found.isSeen && found.existing == -1 && liveness != nil {
      liveSuccessors.items.append(
        LiveSuccessor(
          index: try getPendingIndex(found.hash, found.fingerprintState), state: successor.state,
          action: action))
    }
    if isNew && liveness != nil {
      try setTlcFingerprint(states.count, found.fingerprintState)
      liveSuccessors.items.append(
        LiveSuccessor(index: states.count, state: successor.state, action: action))
    }
    // TLC's Worker#isSeenState compares each successor with those before it as Next yields it, which can convert a lazy set they share.
    if (coverage != nil || search.isViewRepeated) && found.isInModel {
      try liveness?.storeSuccessors(index, state, liveSuccessors.items)
    }
    unstoredFingerprint = isNew ? found.fingerprintState : nil
    if isNew {
      runtime.diameter = max(runtime.diameter, depths[index] + 1)
      newStateCount += 1
      if let coverage { coverage.secondary[coveredNode] += 1 }
    }
    if !found.isSeen {
      do {
        let violated = try search.findViolatedInvariant(
          successor.state, violatingStates?.has(state) == true ? .unchecked : .state(state))
        if let violated {
          violatingStates?.add(successor.state)
          let behavior = try getViolationTrace(index, successor, isNew, action)
          let violation = Violation(
            name: violated.name, trace: behavior.trace, traceOutput: behavior.traceOutput,
            trailingOutput: behavior.trailingOutput, traceFailure: behavior.traceFailure)
          if violatingStates == nil {
            return try withOutDegrees(reportViolation(.invariantViolation, violation))
          }
          try reportContinuedViolation(.invariantViolation, violation)
        }
      } catch {
        if isVirtualMachineError(error) { throw error }
        let behavior = try traces.getTrace(
          index, successor, TraceOptions(isPrintedOnly: true, isRebuildFailureKept: true))
        let replay = try replayFailedSuccessor(index, liveSuccessors.items)
        var failureOptions = replay.result
        if failureOptions.callStack == nil && failureOptions.fingerprint == nil
          && failureOptions.outDegrees == nil
        {
          failureOptions.outDegrees = getFailureOutDegrees()
        }
        let failure = try createFailureResult(
          error, withTrailingOutput(behavior, replay.lines), failureOptions)
        return replay.isOverflowed ? try reportFailureThenOverflow(failure, index) : failure
      }
    }
    let violatedProperty = try search.findViolatedActionProperty(state, successor.state)
    let propertyViolation: Violation?
    if let violatedProperty {
      let behavior = try getViolationTrace(index, successor, isNew, action)
      propertyViolation = Violation(
        name: violatedProperty.name, trace: behavior.trace, traceOutput: behavior.traceOutput,
        trailingOutput: behavior.trailingOutput, traceFailure: behavior.traceFailure)
    } else {
      propertyViolation = nil
    }
    if let propertyViolation, options.isContinued != true {
      return try withOutDegrees(reportViolation(.livenessViolation, propertyViolation))
    }
    if let propertyViolation { try reportContinuedViolation(.livenessViolation, propertyViolation) }
    if !isNew { return nil }
    // TLC counts only successors, so the registers hold none of an initial state's values.
    if let coverage {
      try countCoverageVariables(coverage, successor.state, parents[index] == -1 ? nil : state)
    }
    if !isCanonicalizedFirst { _ = try canonicalizeState(successor.state) }
    markSeenState(seenStates, found.hash, states.count)
    if let pendingStates {
      let pending = try findStateIndex(pendingStates, found.hash, found.fingerprintState)
      if pending != -1 { try liveness?.storeState(-2 - pending, states.count) }
    }
    try addState(successor.state, found.fingerprintState, index, successor.action, action)
    current.candidate = nil
    runtime.queueSize += 1
    return nil
  }

  func addGenerated(_ count: Int) { runtime.generatedStates += count }

  func forEachActionSuccessor(
    _ next: Expression, _ state: ValueArray,
    _ onUnsatisfied: ((ValueArray, Expression, SpecAction?) throws -> Void)?,
    _ onSuccessor: @escaping (Successor, SpecAction?) throws -> Bool
  ) throws -> Int {
    if let coverage {
      var successorCount = 0
      do {
        for action in coverageActions {
          coveredNode = action.node
          try walkCoveredSuccessors(coverage, action, state, environment) { successor in
            successorCount += 1
            if try onSuccessor(
              Successor(state: successor, action: action.action.name), action.action)
            {
              throw stopWalk
            }
          }
        }
      } catch {
        if (error as AnyObject) !== stopWalk { throw error }
      }
      return successorCount
    }
    if !isNextSplit {
      return try forEachSuccessor(
        next, state, environment, { successor in try onSuccessor(successor, nil) },
        search.spec.scope, nil,
        onUnsatisfied.map { callback in
          { successor, conjunct in try callback(successor, conjunct, nil) }
        },
        nil, nil, addGenerated)
    }
    var isStopped = false
    var count = 0
    for action in nextActions {
      if isStopped { break }
      count += try forEachSuccessor(
        action.expression, state, environment,
        { successor in
          let named = Successor(
            state: successor.state, action: successor.action ?? action.name,
            fingerprint: successor.fingerprint)
          isStopped = try onSuccessor(named, action)
          return isStopped
        },
        action.scope, nil,
        onUnsatisfied.map { callback in
          { successor, conjunct in try callback(successor, conjunct, action) }
        },
        nil, getStepName(action), addGenerated)
    }
    return count
  }

  func expandState(
    _ index: Int, _ next: Expression, _ liveSuccessors: SharedList<LiveSuccessor<ValueArray>>
  ) throws -> CheckResult? {
    // Deviation from TLC: DiskStateQueue reads the states it spills to disk back without their values' cost models, so TLC charges nothing to those values.
    let state = states[index]
    let sourceState = stateWriter == nil ? nil : try search.getGraphState(state, depths[index])
    let writeUnsatisfied: ((ValueArray, Expression, SpecAction?) throws -> Void)? =
      sourceState != nil && options.dump?.constrained == true
      ? { [weak self] successor, conjunct, action in
        guard let self, let sourceState else { return }
        try self.stateWriter?.writeConstrained(
          sourceState, self.search.getGraphState(successor, self.depths[index] + 1),
          try action.map(self.getGraphAction), describeRange(conjunct))
      }
      : nil
    let successorCount = try forEachActionSuccessor(next, state, writeUnsatisfied) {
      [self] successor, action in
      do {
        outcome = try visitSuccessor(index, successor, liveSuccessors, sourceState, action)
      } catch {
        if isVirtualMachineError(error) {
          outcome = try reportVirtualMachineError(error, index)
          return true
        }
        if is174, let error = error as? TlaEvaluationError, !(error is TlaHeadedError) {
          let replay = try output.captureOutput { try replayNext(index) }
          var failureOptions = FailureOptions(phase: .next)
          if let replayFailure = replay.result {
            failureOptions.callStack = replayFailure.callStack
            failureOptions.fingerprint = replayFailure.fingerprint
            failureOptions.replayError = replayFailure.replayError
          }
          outcome = try createFailureResult(
            TlaEvaluationError(
              "\(try getWrappedException(error))\(try error.message)", cause: error),
            withTrailingOutput(Behavior(trace: []), replay.lines), failureOptions)
          return true
        }
        let behavior = try traces.getTrace(
          index, successor, TraceOptions(isPrintedOnly: true, isRebuildFailureKept: true))
        let replay = try replayFailedSuccessor(index, liveSuccessors.items)
        var failureOptions = replay.result
        if failureOptions.phase == nil { failureOptions.phase = .next }
        let failure = try createFailureResult(
          error, withTrailingOutput(behavior, replay.lines), failureOptions)
        outcome = replay.isOverflowed ? try reportFailureThenOverflow(failure, index) : failure
      }
      return outcome != nil
    }
    current.isExpanding = false
    if let result = outcome, result.violation != nil, !is174 {
      let live = try addReportedLiveState(index, liveSuccessors.items, sourceState, false)
      var updated = result
      updated.violation = result.violation.map { withTrailingOutput($0, live.lines) }
      // TLC adds the state to the behavior graph before it reports the coverage.
      updated.coverage = try getCoverage()
      switch live.result {
      case .added(let additional):
        if let additional { updated.additionalViolation = additional }
      case .failed(let callStack):
        if let callStack { updated.liveCallStack = callStack }
      case .continued:
        break
      }
      return updated
    }
    if let result = outcome { return result }
    if successorCount == 0 && config.checkDeadlock {
      let stateTrace = try traces.getStateTrace(index)
      let deadlock = try reportViolation(
        .deadlock,
        Violation(
          name: "deadlock", trace: stateTrace.trace, traceOutput: stateTrace.traceOutput,
          trailingOutput: stateTrace.trailingOutput, traceFailure: stateTrace.traceFailure))
      let live = try addReportedLiveState(index, liveSuccessors.items, sourceState, true)
      let violation = deadlock.violation.map { withTrailingOutput($0, live.lines) }
      switch live.result {
      case .continued(let failure):
        if let violation { try reportContinuedViolation(.deadlock, violation) }
        return failure
      case .failed(let callStack):
        var counted = withOutDegrees(
          CheckResult(
            status: deadlock.status, violation: violation, failure: deadlock.failure,
            generatedStates: deadlock.generatedStates, distinctStates: deadlock.distinctStates,
            queuedStates: deadlock.queuedStates, depth: deadlock.depth,
            initialStates: deadlock.initialStates, outDegrees: deadlock.outDegrees,
            fingerprintDistance: deadlock.fingerprintDistance, traceSpec: deadlock.traceSpec,
            coverage: try getCoverage()),
          getFailureOutDegrees())
        if let callStack { counted.liveCallStack = callStack }
        return counted
      case .added(let additional):
        var counted = withOutDegrees(
          CheckResult(
            status: deadlock.status, violation: violation, failure: deadlock.failure,
            generatedStates: deadlock.generatedStates, distinctStates: deadlock.distinctStates,
            queuedStates: deadlock.queuedStates, depth: deadlock.depth,
            initialStates: deadlock.initialStates, outDegrees: deadlock.outDegrees,
            fingerprintDistance: deadlock.fingerprintDistance, traceSpec: deadlock.traceSpec,
            coverage: try getCoverage()),
          getPartialOutDegrees())
        if let additional { counted.additionalViolation = additional }
        return counted
      }
    }
    do {
      return try addLiveState(index, liveSuccessors.items, sourceState, true)
    } catch {
      return try reportLiveFailure(error, index, liveSuccessors.items)
    }
  }

  func expandQueued(_ index: Int, _ next: Expression) throws -> CheckResult? {
    try checkStored(kept.count, states.count)
    current.index = index
    current.candidate = nil
    runtime.queueSize = states.count - index - 1
    current.isExpanding = true
    let liveSuccessors = SharedList<LiveSuccessor<ValueArray>>()
    let generated = runtime.generatedStates
    do {
      return try expandState(index, next, liveSuccessors)
    } catch {
      let failure = try getSplitFailure(error, index)
      if let incomplete = failure as? TlaIncompleteSuccessorError {
        return try reportIncompleteSuccessor(index, incomplete, liveSuccessors.items)
      }
      return try reportNextStateFailure(failure, index, liveSuccessors.items, generated)
    }
  }
}

func stateFromUnassigned(_ values: [Value?]) -> State {
  let state = ValueArray.unassignedState(values.count)
  for (index, value) in values.enumerated() { state.setAssigned(index, value) }
  return state
}
