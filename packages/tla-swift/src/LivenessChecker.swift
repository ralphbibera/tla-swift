/// tla-ts src/liveness-checker.ts

final class LiveSuccessor<StateType> {
  var index: Int
  let state: StateType
  let action: SpecAction?

  init(index: Int, state: StateType, action: SpecAction? = nil) {
    self.index = index
    self.state = state
    self.action = action
  }
}

struct LiveSource<StateType> {
  let index: Int
  let state: StateType
  let level: Int
}

struct Lasso {
  let prefix: [Int]
  let cycle: [Int]
  let isCycleConstrained: Bool
}

final class LivenessChecker: PeriodicGraph {
  private let expansion: LivenessCheckerExpansion
  private let graph: LiveGraph<State>
  private let properties: [TemporalProperty]
  let solutions: [Solution]
  var isShared: Bool { graph.evaluation.isShared }
  /// Whether withLivenessExitCode of exit-codes.ts wraps the checks.
  var hasErrorExitCode = false

  fileprivate init(
    _ expansion: LivenessCheckerExpansion, _ graph: LiveGraph<State>,
    _ properties: [TemporalProperty], _ solutions: [Solution]
  ) {
    self.expansion = expansion
    self.graph = graph
    self.properties = properties
    self.solutions = solutions
  }

  private func withExitCode<Result>(_ run: () throws -> Result) throws -> Result {
    hasErrorExitCode ? try withErrorExitCode(run) : try run()
  }

  var branches: Int { graph.branches }
  var isTakingSteps: Bool { expansion.takers.contains { !$0.isEmpty } }

  func addInitialState(_ index: Int, _ state: State, _ replay: Environment? = nil) throws {
    try expansion.traceWith(replay) { try graph.addInitialState(index, state) }
  }

  func addState(
    _ index: Int, _ state: State, _ successors: [LiveSuccessor<State>],
    _ replay: Environment? = nil, _ isExpanded: Bool = false
  ) throws -> [Int]? {
    try withExitCode { try addCheckedState(index, state, successors, replay, isExpanded) }
  }

  private func addCheckedState(
    _ index: Int, _ state: State, _ successors: [LiveSuccessor<State>],
    _ replay: Environment?, _ isExpanded: Bool
  ) throws -> [Int]? {
    expansion.startExpansion(state)
    expansion.isTaken =
      isExpanded && replay == nil && !expansion.hasFailedStep
      && successors.allSatisfy { $0.action != nil }
    if expansion.isTaken && !expansion.firstActions.isEmpty {
      for successor in successors {
        expansion.indexes[ObjectIdentifier(successor.state)] = successor.index
        if let action = successor.action, expansion.firstActions.contains(ObjectIdentifier(action))
        {
          expansion.firstSteps[ObjectIdentifier(action)] = successor.index
        }
      }
    }
    let result = try expansion.traceWith(replay) {
      try graph.addState(index, state, successors, replay != nil)
    }
    expansion.isTaken = false
    expansion.firstSteps.removeAll(keepingCapacity: true)
    expansion.indexes.removeAll(keepingCapacity: true)
    return result
  }

  func takeStep(_ state: State, _ next: State, _ action: SpecAction) throws {
    try withExitCode { try takeCheckedStep(state, next, action) }
  }

  private func takeCheckedStep(_ state: State, _ next: State, _ action: SpecAction) throws {
    expansion.startExpansion(state)
    if expansion.hasFailedStep { return }
    let id = ObjectIdentifier(action)
    if expansion.firstActions.contains(id) {
      expansion.stepCounts[id, default: 0] += 1
    }
    do {
      for taker in expansion.enabledTakers.get(id) ?? [] {
        if try !isUnchangedStep(taker.atom, state, next, expansion.environment) {
          expansion.enabled[taker.position] = 1
        }
      }
    } catch is TlaEvaluationError {
      // TLC compares a fair action's subscript in Worker#doNextCheckLiveness, after the expansion, so addState fails there.
      expansion.hasFailedStep = true
    }
  }

