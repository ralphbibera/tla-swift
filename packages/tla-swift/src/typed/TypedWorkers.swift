import Dispatch
import Foundation

final class TypedShard: @unchecked Sendable {
  // Each shard owns its lock, raw open-addressed slot buffer, and raw flat state buffer.
  private let lock = NSLock()
  let stride: Int
  var dataPtr: UnsafeMutablePointer<Int64>
  var dataCapacity: Int
  var slotsPtr: UnsafeMutablePointer<UInt64>
  var slotCount: Int
  var mask: Int
  var count = 0

  init(stride: Int, initialCapacity: Int = 1024) {
    self.stride = stride
    let cap = max(initialCapacity, 16)
    dataCapacity = cap
    dataPtr = .allocate(capacity: cap * max(stride, 1))
    var sc = 16
    while sc < cap * 2 { sc <<= 1 }
    slotCount = sc
    mask = sc - 1
    slotsPtr = .allocate(capacity: sc)
    slotsPtr.initialize(repeating: 0, count: sc)
  }

  deinit {
    dataPtr.deallocate()
    slotsPtr.deallocate()
  }

  @inline(__always)
  func insert(_ words: UnsafePointer<Int64>, hash: UInt64) -> Bool {
    lock.lock()
    defer { lock.unlock() }
    let tag = hash & 0xffff_ffff_0000_0000
    var slot = Int(truncatingIfNeeded: hash) & mask
    while true {
      let entry = slotsPtr[slot]
      if entry == 0 { break }
      if (entry & 0xffff_ffff_0000_0000) == tag {
        let idx = Int(entry & 0xffff_ffff) - 1
        if typedWordsEqual(dataPtr.advanced(by: idx * stride), words, stride) {
          return false
        }
      }
      slot = (slot + 1) & mask
    }
    if (count + 1) * 2 >= slotCount {
      growSlotsUnlocked()
      slot = Int(truncatingIfNeeded: hash) & mask
      while slotsPtr[slot] != 0 { slot = (slot + 1) & mask }
    }
    if count >= dataCapacity {
      growDataUnlocked()
    }
    let idx = count
    count += 1
    let dst = dataPtr.advanced(by: idx * stride)
    dst.update(from: words, count: stride)
    slotsPtr[slot] = tag | UInt64(idx + 1)
    return true
  }

  private func growDataUnlocked() {
    let newCap = dataCapacity * 2
    let next = UnsafeMutablePointer<Int64>.allocate(capacity: newCap * max(stride, 1))
    next.update(from: dataPtr, count: count * stride)
    dataPtr.deallocate()
    dataPtr = next
    dataCapacity = newCap
  }

  private func growSlotsUnlocked() {
    let newSize = slotCount * 2
    let newMask = newSize - 1
    let nextSlots = UnsafeMutablePointer<UInt64>.allocate(capacity: newSize)
    nextSlots.initialize(repeating: 0, count: newSize)
    for idx in 0..<count {
      let hash = hashTypedWords(dataPtr.advanced(by: idx * stride), stride)
      let tag = hash & 0xffff_ffff_0000_0000
      var slot = Int(truncatingIfNeeded: hash) & newMask
      while nextSlots[slot] != 0 { slot = (slot + 1) & newMask }
      nextSlots[slot] = tag | UInt64(idx + 1)
    }
    slotsPtr.deallocate()
    slotsPtr = nextSlots
    slotCount = newSize
    mask = newMask
  }
}

private final class TypedStopState: @unchecked Sendable {
  // Synchronizes abort reason across parallel workers.
  private let lock = NSLock()
  private var reason: Reason = .none

  enum Reason {
    case none
    case violation
    case deadlock
    case deopt
  }

  func load() -> Reason {
    lock.lock()
    let current = reason
    lock.unlock()
    return current
  }

  func set(_ next: Reason) {
    lock.lock()
    if reason == .none { reason = next }
    lock.unlock()
  }
}

