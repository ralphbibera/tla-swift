import Foundation

struct LiveSuccessor {
  let index: Int
  let state: State
  let action: Action?

  init(index: Int, state: State, action: Action? = nil) {
    self.index = index
    self.state = state
    self.action = action
  }
}

final class LiveSuccessorList {
  var items: [LiveSuccessor]

  init(_ items: [LiveSuccessor]) {
    self.items = items
  }
}

struct LiveSource {
  let index: Int
  let state: State
  let level: Int
}

struct LiveAtoms {
  let holdsState: (LiveExpr, State) throws -> Bool
  let holdsAction: (LiveExpr, State, State) throws -> Bool
}

final class LivePool<Element: FixedWidthInteger> {
  var data: ContiguousArray<Element>
  private(set) var length = 0
  private let defaultValue: Element

  init(_ defaultValue: Element = 0, capacity: Int = 1024) {
    self.defaultValue = defaultValue
    data = ContiguousArray(repeating: defaultValue, count: capacity)
  }

  func reserve(_ end: Int) {
    if end > data.count {
      let size = max(2 * data.count, end)
      var grown = ContiguousArray<Element>(repeating: defaultValue, count: size)
      for index in 0..<data.count { grown[index] = data[index] }
      data = grown
    }
    if end > length { length = end }
  }

  @inline(__always)
  func set(_ offset: Int, _ value: Element) {
    reserve(offset + 1)
    data[offset] = value
  }

  func write(_ offset: Int, _ values: [Element]) {
    reserve(offset + values.count)
    for position in 0..<values.count {
      data[offset + position] = values[position]
    }
  }

  @inline(__always)
  func value(_ offset: Int, default fallback: Element) -> Element {
    offset >= 0 && offset < data.count ? data[offset] : fallback
  }
}

final class LiveNodeLists {
  let first: LivePool<Int32>
  let last: LivePool<Int32>

  init() {
    first = LivePool<Int32>(Int32(liveNoNode))
    last = LivePool<Int32>(Int32(liveNoNode))
  }
}

indirect enum LiveCompiledCheck {
  case constant(Bool)
  case state(id: Int, position: Int)
  case action(position: Int)
  case not(LiveCompiledCheck)
  case and([LiveCompiledCheck])
  case or([LiveCompiledCheck])
  case next(LiveCompiledCheck)
  case unsupported
}

enum LiveNodeChecks {
  case literals([Int32])
  case compiled([LiveCompiledCheck])
}

struct LiveBehaviorChecks {
  let states: [LiveCompiledCheck]
  let actions: [LiveCompiledCheck]
  let nodes: [LiveNodeChecks]
}

final class LiveRow {
  var data: ContiguousArray<Int8>

  init(_ data: ContiguousArray<Int8>) {
    self.data = data
  }
}

final class LiveBehaviorGraph {
  let solution: LiveSolution
  let checks: LiveBehaviorChecks
  let actionIds: ContiguousArray<Int32>
  let nodeStates = LivePool<Int32>(0)
  let nodeTableaux = LivePool<Int32>(0)
  let edgeStarts = LivePool<Int32>(Int32(liveUnwritten))
  let edgeCounts = LivePool<Int32>(0)
  let selfEdges = LivePool<Int32>(Int32(liveNoNode))
  let edgeTargets = LivePool<Int32>(0)
  let edgeActions = LivePool<Int32>(0)
  let fulfillments: ContiguousArray<UInt8>
  let nodeResults = LivePool<Int32>(0)
  var stateResults: ContiguousArray<Int32>
  var initial: [Int] = []
  let storedNodes = LiveNodeLists()
  let pendingNodes = LiveNodeLists()
  let nextSiblings = LivePool<Int32>(Int32(liveNoNode))
  var scannedState = liveNoNode
  var lastScanned = liveNoNode
  var scannedNodes: ContiguousArray<Int32>
  let isDone = LivePool<UInt8>(0)
  var stateCount = 0
  var errorNode: Int?
  let writer: LivenessWriter?

  init(
    solution: LiveSolution, checks: LiveBehaviorChecks, actionIds: ContiguousArray<Int32>,
    fulfillments: ContiguousArray<UInt8>, scannerCount: Int, writer: LivenessWriter?
  ) {
    self.solution = solution
    self.checks = checks
    self.actionIds = actionIds
    self.fulfillments = fulfillments
    var nodes = ContiguousArray<Int32>(repeating: Int32(liveNoNode), count: scannerCount)
    if nodes.isEmpty { nodes = ContiguousArray<Int32>() }
    self.scannedNodes = nodes
    self.writer = writer
    let stateCheckCount = solution.stateChecks.count
    self.stateResults = ContiguousArray<Int32>(
      repeating: 0, count: (stateCheckCount + 31) >> 5)
  }
}

struct LiveEvaluation {
  let holds: (Int, State, State) throws -> Bool
  let holdsStep: ((State, State, inout ContiguousArray<Int8>) throws -> Void)?
  let isShared: Bool
  let isLevelRead: Bool
  let isSame: (State, State) throws -> Bool
  let setSource: (LiveSource?) -> Void
}

struct LiveGraphSearch {
  let getFingerprint: (LiveSuccessor) throws -> UInt64
  let getLevel: (Int) -> Int
  let isChargedSame: ((State, State) throws -> Bool)?
  let fingerprintView: ((State) throws -> Void)?
  let forEachActionSuccessors: (LiveSource, ([LiveSuccessor]) throws -> Void) throws -> Void
  let getGraphState: ((Int, State, Int) throws -> GraphState)?
}

let liveNoNode = -1
let liveUnwritten = -1
let liveSuccessorCapacity = 16

private let liveMaximumLink = 0x7fff_ffff
private let liveSccMarker = -42
private let liveUnvisited = -1

@inline(__always)
private func liveBit(_ position: Int) -> Int32 {
  Int32(bitPattern: UInt32(1) << UInt32(position & 31))
}

private func liveGetActionWords(_ solution: LiveSolution) -> Int {
  (solution.actionChecks.count + 31) >> 5
}

private func liveCreateMask(_ words: Int, _ positions: [Int]) -> ContiguousArray<Int32> {
  var mask = ContiguousArray<Int32>(repeating: 0, count: words)
  for position in positions {
    mask[position >> 5] |= liveBit(position)
  }
  return mask
}

private func liveHasActions(
  _ actions: ContiguousArray<Int32>, _ offset: Int, _ mask: ContiguousArray<Int32>
) -> Bool {
  for word in 0..<mask.count {
    if (actions[offset + word] & mask[word]) != mask[word] { return false }
  }
  return true
}

private func liveHasActions(
  _ actions: ContiguousArray<Int32>, _ offset: Int, _ mask: [Int32]
) -> Bool {
  for word in 0..<mask.count {
    if (actions[offset + word] & mask[word]) != mask[word] { return false }
  }
  return true
}

private func liveIsWritten(_ behavior: LiveBehaviorGraph, _ node: Int) -> Bool {
  guard node >= 0 else { return false }
  return behavior.edgeStarts.value(node, default: Int32(liveUnwritten)) != liveUnwritten
}

private func liveNodeSuccessorRange(_ behavior: LiveBehaviorGraph, _ node: Int) -> Range<Int> {
  let start = Int(behavior.edgeStarts.value(node, default: Int32(liveUnwritten)))
  let count = Int(behavior.edgeCounts.value(node, default: 0))
  return start..<(start + count)
}

private func liveGetStateResult(_ behavior: LiveBehaviorGraph, _ node: Int, _ position: Int) -> Bool {
  let words = behavior.stateResults.count
  let word = behavior.nodeResults.value(node * words + (position >> 5), default: 0)
  return (word & liveBit(position)) != 0
}

private func liveSetStateResults(_ behavior: LiveBehaviorGraph, _ node: Int) {
  let words = behavior.stateResults.count
  behavior.nodeResults.reserve((node + 1) * words)
  let base = node * words
  for word in 0..<words {
    behavior.nodeResults.data[base + word] = behavior.stateResults[word]
  }
}

private func livePushNode(_ behavior: LiveBehaviorGraph, _ state: Int, _ tableauNode: Int) -> Int {
  let node = behavior.nodeStates.length
  behavior.nodeStates.set(node, Int32(state))
  behavior.nodeTableaux.set(node, Int32(tableauNode))
  behavior.edgeStarts.set(node, Int32(liveUnwritten))
  behavior.edgeCounts.set(node, 0)
  behavior.selfEdges.set(node, Int32(liveNoNode))
  behavior.nextSiblings.set(node, Int32(liveNoNode))
  behavior.nodeResults.reserve((node + 1) * behavior.stateResults.count)
  return node
}

