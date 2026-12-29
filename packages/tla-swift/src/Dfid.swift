/// tla-ts src/dfid.ts
import Foundation

struct DepthFirstOptions {
  var check: CheckOptions
  var maxDepth: Int
  /// TLC's -difftrace, which prints each state of an invariant's behavior as its changes from the last.
  var isDiffTrace: Bool? = nil
  var shownNames: OrderedMap<String, String>? = nil
  var onOutput: (DepthFirstOutput) throws -> Void
}

enum DepthFirstOutput {
  case message(code: Int, isError: Bool, message: String, toolMessage: String)
  case state(number: Int, text: String, isInvariant: Bool)
  case nestedExpressions(callStack: [Expression])
  case coverage(coverage: CoverageReport)
  case traceSpec(text: String)
  case success(optimistic: Double, actual: Double)
}

private struct StateEntry {
  var state: ValueArray
  var fingerprint: UInt64
  var level: Int
}

private struct CheckerState {
  enum StopCode {
    case searching, done, error
  }

  var isDone = false
  var errorCode = noError
  var continuedCode = noError
  var isKeepingCallStack = false
  var errorEntry: StateEntry?
  /// DFIDWorker's stopCode: 0 while it searches, 1 once every initial state is done, 2 after an error.
  var stopCode = StopCode.searching
  var isMoreLevel = false
}

private let done: Int32 = 1
private let leveled: Int32 = 2
private let noError = 0
private let longMax = UInt64(Int64.max)
private let initialBuckets: UInt64 = 1 << 16
private let maxLoad: UInt64 = 20

private func getFingerprintDistance(_ fingerprints: [UInt64], _ buckets: UInt64) throws -> Int64 {
  // Deviation from TLC: MemFPIntSet#checkFPs sign-extends each fingerprint's low word over its high word, so it measures two fingerprints with negative low words by their low words alone, and divides by zero when they share one.
  let values = fingerprints.map { Int64(bitPattern: $0) }
  let sorted = try ArraySort.sort(values) { $0 < $1 ? -1 : $0 > $1 ? 1 : 0 }
  let gaps = sorted.dropFirst().enumerated().map { index, value in
    UInt64(bitPattern: value) &- UInt64(bitPattern: sorted[index])
  }.filter { $0 <= longMax }
  let ranges = OrderedMap<UInt64, (min: Int64, max: Int64)>()
  for (index, fingerprint) in fingerprints.enumerated() {
    let bucket = fingerprint & (buckets - 1)
    let value = values[index]
    guard let range = ranges.get(bucket) else {
      ranges.set(bucket, (value, value))
      continue
    }
    ranges.set(bucket, (min(range.min, value), max(range.max, value)))
  }
  let wraps = ranges.entries.map { _, range in
    UInt64(bitPattern: range.max) &- UInt64(bitPattern: range.min)
  }.filter { $0 > longMax }
    // Deviation from TLC: MemFPIntSet#checkFPs takes Math.abs(Long.MIN_VALUE) for two fingerprints in a bucket that differ by 2^63, and prints a negative probability.
    .map { 0 &- $0 }
  return Int64((gaps + wraps).reduce(longMax, min))
}

private func getUnexpectedMessage(_ cause: String, _ error: TlaEvaluationError) throws -> String {
  let prefix = try getUnexpectedPrefix(error)
  let suffix = "See the User Output or TLC Console for clues to what happened."
  guard let range = prefix.range(of: suffix, options: .literal) else { return prefix }
  return prefix.replacingCharacters(in: range, with: "The error occurred when TLC was \(cause).")
}

// Deviation from TLC: DFIDWorker picks the next initial state and successor with an unseeded generator, so tla-swift picks the first one.
func checkDepthFirst(_ options: DepthFirstOptions) throws -> Int {
  try DepthFirstChecker(options).run()
}