  func storeSuccessors(_ index: Int, _ state: State, _ successors: [LiveSuccessor<State>]) throws {
    try graph.storeSuccessors(index, state, successors)
  }

  func storeState(_ pending: Int, _ index: Int) { graph.storeState(pending, index) }
  func getStateCounts() -> [Int] { graph.getStateCounts() }
  func findViolation() throws -> Lasso? {
    try withExitCode { try graph.findViolation() }
  }

  func getViolatedProperties(
    _ path: [State], _ cycleStart: Int, _ onFailure: (TlaEvaluationError) throws -> Void
  ) throws -> [String] {
    try withExitCode {
      try livenessCheckerGetViolatedProperties(
        properties, path, cycleStart, expansion.environment, onFailure)
    }
  }
}

private final class LivenessCheckerExpansion {
  let environment: Environment
  let liveAtoms: [LiveAtom]
  let takers: [[SpecAction]]
  let enabledTakers: OrderedMap<ObjectIdentifier, [EnabledTaker]>
  let firstTakers: [SpecAction?]
  let firstActions: Set<ObjectIdentifier>
  var tracing: Tracing
  var state: State?
  var isTaken = false
  var hasFailedStep = false
  var enabled: [UInt8]
  var stepCounts: [ObjectIdentifier: Int] = [:]
  var firstSteps: [ObjectIdentifier: Int] = [:]
  var indexes: [ObjectIdentifier: Int] = [:]

  init(
    _ environment: Environment, _ tracing: Tracing, _ liveAtoms: [LiveAtom],
    _ takers: [[SpecAction]], _ enabledTakers: OrderedMap<ObjectIdentifier, [EnabledTaker]>,
    _ firstTakers: [SpecAction?]
  ) {
    self.environment = environment
    self.tracing = tracing
    self.liveAtoms = liveAtoms
    self.takers = takers
    self.enabledTakers = enabledTakers
    self.firstTakers = firstTakers
    firstActions = Set(firstTakers.compactMap { $0.map(ObjectIdentifier.init) })
    enabled = [UInt8](repeating: 0, count: liveAtoms.count)
  }

  func startExpansion(_ state: State) {
    if self.state === state { return }
    self.state = state
    hasFailedStep = false
    for position in enabled.indices { enabled[position] = 0 }
    stepCounts.removeAll(keepingCapacity: true)
  }

  func holds(_ position: Int, _ state: State, _ next: State) throws -> Bool {
    let atom = liveAtoms[position]
    if isTaken && state === self.state && !takers[position].isEmpty {
      return enabled[position] == 1
    }
    let first = firstTakers[position]
    // TLC's LNAction.eval tests the step against the action's set again, which compares only equal values when the set held just this step.
    if let first, case .action(let action) = atom,
      isTaken, state === self.state,
      stepCounts[ObjectIdentifier(first)] == 1,
      firstSteps[ObjectIdentifier(first)] == indexes[ObjectIdentifier(next)]
    {
      return try !isUnchangedStep(action, state, next, environment)
    }
    switch atom {
    case .action(let action): return try tracing.atoms.holdsAction(action, state, next)
    case .state, .enabled: return try tracing.atoms.holdsState(atom.liveExpression, state)
    }
  }

  func traceWith<Result>(_ replay: Environment?, _ run: () throws -> Result) rethrows -> Result {
    guard let replay else { return try run() }
    tracing.atoms = getInterpretedAtoms(replay)
    tracing.replay = replay
    defer {
      tracing.atoms = getInterpretedAtoms(environment)
      tracing.replay = nil
    }
    return try run()
  }
}

struct EnabledTaker {
  let position: Int
  let atom: LiveAction
}

struct TraceViolation {
  let positions: [Int]
  let cyclePosition: Int
  let backPosition: Int?
  let properties: [String]
  let failures: [TlaEvaluationError]
}