private func liveGetFirstNode(_ behavior: LiveBehaviorGraph, _ state: Int) -> Int {
  if state < 0 {
    return Int(behavior.pendingNodes.first.value(-2 - state, default: Int32(liveNoNode)))
  }
  return Int(behavior.storedNodes.first.value(state, default: Int32(liveNoNode)))
}

private func liveGetStateNodes(_ behavior: LiveBehaviorGraph, _ state: Int) -> [Int] {
  var nodes: [Int] = []
  var node = liveGetFirstNode(behavior, state)
  while node != liveNoNode {
    nodes.append(node)
    node = Int(behavior.nextSiblings.value(node, default: Int32(liveNoNode)))
  }
  return nodes
}

private func liveContainsAlways(_ expression: LiveExpr) -> Bool {
  switch expression.kind {
  case .always: return true
  case .eventually(let body), .not(let body), .next(let body):
    return liveContainsAlways(body)
  case .and(let operands), .or(let operands):
    return operands.contains(where: liveContainsAlways)
  default: return false
  }
}

private func liveIsEmptyModel(_ model: LiveErrorModel) -> Bool {
  model.eventuallyAlways.isEmpty && model.infinitelyOftenStates.isEmpty
    && model.infinitelyOftenActions.isEmpty
}

func liveGraphIsCycleConstrained(_ solution: LiveSolution) -> Bool {
  solution.promises.contains { liveContainsAlways($0) }
    || solution.models.contains { !liveIsEmptyModel($0) }
}

func liveCollectAtoms(_ expression: LiveExpr, _ atoms: inout [LiveExpr], _ seen: inout Set<ObjectIdentifier>) {
  switch expression.kind {
  case .boolean:
    return
  case .state, .enabled, .action:
    if seen.insert(ObjectIdentifier(expression)).inserted { atoms.append(expression) }
  case .and(let operands), .or(let operands):
    for operand in operands { liveCollectAtoms(operand, &atoms, &seen) }
  case .not(let body), .always(let body), .eventually(let body), .next(let body):
    liveCollectAtoms(body, &atoms, &seen)
  }
}

func liveGetLiveAtoms(_ solutions: [LiveSolution]) -> [LiveExpr] {
  var atoms: [LiveExpr] = []
  var seen = Set<ObjectIdentifier>()
  for solution in solutions {
    for check in solution.stateChecks { liveCollectAtoms(check, &atoms, &seen) }
    for check in solution.actionChecks { liveCollectAtoms(check, &atoms, &seen) }
    if let tableau = solution.tableau {
      for node in tableau.nodes {
        for check in node.statePredicates { liveCollectAtoms(check, &atoms, &seen) }
      }
    }
  }
  return atoms
}

func liveGetStepAtoms(_ solutions: [LiveSolution]) -> [LiveExpr] {
  var atoms: [LiveExpr] = []
  var seen = Set<ObjectIdentifier>()
  for solution in solutions {
    for check in solution.actionChecks {
      let atom: LiveExpr
      if case .not(let body) = check.kind { atom = body } else { atom = check }
      if case .action(_, _, _, _, let enabled) = atom.kind, enabled == nil {
        if seen.insert(ObjectIdentifier(atom)).inserted { atoms.append(atom) }
      }
    }
  }
  return atoms
}

final class LiveGraph {
  let solutions: [LiveSolution]
  let evaluation: LiveEvaluation
  let search: LiveGraphSearch
  let isAcceptingFound: Bool
  let createWriter: ((Bool) throws -> LivenessWriter)?

  private var actionIds: [String: Int] = [:]
  private var capacityMultiplier = 1
  private var stateAtomCount = 0
  private var atomPositions: [Int] = []
  private var stateAtoms: [ObjectIdentifier: Int] = [:]
  private var positions: [ObjectIdentifier: Int] = [:]
  private var stepAtoms: Set<ObjectIdentifier> = []
  private var isStepEvaluated = false
  private var stepResults = ContiguousArray<Int8>()
  private var plainSeenStamps = ContiguousArray<Int32>()
  private var plainSeenStamp: Int32 = 0
  private var successorSlots = ContiguousArray<Int32>()
  private var storedSuccessors: LiveSuccessorList?
  private var storedCount = 0
  private var distinctCount = 0
  private var ownSuccessor = LiveSuccessor(index: 0, state: State(count: 0))
  private var successorSet: [LiveSuccessor]?
  private(set) var behaviors: [LiveBehaviorGraph] = []

  init(
    solutions: [LiveSolution], evaluation: LiveEvaluation, search: LiveGraphSearch,
    isAcceptingFound: Bool, createWriter: ((Bool) throws -> LivenessWriter)?
  ) throws {
    self.solutions = solutions
    self.evaluation = evaluation
    self.search = search
    self.isAcceptingFound = isAcceptingFound
    self.createWriter = createWriter
    try setup()
  }

  var branches: Int { behaviors.count }

  private func setup() throws {
    let allAtoms = liveGetLiveAtoms(solutions)
    for (position, atom) in allAtoms.enumerated() {
      positions[ObjectIdentifier(atom)] = position
    }
    for atom in liveGetStepAtoms(solutions) {
      stepAtoms.insert(ObjectIdentifier(atom))
    }
    stepResults = ContiguousArray<Int8>(repeating: -1, count: allAtoms.count)
    for solution in solutions {
      let checks = try compileBehaviorChecks(solution)
      let actionIdsForSolution = solution.actionKeys.map { key -> Int32 in
        if let existing = actionIds[key] { return Int32(existing) }
        let id = actionIds.count
        actionIds[key] = id
        return Int32(id)
      }
      var fulfillments: [UInt8] = []
      if let tableau = solution.tableau {
        for node in tableau.nodes {
          for promise in solution.promises {
            fulfillments.append(solution.isFulfilling(node.particle, promise) ? 1 : 0)
          }
        }
      }
      let writer = try createWriter?(solution.tableau != nil)
      behaviors.append(
        try LiveBehaviorGraph(
          solution: solution, checks: checks, actionIds: ContiguousArray(actionIdsForSolution),
          fulfillments: ContiguousArray(fulfillments),
          scannerCount: solution.tableau?.nodes.count ?? 0, writer: writer))
    }
  }

  private func getPosition(_ atom: LiveExpr) -> Int {
    positions[ObjectIdentifier(atom)] ?? -1
  }

  private func getAtomId(_ atom: LiveExpr) -> Int {
    let key = ObjectIdentifier(atom)
    if let existing = stateAtoms[key] { return existing }
    let id = stateAtoms.count
    stateAtoms[key] = id
    atomPositions.append(getPosition(atom))
    stateAtomCount = stateAtoms.count
    return id
  }

  private func getLiterals(_ expression: LiveExpr) -> [Int32]? {
    switch expression.kind {
    case .state, .enabled:
      return [Int32(getAtomId(expression) * 2 + 1)]
    case .not(let body):
      switch body.kind {
      case .state, .enabled:
        return [Int32(getAtomId(body) * 2)]
      default:
        return nil
      }
    case .and(let operands):
      var result: [Int32] = []
      for operand in operands {
        guard let literals = getLiterals(operand) else { return nil }
        result.append(contentsOf: literals)
      }
      return result
    default:
      return nil
    }
  }

  private func compileCheck(_ expression: LiveExpr) -> LiveCompiledCheck {
    switch expression.kind {
    case .boolean(let value):
      return .constant(value)
    case .state, .enabled:
      let id = getAtomId(expression)
      let position = getPosition(expression)
      return .state(id: id, position: position)
    case .action:
      let position = getPosition(expression)
      return .action(position: position)
    case .not(let body):
      return .not(compileCheck(body))
    case .and(let operands):
      return .and(operands.map(compileCheck))
    case .or(let operands):
      return .or(operands.map(compileCheck))
    case .next(let body):
      return .next(compileCheck(body))
    case .always, .eventually:
      return .unsupported
    }
  }

