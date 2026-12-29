/// tla-ts src/check-trace.ts

struct Behavior {
  var trace: [TraceStep]
  var traceOutput: [OutputLine]?
  var trailingOutput: [OutputLine]?
  var traceFailure: TraceFailure?
}

struct TraceStepFields {
  let action: String?
  let label: String?
  let output: [OutputLine]?
}

struct TraceOptions {
  var loopStart: Int?
  var known: Int?
  var incomplete: State?
  var isPrintedOnly: Bool?
  var isCurrentKept: Bool?
  var isRebuildFailureKept: Bool?
  var isSuccessorWritten: Bool?
  var isSearchPath: Bool?
  var specAction: SpecAction?
  var aliasEnvironment: Environment?
  var onAliased: (() throws -> [OutputLine])?
}

struct RebuiltState {
  let state: ValueArray
  let level: Int
}

final class SearchPosition {
  var index: Int
  var isExpanding: Bool
  var candidate: ValueArray?
  var candidateLevel: Int
  var livenessSource: LiveSource<ValueArray>?
  var rebuilt: RebuiltState?

  init(
    index: Int, isExpanding: Bool, candidate: ValueArray?, candidateLevel: Int,
    livenessSource: LiveSource<ValueArray>?, rebuilt: RebuiltState?
  ) {
    self.index = index
    self.isExpanding = isExpanding
    self.candidate = candidate
    self.candidateLevel = candidateLevel
    self.livenessSource = livenessSource
    self.rebuilt = rebuilt
  }

  func snapshot() -> (
    index: Int, isExpanding: Bool, candidate: ValueArray?, candidateLevel: Int,
    livenessSource: LiveSource<ValueArray>?, rebuilt: RebuiltState?
  ) {
    (index, isExpanding, candidate, candidateLevel, livenessSource, rebuilt)
  }

  func restore(
    _ saved: (
      index: Int, isExpanding: Bool, candidate: ValueArray?, candidateLevel: Int,
      livenessSource: LiveSource<ValueArray>?, rebuilt: RebuiltState?
    )
  ) {
    index = saved.index
    isExpanding = saved.isExpanding
    candidate = saved.candidate
    candidateLevel = saved.candidateLevel
    livenessSource = saved.livenessSource
    rebuilt = saved.rebuilt
  }
}

struct TracedStep {
  let state: StateRecord
  let action: SpecAction?
  var alias: StateRecord?
}

struct TraceContext {
  let config: ModelConfig
  let options: CheckOptions
  let environment: Environment
  let search: Search
  let current: SearchPosition
  let states: () -> [ValueArray]
  let fingerprintStates: StateList
  let parents: () -> [Int]
  let actions: () -> [String?]
  let stepActions: () -> [SpecAction?]
  let nextActions: [SpecAction]
  let tracedSteps: WeakMap<TraceStep, TracedStep>
  let isTraceRebuilt: Bool
  let isTraceEffectFree: Bool
  let hasExcludedState: () -> Bool
  let hasPostconditions: Bool
  let output: OutputCapture
  let printOutput: ([OutputLine]) throws -> Void
  let forEachInitialState: (@escaping (ValueArray) throws -> Void) throws -> Void
  let findRebuiltInitialState: ((ValueArray) throws -> Bool) throws -> ValueArray?
  let findRebuiltSuccessor: (ValueArray, (Successor) throws -> Bool) throws -> Successor?
  let findSuccessorAction: (ValueArray, (Successor) throws -> Bool) throws -> SpecAction?
}

struct StepSearch {
  var isHeld: Bool
  var stateObject: AnyObject?
  var printedState: ValueArray?
}

struct PositionSearch {
  var isHeld: Bool?
  var stateObject: AnyObject?
  var printedState: ValueArray?
  var drawnFrom: AnyObject?
  var isMissKept: Bool?
}

final class StateObjectToken {}

private let initialRecoveryFailure = "Failed to recover the initial state from its fingerprint."
let nextRecoveryFailure = "Failed to recover the next state from its fingerprint."

// Deviation from TLC: skipping the step's own successor, TLC reports a bug(5) or an NPE.
private func isEqualOnRebuild(_ value: Value, _ other: Value) throws -> Bool {
  do {
    return try isEqualLikeTlc(value, other)
  } catch {
    if try !isSkippedComparison(error) { throw error }
    return false
  }
}