private final class DepthFirstChecker {
  let options: DepthFirstOptions
  let output: (DepthFirstOutput) throws -> Void
  let isTool: Bool
  let isContinued: Bool
  let prepared: PreparedSearch
  let config: ModelConfig
  let environment: Environment
  let runtime: CheckerRuntime
  let search: Search
  let description: SpecDescription
  var stateWriter: StateWriter?
  let nextActions: [SpecAction]
  let coverage: Coverage?
  var covered: (inits: [CoveredAction], actions: [CoveredAction])?
  let statuses = OrderedMap<UInt64, Int32>()
  var fingerprintSet = (level: 1, leveled: Int32(0), buckets: initialBuckets)
  var generatedCount = 0
  var checker = CheckerState()
  var evaluatedState: ValueArray?
  var evaluatedLevel = 0
  var checkedSuccessor: ValueArray?
  var currentState: ValueArray?
  var initialEntries: [StateEntry] = []
  var errorState: ValueArray?
  var incompleteState: State?
  var actionSuccessors: [ValueArray] = []
  var incompleteSuccessor: State?
  var actionSuccessorCount = 0
  var stack: [StateEntry] = []
  var successorStack: [[StateEntry]] = []

  init(_ options: DepthFirstOptions) throws {
    self.options = options
    output = options.onOutput
    isTool = options.check.isTool ?? false
    isContinued = options.check.isContinued ?? false
    prepared = try prepareSearch(options.check, getCheckerConfigStrings(options.check.seed ?? 0))
    config = prepared.config
    environment = prepared.environment
    runtime = environment.runtime
    search = prepared.search
    description = try prepared.getDescription()
    nextActions = description.actions
    coverage = environment.coverage
  }

  func getShownName(_ name: String) -> String { options.shownNames?.get(name) ?? name }

  func message(_ code: Int, _ text: String, _ toolText: String? = nil, _ isError: Bool = true)
    throws
  {
    try output(.message(code: code, isError: isError, message: text, toolMessage: toolText ?? text))
  }

  // Deviation from TLC: it returns without closing the writer after a failed assumption or initial state, which loses what it buffered.
  func closeDump(_ status: Int) throws -> Int {
    try stateWriter?.close()
    return status
  }

  @discardableResult func setStatus(_ fingerprint: UInt64, _ status: Int32) -> Int32 {
    if let old = statuses.get(fingerprint) {
      statuses.set(fingerprint, old | status)
      return old
    }
    if UInt64(statuses.size) >= fingerprintSet.buckets * maxLoad { fingerprintSet.buckets *= 2 }
    let value =
      (Int32(truncatingIfNeeded: fingerprintSet.level) << 2) | fingerprintSet.leveled | status
    statuses.set(fingerprint, value)
    return 0
  }

  func getStatus(_ fingerprint: UInt64) -> Int32 { statuses.get(fingerprint) ?? 0 }

  func isCompleted(_ status: Int32) -> Bool {
    (status & leveled) == fingerprintSet.leveled || (status & done) == done
  }

  func isLeafStatus(_ status: Int32) -> Bool {
    status == 0 || Int(UInt32(bitPattern: status) >> 2) == fingerprintSet.level
  }

  func setErrorState(_ entry: StateEntry?, _ isKeepingCallStack: Bool, _ code: Int) -> Bool {
    if !isContinued && checker.isDone { return false }
    checker.errorEntry = entry
    checker.errorCode = code
    checker.isDone = true
    checker.isKeepingCallStack = isKeepingCallStack
    checker.stopCode = .error
    return true
  }

  func printSummary() throws {
    if !nextActions.isEmpty, let report = try prepared.getCoverage() {
      try output(.coverage(coverage: report))
    }
    let counts = "\(generatedCount) states generated, \(statuses.size) distinct states found"
    if isTool {
      try message(
        MessageCode.depthFirstProgress, "Progress: \(counts).",
        "Progress(-1) at \(formatTlcDate(Date())): \(counts), -1 states left on queue.", false)
    }
    try message(MessageCode.depthFirstStats, "\(counts).", nil, false)
  }

  func reportSuccess() throws {
    let optimistic = getOptimisticProbability(statuses.size, generatedCount)
    let actual =
      try statuses.size == 0 && generatedCount == 0
      ? 0
      : getActualProbability(
        getFingerprintDistance(statuses.entries.map(\.key), fingerprintSet.buckets))
    try output(.success(optimistic: optimistic, actual: actual))
  }

