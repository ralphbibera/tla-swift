import Foundation

@inline(__always)
func hashTypedWords(_ words: UnsafePointer<Int64>, _ count: Int) -> UInt64 {
  var h: UInt64 = 0x9e37_79b9_7f4a_7c15 ^ UInt64(count)
  var i = 0
  while i < count {
    var k = UInt64(bitPattern: words[i])
    k &*= 0xbf58_476d_1ce4_e5b9
    k ^= k >> 31
    h ^= k
    h &*= 0x94d0_49bb_1331_11eb
    i += 1
  }
  h ^= h >> 30
  h &*= 0xbf58_476d_1ce4_e5b9
  h ^= h >> 27
  return h == 0 ? 1 : h
}

@inline(__always)
func typedWordsEqual(_ a: UnsafePointer<Int64>, _ b: UnsafePointer<Int64>, _ count: Int) -> Bool {
  switch count {
  case 1: return a[0] == b[0]
  case 2: return a[0] == b[0] && a[1] == b[1]
  case 3: return a[0] == b[0] && a[1] == b[1] && a[2] == b[2]
  case 4: return a[0] == b[0] && a[1] == b[1] && a[2] == b[2] && a[3] == b[3]
  default:
    for i in 0..<count where a[i] != b[i] { return false }
    return true
  }
}

/// The distinct states. With a SYMMETRY each state has a key, which it shares with the states that stand for it.
final class TypedStateStore {
  let stride: Int
  let isKeyed: Bool
  private(set) var dataPtr: UnsafeMutablePointer<Int64>
  private var keyPtr: UnsafeMutablePointer<Int64>
  private(set) var parentsPtr: UnsafeMutablePointer<Int32>
  private(set) var depthsPtr: UnsafeMutablePointer<Int32>
  private var slotsPtr: UnsafeMutablePointer<UInt64>
  private var capacity: Int
  private var slotCount: Int
  private var mask: Int
  private(set) var count = 0

  init(stride: Int, isKeyed: Bool = false) {
    self.stride = stride
    self.isKeyed = isKeyed
    capacity = 1024
    dataPtr = .allocate(capacity: capacity * stride)
    keyPtr = isKeyed ? .allocate(capacity: capacity * stride) : dataPtr
    parentsPtr = .allocate(capacity: capacity)
    depthsPtr = .allocate(capacity: capacity)
    slotCount = capacity * 2
    mask = slotCount - 1
    slotsPtr = .allocate(capacity: slotCount)
    slotsPtr.initialize(repeating: 0, count: slotCount)
  }

  deinit {
    if isKeyed { keyPtr.deallocate() }
    dataPtr.deallocate()
    parentsPtr.deallocate()
    depthsPtr.deallocate()
    slotsPtr.deallocate()
  }

  /// The states that fingerprints and lookups see.
  var keys: UnsafePointer<Int64> { UnsafePointer(keyPtr) }

  @inline(__always)
  private func probe(_ key: UnsafePointer<Int64>, _ hash: UInt64) -> (slot: Int, index: Int?) {
    let tag = hash & 0xffff_ffff_0000_0000
    var slot = Int(truncatingIfNeeded: hash) & mask
    while true {
      let entry = slotsPtr[slot]
      if entry == 0 { return (slot, nil) }
      if (entry & 0xffff_ffff_0000_0000) == tag {
        let index = Int(entry & 0xffff_ffff) - 1
        if typedWordsEqual(keyPtr + index * stride, key, stride) { return (slot, index) }
      }
      slot = (slot + 1) & mask
    }
  }

  func find(_ key: UnsafePointer<Int64>) -> Int? { probe(key, hashTypedWords(key, stride)).index }

  @inline(__always)
  func insert(
    _ words: UnsafePointer<Int64>, key: UnsafePointer<Int64>? = nil, parent: Int32, depth: Int32
  ) -> (inserted: Bool, index: Int32) {
    let key = key ?? words
    let hash = hashTypedWords(key, stride)
    let found = probe(key, hash)
    if let index = found.index { return (false, Int32(index)) }
    if count >= capacity { grow() }
    let slot = (count + 1) * 2 >= slotCount ? growSlots(hash) : found.slot
    let index = count
    count += 1
    (dataPtr + index * stride).update(from: words, count: stride)
    if isKeyed { (keyPtr + index * stride).update(from: key, count: stride) }
    parentsPtr[index] = parent
    depthsPtr[index] = depth
    slotsPtr[slot] = hash & 0xffff_ffff_0000_0000 | UInt64(index + 1)
    return (true, Int32(index))
  }