func copyLazyParts(_ value: Value) -> Value {
  guard case .object(let object) = value, hasLazyPart(value) else { return value }
  switch object.kind {
  case .set:
    let set = object.asSet
    let copy = SetValue(set.elements.map(copyLazyParts))
    copy.writtenElements = set.writtenElements
    copy.hash = set.hash
    copy.fingerprint = set.fingerprint
    copy.fpCache = set.fpCache
    copy.costNode = set.costNode
    copy.flags = set.flags
    return .object(copy)
  case .function:
    let fn = object.asFunction
    let copy = FunctionValue(fn.domain, fn.range.map(copyLazyParts))
    copy.hash = fn.hash
    copy.fingerprint = fn.fingerprint
    copy.writtenKeys = fn.writtenKeys
    copy.functionClass = fn.functionClass
    copy.shape = fn.shape
    copy.fpCache = fn.fpCache
    copy.costModel = fn.costModel
    copy.flags = fn.flags
    return .object(copy)
  case .mixedSet:
    let set = object.asMixedSet
    let copy = MixedSetValue(set.elements)
    copy.enumerated = set.enumerated
    copy.isCached = set.isCached
    copy.flags = set.flags
    return .object(copy)
  case .subset:
    let set = object.asSubset
    let cost = set.cost.map {
      SetCost(node: $0.node, charges: $0.charges, isConverted: $0.isConverted)
    }
    let copy = SubsetValue(set.base, cost)
    copy.enumerated = set.enumerated
    copy.isCached = set.isCached
    copy.flags = set.flags
    return .object(copy)
  case .kSubset:
    let set = object.asKSubset
    let cost = set.cost.map {
      SetCost(node: $0.node, charges: $0.charges, isConverted: $0.isConverted)
    }
    let copy = KSubsetValue(set.base, set.size, cost)
    copy.enumerated = set.enumerated
    copy.isCached = set.isCached
    copy.flags = set.flags
    return .object(copy)
  case .functionSet:
    let set = object.asFunctionSet
    let cost = set.cost.map {
      SetCost(node: $0.node, charges: $0.charges, isConverted: $0.isConverted)
    }
    let copy = FunctionSetValue(set.domain, set.range, set.hasFilter, cost)
    copy.enumerated = set.enumerated
    copy.isCached = set.isCached
    copy.flags = set.flags
    return .object(copy)
  case .recordSet:
    let set = object.asRecordSet
    let cost = set.cost.map {
      SetCost(node: $0.node, charges: $0.charges, isConverted: $0.isConverted)
    }
    let copy = RecordSetValue(set.names, set.sets, set.hasFilter, cost)
    copy.enumerated = set.enumerated
    copy.isCached = set.isCached
    copy.flags = set.flags
    return .object(copy)
  case .productSet:
    let set = object.asProductSet
    let cost = set.cost.map {
      SetCost(node: $0.node, charges: $0.charges, isConverted: $0.isConverted)
    }
    let copy = ProductSetValue(set.factors, set.hasFilter, cost)
    copy.enumerated = set.enumerated
    copy.isCached = set.isCached
    copy.flags = set.flags
    return .object(copy)
  case .sequenceSet:
    let set = object.asSequenceSet
    let copy = SequenceSetValue(set.base)
    copy.enumerated = set.enumerated
    copy.isCached = set.isCached
    copy.flags = set.flags
    return .object(copy)
  case .setOperation:
    let set = object.asSetOperation
    let cost = set.cost.map {
      SetCost(node: $0.node, charges: $0.charges, isConverted: $0.isConverted)
    }
    let copy = SetOperationValue(set.operator, set.left, set.right, set.hasFilter, cost)
    copy.enumerated = set.enumerated
    copy.isCached = set.isCached
    copy.flags = set.flags
    return .object(copy)
  case .union:
    let set = object.asUnion
    let cost = set.cost.map {
      SetCost(node: $0.node, charges: $0.charges, isConverted: $0.isConverted)
    }
    let copy = UnionValue(set.base, cost)
    copy.enumerated = set.enumerated
    copy.isCached = set.isCached
    copy.flags = set.flags
    return .object(copy)
  case .filteredSet:
    let set = object.asFilteredSet
    let copy = FilteredSetValue(set.base, set.test)
    copy.isPassObserved = set.isPassObserved
    copy.startPass = set.startPass
    copy.charges = set.charges
    copy.source = set.source
    copy.enumerateCompiled = set.enumerateCompiled
    copy.rebind = set.rebind
    copy.enumerated = set.enumerated
    copy.isCached = set.isCached
    copy.flags = set.flags
    return .object(copy)
  case .lazyFunction:
    return .object(copyLazyValue(object.asLazyFunction))
  default:
    return value
  }
}