  func getStateLevel(_ state: State) -> Int? {
    if state === evaluatedState { return evaluatedLevel }
    if state === checkedSuccessor { return evaluatedLevel + 1 }
    return nil
  }

  func computeInitialStates() throws -> Int {
    let generated: [State]
    if let covered {
      var collected: [State] = []
      let addGenerated: (State) throws -> Bool = { state in
        if collected.count == getSetBound() { throw TlaTooManyStatesError() }
        collected.append(state)
        return false
      }
      try replayInitialStates(
        covered.inits.map {
          ReplayAction(expression: $0.action.expression, scope: $0.action.scope, node: $0.node)
        },
        environment, { _ = try addGenerated($0) }, { try addGenerated($0.slice()) })
      generated = collected
    } else {
      generated = try collectInitialStates(search.spec, environment, nil)
    }
    generatedCount = generated.count
    for state in generated {
      if !isComplete(state) {
        incompleteState = state
        return MessageCode.initialStateIncomplete
      }
      errorState = state
      evaluatedState = state
      evaluatedLevel = 1
      let isInModel = try search.satisfiesConstraints(state)
      if isInModel { try search.trackStatePossible(state) }
      let fingerprint = try isInModel ? runtime.getFingerprint(state) : 0
      let status = isInModel ? setStatus(fingerprint, 0) : 0
      if status != 0 { continue }
      if isInModel {
        initialEntries.append(StateEntry(state: state, fingerprint: fingerprint, level: 1))
        try stateWriter?.writeInitialState(search.getGraphState(state, 1, fingerprint))
      }
      func alias() throws -> StateRecord {
        guard let alias = config.alias else { return try search.toRecord(state) }
        return try search.evaluateAlias(alias, state, state)
      }
      func reportInvariant(_ name: String) throws {
        let text = try formatInitialState(alias())
        try message(
          MessageCode.invariantViolatedInitial,
          "Invariant \(getShownName(name)) is violated by the initial state:\n\(text)")
      }
      if isContinued {
        try search.forEachViolatedInvariant(state) { invariant in
          try reportInvariant(invariant.name)
          self.checker.continuedCode = MessageCode.invariantViolatedInitial
        }
      }
      let violated = try isContinued ? nil : search.findViolatedInvariant(state)
      if let violated {
        try reportInvariant(violated.name)
        return MessageCode.invariantViolatedInitial
      }
      if let predicate = try search.findFailedInitialPredicate(state) {
        let text = try formatInitialState(alias())
        try message(
          MessageCode.propertyViolatedInitial,
          "Property \(getShownName(predicate.name)) is violated by the initial state:\n\(text)")
        return MessageCode.propertyViolatedInitial
      }
    }
    return noError
  }

  func addActionSuccessor(_ successor: ValueArray) throws -> Bool {
    actionSuccessorCount &+= 1
    if incompleteSuccessor != nil { return false }
    if actionSuccessors.count == getSetBound() { throw TlaTooManyStatesError() }
    actionSuccessors.append(successor)
    return false
  }

  func visitActionSuccessor(_ successor: Successor) throws -> Bool {
    try addActionSuccessor(successor.state)
  }

  func addIncompleteSuccessor(_ partial: State) -> Bool {
    actionSuccessorCount &+= 1
    if incompleteSuccessor == nil { incompleteSuccessor = partial.slice() }
    return true
  }

  // TLC's Tool#getNextStates generates every successor of the action before DFIDWorker finds an incomplete one.
  func getActionSuccessors(
    _ index: Int, _ state: ValueArray
  ) throws -> (successors: [ValueArray], incomplete: State?, count: Int) {
    let action = nextActions[index]
    let coveredAction = covered?.actions[index]
    actionSuccessors = []
    incompleteSuccessor = nil
    actionSuccessorCount = 0
    if let coverage, let coveredAction {
      let replay = ReplayAction(
        expression: action.expression, scope: action.scope, node: coveredAction.node)
      try walkSuccessors(
        replay, coveredAction.node, state, environment,
        {
          _ = try self.addActionSuccessor($0)
        }, addIncompleteSuccessor)
      coverage.primary[coveredAction.node] &+= actionSuccessorCount
    } else {
      _ = try forEachSuccessor(
        action.expression, state, environment, visitActionSuccessor, action.scope, nil, nil,
        { partial, _ in _ = self.addIncompleteSuccessor(partial) })
    }
    return (actionSuccessors, incompleteSuccessor, actionSuccessorCount)
  }