final class LivenessChecks {
  let solutions: [Solution]
  private let properties: [TemporalProperty]
  private let environment: Environment
  private let atoms: LiveAtoms<State>
  private let isShared: Bool

  fileprivate init(
    _ solutions: [Solution], _ properties: [TemporalProperty], _ environment: Environment,
    _ atoms: LiveAtoms<State>, _ isShared: Bool
  ) {
    self.solutions = solutions
    self.properties = properties
    self.environment = environment
    self.atoms = atoms
    self.isShared = isShared
  }

  func findTraceViolation(
    _ trace: [State], _ getFingerprint: @escaping (State) throws -> UInt64,
    _ fingerprintView: ((State) throws -> Void)?
  ) throws -> TraceViolation? {
    guard
      let lasso = try findTraceLasso(
        trace, getFingerprint, solutions, atoms, isShared, fingerprintView)
    else { return nil }
    var failures: [TlaEvaluationError] = []
    let violated = try livenessCheckerGetViolatedProperties(
      properties, lasso.positions.map { trace[$0] }, lasso.cyclePosition - 1, environment
    ) { failures.append($0) }
    return TraceViolation(
      positions: lasso.positions, cyclePosition: lasso.cyclePosition,
      backPosition: lasso.backPosition, properties: violated, failures: failures)
  }
}

protocol PeriodicGraph: AnyObject {
  var branches: Int { get }
  func getStateCounts() -> [Int]
  func findViolation() throws -> Lasso?
}

struct SearchGraph<StateType> {
  let getFingerprint: (LiveSuccessor<StateType>) throws -> Int
  let getLevel: (Int) throws -> Int
  var isChargedSame: ((StateType, StateType) throws -> Bool)? = nil
  var fingerprintView: ((StateType) throws -> Void)? = nil
  let forEachActionSuccessors:
    (
      LiveSource<StateType>, ([LiveSuccessor<StateType>]) throws -> Void, Environment?
    ) throws -> Void
  var getGraphState: ((Int, StateType, Int) throws -> GraphState)? = nil
}

private struct Tracing {
  var atoms: LiveAtoms<State>
  var replay: Environment?
}

struct LiveEvaluation<StateType> {
  let holds: (Int, StateType, StateType) throws -> Bool
  var holdsStep: ((StateType, StateType, inout [Int8]) throws -> Void)? = nil
  let isShared: Bool
  let isLevelRead: Bool
  let isSame: (StateType, StateType) throws -> Bool
  let setSource: (LiveSource<StateType>?) -> Void
}

final class Pool<Element: FixedWidthInteger> {
  @exclusivity(unchecked) var data: [Element]
  @exclusivity(unchecked) var length = 0
  let create: (Int) -> [Element]

  init(_ create: @escaping (Int) -> [Element]) {
    data = create(1024)
    self.create = create
  }
}

typealias LivenessCheckerCheck<StateType> = (StateType, inout [Int8], Int, StateType?) throws ->
  Bool

enum NodeChecks<StateType> {
  case checks([LivenessCheckerCheck<StateType>])
  case literals([Int])
}

struct BehaviorChecks<StateType> {
  let states: [LivenessCheckerCheck<StateType>]
  let actions: [LivenessCheckerCheck<StateType>]
  let nodes: [NodeChecks<StateType>]
}

struct NodeLists {
  let first: Pool<Int>
  let last: Pool<Int>
}