  func copyState(at index: Int, into target: UnsafeMutablePointer<Int64>) {
    target.update(from: dataPtr + index * stride, count: stride)
  }

  private func grow() {
    func move<Item>(_ items: inout UnsafeMutablePointer<Item>, _ size: Int) {
      let next = UnsafeMutablePointer<Item>.allocate(capacity: capacity * 2 * size)
      next.update(from: items, count: count * size)
      items.deallocate()
      items = next
    }
    if isKeyed { move(&keyPtr, stride) }
    move(&dataPtr, stride)
    if !isKeyed { keyPtr = dataPtr }
    move(&parentsPtr, 1)
    move(&depthsPtr, 1)
    capacity *= 2
  }

  /// Returns the free slot of a hash in the larger table.
  private func growSlots(_ hash: UInt64) -> Int {
    slotsPtr.deallocate()
    slotCount *= 2
    mask = slotCount - 1
    slotsPtr = .allocate(capacity: slotCount)
    slotsPtr.initialize(repeating: 0, count: slotCount)
    func findFree(_ hash: UInt64) -> Int {
      var slot = Int(truncatingIfNeeded: hash) & mask
      while slotsPtr[slot] != 0 { slot = (slot + 1) & mask }
      return slot
    }
    for index in 0..<count {
      let hash = hashTypedWords(keyPtr + index * stride, stride)
      slotsPtr[findFree(hash)] = hash & 0xffff_ffff_0000_0000 | UInt64(index + 1)
    }
    return findFree(hash)
  }
}

struct TypedInitSink: TypedSuccessorSink {
  let program: TypedProgram
  let store: TypedStateStore
  let vm: TypedVMState
  let canonicalizer: TypedCanonicalizer?
  /// The states that have a key already.
  let known: TypedStateStore?
  var generatedStates = 0
  var progressCounts: [Int] = []
  var hasExcludedState = false
  /// The invariant that an initial state violates, with the state. Nil when a stop has another cause.
  var violated: (invariant: Int, state: [Int64])?

  mutating func emit(
    state: UnsafePointer<Int64>, next: UnsafePointer<Int64>, modifiedVars: UInt64
  ) -> TypedEmitStatus {
    if generatedStates > 1 && (generatedStates & (generatedStates - 1)) == 0 {
      progressCounts.append(generatedStates)
    }
    generatedStates += 1
    vm.distinct = Int64(store.count)
    var isInModel = true
    for con in program.constraints {
      if !evalTypedCode(program, con.codeStart, con.codeEnd, state, next, vm) { return .deopt }
      if vm.regs[Int(con.resultReg)] == 0 {
        isInModel = false
        break
      }
    }
    if isInModel {
      if let known, !known.insert(state, parent: 0, depth: 0).inserted { return .ok }
      if !store.insert(state, key: canonicalizer?.findSmallest(state), parent: -1, depth: 1)
        .inserted
      {
        return .ok
      }
    } else {
      hasExcludedState = true
    }
    for (idx, inv) in program.invariants.enumerated() {
      if !evalTypedCode(program, inv.codeStart, inv.codeEnd, state, next, vm) { return .deopt }
      if vm.regs[Int(inv.resultReg)] == 0 {
        violated = (
          idx, Array(UnsafeBufferPointer(start: state, count: program.layout.totalWords))
        )
        return .stop
      }
    }
    for predicate in program.initialPredicates {
      if !evalTypedCode(program, predicate.codeStart, predicate.codeEnd, state, next, vm) {
        return .deopt
      }
      if vm.regs[Int(predicate.resultReg)] == 0 {
        return .stop
      }
    }
    return .ok
  }
}

private struct TypedNextSink: TypedSuccessorSink {
  let program: TypedProgram
  let store: TypedStateStore
  let vm: TypedVMState
  let canonicalizer: TypedCanonicalizer?
  let known: TypedStateStore?
  let liveness: TypedLiveness?
  var currentAction = 0
  var currentParentIndex = 0
  var currentDepth: Int32 = 1
  var generatedStates = 0
  var newStateCount = 0
  var successorCount = 0
  var maxDepth = 1
  var hasExcludedState = false