  func findCheckFailure(
    _ state: ValueArray, _ successor: ValueArray, _ isNew: Bool
  ) throws -> (code: Int, text: String, isViolated: Bool)? {
    do {
      let invariant = try isNew ? search.findViolatedInvariant(successor, .unchecked) : nil
      if let invariant {
        return (
          MessageCode.invariantViolatedBehavior,
          "Invariant \(getShownName(invariant.name)) is violated.", true
        )
      }
      guard let property = try search.findViolatedActionProperty(state, successor) else {
        return nil
      }
      let text = "Action property \(getShownName(property.name)) is violated."
      return (MessageCode.actionPropertyViolatedBehavior, text, true)
    } catch let error as TlaHeadedError {
      let code = try getFailureMessage(error, true).code
      let units = Array(try error.message.utf16)
      let end = units.firstIndex(of: 10) ?? max(0, units.count - 1)
      return (code, String(decoding: units.prefix(end), as: UTF16.self), false)
    }
  }

  func printTrace(
    _ code: Int, _ text: String, _ toolText: String, _ depth: Int, _ successor: State?
  ) throws {
    try message(code, text, toolText)
    try message(MessageCode.behaviorUpToThisPoint, "The behavior up to this point is:")
    var states = stack.prefix(depth + 1).map(\.state)
    if let successor { states.append(successor) }
    let records = try states.map(search.toRecord)
    let isInvariant =
      options.check.version != .v174 && code == MessageCode.invariantViolatedBehavior
    let searchLevel = runtime.getLevel
    do {
      defer { runtime.getLevel = searchLevel }
      do {
        for (index, record) in records.enumerated() {
          let state = states[index]
          let previous =
            isInvariant && options.isDiffTrace == true && index > 0 ? records[index - 1] : nil
          let stateText = try formatState(record, previous, index + 1)
          if isInvariant && isComplete(state) {
            runtime.getLevel = { _ in index + 1 }
            try search.fingerprintView(state)
          }
          // TLC's MCState formats the state that StatePrinter prints again.
          if isInvariant { _ = try formatState(record, nil, index + 1) }
          try output(.state(number: index + 1, text: stateText, isInvariant: isInvariant))
        }
      } catch {
        // TLC's DFIDWorker drops an exception it raises printing a trace, since its error state is already set.
        if !isTraceStateFailure(error) { throw error }
      }
    }
    if isInvariant,
      let traceSpec = try prepared.getTraceSpec?(records.map(formatTraceSpecState), nil)
    {
      try output(.traceSpec(text: traceSpec))
    }
  }