final class LivenessCheckerBehaviorGraph<StateType> {
  let solution: Solution
  let checks: BehaviorChecks<StateType>
  let actionIds: [Int]
  let nodeStates = createPool { [Int](repeating: 0, count: $0) }
  let nodeTableaux = createPool { [Int](repeating: 0, count: $0) }
  let edgeStarts = createPool(createNodes)
  let edgeCounts = createPool { [Int](repeating: 0, count: $0) }
  let selfEdges = createPool { [Int](repeating: 0, count: $0) }
  let edgeTargets = createPool { [Int](repeating: 0, count: $0) }
  let edgeActions = createPool { [Int32](repeating: 0, count: $0) }
  let fulfillments: [UInt8]
  // TLC keeps state checks per (fingerprint, tableau node), as states a VIEW or SYMMETRY merges can disagree on them.
  let nodeResults = createPool { [Int32](repeating: 0, count: $0) }
  @exclusivity(unchecked) var stateResults: [Int32]
  @exclusivity(unchecked) var initial: [Int] = []
  let storedNodes = createNodeLists()
  let pendingNodes = createNodeLists()
  let nextSiblings = createPool(createNodes)
  @exclusivity(unchecked) var scannedState = noNode
  @exclusivity(unchecked) var lastScanned = noNode
  @exclusivity(unchecked) var scannedNodes: [Int]
  let isDone = createPool { [UInt8](repeating: 0, count: $0) }
  @exclusivity(unchecked) var stateCount = 0
  @exclusivity(unchecked) var errorNode: Int?
  @exclusivity(unchecked) var writer: LivenessWriter?

  init(
    _ solution: Solution, _ checks: BehaviorChecks<StateType>, _ actionIds: [Int],
    _ fulfillments: [UInt8]
  ) {
    self.solution = solution
    self.checks = checks
    self.actionIds = actionIds
    self.fulfillments = fulfillments
    scannedNodes = createNodes(solution.tableau?.nodes.count ?? 0)
    stateResults = [Int32](repeating: 0, count: (solution.stateChecks.count + 31) >> 5)
  }
}

private func containsAlways(_ expression: LiveExpression) -> Bool {
  switch expression {
  case .unary(let unary):
    return unary.kind == .always || containsAlways(unary.body)
  case .junction(let junction):
    return junction.operands.contains(where: containsAlways)
  default:
    return false
  }
}

func isEmptyModel(_ model: ErrorModel) -> Bool {
  model.eventuallyAlways.isEmpty && model.infinitelyOftenStates.isEmpty
    && model.infinitelyOftenActions.isEmpty
}

func isCycleConstrained(_ solution: Solution) -> Bool {
  solution.promises.contains { containsAlways($0.body) }
    || solution.models.contains { !isEmptyModel($0) }
}

// TLC's SetOfStates#put0 skips a state that TLCStateMut#equals fails to compare with a TLCRuntimeException.
func isSkippedComparison(_ error: any Error) throws -> Bool {
  guard let error = error as? TlaEvaluationError,
    !(error is TlaStackOverflowError), !(error is TlaSetBoundError),
    !isVirtualMachineError(error)
  else { return false }
  return try !isEvalException(error)
}

private func livenessCheckerIsSameState(_ left: State, _ right: State) throws -> Bool {
  do {
    for (position, value) in left.enumerated() {
      guard position < right.length else { return false }
      if try !isSameValue(value, right[position]) { return false }
    }
    return true
  } catch {
    if try !isSkippedComparison(error) { throw error }
    return false
  }
}

func removeRepeats(_ path: [Int]) -> [Int] {
  path.enumerated().compactMap { position, node in
    position == 0 || path[position - 1] != node ? node : nil
  }
}

func createPool<Element: FixedWidthInteger>(_ create: @escaping (Int) -> [Element]) -> Pool<Element>
{
  Pool(create)
}

func reservePool<Element>(_ pool: Pool<Element>, _ end: Int) {
  if end > pool.data.count {
    var data = pool.create(max(2 * pool.data.count, end))
    data.replaceSubrange(0..<pool.data.count, with: pool.data)
    freeArray(&pool.data)
    pool.data = data
  }
  pool.length = max(pool.length, end)
}

func setPoolValue<Element>(_ pool: Pool<Element>, _ offset: Int, _ value: Element) {
  reservePool(pool, offset + 1)
  pool.data[offset] = value
}