private func getContractRecordPairs(_ value: Value) -> [(String, Value)]? {
  guard case .object(let object) = value, object.kind == .function else { return nil }
  let function = object.asFunction
  guard function.functionClass == .record else { return nil }
  let pairs = getWrittenPairs(function)
  var result: [(String, Value)] = []
  result.reserveCapacity(pairs.count)
  for (key, item) in pairs {
    guard case .string(let name) = key else { return nil }
    result.append((name.text, item))
  }
  return result
}

private func formatSwiftAsyncState(_ state: StateRecord, _ trace: SwiftAsyncTrace) throws
  -> String
{
  var fields: [(String, Value)] = []
  for index in 0..<state.names.count {
    let name = state.names[index].text
    let value = state.values[index]
    if trace.frameVariables.contains(name) || trace.hiddenVariables.contains(name)
      || name.hasPrefix("asyncFrame_")
    {
      continue
    }
    if let pairs = getContractRecordPairs(value) {
      for (label, item) in pairs {
        fields.append(("\(name).\(label)", item))
      }
    } else {
      fields.append((name, value))
    }
  }
  for frame in trace.frames {
    guard let frameIndex = state.names.firstIndex(where: { $0.text == frame.variable }),
      let pairs = getContractRecordPairs(state.values[frameIndex])
    else { continue }
    var map: [String: Value] = [:]
    for (field, item) in pairs { map[field] = item }
    guard case .number(let phase)? = map["state"], phase != 0 else { continue }
    for (field, name, defaultPrinted) in frame.locals where !name.hasPrefix("__") {
      if let value = map[field], prettyPrint(try formatValue(value)) != defaultPrinted {
        fields.append(("\(frame.displayName) (call \(frame.callNumber)).\(name)", value))
      }
    }
  }
  let prefix = fields.count == 1 ? "" : "/\\ "
  return try fields.map { "\(prefix)\($0.0) = \(prettyPrint(try formatValue($0.1)))\n" }.joined()
}

private func getSwiftAsyncLabel(_ step: TraceStep, _ trace: SwiftAsyncTrace) -> String? {
  if let name = step.action, let label = trace.actionLabels[name] { return label }
  if let rawLabel = step.label {
    let head = rawLabel.split(separator: " ").first.map(String.init)
    if let head, let label = trace.actionLabels[head] { return label }
  }
  return nil
}

func applyContractTraceFormatting(_ steps: [TraceStep], _ options: CheckOptions) throws {
  let referenceTrace = options.referenceTrace
  let swiftAsyncTrace = options.swiftAsyncTrace
  guard referenceTrace != nil || swiftAsyncTrace != nil else { return }
  for step in steps {
    if let swiftAsyncTrace {
      if let customLabel = getSwiftAsyncLabel(step, swiftAsyncTrace) {
        step.label = customLabel
      }
      step.text = try formatSwiftAsyncState(step.state, swiftAsyncTrace)
    } else if let referenceTrace {
      let fields = (0..<step.state.names.count).map {
        (step.state.names[$0].text, step.state.values[$0])
      }
      if let formatted = try referenceTrace.format(fields) {
        step.text = formatted
      }
    }
  }
}

func createTraceBuilder(_ context: TraceContext) throws -> TraceBuilder {
  TraceBuilder(context)
}

final class TraceBuilder {
  let context: TraceContext
  let config: ModelConfig
  let options: CheckOptions
  let environment: Environment
  let runtime: CheckerRuntime
  let coverage: Coverage?
  let search: Search
  let current: SearchPosition
  let is174: Bool
  let isReducing: Bool
  let isAliasEffectFree: Bool
  var uniqueActionByName: [String: SpecAction?]?