  private func compileBehaviorChecks(_ solution: LiveSolution) throws -> LiveBehaviorChecks {
    let nodes: [LiveNodeChecks]
    if let tableau = solution.tableau {
      nodes = tableau.nodes.map { node in
        if evaluation.isShared,
          let literals = getLiterals(createLiveJunction(0, node.statePredicates))
        {
          return .literals(literals)
        }
        return .compiled(node.statePredicates.map(compileCheck))
      }
    } else {
      nodes = []
    }
    return LiveBehaviorChecks(
      states: solution.stateChecks.map(compileCheck),
      actions: solution.actionChecks.map(compileCheck),
      nodes: nodes)
  }

  private func createRows(_ count: Int) -> LiveRow {
    LiveRow(ContiguousArray<Int8>(repeating: -1, count: count * stateAtomCount))
  }

  private func createEdgeRows(_ count: Int) -> ContiguousArray<Int8> {
    ContiguousArray<Int8>(repeating: -1, count: count * actionIds.count)
  }

  private func compileRuntimeError() -> EvaluationError {
    EvaluationError("TLC cannot evaluate a temporal formula in a single step")
  }

  private func evalCheck(
    _ check: LiveCompiledCheck, _ state: State, _ row: LiveRow, _ offset: Int, _ next: State?
  ) throws -> Bool {
    switch check {
    case .constant(let value):
      return value
    case .state(let id, let position):
      let cell = offset + id
      if row.data[cell] == -1 {
        row.data[cell] = try evaluation.holds(position, state, state) ? 1 : 0
      }
      return row.data[cell] == 1
    case .action(let position):
      guard let next else { return false }
      return try evaluation.holds(position, state, next)
    case .not(let body):
      return try !evalCheck(body, state, row, offset, next)
    case .and(let operands):
      for operand in operands {
        if try !evalCheck(operand, state, row, offset, next) { return false }
      }
      return true
    case .or(let operands):
      for operand in operands {
        if try evalCheck(operand, state, row, offset, next) { return true }
      }
      return false
    case .next(let body):
      let fresh = createRows(1)
      return try evalCheck(body, next ?? state, fresh, 0, nil)
    case .unsupported:
      throw compileRuntimeError()
    }
  }

  private func runCheck(
    _ check: LiveCompiledCheck, _ state: State, _ row: LiveRow, _ offset: Int,
    _ next: State?
  ) throws -> Bool {
    if evaluation.isShared {
      return try evalCheck(check, state, row, offset, next)
    }
    let fresh = createRows(1)
    return try evalCheck(check, state, fresh, 0, next)
  }

  private func checkState(
    _ behavior: LiveBehaviorGraph, _ source: LiveSource, _ row: LiveRow, _ offset: Int,
    _ results: inout ContiguousArray<Int32>, _ resultOffset: Int
  ) throws {
    evaluation.setSource(source)
    defer { evaluation.setSource(nil) }
    let checks = behavior.checks.states
    let words = behavior.stateResults.count
    for word in 0..<words { results[resultOffset + word] = 0 }
    for position in 0..<checks.count {
      if try runCheck(checks[position], source.state, row, offset, nil) {
        results[resultOffset + (position >> 5)] |= liveBit(position)
      }
    }
  }

  private func checkAction(
    _ behavior: LiveBehaviorGraph, _ source: LiveSource, _ row: LiveRow, _ offset: Int,
    _ successor: State, _ edges: inout ContiguousArray<Int8>, _ edgeOffset: Int,
    _ results: inout ContiguousArray<UInt8>, _ resultOffset: Int
  ) throws {
    let state = source.state
    evaluation.setSource(source)
    defer { evaluation.setSource(nil) }
    let actions = behavior.checks.actions
    isStepEvaluated = false
    for position in 0..<actions.count {
      if !evaluation.isShared {
        results[resultOffset + position] =
          try runCheck(actions[position], state, row, offset, successor) ? 1 : 0
        continue
      }
      let edge = edgeOffset + Int(behavior.actionIds[position])
      if edges[edge] == -1 {
        edges[edge] = try runCheck(actions[position], state, row, offset, successor) ? 1 : 0
      }
      results[resultOffset + position] = UInt8(bitPattern: edges[edge])
    }
  }

  private func holdsNode(
    _ behavior: LiveBehaviorGraph, _ node: Int, _ state: State, _ row: LiveRow, _ offset: Int
  ) throws -> Bool {
    switch behavior.checks.nodes[node] {
    case .compiled(let checks):
      for check in checks {
        if try !runCheck(check, state, row, offset, nil) { return false }
      }
      return true
    case .literals(let checks):
      for literal in checks {
        let cell = offset + Int(literal >> 1)
        if row.data[cell] == -1 {
          row.data[cell] = try evaluation.holds(
            atomPositions[Int(literal >> 1)], state, state) ? 1 : 0
        }
        if row.data[cell] != Int8(literal & 1) { return false }
      }
      return true
    }
  }

  private func isConsistent(
    _ behavior: LiveBehaviorGraph, _ node: Int, _ source: LiveSource?, _ state: State,
    _ row: LiveRow, _ offset: Int
  ) throws -> Bool {
    evaluation.setSource(source)
    defer { evaluation.setSource(nil) }
    return try holdsNode(behavior, node, state, row, offset)
  }

  private func isAccepting(_ tableau: LiveTableau, _ node: Int) -> Bool {
    if !isAcceptingFound { return false }
    let tableauNode = tableau.nodes[node]
    return tableauNode.particle.isEmpty && tableauNode.successors.count == 1
      && tableauNode.successors[0] == node
  }

  private func getNodeId(_ behavior: LiveBehaviorGraph, _ state: Int, _ tableauNode: Int) -> Int? {
    if behavior.solution.tableau == nil { return state }
    let known = Int(behavior.scannedNodes[tableauNode])
    if known != liveNoNode && Int(behavior.nodeStates.value(known, default: 0)) == state {
      return known
    }
    if behavior.scannedState != state {
      behavior.scannedState = state
      behavior.lastScanned = liveNoNode
    }
    let tableaux = behavior.nodeTableaux.data
    let siblings = behavior.nextSiblings.data
    var last = behavior.lastScanned
    var node = last == liveNoNode
      ? liveGetFirstNode(behavior, state)
      : Int(siblings[last])
    while node != liveNoNode {
      last = node
      behavior.scannedNodes[Int(tableaux[node])] = Int32(node)
      if Int(tableaux[node]) == tableauNode { break }
      node = Int(siblings[node])
    }
    behavior.lastScanned = last
    return node == liveNoNode ? nil : node
  }

  private func linkNode(_ behavior: LiveBehaviorGraph, _ state: Int, _ node: Int) {
    let lists = state < 0 ? behavior.pendingNodes : behavior.storedNodes
    let position = state < 0 ? -2 - state : state
    let last = Int(lists.last.value(position, default: Int32(liveNoNode)))
    if last == liveNoNode {
      lists.first.set(position, Int32(node))
    } else {
      behavior.nextSiblings.data[last] = Int32(node)
    }
    lists.last.set(position, Int32(node))
    behavior.nextSiblings.set(node, Int32(liveNoNode))
  }

  private func hasState(_ behavior: LiveBehaviorGraph, _ state: Int) -> Bool {
    behavior.isDone.value(state, default: 0) == 1
      || liveGetFirstNode(behavior, state) != liveNoNode
  }

  private func recordNode(_ behavior: LiveBehaviorGraph, _ state: Int, _ tableauNode: Int) -> Int {
    if !hasState(behavior, state) { behavior.stateCount += 1 }
    let node = livePushNode(behavior, state, tableauNode)
    linkNode(behavior, state, node)
    return node
  }

  private func writeNode(
    _ behavior: LiveBehaviorGraph, _ node: Int, _ targets: [Int],
    _ actionResults: ContiguousArray<UInt8>, _ actions: [Int], _ selfPosition: Int?
  ) {
    let start = behavior.edgeTargets.length
    let actionCount = behavior.solution.actionChecks.count
    let words = liveGetActionWords(behavior.solution)
    var targetValues: [Int32] = []
    targetValues.reserveCapacity(targets.count)
    for target in targets { targetValues.append(Int32(target)) }
    behavior.edgeTargets.write(start, targetValues)
    behavior.edgeActions.reserve((start + actions.count) * words)
    for edge in 0..<actions.count {
      let results = actions[edge] * actionCount
      for action in 0..<actionCount {
        if actionResults[results + action] == 1 {
          let offset = (start + edge) * words + (action >> 5)
          behavior.edgeActions.data[offset] |= liveBit(action)
        }
      }
    }
    behavior.edgeStarts.set(node, Int32(start))
    behavior.edgeCounts.set(node, Int32(targets.count))
    let selfEdge = selfPosition ?? targets.firstIndex(of: node) ?? -1
    behavior.selfEdges.set(node, selfEdge == -1 ? Int32(liveNoNode) : Int32(start + selfEdge))
  }