func writeToPool<Element>(_ pool: Pool<Element>, _ offset: Int, _ values: [Element]) {
  reservePool(pool, offset + values.count)
  for position in values.indices {
    pool.data[offset + position] = values[position]
  }
}

func getActionWords(_ solution: Solution) -> Int {
  Int(UInt32(truncatingIfNeeded: solution.actionChecks.count + 31) >> 5)
}

func createMask(_ words: Int, _ positions: [Int]) -> [Int32] {
  var mask = [Int32](repeating: 0, count: words)
  for position in positions { mask[position >> 5] |= 1 << (position & 31) }
  return mask
}

func hasActions(_ actions: [Int32], _ offset: Int, _ mask: [Int32]) -> Bool {
  for word in mask.indices {
    if (actions[offset + word] & mask[word]) != mask[word] { return false }
  }
  return true
}

let noNode = -1

func createNodes(_ length: Int) -> [Int] {
  [Int](repeating: noNode, count: length)
}

let unwritten = -1

func isWritten<StateType>(_ behavior: LivenessCheckerBehaviorGraph<StateType>, _ node: Int) -> Bool
{
  behavior.edgeStarts.data.indices.contains(node) && behavior.edgeStarts.data[node] != unwritten
}

func getNodeSuccessors<StateType>(
  _ behavior: LivenessCheckerBehaviorGraph<StateType>, _ node: Int
) -> ArraySlice<Int> {
  let start = behavior.edgeStarts.data[node]
  let count = behavior.edgeCounts.data[node]
  if count == 0 { return [] }
  return behavior.edgeTargets.data[start..<(start + count)]
}

func getStateResult<StateType>(
  _ behavior: LivenessCheckerBehaviorGraph<StateType>, _ node: Int, _ position: Int
) -> Bool {
  (behavior.nodeResults.data[node * behavior.stateResults.count + (position >> 5)]
    & (1 << (position & 31))) != 0
}

func setStateResults<StateType>(_ behavior: LivenessCheckerBehaviorGraph<StateType>, _ node: Int) {
  let count = behavior.stateResults.count
  let start = node * count
  behavior.nodeResults.data.replaceSubrange(start..<(start + count), with: behavior.stateResults)
}

@discardableResult
func pushNode<StateType>(
  _ behavior: LivenessCheckerBehaviorGraph<StateType>, _ state: Int, _ tableauNode: Int
) -> Int {
  let node = behavior.nodeStates.length
  setPoolValue(behavior.nodeStates, node, state)
  setPoolValue(behavior.nodeTableaux, node, tableauNode)
  setPoolValue(behavior.edgeStarts, node, unwritten)
  setPoolValue(behavior.edgeCounts, node, 0)
  setPoolValue(behavior.selfEdges, node, noNode)
  setPoolValue(behavior.nextSiblings, node, noNode)
  reservePool(behavior.nodeResults, (node + 1) * behavior.stateResults.count)
  return node
}

private func createNodeLists() -> NodeLists {
  NodeLists(first: createPool(createNodes), last: createPool(createNodes))
}

func getFirstNode<StateType>(_ behavior: LivenessCheckerBehaviorGraph<StateType>, _ state: Int)
  -> Int
{
  let first = state < 0 ? behavior.pendingNodes.first : behavior.storedNodes.first
  let position = state < 0 ? -2 - state : state
  return first.data.indices.contains(position) ? first.data[position] : noNode
}

func getStateNodes<StateType>(
  _ behavior: LivenessCheckerBehaviorGraph<StateType>, _ state: Int
) -> [Int] {
  var nodes: [Int] = []
  var node = getFirstNode(behavior, state)
  while node != noNode {
    nodes.append(node)
    node = behavior.nextSiblings.data[node]
  }
  return nodes
}

let successorCapacity = 16