  init(_ context: TraceContext) {
    self.context = context
    config = context.config
    options = context.options
    let environment = context.environment
    self.environment = environment
    runtime = environment.runtime
    coverage = environment.coverage
    search = context.search
    current = context.current
    is174 = runtime.version == .v174
    isReducing = config.view != nil || config.symmetry != nil
    let aliasDefinition = config.alias.flatMap { name in
      environment.definitions.get(name) ?? environment.replacedDefinitions.get(name)
    }
    isAliasEffectFree =
      aliasDefinition == nil
      || !isImpureDefinition(aliasDefinition!, environment, .nonPrintEffect)
  }

  func isTraceRuntimePure() -> Bool {
    context.isTraceEffectFree
      && runtime.printed == 0
      // TLC's MP#printWarning prints the run's first warning again when getTrace reevaluates Init, since its -nowarning hint changes its text.
      && !runtime.hasWarned
      && environment.coverage == nil
      && !context.hasPostconditions
      && options.isContinued != true
      && options.maxSetSize == nil
      && config.symmetry == nil
      && !is174
      && !search.isViewTraced
  }

  func resolvePureStepAction(
    _ recorded: SpecAction?, _ actionName: String?
  ) -> SpecAction? {
    if let recorded { return recorded }
    let nextActions = context.nextActions
    if nextActions.count == 1 { return nextActions[0] }
    guard let actionName, !nextActions.isEmpty else { return nil }
    if uniqueActionByName == nil {
      var table = [String: SpecAction?]()
      for action in nextActions {
        let name = action.name
        if table.keys.contains(name) {
          table[name] = .some(nil)
        } else {
          table[name] = action
        }
      }
      uniqueActionByName = table
    }
    return uniqueActionByName?[actionName] ?? nil
  }

  // Deviation from TLC: StatePrinter fingerprints each state it prints, so an ALIAS that binds a variable to a value such as 1 \ 0 that fails to fingerprint crashes TLC's trace.
  func getAliasState(
    _ alias: String, _ state: State, _ successor: State, _ level: Int,
    _ getBehavior: @escaping () throws -> [ValueArray], _ aliasEnvironment: Environment? = nil
  ) throws -> (result: StateRecord, lines: [OutputLine]) {
    let searchLevel = runtime.getLevel
    let searchBehavior = runtime.getBehavior
    func getAliasLevel(_ state: State) -> Int { level }
    func getAliasBehavior(_ state: State) throws -> [ValueArray] {
      runtime.getLevel = searchLevel
      runtime.getBehavior = searchBehavior
      defer {
        runtime.getLevel = getAliasLevel
        runtime.getBehavior = getAliasBehavior
      }
      return try getBehavior()
    }
    runtime.getLevel = getAliasLevel
    runtime.getBehavior = getAliasBehavior
    defer {
      runtime.getLevel = searchLevel
      runtime.getBehavior = searchBehavior
    }
    return try context.output.captureOutput {
      try search.evaluateAlias(alias, state, successor, aliasEnvironment)
    }
  }

  // TLC's Tool#getState fingerprints each state it rebuilds, which sorts its records in place.
  func hasFingerprint(_ state: ValueArray, _ stored: ValueArray) throws -> Bool {
    let fingerprintState = try search.getFingerprintState(state)
    return try getStateHash(fingerprintState) == getStateHash(stored)
      && isSameState(fingerprintState, stored)
  }

  func rebuildInitialState(_ index: Int, _ currentState: ValueArray?) throws -> Bool {
    try runtime.runWithCurrentState(currentState) {
      var isFound = false
      let stored = context.fingerprintStates.items[index]
      try context.forEachInitialState { state in
        if try self.hasFingerprint(state, stored) { isFound = true }
      }
      return isFound
    }
  }

  func rebuildFrom<Result>(
    _ state: ValueArray, _ level: Int, _ stateObject: AnyObject, _ rebuild: () throws -> Result
  ) rethrows -> Result {
    current.rebuilt = RebuiltState(state: state, level: level)
    return try runtime.runWithStateObject(stateObject, rebuild)
  }

  func runAtState<Result>(
    _ state: ValueArray, _ level: Int, _ evaluate: () throws -> Result
  ) rethrows -> Result {
    let rebuilt = current.rebuilt
    current.rebuilt = RebuiltState(state: state, level: level)
    defer { current.rebuilt = rebuilt }
    return try evaluate()
  }