  func expandState(_ depth: Int, _ isLeaf: Bool) throws -> Bool {
    let entry = stack[depth]
    let state = entry.state
    evaluatedState = state
    evaluatedLevel = entry.level
    let source =
      try stateWriter == nil ? nil : search.getGraphState(state, depth + 1, entry.fingerprint)
    var isDeadlocked = true
    var isAllDone = true
    var isNoLeaf = true
    var processedSuccessor: State?
    func report(_ code: Int, _ text: String, _ isKeepingCallStack: Bool) throws -> Bool {
      if setErrorState(entry, isKeepingCallStack, code) {
        try printTrace(code, text, text, depth, processedSuccessor)
      }
      return isNoLeaf
    }
    currentState = state
    do {
      for (index, action) in nextActions.enumerated() {
        let next = try getActionSuccessors(index, state)
        let incomplete = next.incomplete
        generatedCount &+= next.count
        isDeadlocked = isDeadlocked && next.count == 0
        for successor in next.successors {
          processedSuccessor = successor
          checkedSuccessor = successor
          let isStateInModel = try search.satisfiesConstraints(successor, state)
          if isStateInModel { try search.trackStatePossible(successor) }
          let isInModel = try isStateInModel && search.satisfiesActionConstraints(state, successor)
          if isInModel { try search.trackActionPossible(state, successor) }
          let fingerprint = try isInModel ? runtime.getFingerprint(successor) : 0
          let status = isInModel ? setStatus(fingerprint, 0) : 0
          if isInModel {
            isAllDone = isAllDone && (status & done) == done
            isNoLeaf = isNoLeaf && !isLeafStatus(status)
            if let source {
              try stateWriter?.writeUnlabeledSuccessor(
                source, search.getGraphState(successor, depth + 2, fingerprint), status != 0)
            }
            if !isCompleted(status) {
              if successorStack[depth].count == getSetBound() { throw TlaTooManyStatesError() }
              successorStack[depth].append(
                StateEntry(state: successor, fingerprint: fingerprint, level: depth + 2))
            }
          }
          let failure = try findCheckFailure(state, successor, status == 0)
          if let failure, failure.isViolated && isContinued {
            try printTrace(failure.code, failure.text, failure.text, depth, successor)
            checker.continuedCode = failure.code
            continue
          }
          if let failure { return try report(failure.code, failure.text, !failure.isViolated) }
        }
        if let incomplete {
          processedSuccessor = incomplete
          return try report(
            MessageCode.incompleteSuccessor,
            getIncompleteSuccessorMessage(
              getUnassignedVariables(incomplete, environment.variables), action.name,
              nextActions.count,
              options.check.version),
            false)
        }
        processedSuccessor = nil
      }
      if isDeadlocked && config.checkDeadlock {
        return try report(MessageCode.deadlockReached, "Deadlock reached.", false)
      }
      if isAllDone || (isLeaf && isNoLeaf) { setStatus(entry.fingerprint, done) }
      return isNoLeaf
    } catch {
      let failure: any Error = isStackOverflow(error) ? TlaStackOverflowError() : error
      guard let failure = failure as? TlaEvaluationError else { throw error }
      let isOverflow = failure is TlaStackOverflowError
      let code = isOverflow ? MessageCode.stackOverflow : MessageCode.general
      if setErrorState(entry, !isOverflow, code) {
        let unexpected = try getUnexpectedMessage("computing the set of next states", failure)
        try printTrace(
          code, isOverflow ? failure.message : "\(unexpected)\(failure.message)",
          isOverflow
            ? failure.message : "\(unexpected)\(formatNestedMessage(failure.message, true))",
          depth, processedSuccessor)
      }
      throw failure
    }
  }

  func hasNext(_ index: Int, _ level: Int) -> Bool {
    while let first = successorStack[index].first, let last = successorStack[index].last {
      let status = getStatus(first.fingerprint)
      if !isCompleted(status) && level < Int(UInt32(bitPattern: status) >> 2) { return true }
      successorStack[index][0] = last
      successorStack[index].removeLast()
    }
    return false
  }

  func searchLevel(_ toLevel: Int) throws {
    var initials = initialEntries
    checker.stopCode = .searching
    checker.isMoreLevel = false
    var stackLevel = 0
    do {
      while checker.stopCode == .searching {
        while let first = initials.first, let last = initials.last,
          isCompleted(getStatus(first.fingerprint))
        {
          initials[0] = last
          initials.removeLast()
        }
        guard let initial = initials.first else {
          checker.stopCode = .done
          return
        }
        setStack(0, initial)
        // Deviation from TLC: DFIDWorker#run expands the next initial state at the last one's curLevel, so its trace repeats the initial state or stops at it before the state that breaks an invariant.
        stackLevel = 0
        let isInitialLeaf = toLevel < 2
        let isInitialNoLeaf = try expandState(0, isInitialLeaf)
        checker.isMoreLevel = checker.isMoreLevel || !isInitialNoLeaf
        stackLevel = 1
        while !isInitialLeaf {
          if !hasNext(stackLevel - 1, stackLevel) {
            let entry = stack[stackLevel - 1]
            statuses.set(
              entry.fingerprint, (getStatus(entry.fingerprint) & ~leveled) | fingerprintSet.leveled)
            if stackLevel == 1 { break }
            stackLevel -= 1
            continue
          }
          guard let successor = successorStack[stackLevel - 1].first else { break }
          setStack(stackLevel, successor)
          let isLeaf = stackLevel >= toLevel - 1
          let isNoLeaf = try expandState(stackLevel, isLeaf)
          checker.isMoreLevel = checker.isMoreLevel || !isNoLeaf
          stackLevel += 1
          if isLeaf { break }
        }
      }
    } catch let error as TlaEvaluationError {
      checker.stopCode = .error
      let entry = stack.indices.contains(stackLevel) ? stack[stackLevel] : nil
      if !setErrorState(entry, true, MessageCode.general) { return }
      if error is TlaStackOverflowError {
        // Deviation from TLC: MP#ECGeneralMsg follows the StackOverflowError's name with its Java stack trace, which tla-swift leaves out.
        try message(MessageCode.general, unexpectedStackOverflow)
        return
      }
      let unexpected = try getUnexpectedPrefix(error)
      try message(
        MessageCode.general, "\(unexpected)\(error.message)",
        "\(unexpected)\(formatNestedMessage(error.message, true))")
    }
  }