private final class ReplayedSuccessorSet {
  let callStack: CallStack
  let order: [Int]
  var states: [State] = []
  var keys: [Int] = []
  var slots = [Int](repeating: 0, count: successorCapacity)
  var count = 0

  init(_ callStack: CallStack, _ order: [Int]) {
    self.callStack = callStack
    self.order = order
  }

  func isSameReplayed(_ state: State, _ stored: State) throws -> Bool {
    let outerSets = setTrace.sets
    for index in order {
      let receivers = ValueArray([state[index]])
      setTrace.sets = receivers
      defer { setTrace.sets = outerSets }
      do {
        if try !isEqualLikeTlc(state[index], stored[index]) { return false }
      } catch {
        let sources = getValueSources(callStack, receivers.items.map(Optional.some))
        if !sources.isEmpty && isFingerprintedError(error), let error = error as? TlaError {
          callStack.expressions.removeAll()
          callStack.isFrozen = true
          callStack.fingerprint = FingerprintFailure(sources: sources, reason: try error.message)
          throw error
        }
        if try !isSkippedComparison(error) { throw error }
        return false
      }
    }
    return true
  }

  func insert(_ position: Int) throws {
    var slot = keys[position] % slots.count
    while true {
      let entry = slots[slot]
      if entry == 0 {
        slots[slot] = position + 1
        count += 1
        return
      }
      if try isSameReplayed(states[position], states[entry - 1]) { return }
      slot = (slot + 1) % slots.count
    }
  }

  func add(_ state: State, _ fingerprint: UInt64) throws {
    if count >= slots.count >> 1 {
      let old = slots
      slots = [Int](repeating: 0, count: 2 * old.count + 1)
      count = 0
      for entry in old where entry != 0 { try insert(entry - 1) }
    }
    states.append(state)
    keys.append(Int(Int32(truncatingIfNeeded: fingerprint) & 0x7fff_ffff))
    try insert(states.count - 1)
  }
}

// TLC's ModelChecker replays a failed step into a new SetOfStates. Its CallStackTool gives values their source, so a comparison that fails on a sourced value escapes SetOfStates#put0 as a FingerprintException.
func createReplayedSuccessorSet(
  _ callStack: CallStack, _ order: [Int]
) -> (State, UInt64) throws -> Void {
  ReplayedSuccessorSet(callStack, order).add
}

let sccMarker = -42
let unvisited = -1
let maximumLink = 0x7fff_ffff

struct ScopedExpression {
  let expression: Expression
  let scope: Scope?
}

private func getLiveFormula(
  _ properties: [TemporalProperty], _ temporals: [ScopedExpression], _ environment: Environment
) throws -> LiveExpression {
  let fairness = try temporals.map { try toLiveExpression($0.expression, $0.scope, environment) }
  let negations = try properties.map { property -> LiveExpression in
    .unary(
      createUnary(.not, try toLiveExpression(property.expression, property.scope, environment)))
  }
  let violation = negations.count == 1 ? negations[0] : .junction(createJunction(.or, negations))
  return fairness.isEmpty ? violation : .junction(createJunction(.and, fairness + [violation]))
}

enum LiveAtom: Hashable {
  case state(LiveState)
  case enabled(LiveEnabled)
  case action(LiveAction)

  var identity: ObjectIdentifier {
    switch self {
    case .state(let atom): return ObjectIdentifier(atom)
    case .enabled(let atom): return ObjectIdentifier(atom)
    case .action(let atom): return ObjectIdentifier(atom)
    }
  }

  var liveExpression: LiveExpression {
    switch self {
    case .state(let atom): return .state(atom)
    case .enabled(let atom): return .enabled(atom)
    case .action(let atom): return .action(atom)
    }
  }

  static func == (_ left: LiveAtom, _ right: LiveAtom) -> Bool { left.identity == right.identity }
  func hash(into hasher: inout Hasher) { hasher.combine(identity) }
}