  func captureAtState<Result>(
    _ state: ValueArray, _ level: Int, _ evaluate: () throws -> Result
  ) throws -> (result: Result, lines: [OutputLine]) {
    try runAtState(state, level) { try context.output.captureOutput(evaluate) }
  }

  // TLC fingerprints a state, which evaluates the VIEW, as StatePrinter prints it.
  func getViewOutput(_ state: ValueArray, _ level: Int) throws -> [OutputLine] {
    guard config.view != nil else { return [] }
    return try captureAtState(state, level) { try search.fingerprintView(state) }.lines
  }

  func formatValues(_ state: ValueArray) throws {
    for index in try search.getTlcOrder() { _ = try formatValue(state[index]) }
  }

  // TLC's ModelChecker#printTraceAndStop reports the error StatePrinter throws as it fingerprints the step it prints.
  func getStateFingerprint(_ state: ValueArray, _ level: Int) throws -> (
    result: TlaEvaluationError?, lines: [OutputLine]
  ) {
    try captureAtState(state, level) {
      do {
        try fingerprintModelState(
          search.getFingerprintState(state), search.getFingerprintOrder())
        return nil
      } catch let error as TlaEvaluationError {
        return error
      }
    }
  }

  // TLC's TLCStateMut#equals compares the values in TLC's order, and SetEnumValue#equals sorts both sets.
  func isEqualState(_ state: ValueArray, _ successor: ValueArray) throws -> Bool {
    for position in try search.getTlcOrder() {
      let value = state[position]
      let isEqual = try isEqualOnRebuild(value, successor[position])
      let error = try runUncounted(coverage) {
        try context.output.captureOutput { try getFingerprintError(copyLazyParts(value)) }.result
      }
      // TLC converts a lazy value as it compares it, so a conversion that throws an EvalException fails the comparison with the fingerprint's error.
      if let error, try isEvalException(error), hasLazyPart(value) { throw error }
      if !isEqual { return false }
    }
    return true
  }

  func runWhileExpanding<Result>(_ index: Int, _ run: () throws -> Result) rethrows -> Result {
    let saved = current.snapshot()
    current.index = index
    current.isExpanding = true
    current.candidate = nil
    defer { current.restore(saved) }
    return try run()
  }

  // Deviation from TLC: Tool#getState bounds a step's successors by -maxSetSize, so TLC can't print a trace past a state with more.
  func findStepAction(
    _ index: Int, _ previous: ValueArray, _ level: Int, _ key: ValueArray,
    _ stepSearch: StepSearch
  ) throws -> (action: SpecAction?, state: ValueArray?) {
    var matchedState: ValueArray?
    func isMatch(_ successor: Successor) throws -> Bool {
      let isFound: Bool
      if stepSearch.isHeld {
        isFound = try isEqualState(key, successor.state)
      } else if try hasFingerprint(successor.state, key) {
        if let printed = stepSearch.printedState {
          isFound = try isEqualState(printed, successor.state)
        } else {
          isFound = true
        }
      } else {
        isFound = false
      }
      if isFound { matchedState = successor.state }
      return isFound
    }
    let action = try runWhileExpanding(index) {
      try rebuildFrom(previous, level, stepSearch.stateObject ?? StateObjectToken()) {
        try context.findSuccessorAction(previous, isMatch)
      }
    }
    return (action, matchedState)
  }

  func findSuccessorWithFingerprint(
    _ state: ValueArray, _ source: Int, _ level: Int, _ target: Int,
    _ lines: SharedList<OutputLine>? = nil
  ) throws -> Successor? {
    try runWhileExpanding(source) {
      try rebuildFrom(state, level, StateObjectToken()) {
        let found = try context.output.captureOutput {
          try context.findRebuiltSuccessor(state) { candidate in
            try self.hasFingerprint(candidate.state, self.context.fingerprintStates.items[target])
          }
        }
        lines?.items.append(contentsOf: found.lines)
        return found.result
      }
    }
  }

