import Foundation

/// Where the typed search stops: before it expanded this state.
struct TypedPosition {
  let index: Int
  let stateCount: Int
  let generatedStates: Int
  let depth: Int
  let hasExcludedState: Bool
  let outDegrees: [Int]
  let initialStates: InitialStates
}

extension StateSearch {
  /// Lets the interpreter expand the state where the typed search stopped, which reports a violation or an error as if it had searched from the start. Nil when it has to go on from there.
  func takeOver(
    _ store: TypedStateStore, _ program: TypedProgram, _ seqPool: TypedSeqPool?,
    _ position: TypedPosition, seen: Set<Int>, isLast: Bool
  ) throws -> CheckResult? {
    guard let next = search.spec.next else { return nil }
    var path: Set<Int> = []
    var ancestor = position.index
    while ancestor >= 0 {
      path.insert(ancestor)
      ancestor = Int(store.parentsPtr[ancestor])
    }
    try seedStates(store, program, seqPool, position) { path.contains($0) || seen.contains($0) }
    try restoreActions(path.sorted(), next)
    try prepareQueue()
    outcome = try expandQueued(position.index, next)
    if outcome != nil || isLast { return outcome }
    try seedStates(store, program, seqPool, position) { _ in true }
    firstQueued = position.index
    return nil
  }

  /// False also when the evaluation fails, which the interpreter reports when it expands the state.
  func isFalse(_ expression: Expression, _ state: ValueArray) -> Bool {
    let warn = runtime.warn
    defer { runtime.warn = warn }
    var warnings: [EvaluationWarning] = []
    runtime.warn = { code, text in warnings.append(EvaluationWarning(code: code, text: text)) }
    do {
      let context = Context(environment: environment, scope: nil, state: state, next: nil)
      guard case .boolean(false) = try evaluate(expression, context) else { return false }
      for warning in warnings { try warn(warning.code, warning.text) }
      return true
    } catch {
      return false
    }
  }

  /// Reports the behavior that the typed search found to violate a property.
  func reportTypedLasso(
    _ store: TypedStateStore, _ program: TypedProgram, _ position: TypedPosition,
    _ path: [Int], _ report: () throws -> CheckResult
  ) throws -> CheckResult? {
    guard let next = search.spec.next else { return nil }
    var needed = Set(path)
    for index in path {
      var ancestor = Int(store.parentsPtr[index])
      while ancestor >= 0, needed.insert(ancestor).inserted {
        ancestor = Int(store.parentsPtr[ancestor])
      }
    }
    try seedStates(store, program, nil, position) { needed.contains($0) }
    try restoreActions(needed.sorted(), next)
    try prepareQueue()
    return try report()
  }

  /// Leaves nothing of a typed search but its reports, so that the interpreter searches from the start.
  func restart() throws {
    forgetStates()
    firstQueued = nil
    actions = []
    stepActions = []
    computedInitialStates = nil
    hasExcludedState = false
    outDegrees = [Int](repeating: 0, count: outDegreeBuckets)
    runtime.initialStates = 0
    runtime.generatedStates = 0
    runtime.distinctStates = 0
    runtime.queueSize = 0
    runtime.diameter = 1
    runtime.counterExample = nil
    if liveness != nil { liveness = try createLiveness() }
    try initializeTraces()
  }

  private func forgetStates() {
    states = []
    parents = []
    depths = []
    fingerprintStates.items = []
    seenStates = createStateTable(fingerprintStates)
    pendingFingerprintStates.items = []
    pendingStates = nil
    tlcFingerprints = [:]
    storedTlcFingerprints = [:]
    unstoredFingerprint = nil
    canonicalizer = nil
    kept.count = 0
    newStateCount = 0
    outcome = nil
    current.index = -1
    current.isExpanding = false
    current.candidate = nil
    current.candidateLevel = 0
    current.livenessSource = nil
    current.rebuilt = nil
  }

  /// A state that `isNeeded` leaves out keeps its place without its values.
  private func seedStates(
    _ store: TypedStateStore, _ program: TypedProgram, _ seqPool: TypedSeqPool?,
    _ position: TypedPosition, _ isNeeded: (Int) -> Bool
  ) throws {
    let missing = ValueArray()
    let stride = store.stride
    forgetStates()
    for index in 0..<position.stateCount {
      parents.append(Int(store.parentsPtr[index]))
      depths.append(Int(store.depthsPtr[index]))
      guard isNeeded(index) else {
        states.append(missing)
        fingerprintStates.items.append(missing)
        continue
      }
      let state = program.layout.decodeState(store.dataPtr + index * stride, seqPool: seqPool)
      let key =
        store.isKeyed
        ? program.layout.decodeState(store.keys + index * stride, seqPool: seqPool) : state
      states.append(state)
      fingerprintStates.items.append(key)
      markSeenState(seenStates, try getModelStateHash(key, fingerprintOrder), index)
    }
    actions = [String?](repeating: nil, count: position.stateCount)
    stepActions = [SpecAction?](repeating: nil, count: position.stateCount)
    computedInitialStates = position.initialStates
    hasExcludedState = position.hasExcludedState
    outDegrees = position.outDegrees
    runtime.initialStates = position.initialStates.generated
    runtime.generatedStates = position.generatedStates
    runtime.distinctStates = position.stateCount
    runtime.diameter = position.depth
  }

  /// Names the action that found each of these states, which come after their parents.
  private func restoreActions(_ indexes: [Int], _ next: Expression) throws {
    isNextSplit = try isNextSplitUp()
    let generatedStates = runtime.generatedStates
    let warn = runtime.warn
    defer {
      runtime.generatedStates = generatedStates
      runtime.warn = warn
    }
    // The typed search passed these warnings on.
    runtime.warn = { _, _ in }
    for index in indexes where parents[index] >= 0 {
      _ = try forEachActionSuccessor(next, states[parents[index]], nil) { successor, action in
        let found = try self.search.getFingerprintState(successor.state)
        guard try isSameState(found, self.fingerprintStates.items[index]) else { return false }
        self.actions[index] = successor.action
        self.stepActions[index] = action
        return true
      }
    }
  }
}