  func setStack(_ index: Int, _ entry: StateEntry) {
    if index == stack.count {
      stack.append(entry)
      successorStack.append([])
    } else {
      stack[index] = entry
      successorStack[index] = []
    }
  }

  func replayExpansion(_ entry: StateEntry) throws {
    let tracing = createTracingEnvironment(environment)
    let level = entry.level
    evaluatedState = entry.state
    evaluatedLevel = level
    let source =
      try stateWriter == nil ? nil : search.getGraphState(entry.state, level, entry.fingerprint)
    var isViolated = false
    var unfinished = 0
    do {
      try search.fingerprintView(entry.state)
      let actions =
        covered?.actions.map {
          ReplayAction(expression: $0.action.expression, scope: $0.action.scope, node: $0.node)
        }
        ?? nextActions.map { ReplayAction(expression: $0.expression, scope: $0.scope) }
      let isPassed = try actions.allSatisfy { action in
        if isLiteralAction(action) { return true }
        let successors = try getReplayedSuccessors(action, entry.state, tracing) { _ in
          throw TlaTooManyStatesError()
        }
        generatedCount &+= successors.count
        return try successors.allSatisfy { successor in
          checkedSuccessor = successor
          return try search.checkReplayedSuccessor(
            entry.state, successor, tracing,
            {
              let fingerprint = try self.runtime.getFingerprint(successor)
              let status = self.setStatus(fingerprint, 0)
              let isNew = status == 0
              if let source {
                try self.stateWriter?.writeUnlabeledSuccessor(
                  source, self.search.getGraphState(successor, level + 1, fingerprint), !isNew)
              }
              if !self.isCompleted(status) {
                let old = unfinished
                unfinished &+= 1
                if old == getSetBound() { throw TlaTooManyStatesError() }
              }
              return isNew
            },
            { _ in
              isViolated = true
              return false
            })
        }
      }
      // TLC's printTrace throws a ClassCastException on the main thread, which its invariant and action-property catches swallow without -continue, so a violation ends the replay with no nested expressions.
      if isPassed || (isViolated && !isContinued) { return }
    } catch {
      if isStackOverflow(error) {
        try output(.nestedExpressions(callStack: []))
        return
      }
      if !(error is TlaEvaluationError) { throw error }
    }
    try output(.nestedExpressions(callStack: tracing.callStack?.expressions ?? []))
  }

  func finish(_ code: Int) throws -> Int {
    try printSummary()
    let status = [code, checker.errorCode, checker.continuedCode].first { $0 != noError }
    return try closeDump(status.map(getMessageExitStatus) ?? ExitStatus.success)
  }

  func tryInitialStates() throws -> (code: Int, error: TlaEvaluationError?) {
    do {
      return (try computeInitialStates(), nil)
    } catch is TlaOutOfMemoryError {
      try message(MessageCode.outOfMemoryTooManyInit, tooManyInitMessage)
      return (MessageCode.outOfMemoryTooManyInit, nil)
    } catch {
      let failure: any Error = isStackOverflow(error) ? TlaStackOverflowError() : error
      guard let failure = failure as? TlaEvaluationError else { throw error }
      return (noError, failure)
    }
  }