  mutating func emit(
    state: UnsafePointer<Int64>, next: UnsafePointer<Int64>, modifiedVars: UInt64
  ) -> TypedEmitStatus {
    generatedStates += 1
    successorCount += 1
    liveness?.addStep(currentAction, state, next)
    vm.distinct = Int64(store.count)
    vm.level = Int64(currentDepth) + 1
    var isInModel = true
    for con in program.constraints {
      if !evalTypedCode(program, con.codeStart, con.codeEnd, next, next, vm) { return .deopt }
      if vm.regs[Int(con.resultReg)] == 0 {
        isInModel = false
        break
      }
    }
    var isNew = false
    if isInModel {
      if let canonicalizer, let known {
        isNew =
          known.insert(next, parent: 0, depth: 0).inserted
          && store.insert(
            next, key: canonicalizer.findSmallest(next), parent: Int32(currentParentIndex),
            depth: currentDepth + 1
          ).inserted
      } else {
        let result = store.insert(next, parent: Int32(currentParentIndex), depth: currentDepth + 1)
        isNew = result.inserted
        liveness?.addSuccessor(Int(result.index), next)
      }
      if isNew {
        newStateCount += 1
        if Int(currentDepth) + 1 > maxDepth { maxDepth = Int(currentDepth) + 1 }
      }
    } else {
      hasExcludedState = true
    }
    if isNew || !isInModel {
      for invariant in program.invariants where modifiedVars & invariant.readsVars != 0 {
        if !evalTypedCode(program, invariant.codeStart, invariant.codeEnd, next, next, vm) {
          return .deopt
        }
        if vm.regs[Int(invariant.resultReg)] == 0 { return .stop }
      }
    }
    for property in program.actionProperties {
      if !evalTypedCode(program, property.codeStart, property.codeEnd, state, next, vm) {
        return .deopt
      }
      if vm.regs[Int(property.resultReg)] == 0 {
        return .stop
      }
    }
    return .ok
  }
}

/// What the typed engine has no form for, whatever the spec says.
private func findTypedObstacle(options: CheckOptions, config: ModelConfig, search: Search)
  -> String?
{
  if options.maxStoredValues != nil || options.maxHeapObjects != nil { return "a store limit" }
  if options.coverage != nil { return "coverage" }
  if options.dump != nil || options.stateGraph != nil { return "a state dump" }
  if options.isContinued == true { return "-continue" }
  if options.isViewPrinted == true || search.isViewed || config.view != nil { return "a view" }
  if search.isFingerprintedLikeTlc { return "a wide string" }
  if search.isNextReplayed { return "effects in the next-state relation" }
  if search.spec.scope != nil { return "a specification in a scope" }
  if config.periodic != nil { return "PERIODIC" }
  if config.rlReward != nil { return "a reward" }
  if config.alias != nil { return "ALIAS" }
  if !config.actionConstraints.isEmpty { return "ACTION_CONSTRAINT" }
  if !config.postconditions.isEmpty || !config.possible.isEmpty { return "a postcondition" }
  if !(options.moduleOperators?.isEmpty ?? true) { return "module operators" }
  if !(options.settings.runtimeInvariants?.isEmpty ?? true) { return "a runtime invariant" }
  let count = search.environment.variables.count
  if count == 0 || count > 64 { return "\(count) variables" }
  if search.spec.`init` == nil || search.spec.next == nil { return "no next-state relation" }
  return nil
}

func isTypedTierDisabled(_ options: CheckOptions) -> Bool {
  options.isTypedTierDisabled || ProcessInfo.processInfo.environment["TLA_DISABLE_TYPED"] == "1"
}

private func reportTypedDiagnostic(_ text: String) {
  if ProcessInfo.processInfo.environment["TLA_TYPED_DIAGNOSTICS"] == "1" {
    writeStderr("TLA_TYPED_\(text)\n")
  }
}

/// A state where `TLA_TYPED_HANDOVER` stops the typed search to test what follows, such as `3` before that state is expanded, `3+` after it and `init` in the initial states.
struct TypedStop {
  let index: Int
  let isExpanded: Bool

  init?(_ text: String?) {
    guard let text else { return nil }
    isExpanded = text.hasSuffix("+")
    guard let index = text == "init" ? -1 : Int(isExpanded ? String(text.dropLast()) : text) else {
      return nil
    }
    self.index = index
  }
}