private final class TypedWorkerScratch {
  let vm: TypedVMState
  let curBuf: UnsafeMutablePointer<Int64>
  let nextBuf: UnsafeMutablePointer<Int64>
  let stride: Int
  let canonicalizer: TypedCanonicalizer?
  var nextFrontier = ContiguousArray<Int64>()
  var generatedStates = 0
  var newStates = 0
  var outDegrees = [Int](repeating: 0, count: outDegreeBuckets)

  init(registerCount: Int, stride: Int, permutations: [TypedPermutation]?) {
    self.stride = stride
    canonicalizer = permutations.map { TypedCanonicalizer($0, words: stride) }
    vm = TypedVMState(registerCount: registerCount, seqPool: nil)
    let cap = max(stride, 1)
    curBuf = .allocate(capacity: cap)
    curBuf.initialize(repeating: 0, count: cap)
    nextBuf = .allocate(capacity: cap)
    nextBuf.initialize(repeating: 0, count: cap)
  }

  deinit {
    let cap = max(stride, 1)
    curBuf.deinitialize(count: cap)
    curBuf.deallocate()
    nextBuf.deinitialize(count: cap)
    nextBuf.deallocate()
  }

  func resetLevel() {
    nextFrontier.removeAll(keepingCapacity: true)
    generatedStates = 0
    newStates = 0
    for i in 0..<outDegreeBuckets { outDegrees[i] = 0 }
  }
}

private struct TypedParallelSink: TypedSuccessorSink {
  let program: TypedProgram
  let shards: [TypedShard]
  /// The states that have a key already, under a SYMMETRY.
  let known: [TypedShard]
  let shardMask: Int
  let scratch: TypedWorkerScratch
  let stop: TypedStopState
  var successorCount = 0
  var newStateCount = 0

  mutating func emit(
    state: UnsafePointer<Int64>, next: UnsafePointer<Int64>, modifiedVars: UInt64
  ) -> TypedEmitStatus {
    let vm = scratch.vm
    scratch.generatedStates += 1
    successorCount += 1
    var isInModel = true
    for con in program.constraints {
      if !evalTypedCode(program, con.codeStart, con.codeEnd, next, next, vm) {
        stop.set(.deopt)
        return .deopt
      }
      if vm.regs[Int(con.resultReg)] == 0 {
        isInModel = false
        break
      }
    }
    let stride = program.tables.totalWords
    var isNew = false
    if isInModel {
      let hash = hashTypedWords(next, stride)
      if let canonicalizer = scratch.canonicalizer {
        if known[Int(hash >> 55) & shardMask].insert(next, hash: hash) {
          let key = canonicalizer.findSmallest(next)
          let hash = hashTypedWords(key, stride)
          isNew = shards[Int(hash >> 55) & shardMask].insert(key, hash: hash)
        }
      } else {
        isNew = shards[Int(hash >> 55) & shardMask].insert(next, hash: hash)
      }
    }
    if isNew {
      newStateCount += 1
      scratch.newStates += 1
      var i = 0
      while i < stride {
        scratch.nextFrontier.append(next[i])
        i += 1
      }
    }
    for property in program.actionProperties {
      if !evalTypedCode(program, property.codeStart, property.codeEnd, state, next, vm) {
        stop.set(.deopt)
        return .deopt
      }
      if vm.regs[Int(property.resultReg)] == 0 {
        stop.set(.violation)
        return .stop
      }
    }
    if isInModel && !isNew { return .ok }
    for inv in program.invariants {
      if (modifiedVars & inv.readsVars) == 0 { continue }
      if !evalTypedCode(program, inv.codeStart, inv.codeEnd, next, next, vm) {
        stop.set(.deopt)
        return .deopt
      }
      if vm.regs[Int(inv.resultReg)] == 0 {
        stop.set(.violation)
        return .stop
      }
    }
    return .ok
  }
}