  func run() throws -> Int {
    let temporalProperties = search.properties.liveness
    if !temporalProperties.isEmpty {
      try options.check.onProgress?(
        .livenessInitializing(
          isSymmetric: config.symmetry != nil, isConstrained: search.isConstrained))
      let branches: Int?
      do {
        branches = try withUnexpectedException {
          let graph = SearchGraph<ValueArray>(
            getFingerprint: { _ in 0 }, getLevel: { _ in 0 },
            forEachActionSuccessors: { _, _, _ in return () })
          // TLC opens the liveness dump, which it never closes, before it refuses to check liveness.
          let writer = try options.check.dump.flatMap { dump in
            dump.dot == true
              ? try createLivenessDump(
                dump, getDumpWriteFile(options.check.files), options.check.version
              )
              .createWriter : nil
          }
          return try createLivenessChecker(
            temporalProperties, search.spec.temporals, environment, graph, writer)?.branches
        }
      } catch {
        throw setExitCode(error, ExitStatus.error)
      }
      if let branches, branches > 0 {
        try options.check.onProgress?(.livenessPrepared(branches: branches))
      }
    }
    if (options.check.workers ?? 1) != 1 {
      try message(
        MessageCode.general,
        "Depth-First Iterative Deepening mode does not support multiple workers (https://github.com/tlaplus/tlaplus/issues/548).  Please run TLC with a single worker."
      )
      return ExitStatus.error
    }
    if !temporalProperties.isEmpty {
      try message(
        MessageCode.general,
        "Depth-First Iterative Deepening mode does not support checking liveness properties (https://github.com/tlaplus/tlaplus/issues/548).  Please check liveness properties in Breadth-First-Search mode."
      )
      return ExitStatus.error
    }
    if let dump = options.check.dump {
      stateWriter = try createStateWriter(
        dump, getDumpWriteFile(options.check.files), options.check.version)
    }
    runtime.generatedStates = -1
    runtime.distinctStates = -1
    runtime.initialStates = -1
    runtime.queueSize = -1
    runtime.diameter = -1
    runtime.isStarted = true
    if let status = try reportAssumptionViolation(
      prepared.specification.assumptions, environment,
      {
        try self.message($0, $1, $2)
      })
    {
      return try closeDump(status)
    }
    if let coverage { covered = try addActionCoverage(coverage, environment, description) }
    // Deviation from TLC: TLCExt#pickSuccessor casts the DFID checker to ModelChecker and fails, so tla-swift asks as model checking does.
    runtime.getSuccessorAction = { [weak self] state, next in
      guard let self else { return nil }
      return try self.nextActions.first { action in
        try findMatchingSuccessor(
          action.expression, state, self.environment,
          { successor in
            try successor.state.enumerated().allSatisfy { index, value in
              guard index < next.length else { return false }
              return try isSameValue(value, next[index])
            }
          }, action.scope) != nil
      }
    }
    runtime.getLevel = { [weak self] in self?.getStateLevel($0) ?? 0 }
    runtime.getCurrentState = { [weak self] in self?.currentState }
    // Deviation from TLC: DFIDModelChecker sets no current state, so TLCExt#getTrace throws a NullPointerException past an initial state.
    runtime.getBehavior = { [weak self] state in
      guard let self else { return [state] }
      let end = (self.getStateLevel(state) ?? 1) - 1
      return self.stack.prefix(end < 0 ? max(0, self.stack.count + end) : end).map(\.state) + [
        state
      ]
    }
    let initialFailure = try tryInitialStates()
    if let failure = initialFailure.error { return try reportInitialFailure(failure) }
    if initialFailure.code != noError {
      if let incompleteState {
        let text = try formatErrorState(search.toRecord(incompleteState))
        try message(
          MessageCode.initialStateIncomplete,
          "State is not completely specified by the initial predicate:\n\(text)")
      }
      return try closeDump(getMessageExitStatus(initialFailure.code))
    }
    try message(
      MessageCode.depthFirstInitGenerated,
      "Finished computing initial states: \(generatedCount) states generated, with \(initialEntries.count) of them distinct.",
      nil, false)
    if nextActions.isEmpty {
      try reportSuccess()
      return try finish(noError)
    }
    // TLC replays an error on its main thread, whose generator for random values goes on from the initial states.
    let mainRandom = try runtime.getRandom()
    var isTerminated = false
    var isSucceeded = false
    var levelCode = MessageCode.general
    var level = 2
    while level <= options.maxDepth {
      if isTerminated {
        let errorEntry = checker.errorEntry
        if errorEntry == nil && checker.continuedCode == noError {
          levelCode = noError
          isSucceeded = true
        }
        if let errorEntry, checker.isKeepingCallStack {
          runtime.getOtherRandom = { mainRandom }
          // Deviation from TLC: DFIDModelChecker#printTrace throws a ClassCastException on the main thread after setErrState records a failure the replay finds, so TLC exits with the status of a failure it never reports, or 255 under -continue.
          try replayExpansion(errorEntry)
        }
        break
      }
      try message(
        MessageCode.depthFirstLevel,
        "Starting level \(level): \(generatedCount) states generated, \(statuses.size) distinct states found.",
        nil, false)
      fingerprintSet.level &+= 1
      fingerprintSet.leveled = leveled - fingerprintSet.leveled
      // TLC starts a new DFIDWorker thread for each level, whose generator for random values starts over from the seed.
      let random = createJavaRandom(UInt64(bitPattern: Int64(runtime.seed)))
      runtime.getOtherRandom = { random }
      try searchLevel(level)
      checker.isDone = false
      levelCode = checker.isKeepingCallStack ? noError : checker.errorCode
      if levelCode != noError { return try finish(levelCode) }
      isTerminated = checker.stopCode == .error || !checker.isMoreLevel
      if level == Int.max { break }
      level += 1
    }
    // Deviation from TLC: DFIDModelChecker checks no postconditions, and _Track throws a NullPointerException at a DFIDWorker it hasn't created, so TLC reports no POSTCONDITION or _POSSIBLE under -dfid.
    if checker.errorEntry == nil {
      do {
        if let postcondition = try reportPostconditionViolation(
          search, options.check.onPrint ?? logStdout, { try self.message($0, $1, $2) })
        {
          return try finish(postcondition.code)
        }
      } catch {
        if isVirtualMachineError(error) { try printSummary() }
        throw error
      }
    }
    if isSucceeded { try reportSuccess() }
    return try finish(levelCode)
  }