func getRequestedStop() -> TypedStop? {
  TypedStop(ProcessInfo.processInfo.environment["TLA_TYPED_HANDOVER"])
}

func runTypedTierIfEligible(search: StateSearch) throws -> CheckResult? {
  if isTypedTierDisabled(search.options) { return nil }
  // A step of the tableau reads a state together with the ones that a SYMMETRY merges with it.
  if let liveness = search.liveness, search.search.isSymmetric || !liveness.isShared {
    reportTypedDiagnostic("DECLINED liveness with a symmetry or effects")
    return nil
  }
  let plan = try search.liveness.map {
    try TypedLivenessPlan($0, search.nextActions, search.environment)
  }
  let compiler = TypedCompiler(
    search: search.search, environment: search.environment, config: search.config,
    actions: plan?.actions ?? [], atoms: plan?.atoms ?? [], takers: plan?.takers ?? [])
  guard let program = try compileTypedProgram(compiler, search.options) else { return nil }
  if plan != nil && (program.usesSeqPool || program.usesCounters) { return nil }
  do {
    if let result = try executeTypedProgram(program, on: search, plan) { return result }
  } catch  where error is TypedDeopt || error is TlaError {
    // The interpreter reports an error with the state that leads to it.
  }
  reportTypedDiagnostic("HANDED_OVER")
  if search.firstQueued == nil { try search.restart() }
  return nil
}

/// Nil when the interpreter has to search.
func compileTypedProgram(_ compiler: TypedCompiler, _ options: CheckOptions) throws
  -> TypedProgram?
{
  do {
    if let obstacle = findTypedObstacle(
      options: options, config: compiler.config, search: compiler.search)
    {
      throw TypedDecline(obstacle)
    }
    let program = try compiler.compile()
    reportTypedDiagnostic("ACCEPTED \(compiler.code.count) instructions")
    return program
  } catch  where isTypedDeclinable(error) {
    reportTypedDiagnostic("DECLINED \((error as? TypedDecline)?.reason ?? "\(error)")")
    return nil
  }
}