private func getAtomExpressions(_ atom: LiveAtom) -> [ScopedExpression] {
  switch atom {
  case .state(let atom):
    return [ScopedExpression(expression: atom.expression, scope: atom.scope)]
  case .enabled(let atom):
    return [ScopedExpression(expression: atom.step, scope: atom.scope)]
  case .action(let atom):
    return [atom.expression, atom.`subscript`].compactMap { inner in
      inner.map { ScopedExpression(expression: $0, scope: atom.scope) }
    }
  }
}

private func collectAtoms(
  _ expression: LiveExpression, _ atoms: OrderedMap<ObjectIdentifier, LiveAtom>
) {
  switch expression {
  case .boolean: return
  case .state(let atom): atoms.set(ObjectIdentifier(atom), .state(atom))
  case .enabled(let atom): atoms.set(ObjectIdentifier(atom), .enabled(atom))
  case .action(let atom): atoms.set(ObjectIdentifier(atom), .action(atom))
  case .junction(let junction):
    for operand in junction.operands { collectAtoms(operand, atoms) }
  case .unary(let unary): collectAtoms(unary.body, atoms)
  }
}

func getLiveAtoms(_ solutions: [Solution]) -> [LiveAtom] {
  let atoms = OrderedMap<ObjectIdentifier, LiveAtom>()
  for solution in solutions {
    let states = solution.tableau?.nodes.flatMap { $0.statePredicates } ?? []
    for check in solution.stateChecks + solution.actionChecks + states {
      collectAtoms(check, atoms)
    }
  }
  return atoms.entries.map { $0.value }
}

func getStepAtoms(_ solutions: [Solution]) -> OrderedSet<LiveAtom> {
  let atoms = OrderedSet<LiveAtom>()
  for solution in solutions {
    for check in solution.actionChecks {
      let atom: LiveExpression
      if case .unary(let unary) = check, unary.kind == .not {
        atom = unary.body
      } else {
        atom = check
      }
      if case .action(let action) = atom, action.enabled == nil { atoms.add(.action(action)) }
    }
  }
  return atoms
}

private func getCheckedAtoms(_ formula: LiveExpression) -> [ScopedExpression] {
  let formulaAtoms = OrderedMap<ObjectIdentifier, LiveAtom>()
  collectAtoms(formula, formulaAtoms)
  return formulaAtoms.entries.flatMap { getAtomExpressions($0.value) }
}

private func isSharingResults(_ formula: LiveExpression, _ environment: Environment) -> Bool {
  if environment.coverage != nil { return false }
  let checked = getCheckedAtoms(formula)
  return checked.allSatisfy { $0.scope == nil }
    ? !isExpressionImpure(checked.map { $0.expression }, environment, .repeated)
    : !hasRepeatedEffects(environment)
}

private func isReadingLevel(_ formula: LiveExpression, _ environment: Environment) -> Bool {
  let checked = getCheckedAtoms(formula)
  return checked.allSatisfy { $0.scope == nil }
    ? isExpressionImpure(checked.map { $0.expression }, environment, .leveled)
    : environment.facts.ids.entries.contains { entry in
      isImpureDefinition(environment.facts.definitions[entry.value], environment, .leveled)
    }
}

// TLC translates each property again, which evaluates its constant parts again.
private func livenessCheckerGetViolatedProperties(
  _ properties: [TemporalProperty], _ path: [State], _ cycleStart: Int,
  _ environment: Environment, _ onFailure: (TlaEvaluationError) throws -> Void
) throws -> [String] {
  let names = OrderedMap<[UInt16], String>()
  for property in properties {
    do {
      if try !evaluateOnLasso(
        toLiveExpression(property.expression, property.scope, environment),
        path, cycleStart, 0, getInterpretedAtoms(environment))
      {
        names.set(Array(property.name.utf16), property.name)
      }
    } catch let error as TlaEvaluationError {
      try onFailure(error)
    }
  }
  return names.entries.map { $0.value }
}