  func getPathStates(_ path: [Int], _ lines: SharedList<OutputLine>? = nil) throws -> [Successor] {
    let registers = runtime.registers.copy()
    let namedRegisters = runtime.namedRegisters.copy()
    let properties = runtime.properties.copy()
    let states = context.states()
    func rebuildSteps() throws -> [Successor] {
      let rebuiltInitial = try context.output.captureOutput { () throws -> ValueArray? in
        if isReducing || isImpure(environment) {
          return try runtime.runWithCurrentState(nil) {
            try context.findRebuiltInitialState { state in
              try self.hasFingerprint(state, self.context.fingerprintStates.items[path[0]])
            }
          }
        }
        return states[path[0]]
      }
      lines?.items.append(contentsOf: rebuiltInitial.lines)
      guard let initial = rebuiltInitial.result else { return [] }
      var innerSteps = [Successor(state: initial, action: nil)]
      for position in 1..<path.count {
        let previous = innerSteps[position - 1].state
        if path[position - 1] == path[position] {
          innerSteps.append(Successor(state: previous, action: "Stuttering"))
          continue
        }
        guard
          let successor = try findSuccessorWithFingerprint(
            previous, path[position - 1], position, path[position], lines)
        else { break }
        innerSteps.append(successor)
      }
      return innerSteps
    }
    let steps = try runWithScratchFiles(runtime.files) {
      try runtime.runWithNewRandom(rebuildSteps)
    }
    runtime.registers = registers
    runtime.namedRegisters = namedRegisters
    runtime.properties = properties
    return steps
  }

  func getIndexPath(_ index: Int) -> [Int] {
    let parents = context.parents()
    var path: [Int] = []
    var position = index
    while position != -1 {
      path.append(position)
      position = parents[position]
    }
    return path.reversed()
  }

  // Deviation from TLC: getTrace leaves a rebuilt state current and misses a random initial one.
  func rebuildPath(_ index: Int, _ currentState: ValueArray? = nil) throws {
    let currentState = try currentState ?? runtime.getCurrentState()
    let path = getIndexPath(index)
    if path.isEmpty { return }
    let states = context.states()
    // Deviation from TLC: it fingerprints the current state to seed getTrace's random, so a VIEW that reads Trace recurses until its stack overflows.
    let isSeeded = !search.isViewTraced
    // TLC's ConcurrentTLCTrace#getTrace swaps in a new random and back, and each seeds itself from the current state, which fingerprints it.
    if isSeeded { _ = try runtime.runWithCurrentState(currentState, runtime.getRandom) }
    try runtime.runWithNewRandom {
      _ = try rebuildInitialState(path[0], currentState)
      for position in 1..<path.count {
        let source = path[position - 1]
        _ = try findStepAction(
          source, states[source], position, context.fingerprintStates.items[path[position]],
          StepSearch(isHeld: false))
      }
      let rebuiltCurrent = path.count > 1 ? states[path[path.count - 2]] : currentState
      if isSeeded { _ = try runtime.runWithCurrentState(rebuiltCurrent, runtime.getRandom) }
    }
  }

  func getTrace(
    _ index: Int, _ lastSuccessor: Successor? = nil, _ traceOptions: TraceOptions = TraceOptions()
  ) throws -> Behavior {
    let path = getIndexPath(index)
    let skipPathRebuild =
      isTraceRuntimePure()
      && (!search.isConstrained || !context.hasExcludedState())
      && traceOptions.incomplete == nil
    let rebuiltSteps =
      isReducing && path.count > 1 && !skipPathRebuild ? try getPathStates(path) : []
    // Deviation from TLC: it fails with a TLC bug(2) or bug(4) when a step it rebuilds draws differently or reads a TLCGet value the search changed, where tla-swift prints the states the search found, labeled only by an action that still yields them.
    let isRebuilt = rebuiltSteps.count == path.count
    let isSearchPath = isReducing && !isRebuilt && !skipPathRebuild
    let states = context.states()
    let actions = context.actions()
    let steps =
      isRebuilt
      ? rebuiltSteps
      : path.map { position in Successor(state: states[position], action: actions[position]) }
    var options = traceOptions
    options.isSearchPath = isSearchPath
    let behavior: Behavior
    if let lastSuccessor {
      options.known = 2
      behavior = try toTrace(steps + [lastSuccessor], path, options)
    } else {
      behavior = try toTrace(steps, path, options)
    }
    try applyContractTraceFormatting(behavior.trace, self.options)
    return behavior
  }