func executeTypedProgram(
  _ program: TypedProgram, on search: StateSearch, _ plan: TypedLivenessPlan?
) throws -> CheckResult? {
  let stride = program.layout.totalWords
  let seqPool = program.usesSeqPool ? TypedSeqPool() : nil
  let vm = TypedVMState(registerCount: program.registerCount, seqPool: seqPool)
  vm.isFalse = { expression, words in
    search.isFalse(expression, program.layout.decodeState(words, seqPool: seqPool))
  }
  let store = TypedStateStore(stride: stride, isKeyed: program.permutations != nil)
  let canonicalizer = program.permutations.map { TypedCanonicalizer($0, words: stride) }
  let known = canonicalizer.map { _ in TypedStateStore(stride: stride) }
  let current = TypedLiveState(index: 0, wordCount: stride)
  current.words.initialize(repeating: 0, count: stride)
  let nextBuf = UnsafeMutablePointer<Int64>.allocate(capacity: stride)
  nextBuf.initialize(repeating: 0, count: stride)
  defer { nextBuf.deallocate() }

  if !search.didEmitInitialStatesStarted {
    try search.options.onProgress?(.initialStatesStarted)
    search.didEmitInitialStatesStarted = true
  }
  var initSink = TypedInitSink(
    program: program, store: store, vm: vm, canonicalizer: canonicalizer, known: known)
  let initStatus = executeTypedStmts(
    program, program.initStart, program.initEnd, current.words, nextBuf, vm, &initSink)
  // The interpreter needs the original form of an initial state for a trace file, a SYMMETRY and the behavior graph.
  let isInitialReplayed =
    search.options.traceSpec?.traceFile != nil || canonicalizer != nil || plan != nil
  let stop = getRequestedStop()
  if initStatus == .deopt || stop?.index == -1
    || (initStatus == .stop && (isInitialReplayed || initSink.violated == nil))
  {
    return nil
  }
  func reportInitialProgress() throws {
    for count in initSink.progressCounts {
      try search.options.onProgress?(.initialStatesProgress(InitialStatesProgress(count: count)))
    }
  }
  if let (invIdx, rawState) = initSink.violated {
    try reportInitialProgress()
    let decoded = rawState.withUnsafeBufferPointer { buffer in
      buffer.baseAddress.map { program.layout.decodeState($0, seqPool: seqPool) } ?? ValueArray()
    }
    search.runtime.generatedStates = initSink.generatedStates
    search.runtime.distinctStates = store.count + (initSink.hasExcludedState ? 1 : 0)
    search.runtime.queueSize = store.count
    search.runtime.diameter = 1
    search.hasExcludedState = initSink.hasExcludedState
    let behavior = try search.traceInitialViolation(decoded)
    return try search.reportViolation(
      .invariantViolation,
      Violation(
        name: program.invariantNames[invIdx], trace: behavior.trace,
        traceOutput: behavior.traceOutput, trailingOutput: behavior.trailingOutput,
        traceFailure: behavior.traceFailure),
      search.getStepState)
  }

  let initialStates = InitialStates(generated: initSink.generatedStates, distinct: store.count)
  var liveness: TypedLiveness?
  if let plan, let checker = search.liveness {
    liveness = try TypedLiveness(program, search, store, vm, checker, plan)
    for index in 0..<store.count { try liveness?.addInitialState(index) }
  }
  try reportInitialProgress()
  try search.options.onProgress?(.initialStatesComputed(initialStates: initialStates))
  search.didEmitInitialStatesComputed = true
  var nextSink = TypedNextSink(
    program: program, store: store, vm: vm, canonicalizer: canonicalizer, known: known,
    liveness: liveness)
  nextSink.generatedStates = initSink.generatedStates
  nextSink.hasExcludedState = initSink.hasExcludedState
  nextSink.maxDepth = store.count == 0 ? 0 : 1
  var outDegrees = [Int](repeating: 0, count: outDegreeBuckets)
  let progress = TypedProgress(search, liveness?.periodicGraph)

  func getPosition(_ index: Int) -> TypedPosition {
    TypedPosition(
      index: index, stateCount: store.count, generatedStates: nextSink.generatedStates,
      depth: max(nextSink.maxDepth, 1), hasExcludedState: nextSink.hasExcludedState,
      outDegrees: outDegrees, initialStates: initialStates)
  }
  func reportLasso(_ lasso: Lasso, _ index: Int) throws -> CheckResult? {
    guard let checker = search.liveness else { return nil }
    return try search.reportTypedLasso(
      store, program, getPosition(index), lasso.prefix + lasso.cycle
    ) {
      search.runtime.queueSize = store.count - index
      return try search.reportLasso(checker, lasso)
    }
  }

  var queueIdx = 0
  while queueIdx < store.count {
    store.copyState(at: queueIdx, into: current.words)
    current.index = queueIdx
    let position = getPosition(queueIdx)
    nextSink.currentParentIndex = queueIdx
    nextSink.currentDepth = store.depthsPtr[queueIdx]
    nextSink.newStateCount = 0
    nextSink.successorCount = 0
    liveness?.startState()
    let isStopRequested = stop?.index == queueIdx
    var status = isStopRequested && stop?.isExpanded == false ? TypedEmitStatus.deopt : .ok
    for (action, range) in program.nextRanges.enumerated() where status == .ok {
      nextSink.currentAction = action
      status = executeTypedStmts(
        program, range.start, range.end, current.words, nextBuf, vm, &nextSink)
    }
    if isStopRequested && status == .ok { status = .deopt }
    let isStopped =
      status == .stop
      || (status == .ok && nextSink.successorCount == 0 && program.isDeadlockChecked)
    if status == .deopt || isStopped {
      // The behavior graph of the interpreter is empty, so it can only report what the state itself shows.
      if let liveness, try !isStopped || liveness.finishState(queueIdx, current) != nil {
        return nil
      }
      var seen = TypedSeenSink(
        store: store, canonicalizer: canonicalizer, limit: position.stateCount)
      for range in program.nextRanges {
        _ = executeTypedStmts(
          program, range.start, range.end, current.words, nextBuf, vm, &seen)
      }
      return try search.takeOver(
        store, program, seqPool, position, seen: seen.indexes, isLast: liveness != nil)
    }
    if let liveness, let checker = search.liveness,
      let path = try liveness.finishState(queueIdx, current)
    {
      return try search.reportTypedLasso(store, program, getPosition(queueIdx), path) {
        search.runtime.queueSize = store.count - queueIdx - 1
        search.newStateCount = nextSink.newStateCount
        return try search.reportAcceptedPath(path, checker)
      }
    }
    outDegrees[min(nextSink.newStateCount, outDegreeBuckets - 1)] += 1
    queueIdx += 1
    if queueIdx & 1023 == 0 {
      search.runtime.generatedStates = nextSink.generatedStates
      search.runtime.distinctStates = store.count
      search.runtime.queueSize = store.count - queueIdx
      search.runtime.diameter = max(nextSink.maxDepth, 1)
      if let lasso = try progress.report() { return try reportLasso(lasso, queueIdx) }
    }
  }

  search.hasExcludedState = nextSink.hasExcludedState
  let distinct = store.count
  let generated = nextSink.generatedStates
  let depth = generated == 0 ? 0 : max(nextSink.maxDepth, 1)
  if let graph = liveness?.periodicGraph {
    let statistics = SearchStatistics(
      generatedStates: generated, distinctStates: distinct, queuedStates: 0, depth: depth,
      coverage: nil)
    if search.options.livenessCheck == .off {
      try search.options.onProgress?(.livenessSkipped(statistics: statistics))
    } else {
      try search.options.onProgress?(
        .livenessStarted(
          branches: graph.branches, isComplete: true,
          states: graph.getStateCounts().reduce(0, +), statistics: statistics))
      if let lasso = try graph.findViolation() { return try reportLasso(lasso, store.count) }
      try search.options.onProgress?(.livenessFinished)
    }
  }
  let distance = try computeTypedFingerprintDistance(
    program: program, store: store, seqPool: seqPool,
    options: search.options, distinctStates: distinct, generatedStates: generated)
  return CheckResult(
    status: .success,
    violation: nil,
    failure: nil,
    generatedStates: generated,
    distinctStates: distinct,
    queuedStates: 0,
    depth: depth,
    initialStates: initialStates,
    outDegrees: outDegrees,
    fingerprintDistance: distance,
    traceSpec: nil,
    coverage: nil)
}