  private func fingerprintSuccessor(_ source: LiveSource, _ state: State) throws {
    guard let fingerprintView = search.fingerprintView else { return }
    evaluation.setSource(source)
    defer { evaluation.setSource(nil) }
    try fingerprintView(state)
  }

  private func getSuccessorLevel(_ source: LiveSource, _ successor: State) -> Int {
    successor === source.state ? source.level : source.level + 1
  }

  private func writeInitialState(
    _ behavior: LiveBehaviorGraph, _ index: Int, _ state: State, _ tableauNode: Int
  ) throws {
    guard let writer = behavior.writer, let getGraphState = search.getGraphState else { return }
    try writer.writeInitialState(
      getGraphState(index, state, 1), tableauNode: tableauNode)
  }

  private func writeSuccessor(
    _ behavior: LiveBehaviorGraph, _ source: LiveSource, _ tableauNode: Int,
    _ successor: LiveSuccessor, _ successorNode: Int, _ actionResults: ContiguousArray<UInt8>,
    _ resultOffset: Int, _ isSeen: Bool, _ isDotted: Bool
  ) throws {
    guard let writer = behavior.writer, let getGraphState = search.getGraphState else { return }
    let actionCount = behavior.checks.actions.count
    var actionChecks = ""
    if actionCount > 0 {
      actionChecks = "["
      for position in 0..<actionCount {
        actionChecks.append(actionResults[resultOffset + actionCount - 1 - position] == 1 ? "t" : "f")
      }
      actionChecks += "]"
    }
    try writer.writeSuccessor(
      getGraphState(source.index, source.state, source.level), tableauNode,
      getGraphState(successor.index, successor.state, getSuccessorLevel(source, successor.state)),
      successorNode, actionChecks, isSeen, isDotted)
  }

  private func insertSuccessor(
    _ successors: [LiveSuccessor], _ selfSuccessor: LiveSuccessor, _ position: Int
  ) throws -> Int {
    let slots = successorSlots
    let candidate = position == successors.count ? selfSuccessor : successors[position]
    let fingerprint = try search.getFingerprint(candidate)
    var slot = Int((fingerprint & 0x7fff_ffff) % UInt64(slots.count))
    while true {
      let entry = Int(slots[slot])
      if entry == 0 {
        successorSlots[slot] = Int32(position + 1)
        return position
      }
      let stored = entry - 1 == successors.count ? selfSuccessor : successors[entry - 1]
      if let isChargedSame = search.isChargedSame {
        if try isChargedSame(candidate.state, stored.state) { return entry - 1 }
      } else if stored.index == candidate.index,
        try evaluation.isSame(stored.state, candidate.state)
      {
        return entry - 1
      }
      slot = (slot + 1) % slots.count
    }
  }

  private func storeSuccessor(
    _ successors: [LiveSuccessor], _ selfSuccessor: LiveSuccessor, _ position: Int
  ) throws -> Int {
    if distinctCount >= successorSlots.count >> 1 {
      let old = successorSlots
      successorSlots = ContiguousArray<Int32>(repeating: 0, count: 2 * old.count + 1)
      for slot in 0..<old.count {
        let entry = Int(old[slot])
        if entry == 0 { continue }
        let moved = entry - 1
        try search.fingerprintView?(moved == successors.count ? selfSuccessor.state : successors[moved].state)
        _ = try insertSuccessor(successors, selfSuccessor, moved)
      }
    }
    let storedPosition = try insertSuccessor(successors, selfSuccessor, position)
    if storedPosition == position { distinctCount += 1 }
    return storedPosition
  }

  private func storeSuccessors(
    _ list: LiveSuccessorList, _ selfSuccessor: LiveSuccessor
  ) throws {
    let successors = list.items
    if storedSuccessors !== list {
      let capacity = liveSuccessorCapacity * capacityMultiplier
      if successorSlots.count == capacity {
        for index in 0..<successorSlots.count { successorSlots[index] = 0 }
      } else {
        successorSlots = ContiguousArray<Int32>(repeating: 0, count: capacity)
      }
      storedSuccessors = list
      storedCount = 0
      distinctCount = 0
    }
    while storedCount < successors.count {
      _ = try storeSuccessor(successors, selfSuccessor, storedCount)
      storedCount += 1
    }
  }

  func storeSuccessors(_ index: Int, _ state: State, _ list: LiveSuccessorList) throws {
    evaluation.setSource(LiveSource(index: index, state: state, level: search.getLevel(index)))
    defer { evaluation.setSource(nil) }
    try storeSuccessors(list, LiveSuccessor(index: index, state: state))
  }

  private func getSuccessorSet(
    _ index: Int, _ state: State, _ list: LiveSuccessorList
  ) throws -> [LiveSuccessor] {
    let successors = list.items
    let selfSuccessor = LiveSuccessor(index: index, state: state)
    successorSet = nil
    try search.fingerprintView?(state)
    try storeSuccessors(list, selfSuccessor)
    let storedPosition = try storeSuccessor(successors, selfSuccessor, successors.count)
    let count = distinctCount
    storedSuccessors = nil
    if storedPosition == successors.count {
      ownSuccessor = selfSuccessor
    } else {
      ownSuccessor = successors[storedPosition]
    }
    var set: [LiveSuccessor] = []
    set.reserveCapacity(count)
    for slot in 0..<successorSlots.count {
      let entry = Int(successorSlots[slot])
      if entry != 0 {
        set.append(entry - 1 == successors.count ? selfSuccessor : successors[entry - 1])
      }
    }
    successorSet = set
    return set
  }

  private final class LiveGraphExpandFrame {
    let source: LiveSource
    let node: Int
    let row: LiveRow
    let offset: Int
    let tableauNode: LiveTableauNode
    let actionCount: Int
    var actions: [Int] = []
    var successors: [Int] = []
    var seenSuccessors: Set<Int>?
    var selfPosition = -1
    var actionBatches: [ContiguousArray<UInt8>]
    var stepCount = 1
    var phase = 0
    var successorIndex = 0
    var batches: [[LiveSuccessor]] = []
    var batchIndex = 0
    var positionInBatch = 0
    var edges = ContiguousArray<Int8>()
    var results = ContiguousArray<UInt8>()
    var successorRow: LiveRow?
    var successor: LiveSuccessor?
    var resultsOffset = 0
    var nextIndex = 0

    init(
      source: LiveSource, node: Int, row: LiveRow, offset: Int,
      tableauNode: LiveTableauNode, actionCount: Int, selfResults: ContiguousArray<UInt8>
    ) {
      self.source = source
      self.node = node
      self.row = row
      self.offset = offset
      self.tableauNode = tableauNode
      self.actionCount = actionCount
      self.actionBatches = [ContiguousArray(selfResults)]
    }

    func hasSuccessor(_ target: Int) -> Bool {
      if let seenSuccessors { return seenSuccessors.contains(target) }
      return successors.contains(target)
    }

    func pushSuccessor(_ target: Int, _ action: Int) {
      if target == node && selfPosition == -1 { selfPosition = successors.count }
      successors.append(target)
      actions.append(action)
      if seenSuccessors != nil {
        seenSuccessors!.insert(target)
      } else if successors.count == 16 {
        seenSuccessors = Set(successors)
      }
    }
  }

  private func makeExpandFrame(
    _ behavior: LiveBehaviorGraph, _ tableau: LiveTableau, _ source: LiveSource, _ node: Int,
    _ row: LiveRow, _ offset: Int
  ) throws -> LiveGraphExpandFrame {
    try checkState(
      behavior, source, row, offset, &behavior.nodeResults.data,
      node * behavior.stateResults.count)
    let tableauNode = tableau.nodes[Int(behavior.nodeTableaux.data[node])]
    let actionCount = behavior.checks.actions.count
    var selfResults = ContiguousArray<UInt8>(repeating: 0, count: actionCount)
    if !tableauNode.successors.isEmpty {
      var edges = createEdgeRows(1)
      try checkAction(
        behavior, source, row, offset, source.state, &edges, 0, &selfResults, 0)
    }
    return LiveGraphExpandFrame(
      source: source, node: node, row: row, offset: offset, tableauNode: tableauNode,
      actionCount: actionCount, selfResults: selfResults)
  }