func createLivenessChecks(
  _ properties: [TemporalProperty], _ temporals: [ScopedExpression], _ environment: Environment
) throws -> LivenessChecks? {
  if properties.isEmpty { return nil }
  let formula = try getLiveFormula(properties, temporals, environment)
  let solutions = try getSolutions(formula)
  let atoms = getInterpretedAtoms(environment)
  let isShared = isSharingResults(formula, environment)
  return LivenessChecks(solutions, properties, environment, atoms, isShared)
}

func getStepTakers(
  _ liveAtoms: [LiveAtom], _ actions: [SpecAction]?, _ environment: Environment
) throws -> ([[SpecAction]], OrderedMap<ObjectIdentifier, [EnabledTaker]>, [SpecAction?]) {
  var takers = liveAtoms.map { _ in [SpecAction]() }
  var firstTakers = liveAtoms.map { _ in nil as SpecAction? }
  let enabledTakers = OrderedMap<ObjectIdentifier, [EnabledTaker]>()
  for atom in liveAtoms {
    guard let actions, case .action(let actionAtom) = atom,
      let enabled = actionAtom.enabled, enabled.step.kind == .angleAction,
      enabled.step.action === actionAtom.expression,
      enabled.step.`subscript` === actionAtom.`subscript`,
      // TLC evaluates any other subscript in ENABLED and on each step, and reports its error there.
      actionAtom.subscriptVariables != nil
    else { continue }
    let called = try findCallActions(actionAtom.expression, actionAtom.scope, actions, environment)
    guard let enabledPosition = liveAtoms.firstIndex(of: .enabled(enabled)),
      !called.contains(where: { isEnabledUnlikeSteps($0.expression, environment) })
    else { continue }
    takers[enabledPosition] = called
    if let first = called.first, isMembershipStep(first.expression, environment),
      let position = liveAtoms.firstIndex(of: atom)
    {
      firstTakers[position] = first
    }
    for action in called {
      let id = ObjectIdentifier(action)
      enabledTakers.set(
        id,
        (enabledTakers.get(id) ?? []) + [
          EnabledTaker(position: enabledPosition, atom: actionAtom)
        ])
    }
  }
  return (takers, enabledTakers, firstTakers)
}

func createLivenessChecker(
  _ properties: [TemporalProperty], _ temporals: [ScopedExpression], _ environment: Environment,
  _ search: SearchGraph<State>, _ createWriter: ((Bool) throws -> LivenessWriter)? = nil,
  _ actions: [SpecAction]? = nil
) throws -> LivenessChecker? {
  if properties.isEmpty { return nil }
  let formula = try getLiveFormula(properties, temporals, environment)
  let isShared = isSharingResults(formula, environment)
  let solutions = try getSolutions(formula)
  let tracing = Tracing(atoms: getInterpretedAtoms(environment), replay: nil)
  let liveAtoms = getLiveAtoms(solutions)
  let (takers, enabledTakers, firstTakers) = try getStepTakers(liveAtoms, actions, environment)
  let expansion = LivenessCheckerExpansion(
    environment, tracing, liveAtoms, takers, enabledTakers, firstTakers)
  let graph = try createLiveGraph(
    solutions,
    LiveEvaluation(
      holds: expansion.holds, isShared: isShared, isLevelRead: isReadingLevel(formula, environment),
      isSame: livenessCheckerIsSameState, setSource: { environment.runtime.setLivenessSource($0) }),
    SearchGraph(
      getFingerprint: search.getFingerprint, getLevel: search.getLevel,
      isChargedSame: search.isChargedSame, fingerprintView: search.fingerprintView,
      forEachActionSuccessors: { source, onSuccessors, _ in
        try search.forEachActionSuccessors(source, onSuccessors, expansion.tracing.replay)
      }, getGraphState: search.getGraphState),
    environment.runtime.version != .v174, createWriter)
  return LivenessChecker(expansion, graph, properties, solutions)
}
