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

enum TypedViolationKind {
  case none
  case initialInvariant(index: Int, state: [Int64])
  case successorInvariant(parentIndex: Int, invIndex: Int, state: [Int64], isNew: Bool)
  /// The interpreter tells what is violated and how.
  case reported
}

struct TypedInitSink: TypedSuccessorSink {
  let program: TypedProgram
  let store: TypedStateStore
  let vm: TypedVMState
  var canonicalizer: TypedCanonicalizer?
  var generatedStates = 0
  var progressCounts: [Int] = []
  var hasExcludedState = false
  var violation: TypedViolationKind = .none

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
      if let canonicalizer, !canonicalizer.canonicalize(state) { return .ok }
      if !store.insert(state, key: canonicalizer?.smallest, parent: -1, depth: 1).inserted {
        return .ok
      }
    } else {
      hasExcludedState = true
    }
    for (idx, inv) in program.invariants.enumerated() {
      if !evalTypedCode(program, inv.codeStart, inv.codeEnd, state, next, vm) { return .deopt }
      if vm.regs[Int(inv.resultReg)] == 0 {
        var copy = [Int64](repeating: 0, count: program.layout.totalWords)
        for i in 0..<program.layout.totalWords { copy[i] = state[i] }
        violation = .initialInvariant(index: idx, state: copy)
        return .stop
      }
    }
    for predicate in program.initialPredicates {
      if !evalTypedCode(program, predicate.codeStart, predicate.codeEnd, state, next, vm) {
        return .deopt
      }
      if vm.regs[Int(predicate.resultReg)] == 0 {
        violation = .reported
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
  let liveness: TypedLiveness?
  var currentAction = 0
  var currentParentIndex = 0
  var currentDepth: Int32 = 1
  var generatedStates = 0
  var newStateCount = 0
  var successorCount = 0
  var maxDepth = 1
  var hasExcludedState = false
  var violation: TypedViolationKind = .none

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
      if let canonicalizer {
        isNew =
          canonicalizer.canonicalize(next)
          && store.insert(
            next, key: canonicalizer.smallest, parent: Int32(currentParentIndex),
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
      for (idx, inv) in program.invariants.enumerated() {
        if (modifiedVars & inv.readsVars) == 0 { continue }
        if !evalTypedCode(program, inv.codeStart, inv.codeEnd, next, next, vm) { return .deopt }
        if vm.regs[Int(inv.resultReg)] == 0 {
          var copy = [Int64](repeating: 0, count: program.layout.totalWords)
          for i in 0..<program.layout.totalWords { copy[i] = next[i] }
          violation = .successorInvariant(
            parentIndex: currentParentIndex, invIndex: idx, state: copy, isNew: isNew)
          return .stop
        }
      }
    }
    for property in program.actionProperties {
      if !evalTypedCode(program, property.codeStart, property.codeEnd, state, next, vm) {
        return .deopt
      }
      if vm.regs[Int(property.resultReg)] == 0 {
        violation = .reported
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
  let runtime = search.runtime
  let counts = (
    runtime.generatedStates, runtime.distinctStates, runtime.queueSize, runtime.diameter
  )
  do {
    if let result = try executeTypedProgram(program, on: search, plan) { return result }
  } catch  where error is TypedDeopt || error is TlaError {
    // The interpreter reports an error with the state that leads to it.
  }
  reportTypedDiagnostic("HANDED_OVER")
  // The interpreter counts from the start.
  (runtime.generatedStates, runtime.distinctStates, runtime.queueSize, runtime.diameter) = counts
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
  let store = TypedStateStore(stride: stride, isKeyed: program.permutations != nil)
  let canonicalizer = program.permutations.map { TypedCanonicalizer($0, words: stride) }
  let current = TypedLiveState(index: 0, wordCount: stride)
  current.words.initialize(repeating: 0, count: stride)
  let nextBuf = UnsafeMutablePointer<Int64>.allocate(capacity: stride)
  nextBuf.initialize(repeating: 0, count: stride)
  defer { nextBuf.deallocate() }
  // The interpreter searches again when a violation needs what only it knows: the action of each step for _TLCTrace, a state's own form under a SYMMETRY, or the behavior that violates a property.
  let isViolationReplayed =
    search.options.traceSpec?.traceFile != nil || canonicalizer != nil || plan != nil

  if !search.didEmitInitialStatesStarted {
    try search.options.onProgress?(.initialStatesStarted)
    search.didEmitInitialStatesStarted = true
  }
  var initSink = TypedInitSink(
    program: program, store: store, vm: vm, canonicalizer: canonicalizer)
  let initStatus = executeTypedStmts(
    program, program.initStart, program.initEnd, current.words, nextBuf, vm, &initSink)
  if initStatus == .deopt || (initStatus == .stop && isViolationReplayed) { return nil }
  if case .reported = initSink.violation { return nil }
  func reportInitialProgress() throws {
    for count in initSink.progressCounts {
      try search.options.onProgress?(.initialStatesProgress(InitialStatesProgress(count: count)))
    }
  }
  if case .initialInvariant(let invIdx, let rawState) = initSink.violation {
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
    program: program, store: store, vm: vm, canonicalizer: canonicalizer, liveness: liveness)
  nextSink.generatedStates = initSink.generatedStates
  nextSink.hasExcludedState = initSink.hasExcludedState
  nextSink.maxDepth = store.count == 0 ? 0 : 1
  var outDegrees = [Int](repeating: 0, count: outDegreeBuckets)
  var progress = TypedProgress(search, liveness?.periodicGraph)

  var queueIdx = 0
  while queueIdx < store.count {
    store.copyState(at: queueIdx, into: current.words)
    current.index = queueIdx
    nextSink.currentParentIndex = queueIdx
    nextSink.currentDepth = store.depthsPtr[queueIdx]
    nextSink.newStateCount = 0
    nextSink.successorCount = 0
    liveness?.startState()
    var status = TypedEmitStatus.ok
    for (action, range) in program.nextRanges.enumerated() where status == .ok {
      nextSink.currentAction = action
      status = executeTypedStmts(
        program, range.start, range.end, current.words, nextBuf, vm, &nextSink)
    }
    if status == .deopt { return nil }
    if case .reported = nextSink.violation { return nil }
    let isDeadlocked = nextSink.successorCount == 0 && program.isDeadlockChecked
    if isViolationReplayed && (status == .stop || isDeadlocked) { return nil }
    if case .successorInvariant(let parentIdx, let invIdx, let rawState, let isNew) = nextSink
      .violation
    {
      return try buildTypedViolationResult(
        program: program, store: store, seqPool: seqPool, search: search,
        initialStates: initialStates, outDegrees: outDegrees,
        generatedStates: nextSink.generatedStates, distinctStates: store.count,
        queuedStates: store.count - queueIdx - (isNew ? 2 : 1), depth: nextSink.maxDepth,
        hasExcludedState: nextSink.hasExcludedState, parentIndex: parentIdx,
        violatedName: program.invariantNames[invIdx], successorWords: rawState, isDeadlock: false)
    }
    if isDeadlocked {
      var partial = outDegrees
      partial[0] += 1
      return try buildTypedViolationResult(
        program: program, store: store, seqPool: seqPool, search: search,
        initialStates: initialStates, outDegrees: partial,
        generatedStates: nextSink.generatedStates, distinctStates: store.count,
        queuedStates: store.count - queueIdx - 1, depth: nextSink.maxDepth,
        hasExcludedState: nextSink.hasExcludedState, parentIndex: queueIdx,
        violatedName: "deadlock", successorWords: nil, isDeadlock: true)
    }
    if let liveness, try liveness.finishState(queueIdx, current) { return nil }
    outDegrees[min(nextSink.newStateCount, outDegreeBuckets - 1)] += 1
    queueIdx += 1
    if queueIdx & 1023 == 0 {
      search.runtime.generatedStates = nextSink.generatedStates
      search.runtime.distinctStates = store.count
      search.runtime.queueSize = store.count - queueIdx
      search.runtime.diameter = max(nextSink.maxDepth, 1)
      if try progress.report() { return nil }
    }
  }

  let distinct = store.count
  let generated = nextSink.generatedStates
  let depth = generated == 0 ? 0 : max(nextSink.maxDepth, 1)
  if let graph = liveness?.periodicGraph {
    if search.options.livenessCheck != .off, try graph.findViolation() != nil { return nil }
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

  /// True when a property is violated.
  func report() throws -> Bool {
    guard isPeriodic || search.options.onProgress != nil, search.clock.now() >= periodic.at else {
      return false
    }
    if isPeriodic, let graph, try search.findPeriodicViolation(periodic, graph) != nil {
      return true
    }
    try search.reportProgress(periodic)
    return false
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

private func buildTypedViolationResult(
  program: TypedProgram,
  store: TypedStateStore,
  seqPool: TypedSeqPool?,
  search: StateSearch,
  initialStates: InitialStates,
  outDegrees: [Int],
  generatedStates: Int,
  distinctStates: Int,
  queuedStates: Int,
  depth: Int,
  hasExcludedState: Bool,
  parentIndex: Int,
  violatedName: String,
  successorWords: [Int64]?,
  isDeadlock: Bool
) throws -> CheckResult {
  var chain: [Int] = []
  var cur = parentIndex
  while cur >= 0 {
    chain.append(cur)
    cur = Int(store.parentsPtr[cur])
  }
  chain.reverse()
  let stride = program.layout.totalWords
  search.states = []
  search.parents = []
  search.actions = []
  search.stepActions = []
  search.depths = []
  let stateBuf = UnsafeMutablePointer<Int64>.allocate(capacity: max(stride, 1))
  defer { stateBuf.deallocate() }
  let nextActionName = search.config.next ?? search.search.spec.next?.name
  for (pos, idx) in chain.enumerated() {
    store.copyState(at: idx, into: stateBuf)
    let decoded = program.layout.decodeState(stateBuf, seqPool: seqPool)
    search.states.append(decoded)
    search.parents.append(pos - 1)
    search.actions.append(pos == 0 ? nil : nextActionName)
    search.stepActions.append(nil)
    search.depths.append(pos + 1)
  }
  search.fingerprintStates.items = search.states
  search.computedInitialStates = initialStates
  search.hasExcludedState = hasExcludedState
  search.outDegrees = outDegrees
  search.runtime.generatedStates = generatedStates
  search.runtime.distinctStates = distinctStates
  search.runtime.queueSize = queuedStates
  search.runtime.diameter = max(depth, 1)
  let lastPos = search.states.count - 1
  if isDeadlock {
    let trace = try search.traces.getStateTrace(lastPos)
    return search.withOutDegrees(
      try search.reportViolation(
        .deadlock,
        Violation(
          name: "deadlock", trace: trace.trace, traceOutput: trace.traceOutput,
          trailingOutput: trace.trailingOutput, traceFailure: trace.traceFailure)),
      outDegrees)
  }
  guard let successorWords else {
    throw TlaEvaluationError("Missing successor state for typed invariant violation")
  }
  let succDecoded = successorWords.withUnsafeBufferPointer { buffer in
    buffer.baseAddress.map { program.layout.decodeState($0, seqPool: seqPool) } ?? ValueArray()
  }
  let behavior = try search.getViolationTrace(
    lastPos, Successor(state: succDecoded, action: nextActionName), true, nil)
  return search.withOutDegrees(
    try search.reportViolation(
      .invariantViolation,
      Violation(
        name: violatedName, trace: behavior.trace, traceOutput: behavior.traceOutput,
        trailingOutput: behavior.trailingOutput, traceFailure: behavior.traceFailure)),
    outDegrees)
}