  private func expandLate(
    _ behavior: LiveBehaviorGraph, _ tableau: LiveTableau, _ source: LiveSource, _ node: Int,
    _ row: LiveRow, _ offset: Int
  ) throws {
    var stack: [LiveGraphExpandFrame] = []
    stack.append(try makeExpandFrame(behavior, tableau, source, node, row, offset))
    while let frame = stack.last {
      if frame.phase == 0 {
        if frame.successorIndex < frame.tableauNode.successors.count {
          let next = frame.tableauNode.successors[frame.successorIndex]
          frame.successorIndex += 1
          if try !isConsistent(behavior, next, frame.source, frame.source.state, frame.row, frame.offset) {
            continue
          }
          if isAccepting(tableau, next) && behavior.errorNode == nil
            && behavior.solution.models.contains(where: liveIsEmptyModel)
          {
            behavior.errorNode = frame.node
            stack.removeLast()
            continue
          }
          let existing = getNodeId(behavior, frame.source.index, next)
          if let existing, frame.hasSuccessor(existing) { continue }
          let target = existing ?? recordNode(behavior, frame.source.index, next)
          frame.pushSuccessor(target, 0)
          if existing == nil {
            stack.append(
              try makeExpandFrame(
                behavior, tableau, frame.source, target, frame.row, frame.offset))
          }
          continue
        }
        frame.phase = 1
        var batches: [[LiveSuccessor]] = []
        try search.forEachActionSuccessors(frame.source) { batches.append($0) }
        frame.batches = batches
        frame.batchIndex = 0
        frame.positionInBatch = 0
        frame.successor = nil
      }
      if frame.phase == 1 {
        if frame.batchIndex >= frame.batches.count {
          frame.phase = 2
          continue
        }
        let batch = frame.batches[frame.batchIndex]
        if frame.successor == nil {
          if frame.positionInBatch == 0 {
            frame.edges = createEdgeRows(batch.count)
            frame.results = ContiguousArray<UInt8>(
              repeating: 0, count: batch.count * frame.actionCount)
          }
          if frame.positionInBatch >= batch.count {
            frame.stepCount += batch.count
            frame.batchIndex += 1
            frame.positionInBatch = 0
            continue
          }
          let successor = batch[frame.positionInBatch]
          frame.successor = successor
          let successorRow = createRows(1)
          frame.successorRow = successorRow
          frame.resultsOffset = frame.positionInBatch * frame.actionCount
          try checkAction(
            behavior, frame.source, frame.row, frame.offset, successor.state, &frame.edges,
            frame.positionInBatch * actionIds.count, &frame.results, frame.resultsOffset)
          frame.nextIndex = 0
        }
        guard let successor = frame.successor, let successorRow = frame.successorRow else {
          frame.successor = nil
          continue
        }
        let isDone = behavior.isDone.value(successor.index, default: 0) == 1
        if frame.nextIndex < frame.tableauNode.successors.count {
          let next = frame.tableauNode.successors[frame.nextIndex]
          frame.nextIndex += 1
          if try !isConsistent(behavior, next, frame.source, successor.state, successorRow, 0) {
            continue
          }
          let existing = getNodeId(behavior, successor.index, next)
          if let existing, frame.hasSuccessor(existing) { continue }
          let target = existing ?? recordNode(behavior, successor.index, next)
          frame.pushSuccessor(target, frame.stepCount + frame.positionInBatch)
          try writeSuccessor(
            behavior, frame.source, Int(behavior.nodeTableaux.data[frame.node]), successor, next,
            frame.results, frame.resultsOffset, true, true)
          if existing == nil && isDone {
            let childSource = LiveSource(
              index: successor.index, state: successor.state,
              level: frame.source.level + 1)
            stack.append(
              try makeExpandFrame(
                behavior, tableau, childSource, target, successorRow, 0))
          }
          continue
        }
        frame.actionBatches.append(frame.results)
        frame.successor = nil
        frame.positionInBatch += 1
        continue
      }
      if !frame.successors.isEmpty {
        var actionResults = ContiguousArray<UInt8>(
          repeating: 0, count: frame.stepCount * frame.actionCount)
        var resultOffset = 0
        for batch in frame.actionBatches {
          for position in 0..<batch.count {
            actionResults[resultOffset + position] = batch[position]
          }
          resultOffset += batch.count
        }
        writeNode(
          behavior, frame.node, frame.successors, actionResults, frame.actions,
          frame.selfPosition)
      }
      stack.removeLast()
    }
  }

  private func addTableauState(
    _ behavior: LiveBehaviorGraph, _ tableau: LiveTableau, _ set: [LiveSuccessor],
    _ rows: LiveRow, _ actionResults: ContiguousArray<UInt8>, _ source: LiveSource
  ) throws -> [Int]? {
    let index = source.index
    let atomCount = stateAtomCount
    var consistency = ContiguousArray<UInt8>(repeating: 0, count: tableau.nodes.count * set.count)
    evaluation.setSource(source)
    do {
      for node in 0..<tableau.nodes.count {
        for position in 0..<set.count {
          if try holdsNode(behavior, node, set[position].state, rows, position * atomCount) {
            consistency[node * set.count + position] = 1
          }
        }
      }
    } catch {
      evaluation.setSource(nil)
      throw error
    }
    evaluation.setSource(nil)
    if !hasState(behavior, index) { behavior.stateCount += 1 }
    behavior.isDone.set(index, 1)
    let nodes = liveGetStateNodes(behavior, index)
    for node in nodes {
      liveSetStateResults(behavior, node)
      var successors: [Int] = []
      var actions: [Int] = []
      var seenSuccessors: Set<Int>?
      var selfPosition = -1
      for position in 0..<set.count {
        let successor = set[position]
        try fingerprintSuccessor(source, successor.state)
        let isDone = behavior.isDone.value(successor.index, default: 0) == 1
        let tableauNode = Int(behavior.nodeTableaux.data[node])
        for next in tableau.nodes[tableauNode].successors {
          if consistency[next * set.count + position] == 0 { continue }
          let existing = getNodeId(behavior, successor.index, next)
          let target = existing ?? recordNode(behavior, successor.index, next)
          if target == node && selfPosition == -1 { selfPosition = successors.count }
          successors.append(target)
          actions.append(position)
          try writeSuccessor(
            behavior, source, tableauNode, successor, next, actionResults,
            position * behavior.checks.actions.count, false, false)
          if existing == nil && isDone {
            try expandLate(
              behavior, tableau,
              LiveSource(
                index: successor.index, state: successor.state,
                level: getSuccessorLevel(source, successor.state)),
              target, rows, position * atomCount)
          }
        }
      }
      writeNode(behavior, node, successors, actionResults, actions, selfPosition)
    }
    if let errorNode = behavior.errorNode {
      return try liveGetStatePath(behavior, errorNode)
    }
    return nil
  }

  private func addPlainState(
    _ behavior: LiveBehaviorGraph, _ set: [LiveSuccessor],
    _ actionResults: ContiguousArray<UInt8>, _ index: Int
  ) {
    while behavior.nodeStates.length <= index {
      _ = livePushNode(behavior, behavior.nodeStates.length, -1)
    }
    liveSetStateResults(behavior, index)
    var successors: [Int] = []
    var actions: [Int] = []
    var selfPosition = -1
    plainSeenStamp += 1
    if plainSeenStamp == 0x7fff_ffff {
      for stamp in 0..<plainSeenStamps.count { plainSeenStamps[stamp] = 0 }
      plainSeenStamp = 1
    }
    let stamp = plainSeenStamp
    for position in 0..<set.count {
      let target = set[position].index
      if target >= plainSeenStamps.count {
        var size = max(1024, plainSeenStamps.count * 2)
        while size <= target { size *= 2 }
        var grown = ContiguousArray<Int32>(repeating: 0, count: size)
        for existing in 0..<plainSeenStamps.count { grown[existing] = plainSeenStamps[existing] }
        plainSeenStamps = grown
      }
      if liveIsWritten(behavior, target) && plainSeenStamps[target] == stamp { continue }
      plainSeenStamps[target] = stamp
      if target == index && selfPosition == -1 { selfPosition = successors.count }
      successors.append(target)
      actions.append(position)
    }
    if !liveIsWritten(behavior, index) { behavior.stateCount += 1 }
    writeNode(behavior, index, successors, actionResults, actions, selfPosition)
  }