/// Finds the successors that the search knew before it came to a state.
private struct TypedSeenSink: TypedSuccessorSink {
  let store: TypedStateStore
  let canonicalizer: TypedCanonicalizer?
  let limit: Int
  var indexes: Set<Int> = []

  mutating func emit(
    state: UnsafePointer<Int64>, next: UnsafePointer<Int64>, modifiedVars: UInt64
  ) -> TypedEmitStatus {
    let key = canonicalizer.map { $0.findSmallest(next) } ?? next
    if let index = store.find(key), index < limit { indexes.insert(index) }
    return .ok
  }
}

/// TLC's periodic reports and liveness checks.
private struct TypedProgress {
  let search: StateSearch
  let graph: (any PeriodicGraph)?
  let periodic: PeriodicWork
  let isPeriodic: Bool

  init(_ search: StateSearch, _ graph: (any PeriodicGraph)?) {
    self.search = search
    self.graph = graph
    periodic = search.createPeriodicWork()
    isPeriodic = graph != nil && (search.options.livenessCheck ?? .default) == .default
  }

  /// Returns the behavior that violates a property.
  func report() throws -> Lasso? {
    guard isPeriodic || search.options.onProgress != nil, search.clock.now() >= periodic.at else {
      return nil
    }
    if isPeriodic, let graph, let lasso = try search.findPeriodicViolation(periodic, graph) {
      return lasso
    }
    try search.reportProgress(periodic)
    return nil
  }
}

func computeTypedFingerprintDistance(
  program: TypedProgram,
  store: TypedStateStore,
  seqPool: TypedSeqPool?,
  options: CheckOptions,
  distinctStates: Int,
  generatedStates: Int
) throws -> Int64? {
  if options.isFingerprintDistanceSkipped == true
    || !isActualProbabilityShown(distinctStates, generatedStates)
  {
    return nil
  }
  let fingerprinter = try TypedStateFingerprinter(
    tables: TypedFingerprintTables(polynomialIndex: getActiveFingerprintPolynomialIndex()),
    layout: program.layout)
  let stride = program.layout.totalWords
  return try getFingerprintDistance(distinctStates, generatedStates) { visit in
    var fps = [Int64](repeating: 0, count: distinctStates)
    let base = store.keys
    for idx in 0..<distinctStates {
      fps[idx] = Int64(
        bitPattern: fingerprinter.fingerprintState(base.advanced(by: idx * stride), seqPool))
    }
    try visit(&fps)
  }
}