private final class TypedParallelContext: @unchecked Sendable {
  // Read-only shared program, synchronized shards, and disjoint per-worker scratch objects.
  let program: TypedProgram
  let shards: [TypedShard]
  let known: [TypedShard]
  let shardMask: Int
  let frontierPtr: UnsafePointer<Int64>
  let scratches: [TypedWorkerScratch]
  let stop: TypedStopState
  let workerCount: Int
  let totalStates: Int

  init(
    program: TypedProgram,
    shards: [TypedShard],
    known: [TypedShard],
    shardMask: Int,
    frontierPtr: UnsafePointer<Int64>,
    scratches: [TypedWorkerScratch],
    stop: TypedStopState,
    workerCount: Int,
    totalStates: Int
  ) {
    self.program = program
    self.shards = shards
    self.known = known
    self.shardMask = shardMask
    self.frontierPtr = frontierPtr
    self.scratches = scratches
    self.stop = stop
    self.workerCount = workerCount
    self.totalStates = totalStates
  }
}

private final class TypedFingerprintBox: @unchecked Sendable {
  // Disjoint write slices assigned per shard index inside concurrentPerform.
  let shardFingerprints: UnsafeMutablePointer<ContiguousArray<Int64>>
  let shardCount: Int
  let shards: [TypedShard]
  let fingerprinter: TypedStateFingerprinter
  let stride: Int

  init(
    shards: [TypedShard],
    fingerprinter: TypedStateFingerprinter,
    stride: Int
  ) {
    self.shards = shards
    self.shardCount = shards.count
    self.fingerprinter = fingerprinter
    self.stride = stride
    shardFingerprints = .allocate(capacity: shards.count)
    for idx in 0..<shards.count {
      shardFingerprints.advanced(by: idx).initialize(to: ContiguousArray<Int64>())
    }
  }

  deinit {
    shardFingerprints.deinitialize(count: shardCount)
    shardFingerprints.deallocate()
  }
}

enum TypedParallelOutcome {
  case finished(CheckResult)
  /// The typed search does the whole job with one worker, which also gives a violation its trace.
  case sequential(isShared: Bool)
  case declined
}

func runTypedParallelIfEligible(
  options: CheckOptions,
  config: ModelConfig,
  search: Search,
  workers: Int
) throws -> TypedParallelOutcome {
  guard !isTypedTierDisabled(options), search.properties.liveness.isEmpty else { return .declined }
  let compiler = TypedCompiler(
    search: search, environment: search.environment, config: config)
  guard let program = try compileTypedProgram(compiler, options) else { return .declined }
  if program.usesSeqPool || program.usesCounters { return .sequential(isShared: false) }
  if program.needsInterpreter { return .sequential(isShared: true) }
  return try executeTypedParallel(program, options: options, workers: workers)
}