  func addInitialState(_ index: Int, _ state: State) throws {
    let row = createRows(1)
    for behavior in behaviors {
      guard let tableau = behavior.solution.tableau else {
        behavior.initial.append(index)
        try writeInitialState(behavior, index, state, -1)
        continue
      }
      for node in 0..<tableau.initialCount {
        if try !isConsistent(behavior, node, nil, state, row, 0) { continue }
        behavior.initial.append(
          getNodeId(behavior, index, node) ?? recordNode(behavior, index, node))
        try writeInitialState(behavior, index, state, node)
      }
    }
  }

  func addState(
    _ index: Int, _ state: State, _ list: LiveSuccessorList, _ isRerun: Bool
  ) throws -> (path: [Int], solution: LiveSolution)? {
    let source = LiveSource(index: index, state: state, level: search.getLevel(index))
    evaluation.setSource(source)
    let set: [LiveSuccessor]
    do {
      if isRerun, let existing = successorSet {
        set = existing
      } else {
        set = try getSuccessorSet(index, state, list)
      }
    } catch {
      evaluation.setSource(nil)
      throw error
    }
    evaluation.setSource(nil)
    let ownPosition: Int
    if evaluation.isLevelRead && ownSuccessor.state !== state {
      ownPosition = set.count
    } else {
      ownPosition = set.firstIndex {
        $0.index == ownSuccessor.index && $0.state === ownSuccessor.state
      } ?? -1
    }
    let rows = createRows(ownPosition == set.count ? set.count + 1 : set.count)
    let offset = (ownPosition < 0 ? 0 : ownPosition) * stateAtomCount
    var edges = createEdgeRows(set.count)
    for behavior in behaviors {
      let actionCount = behavior.checks.actions.count
      var actionResults = ContiguousArray<UInt8>(repeating: 0, count: set.count * actionCount)
      for position in 0..<set.count {
        let successor = set[position]
        try checkAction(
          behavior, source, rows, offset, successor.state, &edges,
          position * actionIds.count, &actionResults, position * actionCount)
      }
      let tableau = behavior.solution.tableau
      var stateResults = behavior.stateResults
      try checkState(behavior, source, rows, offset, &stateResults, 0)
      behavior.stateResults = stateResults
      if isRerun {
        let hasEdges: Bool
        if tableau != nil {
          hasEdges = liveGetStateNodes(behavior, index).contains {
            behavior.edgeCounts.value($0, default: 0) > 0
          }
        } else {
          hasEdges = set.allSatisfy { liveIsWritten(behavior, $0.index) }
        }
        if hasEdges {
          throw EvaluationError("The behavior graph holds every edge of the state already.")
        }
      }
      if tableau == nil {
        if behavior.writer != nil {
          evaluation.setSource(source)
          do {
            for successor in set {
              try search.fingerprintView?(successor.state)
              let isSeen = liveIsWritten(behavior, successor.index)
              try writeSuccessor(
                behavior, source, -1, successor, -1, actionResults, 0, isSeen, false)
            }
          } catch {
            evaluation.setSource(nil)
            throw error
          }
          evaluation.setSource(nil)
        }
        if behavior.writer == nil, search.fingerprintView != nil {
          for successor in set {
            try fingerprintSuccessor(source, successor.state)
          }
        }
        addPlainState(behavior, set, actionResults, index)
        continue
      }
      if let accepted = try addTableauState(
        behavior, tableau!, set, rows, actionResults, source)
      {
        return (accepted, behavior.solution)
      }
    }
    if successorSlots.count > liveSuccessorCapacity * capacityMultiplier {
      capacityMultiplier += 1
    }
    return nil
  }

  func storeState(_ pending: Int, _ index: Int) {
    for behavior in behaviors {
      for node in liveGetStateNodes(behavior, pending) {
        behavior.nodeStates.data[node] = Int32(index)
        linkNode(behavior, index, node)
      }
    }
  }

  func getStateCounts() -> [Int] { behaviors.map(\.stateCount) }

  func findViolation() throws -> LiveLasso? {
    for behavior in behaviors {
      let solution = behavior.solution
      let model = solution.models.count == 1 ? solution.models[0] : liveFindFirstModel(behavior)
      guard let model else { continue }
      if let lasso = try liveFindLassoInModel(behavior, model) {
        return lasso
      }
    }
    return nil
  }
}

private func liveGetPath(_ behavior: LiveBehaviorGraph, _ target: Int) throws -> [Int] {
  if behavior.initial.contains(target) { return [target] }
  var parents: [Int: Int] = [:]
  var queue: [Int] = []
  for node in behavior.initial {
    if !liveIsWritten(behavior, node) { continue }
    queue.append(node)
    parents[node] = -1
  }
  var position = 0
  while position < queue.count {
    let current = queue[position]
    position += 1
    for next in liveNodeSuccessorRange(behavior, current).map({ Int(behavior.edgeTargets.data[$0]) }) {
      if next == current && behavior.solution.tableau != nil { continue }
      if next == target {
        var path = [target]
        var node = current
        while node != -1 {
          path.append(node)
          node = parents[node] ?? -1
        }
        return path
      }
      if !liveIsWritten(behavior, next) || parents[next] != nil { continue }
      parents[next] = current
      queue.append(next)
    }
  }
  throw EvaluationError("Couldn't re-create liveness trace (path) starting at: \(target)")
}

private func liveRemoveRepeats(_ path: [Int]) -> [Int] {
  var result: [Int] = []
  for (position, node) in path.enumerated() {
    if position == 0 || path[position - 1] != node { result.append(node) }
  }
  return result
}

private func liveGetStatePath(_ behavior: LiveBehaviorGraph, _ target: Int) throws -> [Int] {
  let path = try liveGetPath(behavior, target).reversed().map {
    Int(behavior.nodeStates.value($0, default: 0))
  }
  return liveRemoveRepeats(path)
}

private struct LiveFairnessModel {
  let position: Int
  let eventuallyAlways: [Int]
  let allowed: ContiguousArray<Int32>
  let actions: ContiguousArray<Int32>
  let states: ContiguousArray<Int32>
}