  func reportInitialFailure(_ failure: TlaEvaluationError) throws -> Int {
    let inner = (failure as? TlaHeadedError)?.inner ?? failure
    let initialState = errorState
    let prefix =
      try initialState != nil ? "" : getUnexpectedMessage("computing initial states", inner)
    let suffix =
      try initialState.map {
        "\nWhile working on the initial state:\n\(try formatErrorState(search.toRecord($0)))"
      } ?? ""
    // Deviation from TLC: MP#replaceString stops at a StackOverflowError's null message, so DFIDModelChecker prints %1% and %2%, where ModelChecker prints this text.
    let toolText =
      try initialState != nil && inner is TlaStackOverflowError
      ? inner.message : formatNestedMessage(inner.message, true)
    try message(
      initialState != nil ? MessageCode.initialState : MessageCode.general,
      "\(prefix)\(inner.message)\(suffix)", "\(prefix)\(toolText)\(suffix)")
    generatedCount = 0
    initialEntries.removeAll()
    let isReplayFailed = try tryInitialStates().error != nil
    if isReplayFailed {
      let source: String
      switch options.check.source {
      case .text(let text): source = text
      case .module(let module): source = module.name
      }
      let fingerprint = try getTlcFingerprint([.string(.get(source))])
      let identifier = String((fingerprint & 0x0fff_ffff) | 0x1000_0000, radix: 16)
      try message(
        MessageCode.nestedExpression,
        "The error occurred when TLC was evaluating the nested\nexpressions at the following positions:\ntlc2.tool.impl.FastTool@\(identifier)"
      )
    }
    try printSummary()
    // Deviation from TLC: DFIDModelChecker#modelCheck keeps NO_ERROR when its replay of the initial states doesn't fail again, so it exits with 0 after an error.
    return try closeDump(
      isReplayFailed ? ExitStatus.specEvaluationFailure : getErrorExitCode(inner))
  }
}