private func executeTypedParallel(
  _ program: TypedProgram,
  options: CheckOptions,
  workers: Int
) throws -> TypedParallelOutcome {
  let stride = program.tables.totalWords
  let shardCount = 512
  let shardMask = shardCount - 1
  let shards = (0..<shardCount).map { _ in TypedShard(stride: stride, initialCapacity: 64) }
  let known =
    program.permutations == nil
    ? [] : (0..<shardCount).map { _ in TypedShard(stride: stride, initialCapacity: 64) }
  let initStore = TypedStateStore(stride: stride, isKeyed: program.permutations != nil)
  let scratches = (0..<workers).map { _ in
    TypedWorkerScratch(
      registerCount: program.registerCount, stride: stride, permutations: program.permutations)
  }

  var initSink = TypedInitSink(
    program: program, store: initStore, vm: scratches[0].vm,
    canonicalizer: scratches[0].canonicalizer, known: nil)
  let initStatus = executeTypedStmts(
    program, program.initStart, program.initEnd, scratches[0].curBuf, scratches[0].nextBuf,
    scratches[0].vm, &initSink)
  if initStatus == .deopt { return .declined }
  if initStatus == .stop { return .sequential(isShared: true) }

  let initialStates = InitialStates(generated: initSink.generatedStates, distinct: initStore.count)
  if initStore.count == 0 {
    try options.onProgress?(.initialStatesStarted)
    for count in initSink.progressCounts {
      try options.onProgress?(.initialStatesProgress(InitialStatesProgress(count: count)))
    }
    try options.onProgress?(.initialStatesComputed(initialStates: initialStates))
    return .finished(
      CheckResult(
        status: .success, violation: nil, failure: nil,
        generatedStates: initSink.generatedStates, distinctStates: 0, queuedStates: 0,
        depth: initSink.generatedStates == 0 ? 0 : 1, initialStates: initialStates,
        outDegrees: [Int](repeating: 0, count: outDegreeBuckets),
        fingerprintDistance: nil, traceSpec: nil, coverage: nil))
  }

  var frontier = ContiguousArray<Int64>()
  frontier.reserveCapacity(initStore.count * stride)
  for idx in 0..<initStore.count {
    let ptr = initStore.dataPtr.advanced(by: idx * stride)
    let key = initStore.keys + idx * stride
    let hash = hashTypedWords(key, stride)
    _ = shards[Int(hash >> 55) & shardMask].insert(key, hash: hash)
    for word in 0..<stride { frontier.append(ptr[word]) }
  }

  var generatedStates = initSink.generatedStates
  var distinctStates = initStore.count
  var depth = 1
  var outDegrees = [Int](repeating: 0, count: outDegreeBuckets)
  let stop = TypedStopState()
  let requestedStop = getRequestedStop()

  while !frontier.isEmpty {
    if let requestedStop, requestedStop.index < distinctStates { return .declined }
    let totalStates = frontier.count / stride
    let activeWorkers = totalStates < 512 ? 1 : min(workers, totalStates / 128)
    for w in 0..<activeWorkers { scratches[w].resetLevel() }

    if activeWorkers == 1 {
      let scratch = scratches[0]
      var sink = TypedParallelSink(
        program: program, shards: shards, known: known, shardMask: shardMask,
        scratch: scratch, stop: stop)
      frontier.withUnsafeBufferPointer { buffer in
        guard let base = buffer.baseAddress else { return }
        for stateIdx in 0..<totalStates {
          scratch.curBuf.update(from: base.advanced(by: stateIdx * stride), count: stride)
          sink.successorCount = 0
          sink.newStateCount = 0
          let status = executeTypedStmts(
            program, program.nextRanges[0].start, program.nextRanges[0].end, scratch.curBuf,
            scratch.nextBuf,
            scratch.vm, &sink)
          if status != .ok {
            if status == .deopt { stop.set(.deopt) }
            return
          }
          if sink.successorCount == 0 && program.isDeadlockChecked {
            stop.set(.deadlock)
            return
          }
          scratch.outDegrees[min(sink.newStateCount, outDegreeBuckets - 1)] += 1
        }
      }
    } else {
      frontier.withUnsafeBufferPointer { buffer in
        guard let base = buffer.baseAddress else { return }
        let ctx = TypedParallelContext(
          program: program, shards: shards, known: known, shardMask: shardMask,
          frontierPtr: base, scratches: scratches, stop: stop,
          workerCount: activeWorkers, totalStates: totalStates)
        DispatchQueue.concurrentPerform(iterations: activeWorkers) { workerIdx in
          let chunk = (ctx.totalStates + ctx.workerCount - 1) / ctx.workerCount
          let start = workerIdx * chunk
          let end = min(start + chunk, ctx.totalStates)
          if start >= end { return }
          let scratch = ctx.scratches[workerIdx]
          let wStride = ctx.program.tables.totalWords
          var sink = TypedParallelSink(
            program: ctx.program, shards: ctx.shards, known: ctx.known, shardMask: ctx.shardMask,
            scratch: scratch, stop: ctx.stop)
          for stateIdx in start..<end {
            if (stateIdx & 255) == 0 && ctx.stop.load() != .none { return }
            scratch.curBuf.update(
              from: ctx.frontierPtr.advanced(by: stateIdx * wStride), count: wStride)
            sink.successorCount = 0
            sink.newStateCount = 0
            let status = executeTypedStmts(
              ctx.program, ctx.program.nextRanges[0].start, ctx.program.nextRanges[0].end,
              scratch.curBuf, scratch.nextBuf, scratch.vm, &sink)
            if status != .ok {
              if status == .deopt { ctx.stop.set(.deopt) }
              return
            }
            if sink.successorCount == 0 && ctx.program.isDeadlockChecked {
              ctx.stop.set(.deadlock)
              return
            }
            scratch.outDegrees[min(sink.newStateCount, outDegreeBuckets - 1)] += 1
          }
        }
      }
    }

    switch stop.load() {
    case .none: break
    case .violation, .deadlock: return .sequential(isShared: true)
    case .deopt: return .declined
    }

    var nextTotalWords = 0
    var added = 0
    for w in 0..<activeWorkers {
      let s = scratches[w]
      generatedStates += s.generatedStates
      added += s.newStates
      nextTotalWords += s.nextFrontier.count
      for bucket in 0..<outDegreeBuckets {
        outDegrees[bucket] += s.outDegrees[bucket]
      }
    }
    distinctStates += added
    if added == 0 { break }
    depth += 1
    var nextFrontier = ContiguousArray<Int64>()
    nextFrontier.reserveCapacity(nextTotalWords)
    for w in 0..<activeWorkers {
      nextFrontier.append(contentsOf: scratches[w].nextFrontier)
    }
    frontier = nextFrontier
  }

  let distance: Int64?
  if options.isFingerprintDistanceSkipped == true
    || !isActualProbabilityShown(distinctStates, generatedStates)
  {
    distance = nil
  } else {
    let fingerprinter = try TypedStateFingerprinter(
      tables: TypedFingerprintTables(polynomialIndex: getActiveFingerprintPolynomialIndex()),
      layout: program.layout)
    let box = TypedFingerprintBox(shards: shards, fingerprinter: fingerprinter, stride: stride)
    DispatchQueue.concurrentPerform(iterations: shardCount) { shardIdx in
      let shard = box.shards[shardIdx]
      let count = shard.count
      if count == 0 { return }
      var fps = ContiguousArray<Int64>(repeating: 0, count: count)
      let base = shard.dataPtr
      for idx in 0..<count {
        fps[idx] = Int64(
          bitPattern: box.fingerprinter.fingerprintState(
            base.advanced(by: idx * box.stride), nil))
      }
      box.shardFingerprints[shardIdx] = fps
    }
    distance = try getFingerprintDistance(distinctStates, generatedStates) { visit in
      var all = [Int64]()
      all.reserveCapacity(distinctStates)
      for shardIdx in 0..<shardCount {
        all.append(contentsOf: box.shardFingerprints[shardIdx])
      }
      try visit(&all)
    }
  }

  try options.onProgress?(.initialStatesStarted)
  for count in initSink.progressCounts {
    try options.onProgress?(.initialStatesProgress(InitialStatesProgress(count: count)))
  }
  try options.onProgress?(.initialStatesComputed(initialStates: initialStates))
  return .finished(
    CheckResult(
      status: .success,
      violation: nil,
      failure: nil,
      generatedStates: generatedStates,
      distinctStates: distinctStates,
      queuedStates: 0,
      depth: depth,
      initialStates: initialStates,
      outDegrees: outDegrees,
      fingerprintDistance: distance,
      traceSpec: nil,
      coverage: nil))
}