private func liveFindFirstModel(_ behavior: LiveBehaviorGraph) -> LiveErrorModel? {
  let solution = behavior.solution
  let nodeCount = behavior.nodeStates.length
  let promiseCount = solution.promises.count
  let actionWords = liveGetActionWords(solution)
  let stateWords = behavior.stateResults.count
  let edgeStarts = behavior.edgeStarts.data
  let edgeCounts = behavior.edgeCounts.data
  let edgeActions = behavior.edgeActions.data
  let targets = behavior.edgeTargets.data
  var components = ContiguousArray<Int32>(repeating: 0, count: nodeCount)
  var links = ContiguousArray<Int32>(repeating: Int32(liveUnvisited), count: nodeCount)
  var lowLinks = ContiguousArray<Int32>(repeating: 0, count: nodeCount)
  var nextEdges = ContiguousArray<Int32>(repeating: 0, count: nodeCount)
  var path = ContiguousArray<Int32>(repeating: 0, count: nodeCount)
  var members = ContiguousArray<Int32>(repeating: 0, count: nodeCount)
  var taken = ContiguousArray<Int32>(repeating: 0, count: actionWords)
  var held = ContiguousArray<Int32>(repeating: 0, count: stateWords)
  var pending: [(nodes: [Int], models: [LiveFairnessModel])] = []
  var lastRegion = 0
  var firstModel = solution.models.count

  func isFulfilled(_ start: Int, _ end: Int, _ promise: Int) -> Bool {
    for position in start..<end {
      let tableauNode = Int(behavior.nodeTableaux.data[Int(members[position])])
      if behavior.fulfillments[tableauNode * promiseCount + promise] == 1 { return true }
    }
    return false
  }

  /// During the search an edge can lead to a state that the graph does not hold yet.
  func isInComponent(_ node: Int, _ component: Int32) -> Bool {
    node >= 0 && node < nodeCount && components[node] == component
  }

  func popComponent(_ root: Int, _ end: Int) -> Int {
    var start = end
    repeat {
      start -= 1
      components[Int(members[start])] = Int32(liveNoNode - 1 - root)
    } while Int(members[start]) != root
    return start
  }

  func checkComponent(
    _ start: Int, _ end: Int, _ allowed: ContiguousArray<Int32>, _ models: [LiveFairnessModel]
  ) {
    let component = components[Int(members[start])]
    if end - start == 1 {
      let edge = Int(behavior.selfEdges.data[Int(members[start])])
      if edge == liveNoNode
        || !liveHasActions(edgeActions, edge * actionWords, allowed)
      {
        return
      }
    }
    for promise in 0..<promiseCount {
      if !isFulfilled(start, end, promise) { return }
    }
    for word in 0..<actionWords { taken[word] = 0 }
    for word in 0..<stateWords { held[word] = 0 }
    for position in start..<end {
      let node = Int(members[position])
      for word in 0..<stateWords {
        held[word] |= behavior.nodeResults.data[node * stateWords + word]
      }
      let lastEdge = Int(edgeStarts[node]) + Int(edgeCounts[node])
      for edge in Int(edgeStarts[node])..<lastEdge {
        if !isInComponent(Int(targets[edge]), component)
          || !liveHasActions(edgeActions, edge * actionWords, allowed)
        {
          continue
        }
        for word in 0..<actionWords {
          taken[word] |= edgeActions[edge * actionWords + word]
        }
      }
    }
    var remaining: [LiveFairnessModel] = []
    for model in models {
      if model.position < firstModel
        && liveHasActions(taken, 0, model.actions)
        && liveHasActions(held, 0, model.states)
      {
        remaining.append(model)
      }
    }
    if remaining.isEmpty { return }
    let nodes = (start..<end).map { Int(members[$0]) }
    func findUnmet(_ model: LiveFairnessModel) -> Int? {
      model.eventuallyAlways.first { check in
        ((UInt32(bitPattern: allowed[check >> 5]) >> UInt32(check & 31)) & 1) == 0
      }
    }
    while !remaining.isEmpty {
      let last = remaining[remaining.count - 1]
      if let unmet = findUnmet(last) {
        pending.append((nodes, remaining.filter { $0.eventuallyAlways.contains(unmet) }))
        remaining = remaining.filter { !$0.eventuallyAlways.contains(unmet) }
      } else {
        firstModel = last.position
        break
      }
    }
    if remaining.isEmpty { return }
    if let unmet = findUnmet(remaining[0]) {
      pending.append((nodes, remaining.filter { !$0.eventuallyAlways.contains(unmet) }))
      pending.append((nodes, remaining.filter { $0.eventuallyAlways.contains(unmet) }))
    } else {
      firstModel = remaining[0].position
    }
  }

  func searchFrom(
    _ start: Int, _ region: Int, _ allowed: ContiguousArray<Int32>, _ models: [LiveFairnessModel]
  ) {
    var nextLink: Int32 = 0
    var memberCount = 0
    var depth = 0
    path[0] = Int32(start)
    while depth >= 0 {
      let node = Int(path[depth])
      if links[node] == Int32(liveUnvisited) {
        links[node] = nextLink
        lowLinks[node] = nextLink
        nextLink += 1
        nextEdges[node] = edgeStarts[node]
        members[memberCount] = Int32(node)
        memberCount += 1
      }
      if Int(nextEdges[node]) < Int(edgeStarts[node]) + Int(edgeCounts[node]) {
        let edge = Int(nextEdges[node])
        nextEdges[node] += 1
        let next = Int(targets[edge])
        if !isInComponent(next, Int32(region))
          || !liveHasActions(edgeActions, edge * actionWords, allowed)
        {
          continue
        }
        if links[next] == Int32(liveUnvisited) {
          depth += 1
          path[depth] = Int32(next)
        } else {
          lowLinks[node] = min(lowLinks[node], links[next])
        }
        continue
      }
      if lowLinks[node] == links[node] {
        let end = memberCount
        memberCount = popComponent(node, end)
        checkComponent(memberCount, end, allowed, models)
        if models[0].position >= firstModel { return }
      }
      depth -= 1
      if depth >= 0 {
        let parent = Int(path[depth])
        lowLinks[parent] = min(lowLinks[parent], lowLinks[node])
      }
    }
  }

  func searchRegion(
    _ nodes: [Int], _ region: Int, _ allowed: ContiguousArray<Int32>, _ models: [LiveFairnessModel]
  ) {
    for node in nodes {
      if models[0].position >= firstModel { return }
      if Int(components[node]) == region {
        searchFrom(node, region, allowed, models)
      }
    }
  }

  let models: [LiveFairnessModel] = solution.models.enumerated().map { position, model in
    LiveFairnessModel(
      position: position,
      eventuallyAlways: model.eventuallyAlways,
      allowed: liveCreateMask(actionWords, model.eventuallyAlways),
      actions: liveCreateMask(actionWords, model.eventuallyAlways + model.infinitelyOftenActions),
      states: liveCreateMask(stateWords, model.infinitelyOftenStates))
  }
  for node in 0..<nodeCount {
    components[node] = liveIsWritten(behavior, node) ? 0 : Int32(liveNoNode)
  }
  searchRegion(
    behavior.initial, 0, ContiguousArray<Int32>(repeating: 0, count: actionWords), models)
  while let item = pending.popLast() {
    let candidates = item.models.filter { $0.position < firstModel }
    if candidates.isEmpty { continue }
    lastRegion += 1
    for node in item.nodes {
      components[node] = Int32(lastRegion)
      links[node] = Int32(liveUnvisited)
    }
    var allowed = candidates[0].allowed
    for candidate in candidates.dropFirst() {
      for word in 0..<allowed.count { allowed[word] &= candidate.allowed[word] }
    }
    searchRegion(item.nodes, lastRegion, allowed, candidates)
  }
  return firstModel < solution.models.count ? solution.models[firstModel] : nil
}