  // TLC's SetOfRcdsValue#toString sizes each component as it prints the state, which -coverage counts.
  func getChargedText(_ record: StateRecord) -> String? {
    guard coverage != nil, !is174, options.isViewPrinted != true else { return nil }
    do {
      return try formatState(record)
    } catch is TlaEvaluationError {
      return nil
    } catch {
      return nil
    }
  }

  func getStateTrace(_ index: Int, _ traceOptions: TraceOptions = TraceOptions()) throws -> Behavior
  {
    if context.parents()[index] != -1 { return try getTrace(index, nil, traceOptions) }
    let state = context.states()[index]
    if traceOptions.incomplete != nil {
      let traced = try toTrace([Successor(state: state, action: nil)], [index], traceOptions)
      return Behavior(trace: traced.trace, traceOutput: [], traceFailure: traced.traceFailure)
    }
    // TLC's StatePrinter fingerprints the search's own initial state, which TLCStateMut#fingerPrint sorted in place.
    let printedFingerprint =
      search.isFingerprintedFirst && !is174 ? try getStateFingerprint(state, 1) : nil
    let isRecorded =
      config.view != nil && !is174 && options.isViewPrinted != true && !isTraceRuntimePure()
    var printedOutput: [OutputLine] = []
    if !is174 {
      if isRecorded {
        printedOutput.append(
          contentsOf: try captureAtState(state, 1) { try formatValues(state) }.lines)
      }
      printedOutput.append(
        contentsOf: try printedFingerprint?.lines ?? getViewOutput(state, 1))
    }
    var traceOutput: [OutputLine] = []
    if !is174 && traceOptions.isPrintedOnly != true {
      traceOutput.append(contentsOf: try getViewOutput(state, 1))
      traceOutput.append(
        contentsOf: try context.output.captureOutput { try rebuildInitialState(index, nil) }.lines)
    }
    if let error = printedFingerprint?.result {
      return Behavior(
        trace: [], traceOutput: traceOutput, traceFailure: try getTraceFailure(error, []))
    }
    let record = try search.toRecord(state)
    let aliasOutput = printedOutput.isEmpty ? nil : printedOutput
    guard let alias = config.alias, traceOptions.isPrintedOnly != true else {
      // TLC's setErrState clears the current state, and printTrace makes none current for an initial state.
      if !is174 { runtime.keepStateObject(state, nil) }
      let step = TraceStep(
        action: nil, label: nil, state: record, text: getChargedText(record),
        aliasOutput: aliasOutput)
      try applyContractTraceFormatting([step], options)
      return Behavior(trace: [step], traceOutput: traceOutput)
    }
    let aliased = try getAliasState(alias, state, state, 1) { [state] }
    let traced = TraceStep(
      action: nil, label: nil, state: record, text: getChargedText(record),
      aliasOutput: aliasOutput)
    try applyContractTraceFormatting([traced], options)
    context.tracedSteps.set(traced, TracedStep(state: record, action: nil, alias: aliased.result))
    return Behavior(trace: [traced], traceOutput: traceOutput + aliased.lines)
  }

  func getIncompleteStep(
    _ incomplete: State, _ level: Int, _ step: TraceStepFields, _ action: SpecAction?
  ) throws -> TraceStep {
    let state = try search.toRecord(incomplete)
    let aliased = try config.alias.map {
      try getAliasState($0, incomplete, incomplete, level) { [] }
    }
    let traceStep = TraceStep(
      action: step.action, label: step.label, state: aliased?.result ?? state,
      output: step.output,
      aliasOutput: aliased.flatMap { $0.lines.isEmpty ? nil : $0.lines })
    try applyContractTraceFormatting([traceStep], options)
    context.tracedSteps.set(traceStep, TracedStep(state: state, action: action))
    return traceStep
  }

  func getPathSteps(_ path: [Int]) throws -> [Successor] {
    let lines = SharedList<OutputLine>()
    let steps = try getPathStates(path, lines)
    if steps.count < path.count { try context.printOutput(lines.items) }
    if steps.isEmpty { throw TlaEvaluationError(initialRecoveryFailure) }
    if steps.count < path.count { throw TlaEvaluationError(nextRecoveryFailure) }
    return steps
  }
}