private func liveFindLassoInModel(
  _ behavior: LiveBehaviorGraph, _ model: LiveErrorModel
) throws -> LiveLasso? {
  let solution = behavior.solution
  let words = liveGetActionWords(solution)
  let edgeActions = behavior.edgeActions.data
  let edgeStarts = behavior.edgeStarts.data
  let edgeCounts = behavior.edgeCounts.data
  let targets = behavior.edgeTargets.data
  let allowed = liveCreateMask(words, model.eventuallyAlways)
  func getAction(_ node: Int, _ edge: Int, _ position: Int) -> Bool {
    let word = edgeActions[(Int(edgeStarts[node]) + edge) * words + (position >> 5)]
    return ((UInt32(bitPattern: word) >> UInt32(position & 31)) & 1) == 1
  }
  func isAllowed(_ node: Int, _ edge: Int) -> Bool {
    liveHasActions(edgeActions, (Int(edgeStarts[node]) + edge) * words, allowed)
  }
  let nodeCount = behavior.nodeStates.length
  var links = ContiguousArray<Int32>(repeating: Int32(liveUnvisited), count: nodeCount)
  var roots = ContiguousArray<Int32>(repeating: Int32(liveNoNode), count: nodeCount)
  var taken = ContiguousArray<Int32>(repeating: 0, count: words)
  var isQueued = ContiguousArray<UInt8>(repeating: 0, count: nodeCount)
  var queue = ContiguousArray<Int32>(repeating: 0, count: nodeCount)
  var queueSize = 0
  func enqueue(_ node: Int) {
    if isQueued[node] == 1 { return }
    isQueued[node] = 1
    queue[queueSize] = Int32(node)
    queueSize += 1
  }
  for node in behavior.initial where liveIsWritten(behavior, node) {
    enqueue(node)
  }
  var stack: [Int] = []
  var components: [Int] = []

  func isStuttering(_ node: Int) -> Bool {
    let edge = Int(behavior.selfEdges.data[node])
    return edge != liveNoNode && liveHasActions(edgeActions, edge * words, allowed)
  }
  func isFulfilled(_ node: Int, _ promise: Int) -> Bool {
    behavior.fulfillments[Int(behavior.nodeTableaux.data[node]) * solution.promises.count + promise]
      == 1
  }
  func isFulfilledNode(_ node: Int, _ promise: Int) -> Bool {
    isFulfilled(node, promise)
  }

  func getClosingPath(_ root: Int, _ end: Int, _ membersByState: [Int: [Int]]) throws -> [Int] {
    if end == root { return [] }
    let start = Int(behavior.nodeStates.data[end])
    var parents: [Int: Int] = [:]
    var seen: Set<Int> = [start]
    var innerQueue: [(Int, Int)] = []
    var state = start
    var parent = -1
    var position = 0
    while true {
      for node in membersByState[state] ?? [] {
        let range = liveNodeSuccessorRange(behavior, node)
        var edge = 0
        for index in range {
          let next = Int(targets[index])
          defer { edge += 1 }
          if next == node || !isAllowed(node, edge) { continue }
          if next == root {
            var path: [Int] = []
            var item = state
            var itemParent = parent
            while item != start {
              path.append(item)
              item = itemParent
              itemParent = parents[item] ?? -1
            }
            path.append(start)
            return path
          }
          let nextState = Int(behavior.nodeStates.value(next, default: Int32(liveNoNode)))
          if membersByState[nextState] == nil || seen.contains(nextState) { continue }
          seen.insert(nextState)
          innerQueue.append((nextState, state))
        }
      }
      parents[state] = parent
      if position >= innerQueue.count {
        throw EvaluationError("TLC failed to build the counterexample of a liveness property")
      }
      (state, parent) = innerQueue[position]
      position += 1
    }
  }

  func getLasso(
    _ root: Int, _ members: Set<Int>, _ membersByState: [Int: [Int]]
  ) throws -> LiveLasso {
    let prefix = try liveGetStatePath(behavior, root)
    var cycleStack: [Int] = []
    var seen: Set<Int> = [root]
    var stateDone = [Bool](repeating: false, count: model.infinitelyOftenStates.count)
    var actionDone = [Bool](repeating: false, count: model.infinitelyOftenActions.count)
    var promiseDone = [Bool](repeating: false, count: solution.promises.count)
    var remainingCount = stateDone.count + actionDone.count + promiseDone.count
    var currentNode = root
    func moveTo(_ next: Int) {
      cycleStack.append(currentNode)
      currentNode = next
    }
    while remainingCount > 0 {
      let countAtStart = remainingCount
      while true {
        for (slot, position) in model.infinitelyOftenStates.enumerated()
        where !stateDone[slot] && liveGetStateResult(behavior, currentNode, position) {
          stateDone[slot] = true
          remainingCount -= 1
        }
        for position in 0..<solution.promises.count
        where !promiseDone[position] && isFulfilled(currentNode, position) {
          promiseDone[position] = true
          remainingCount -= 1
        }
        if remainingCount <= 0 { break }
        var lastNext = -1
        var unvisitedNext = -1
        let countBeforeActions = remainingCount
        var isTaken = false
        let range = liveNodeSuccessorRange(behavior, currentNode)
        var edge = 0
        for index in range {
          let next = Int(targets[index])
          defer { edge += 1 }
          let nodeState = Int(behavior.nodeStates.value(next, default: Int32(liveNoNode)))
          if membersByState[nodeState] != nil {
            if !members.contains(next) || !isAllowed(currentNode, edge) { continue }
            lastNext = next
            for (slot, position) in model.infinitelyOftenActions.enumerated()
            where !actionDone[slot] && getAction(currentNode, edge, position) {
              actionDone[slot] = true
              remainingCount -= 1
            }
          }
          if remainingCount < countBeforeActions {
            moveTo(next)
            seen.removeAll()
            isTaken = true
            break
          }
          if members.contains(next) && !seen.contains(next) { unvisitedNext = next }
        }
        if isTaken { break }
        if remainingCount < countAtStart {
          moveTo(lastNext)
          seen.removeAll()
          break
        }
        while unvisitedNext == -1 {
          guard let previous = cycleStack.popLast() else {
            throw EvaluationError("TLC failed to build the counterexample of a liveness property")
          }
          currentNode = previous
          let previousRange = liveNodeSuccessorRange(behavior, previous)
          var found = false
          for index in previousRange {
            let next = Int(targets[index])
            if members.contains(next) && !seen.contains(next) {
              unvisitedNext = next
              found = true
              break
            }
          }
          if found { break }
        }
        moveTo(unvisitedNext)
        seen.insert(unvisitedNext)
      }
    }
    var postfix = try getClosingPath(root, currentNode, membersByState)
    if !cycleStack.isEmpty {
      for position in stride(from: cycleStack.count - 1, through: 0, by: -1) {
        let state = Int(behavior.nodeStates.data[cycleStack[position]])
        if postfix.last != state { postfix.append(state) }
      }
    }
    let cycleState = prefix[prefix.count - 1]
    if postfix.last == cycleState { postfix.removeLast() }
    return LiveLasso(
      prefix: Array(prefix.dropLast()), cycle: [cycleState] + postfix.reversed(),
      isCycleConstrained: liveGraphIsCycleConstrained(solution))
  }

  func checkComponent(_ root: Int) throws -> LiveLasso? {
    let innerTop = components.popLast() ?? root
    if innerTop == root && !isStuttering(innerTop) {
      links[innerTop] = Int32(liveMaximumLink)
      return nil
    }
    var component: [Int] = []
    var member = innerTop
    while true {
      component.append(member)
      roots[member] = Int32(root)
      links[member] = Int32(liveMaximumLink)
      if member == root { break }
      member = components.popLast() ?? root
    }
    let size = component.count
    for position in model.infinitelyOftenStates {
      var found = false
      for index in 0..<size where liveGetStateResult(behavior, component[index], position) {
        found = true
        break
      }
      if !found { return nil }
    }
    for word in 0..<words { taken[word] = 0 }
    for member in component {
      let start = Int(edgeStarts[member])
      let end = start + Int(edgeCounts[member])
      for edge in start..<end {
        let target = Int(targets[edge])
        if target < 0 || target >= roots.count || roots[target] != Int32(root)
          || !liveHasActions(edgeActions, edge * words, allowed)
        {
          continue
        }
        for word in 0..<words { taken[word] |= edgeActions[edge * words + word] }
      }
    }
    for position in model.infinitelyOftenActions {
      if ((UInt32(bitPattern: taken[position >> 5]) >> UInt32(position & 31)) & 1) == 0 {
        return nil
      }
    }
    for promise in 0..<solution.promises.count {
      var found = false
      for member in component where isFulfilledNode(member, promise) {
        found = true
        break
      }
      if !found { return nil }
    }
    let members = Set(component)
    var membersByState: [Int: [Int]] = [:]
    for member in component {
      let state = Int(behavior.nodeStates.data[member])
      membersByState[state, default: []].append(member)
    }
    return try getLasso(root, members, membersByState)
  }

  var position = 0
  while position < queueSize {
    let start = Int(queue[position])
    position += 1
    if links[start] != Int32(liveUnvisited) { continue }
    stack.removeAll()
    stack.append(start)
    stack.append(liveUnvisited)
    stack.append(0)
    var nextLink = 0
    while stack.count >= 3 {
      let lowLink = stack.removeLast()
      let location = stack.removeLast()
      let node = stack.removeLast()
      if location == liveSccMarker {
        if links[node] == Int32(lowLink) {
          if let lasso = try checkComponent(node) { return lasso }
        }
        if stack.isEmpty {
          stack.append(lowLink)
        } else {
          stack[stack.count - 1] = min(stack[stack.count - 1], lowLink)
        }
        continue
      }
      if links[node] != Int32(liveUnvisited) {
        stack.append(min(lowLink, Int(links[node])))
        continue
      }
      links[node] = Int32(nextLink)
      stack.append(lowLink)
      stack.append(node)
      stack.append(liveSccMarker)
      components.append(node)
      var nextLowLink = nextLink
      nextLink += 1
      let startEdge = Int(edgeStarts[node])
      let endEdge = startEdge + Int(edgeCounts[node])
      for edge in startEdge..<endEdge {
        let next = Int(targets[edge])
        if !liveIsWritten(behavior, next) { continue }
        if !liveHasActions(edgeActions, edge * words, allowed) {
          if links[next] == Int32(liveUnvisited) { enqueue(next) }
          continue
        }
        if links[next] == Int32(liveUnvisited) {
          stack.append(next)
          stack.append(liveUnvisited)
        } else {
          nextLowLink = min(nextLowLink, Int(links[next]))
        }
      }
      stack.append(nextLowLink)
    }
  }
  return nil
}
