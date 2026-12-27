struct LiveStep {
  let state: Int
  let action: Action?
  let nextState: State?

  init(_ state: Int, _ action: Action?, nextState: State? = nil) {
    self.state = state
    self.action = action
    self.nextState = nextState
  }
}

import Foundation

struct LiveLasso {
  let prefix: [Int]
  let cycle: [Int]
  let isCycleConstrained: Bool
}

private let liveNoNode = -1
private let liveUnwritten = -1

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

private func liveIsCycleConstrained(_ solution: LiveSolution) -> Bool {
  solution.promises.contains { liveContainsAlways($0) }
    || solution.models.contains { !liveIsEmptyModel($0) }
}

extension State: Hashable {
  public static func == (lhs: State, rhs: State) -> Bool { lhs === rhs }
  public func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
}

private final class LiveEvaluationCache {
  private struct StatePredicateKey: Hashable {
    let state: State
    let expression: LiveExpr

    static func == (lhs: StatePredicateKey, rhs: StatePredicateKey) -> Bool {
      lhs.state === rhs.state && lhs.expression === rhs.expression
    }

    func hash(into hasher: inout Hasher) {
      hasher.combine(ObjectIdentifier(state))
      hasher.combine(ObjectIdentifier(expression))
    }
  }
  private struct ActionPredicateKey: Hashable {
    let from: State
    let to: State
    let expression: LiveExpr

    static func == (lhs: ActionPredicateKey, rhs: ActionPredicateKey) -> Bool {
      lhs.from === rhs.from && lhs.to === rhs.to && lhs.expression === rhs.expression
    }

    func hash(into hasher: inout Hasher) {
      hasher.combine(ObjectIdentifier(from))
      hasher.combine(ObjectIdentifier(to))
      hasher.combine(ObjectIdentifier(expression))
    }
  }
  private struct ActionPairKey: Hashable {
    let from: State
    let to: State

    static func == (lhs: ActionPairKey, rhs: ActionPairKey) -> Bool {
      lhs.from === rhs.from && lhs.to === rhs.to
    }

    func hash(into hasher: inout Hasher) {
      hasher.combine(ObjectIdentifier(from))
      hasher.combine(ObjectIdentifier(to))
    }
  }
  private var actionKeyIds: [String: Int] = [:]
  private var actionResults: [ActionPairKey: [Int8]] = [:]
  private var actionIdCount = 0
  private var statePredicateCache: [StatePredicateKey: Bool] = [:]
  private var actionPredicateCache: [ActionPredicateKey: Bool] = [:]

  func statePredicate(
    _ predicate: LiveExpr, _ state: State,
    _ evaluate: () throws -> Bool
  ) throws -> Bool {
    let key = StatePredicateKey(state: state, expression: predicate)
    if let cached = statePredicateCache[key] { return cached }
    let value = try evaluate()
    statePredicateCache[key] = value
    return value
  }

  func actionPredicate(
    _ predicate: LiveExpr, _ state: State, _ next: State,
    _ evaluate: () throws -> Bool
  ) throws -> Bool {
    let key = ActionPredicateKey(from: state, to: next, expression: predicate)
    if let cached = actionPredicateCache[key] { return cached }
    let value = try evaluate()
    actionPredicateCache[key] = value
    return value
  }

  func actionId(_ key: String) -> Int {
    if let existing = actionKeyIds[key] { return existing }
    let id = actionIdCount
    actionIdCount += 1
    actionKeyIds[key] = id
    return id
  }

  func actionResult(
    _ id: Int, _ state: State, _ next: State, _ evaluate: () throws -> Bool
  ) throws -> Bool {
    let pair = ActionPairKey(from: state, to: next)
    let value: Bool
    if let cached = actionResults[pair]?[id], cached >= 0 {
      value = cached == 1
    } else {
      value = try evaluate()
      actionResults[pair, default: [Int8](repeating: -1, count: actionIdCount)][id] = value ? 1 : 0
    }
    return value
  }
}

private struct LiveSuccessor {
  let index: Int
  let state: State
}

private final class LiveExpandFrame {
  let sourceIndex: Int
  let sourceLevel: Int
  let node: Int
  let tableauNode: LiveTableauNode
  let state: State
  let selfResults: [Int]
  var actions: [Int] = []
  var successors: [Int] = []
  var selfPosition = -1
  var batches: [[Int]]
  var phase = 0
  var index = 0
  var successor: LiveSuccessor?
  var results: [Int] = []
  var actionIndex = 0
  var nextIndex = 0

  init(
    sourceIndex: Int, sourceLevel: Int, node: Int, tableauNode: LiveTableauNode, state: State,
    selfResults: [Int]
  ) {
    self.sourceIndex = sourceIndex
    self.sourceLevel = sourceLevel
    self.node = node
    self.tableauNode = tableauNode
    self.state = state
    self.selfResults = selfResults
    self.batches = [selfResults]
  }

  func pushSuccessor(_ target: Int, _ action: Int) {
    if target == node && selfPosition == -1 { selfPosition = successors.count }
    successors.append(target)
    actions.append(action)
  }

  func hasSuccessor(_ target: Int) -> Bool { successors.contains(target) }
}

private func liveSameState(_ left: State, _ right: State) throws -> Bool {
  guard left.values.count == right.values.count else { return false }
  for (first, second) in zip(left.values, right.values) {
    guard let first, let second else { return false }
    guard try first.isEqual(to: second) else { return false }
  }
  return true
}

private final class LiveBehavior {
  let solution: LiveSolution
  let writer: LivenessWriter?
  let cache: LiveEvaluationCache
  let actionIds: [Int]
  var nodeStates: [Int] = []
  var nodeTableaux: [Int] = []
  var edgeStarts: [Int] = []
  var edgeCounts: [Int] = []
  var selfEdges: [Int] = []
  var edgeTargets: [Int] = []
  var edgeActions: [[Int]] = []
  var nodeResults: [Set<Int>] = []
  var fulfillments: [[Bool]] = []
  var initial: [Int] = []
  var firstNode: [Int: Int] = [:]
  var lastNode: [Int: Int] = [:]
  var nextSiblings: [Int: Int] = [:]
  var isDone: [Int: Bool] = [:]
  var stateCount = 0
  var errorNode: Int?
  var scannedState = liveNoNode
  var lastScanned = liveNoNode
  var scannedNodes: [Int] = []
  private var stateResultsCache: [State: Set<Int>] = [:]

  init(_ solution: LiveSolution, writer: LivenessWriter?, cache: LiveEvaluationCache) {
    self.solution = solution
    self.writer = writer
    self.cache = cache
    self.actionIds = solution.actionKeys.map { cache.actionId($0) }
    if let tableau = solution.tableau {
      fulfillments = tableau.nodes.map { node in
        solution.promises.map { solution.isFulfilling(node.particle, $0) }
      }
      scannedNodes = Array(repeating: liveNoNode, count: tableau.nodes.count)
    }
  }

  func evaluateStatePredicate(
    _ predicate: LiveExpr, _ state: State, _ spec: Specification
  ) throws -> Bool {
    try cache.statePredicate(predicate, state) {
      let value: Bool
      switch predicate.kind {
      case .boolean(let constant):
        value = constant
      case .not(let body):
        value = try !evaluateStatePredicate(body, state, spec)
      case .and(let operands):
        var result = true
        for operand in operands where !(try evaluateStatePredicate(operand, state, spec)) {
          result = false
          break
        }
        value = result
      case .or(let operands):
        var result = false
        for operand in operands where try evaluateStatePredicate(operand, state, spec) {
          result = true
          break
        }
        value = result
      default:
        value = try liveHoldsState(predicate, state: state, spec: spec)
      }
      return value
    }
  }

  func evaluateActionPredicate(
    _ predicate: LiveExpr, _ state: State, _ next: State, _ spec: Specification
  ) throws -> Bool {
    try cache.actionPredicate(predicate, state, next) {
      let value: Bool
      switch predicate.kind {
      case .boolean(let constant):
        value = constant
      case .not(let body):
        value = try !evaluateActionPredicate(body, state, next, spec)
      case .and(let operands):
        var result = true
        for operand in operands {
          if try !evaluateActionPredicate(operand, state, next, spec) {
            result = false
            break
          }
        }
        value = result
      case .or(let operands):
        var result = false
        for operand in operands {
          if try evaluateActionPredicate(operand, state, next, spec) {
            result = true
            break
          }
        }
        value = result
      case .next(let body):
        value = try evaluateActionPredicate(body, next, next, spec)
      case .state, .enabled:
        value = try evaluateStatePredicate(predicate, state, spec)
      default:
        value = try liveHoldsAction(predicate, state, next, spec)
      }
      return value
    }
  }

  func cachedStateResults(
    _ state: State, _ spec: Specification
  ) throws -> Set<Int> {
    if let cached = stateResultsCache[state] { return cached }
    var result: Set<Int> = []
    for (index, check) in solution.stateChecks.enumerated() {
      if try evaluateStatePredicate(check, state, spec) { result.insert(index) }
    }
    stateResultsCache[state] = result
    return result
  }

  func cachedActionResults(
    _ state: State, _ next: State, _ spec: Specification
  ) throws -> [Int] {
    var result: [Int] = []
    for (index, check) in solution.actionChecks.enumerated() {
      if try cache.actionResult(actionIds[index], state, next, {
        try evaluateActionPredicate(check, state, next, spec)
      }) { result.append(index) }
    }
    return result
  }

  func stateNodes(_ state: Int) -> [Int] {
    var result: [Int] = []
    var node = firstNode[state] ?? liveNoNode
    while node != liveNoNode {
      result.append(node)
      node = nextSiblings[node] ?? liveNoNode
    }
    return result
  }

  func hasState(_ state: Int) -> Bool {
    isDone[state] == true || firstNode[state] != nil
  }

  func recordNode(_ state: Int, _ tableauNode: Int) -> Int {
    if !hasState(state) { stateCount += 1 }
    let node = nodeStates.count
    nodeStates.append(state)
    nodeTableaux.append(tableauNode)
    edgeStarts.append(liveUnwritten)
    edgeCounts.append(0)
    selfEdges.append(liveNoNode)
    nodeResults.append([])
    let last = lastNode[state] ?? liveNoNode
    if last == liveNoNode { firstNode[state] = node }
    else { nextSiblings[last] = node }
    lastNode[state] = node
    nextSiblings[node] = liveNoNode
    return node
  }

  func getNodeId(_ state: Int, _ tableauNode: Int) -> Int? {
    guard solution.tableau != nil else { return state }
    let known = scannedNodes[tableauNode]
    if known != liveNoNode, nodeStates[known] == state { return known }
    if scannedState != state {
      scannedState = state
      lastScanned = liveNoNode
    }
    var last = lastScanned
    var node = last == liveNoNode ? (firstNode[state] ?? liveNoNode) : (nextSiblings[last] ?? liveNoNode)
    while node != liveNoNode {
      last = node
      scannedNodes[nodeTableaux[node]] = node
      if nodeTableaux[node] == tableauNode { break }
      node = nextSiblings[node] ?? liveNoNode
    }
    lastScanned = last
    return node == liveNoNode ? nil : node
  }

  func isWritten(_ node: Int) -> Bool {
    node >= 0 && node < edgeStarts.count && edgeStarts[node] != liveUnwritten
  }

  func isWrittenIfRecorded(_ node: Int) -> Bool {
    isWritten(node)
  }

  func nodeSuccessors(_ node: Int) -> ArraySlice<Int> {
    let start = edgeStarts[node]
    return edgeTargets[start..<(start + edgeCounts[node])]
  }
}

private func liveStateResults(
  _ behavior: LiveBehavior, _ state: State, _ spec: Specification
) throws -> Set<Int> {
  try behavior.cachedStateResults(state, spec)
}

private func liveActionResults(
  _ behavior: LiveBehavior, _ state: State, _ next: State, _ spec: Specification
) throws -> [Int] {
  try behavior.cachedActionResults(state, next, spec)
}

private func liveHoldsNode(
  _ behavior: LiveBehavior, _ tableauNode: Int, _ state: State, _ spec: Specification
) throws -> Bool {
  guard let tableau = behavior.solution.tableau else { return true }
  for predicate in tableau.nodes[tableauNode].statePredicates {
    if try !behavior.evaluateStatePredicate(predicate, state, spec) { return false }
  }
  return true
}

private func evaluateLiveActionAtoms(
  _ behavior: LiveBehavior, _ expression: LiveExpr, _ state: State, _ next: State,
  _ spec: Specification
) throws {
  switch expression.kind {
  case .action:
    _ = try behavior.evaluateActionPredicate(expression, state, next, spec)
  case .not(let body), .always(let body), .eventually(let body), .next(let body):
    try evaluateLiveActionAtoms(behavior, body, state, next, spec)
  case .and(let operands), .or(let operands):
    for operand in operands {
      try evaluateLiveActionAtoms(behavior, operand, state, next, spec)
    }
  default:
    break
  }
}

private func evaluateLiveAtoms(
  _ behavior: LiveBehavior, _ expression: LiveExpr, _ state: State, _ spec: Specification
) throws {
  switch expression.kind {
  case .state, .enabled:
    _ = try behavior.evaluateStatePredicate(expression, state, spec)
  case .not(let body), .always(let body), .eventually(let body), .next(let body):
    try evaluateLiveAtoms(behavior, body, state, spec)
  case .and(let operands), .or(let operands):
    for operand in operands { try evaluateLiveAtoms(behavior, operand, state, spec) }
  default:
    break
  }
}

private func liveWriteNode(
  _ behavior: LiveBehavior, _ node: Int, _ targets: [Int], _ actions: [Int],
  _ actionResults: [[Int]], _ selfPosition: Int?
) {
  let start = behavior.edgeTargets.count
  behavior.edgeStarts[node] = start
  behavior.edgeCounts[node] = targets.count
  behavior.edgeTargets.append(contentsOf: targets)
  for action in actions {
    behavior.edgeActions.append(actionResults[action])
  }
  let selfEdge = selfPosition ?? targets.firstIndex(of: node) ?? -1
  behavior.selfEdges[node] = selfEdge == -1 ? liveNoNode : start + selfEdge
}

private final class LiveGraphBuilder {
  let spec: Specification
  var states: [State] = []
  var fingerprints: [UInt64] = []
  var levels: [Int] = []
  var transitions: [[LiveStep]] = []
  var successorSet: [[LiveSuccessor]] = []
  var behaviors: [LiveBehavior]
  let getGraphState: ((State, Int, UInt64) -> GraphState)?
  let cache: LiveEvaluationCache

  init(
    solutions: [LiveSolution], spec: Specification,
    createWriter: ((Bool) throws -> LivenessWriter)?,
    getGraphState: ((State, Int, UInt64) -> GraphState)?
  ) throws {
    self.spec = spec
    self.getGraphState = getGraphState
    let cache = LiveEvaluationCache()
    self.cache = cache
    self.behaviors = try solutions.map { solution in
      try LiveBehavior(
        solution, writer: try createWriter?(solution.tableau != nil), cache: cache)
    }
  }

  func prepare(
    states: [State], fingerprints: [UInt64], levels: [Int], transitions: [[LiveStep]]
  ) {
    self.states = states
    self.fingerprints = fingerprints
    self.levels = levels
    self.transitions = transitions
  }

  private func successorSetFromState(
    _ state: State, sourceIndex index: Int
  ) throws -> [LiveSuccessor] {
    var raw: [LiveSuccessor] = []
    for action in spec.actions {
      try spec.evaluator.forEachSuccessor(of: state, action) { next in
        var targetIndex = index
        for (candidateIndex, candidate) in self.states.enumerated() {
          if try liveSameState(candidate, next) {
            targetIndex = candidateIndex
            break
          }
        }
        if targetIndex == index, let view = self.spec.view {
          let targetView = try self.spec.evaluator.evaluate(view.body, nil, next, nil, [])
          for (candidateIndex, candidate) in self.states.enumerated() {
            let candidateView = try self.spec.evaluator.evaluate(
              view.body, nil, candidate, nil, [])
            if try targetView.isEqual(to: candidateView) {
              targetIndex = candidateIndex
              break
            }
          }
        }
        let storedState = targetIndex < self.states.count ? self.states[targetIndex] : next
        let successorState =
          try liveSameState(storedState, next) ? storedState : next
        var duplicate = false
        for item in raw where item.index == targetIndex {
          if try liveSameState(item.state, successorState) {
            duplicate = true
            break
          }
        }
        if !duplicate {
          raw.append(LiveSuccessor(index: targetIndex, state: successorState))
        }
        return true
      }
    }
    var hasSelf = false
    for item in raw where item.index == index {
      if try liveSameState(item.state, state) {
        hasSelf = true
        break
      }
    }
    if !hasSelf {
      raw.append(LiveSuccessor(index: index, state: state))
    }
    return try LiveGraphBuilder.hashOrderedSuccessors(raw, fingerprints)
  }

  private func computeSuccessorSet(_ index: Int) throws -> [LiveSuccessor] {
    var raw: [LiveSuccessor] = []
    if index < transitions.count {
      for step in transitions[index] where step.action != nil {
        let rawState = step.nextState ?? states[step.state]
        var nextState = rawState
        if step.state < states.count, try liveSameState(rawState, states[step.state]) {
          nextState = states[step.state]
        }
        let candidate = LiveSuccessor(index: step.state, state: nextState)
        if try !raw.contains(where: { item in
          if item.index != candidate.index { return false }
          return try liveSameState(item.state, candidate.state)
        }) {
          raw.append(candidate)
        }
      }
    }
    let selfPair = LiveSuccessor(index: index, state: states[index])
    if try !raw.contains(where: { item in
      if item.index != selfPair.index { return false }
      return try liveSameState(item.state, selfPair.state)
    }) {
      raw.append(selfPair)
    }
    return try LiveGraphBuilder.hashOrderedSuccessors(raw, fingerprints)
  }

  private func writeInitialState(
    _ behavior: LiveBehavior, _ index: Int, _ state: State, _ tableauNode: Int
  ) throws {
    guard let writer = behavior.writer, let getGraphState else { return }
    try writer.writeInitialState(
      getGraphState(state, 1, fingerprints[index]), tableauNode: tableauNode)
  }

  private func writeSuccessor(
    _ behavior: LiveBehavior, _ sourceIndex: Int, _ sourceLevel: Int, _ tableauNode: Int,
    _ successor: LiveSuccessor, _ successorNode: Int, _ actionResults: [Int], _ isSeen: Bool,
    _ isDotted: Bool
  ) throws {
    guard let writer = behavior.writer, let getGraphState else { return }
    let actionCount = behavior.solution.actionChecks.count
    let actionChecks = actionCount == 0 ? "" : "[" + (0..<actionCount).reversed().map {
      actionResults.contains($0) ? "t" : "f"
    }.joined() + "]"
    let successorLevel = successor.index == sourceIndex ? sourceLevel : sourceLevel + 1
    try writer.writeSuccessor(
      getGraphState(states[sourceIndex], sourceLevel, fingerprints[sourceIndex]), tableauNode,
      getGraphState(successor.state, successorLevel, fingerprints[successor.index]),
      successorNode, actionChecks, isSeen, isDotted)
  }

  private static func hashOrderedSuccessors(
    _ successors: [LiveSuccessor], _ fingerprints: [UInt64]
  ) throws -> [LiveSuccessor] {
    var slots = [Int](repeating: 0, count: 16)
    var count = 0
    func insert(_ position: Int, _ candidate: LiveSuccessor, _ length: Int) throws -> Int {
      let fp = fingerprints[candidate.index]
      var slot = Int((fp & 0x7fff_ffff) % UInt64(slots.count))
      while true {
        let entry = slots[slot]
        if entry == 0 {
          if count >= slots.count >> 1 {
            let old = slots
            slots = [Int](repeating: 0, count: old.count * 2 + 1)
            count = 0
            for item in old where item != 0 {
              let original = item - 1
              _ = try insert(original, successors[original], successors.count)
            }
            slot = Int((fp & 0x7fff_ffff) % UInt64(slots.count))
            while slots[slot] != 0 { slot = (slot + 1) % slots.count }
          }
          slots[slot] = position + 1
          count += 1
          return position
        }
        let storedPosition = entry - 1
        let stored = successors[storedPosition]
        if stored.index == candidate.index {
          if try liveSameState(stored.state, candidate.state) { return storedPosition }
        }
        slot = (slot + 1) % slots.count
      }
    }
    for (position, successor) in successors.enumerated() {
      _ = try insert(position, successor, successors.count)
    }
    var result: [LiveSuccessor] = []
    for entry in slots where entry != 0 {
      result.append(successors[entry - 1])
    }
    return result
  }

  func addInitialState(_ index: Int) throws {
    for behavior in behaviors {
      guard let tableau = behavior.solution.tableau else {
        behavior.initial.append(index)
        try writeInitialState(behavior, index, states[index], -1)
        continue
      }
      for node in 0..<tableau.initialCount {
        if try !liveHoldsNode(behavior, node, states[index], spec) { continue }
        let id = behavior.getNodeId(index, node) ?? behavior.recordNode(index, node)
        behavior.initial.append(id)
        try writeInitialState(behavior, index, states[index], node)
      }
    }
  }

  private func expandLate(
    _ behavior: LiveBehavior, _ tableau: LiveTableau, _ sourceIndex: Int, _ sourceLevel: Int,
    _ node: Int, _ state: State
  ) throws {
    var stack: [LiveExpandFrame] = []
    func makeFrame(
      _ sourceIndex: Int, _ sourceLevel: Int, _ node: Int, _ state: State
    ) throws -> LiveExpandFrame {
      behavior.nodeResults[node] = try liveStateResults(behavior, state, spec)
      let tableauNode = tableau.nodes[behavior.nodeTableaux[node]]
      let selfResults =
        tableauNode.successors.isEmpty ? [] : try liveActionResults(behavior, state, state, spec)
      return LiveExpandFrame(
        sourceIndex: sourceIndex, sourceLevel: sourceLevel, node: node, tableauNode: tableauNode,
        state: state, selfResults: selfResults)
    }
    stack.append(try makeFrame(sourceIndex, sourceLevel, node, state))
    while let frame = stack.last {
      if frame.phase == 0 {
        if frame.index < frame.tableauNode.successors.count {
          let next = frame.tableauNode.successors[frame.index]
          frame.index += 1
          if try !liveHoldsNode(behavior, next, frame.state, spec) { continue }
          if liveIsAccepting(tableau, next) && behavior.errorNode == nil
            && behavior.solution.models.contains(where: liveIsEmptyModel)
          {
            behavior.errorNode = frame.node
            continue
          }
          let existing = behavior.getNodeId(frame.sourceIndex, next)
          if let existing, frame.hasSuccessor(existing) { continue }
          let target = existing ?? behavior.recordNode(frame.sourceIndex, next)
          frame.pushSuccessor(target, 0)
          if existing == nil {
            stack.append(
              try makeFrame(frame.sourceIndex, frame.sourceLevel, target, frame.state))
          }
          continue
        }
        frame.phase = 1
        frame.index = 0
      }
      if frame.phase == 1 {
        if frame.successor == nil {
          let successors =
            try liveSameState(frame.state, states[frame.sourceIndex])
            ? successorSet[frame.sourceIndex]
            : try successorSetFromState(frame.state, sourceIndex: frame.sourceIndex)
          if frame.index >= successors.count {
            frame.phase = 2
            continue
          }
          let successor = successors[frame.index]
          frame.index += 1
          frame.successor = successor
          frame.results = try liveActionResults(behavior, frame.state, successor.state, spec)
          frame.actionIndex = frame.batches.count
          frame.batches.append(frame.results)
          frame.nextIndex = 0
        }
        guard let successor = frame.successor else { continue }
        if frame.nextIndex < frame.tableauNode.successors.count {
          let next = frame.tableauNode.successors[frame.nextIndex]
          frame.nextIndex += 1
          if try !liveHoldsNode(behavior, next, successor.state, spec) { continue }
          let existing = behavior.getNodeId(successor.index, next)
          if let existing, frame.hasSuccessor(existing) { continue }
          let target = existing ?? behavior.recordNode(successor.index, next)
          frame.pushSuccessor(target, frame.actionIndex)
          try writeSuccessor(
            behavior, frame.sourceIndex, frame.sourceLevel, behavior.nodeTableaux[frame.node],
            successor, next, frame.results, true, true)
          if existing == nil && behavior.isDone[successor.index] == true {
            stack.append(
              try makeFrame(successor.index, frame.sourceLevel + 1, target, successor.state))
          }
          continue
        }
        frame.successor = nil
        continue
      }
      if !frame.successors.isEmpty {
        liveWriteNode(
          behavior, frame.node, frame.successors, frame.actions, frame.batches,
          frame.selfPosition)
      }
      stack.removeLast()
    }
  }

  func addState(_ index: Int) throws {
    let state = states[index]
    let set = try computeSuccessorSet(index)
    if index < successorSet.count { successorSet[index] = set }
    else {
      while successorSet.count < index { successorSet.append([]) }
      successorSet.append(set)
    }
    for behavior in behaviors {
      guard let tableau = behavior.solution.tableau else {
        let sourceResults = try liveStateResults(behavior, state, spec)
        behavior.isDone[index] = true
        if behavior.firstNode[index] == nil { behavior.stateCount += 1 }
        while behavior.nodeStates.count <= index {
          _ = behavior.recordNode(behavior.nodeStates.count, -1)
        }
        behavior.nodeResults[index] = sourceResults
        var targets: [Int] = []
        var actions: [Int] = []
        var results: [[Int]] = []
        var selfPosition = -1
        for (position, successor) in set.enumerated() {
          if successor.index == index && selfPosition == -1 { selfPosition = targets.count }
          targets.append(successor.index)
          actions.append(position)
          let targetResults = try liveActionResults(behavior, state, successor.state, spec)
          results.append(targetResults)
          try writeSuccessor(
            behavior, index, levels[index], -1, successor, -1, targetResults,
            behavior.isWrittenIfRecorded(successor.index), false)
        }
        liveWriteNode(behavior, index, targets, actions, results, selfPosition)
        continue
      }
      if !behavior.hasState(index) { behavior.stateCount += 1 }
      behavior.isDone[index] = true
      for node in tableau.nodes {
        for predicate in node.statePredicates {
          try evaluateLiveAtoms(behavior, predicate, state, spec)
        }
      }
      for successor in set {
        for node in tableau.nodes {
          for term in node.particle {
            try evaluateLiveActionAtoms(behavior, term, state, successor.state, spec)
          }
        }
        _ = try liveActionResults(behavior, state, successor.state, spec)
      }
      let existingNodes = behavior.stateNodes(index)
      guard !existingNodes.isEmpty else { continue }
      let sourceResults = try liveStateResults(behavior, state, spec)
      var neededNodes = Set<Int>()
      for node in existingNodes {
        for next in tableau.nodes[behavior.nodeTableaux[node]].successors {
          neededNodes.insert(next)
        }
      }
      var consistency: [Int: [Bool]] = [:]
      for node in neededNodes {
        consistency[node] = try set.map { try liveHoldsNode(behavior, node, $0.state, spec) }
      }
      let actionResults = try set.map { try liveActionResults(behavior, state, $0.state, spec) }
      for node in existingNodes {
        behavior.nodeResults[node] = sourceResults
        var successors: [Int] = []
        var actions: [Int] = []
        var selfPosition = -1
        var seen = Set<Int>()
        for (position, successor) in set.enumerated() {
          let successorIndex = successor.index
          for next in tableau.nodes[behavior.nodeTableaux[node]].successors {
            if !(consistency[next]?[position] ?? false) { continue }
            let existing = behavior.getNodeId(successorIndex, next)
            if let existing, seen.contains(existing) { continue }
            let target = existing ?? behavior.recordNode(successorIndex, next)
            if target == node && selfPosition == -1 { selfPosition = successors.count }
            successors.append(target)
            actions.append(position)
            seen.insert(target)
            try writeSuccessor(
              behavior, index, levels[index], behavior.nodeTableaux[node], successor, next,
              actionResults[position], false, false)
            if existing == nil && behavior.isDone[successorIndex] == true {
              try expandLate(
                behavior, tableau, successorIndex,
                successorIndex == index ? levels[index] : levels[index] + 1, target,
                successor.state)
            }
          }
        }
        liveWriteNode(behavior, node, successors, actions, actionResults, selfPosition)
      }
    }
  }

  private func liveIsAccepting(_ tableau: LiveTableau, _ node: Int) -> Bool {
    let tableauNode = tableau.nodes[node]
    return tableauNode.particle.isEmpty && tableauNode.successors == [node]
  }
}

private struct LiveFairnessModel {
  let position: Int
  let eventuallyAlways: [Int]
  let allowed: Set<Int>
  let actions: Set<Int>
  let states: Set<Int>
}

private func liveFindFirstModel(_ behavior: LiveBehavior) throws -> LiveErrorModel? {
  let solution = behavior.solution
  let nodeCount = behavior.nodeStates.count
  let models = solution.models.enumerated().map { position, model in
    LiveFairnessModel(
      position: position,
      eventuallyAlways: model.eventuallyAlways,
      allowed: Set(model.eventuallyAlways),
      actions: Set(model.eventuallyAlways + model.infinitelyOftenActions),
      states: Set(model.infinitelyOftenStates))
  }
  var components = [Int](repeating: liveNoNode, count: nodeCount)
  var links = [Int](repeating: -1, count: nodeCount)
  var lowLinks = [Int](repeating: 0, count: nodeCount)
  var nextEdges = [Int](repeating: 0, count: nodeCount)
  var path = [Int](repeating: 0, count: nodeCount + 1)
  var members: [Int] = []
  var pending: [(nodes: [Int], models: [LiveFairnessModel])] = []
  var lastRegion = 0
  var firstModel = solution.models.count

  func isFulfilled(_ members: [Int], _ promise: Int) throws -> Bool {
    for node in members {
      if behavior.fulfillments[behavior.nodeTableaux[node]][promise] { return true }
    }
    return false
  }
  func hasActions(_ edge: Int, _ allowed: Set<Int>) -> Bool {
    for action in allowed {
      if !behavior.edgeActions[edge].contains(action) { return false }
    }
    return true
  }
  func checkComponent(_ members: [Int], _ allowed: Set<Int>, _ models: [LiveFairnessModel]) throws {
    let start = members.first!
    let component = components[start]
    func finish(_ remaining: [LiveFairnessModel]) throws {
      guard !remaining.isEmpty else { return }
      let nodes = members
      func findUnmet(_ model: LiveFairnessModel) -> Int? {
        model.eventuallyAlways.first { !allowed.contains($0) }
      }
      var rest = remaining
      while !rest.isEmpty {
        let last = rest[rest.count - 1]
        if let unmet = findUnmet(last) {
          pending.append((nodes, rest.filter { $0.eventuallyAlways.contains(unmet) }))
          rest = rest.filter { !$0.eventuallyAlways.contains(unmet) }
        } else {
          firstModel = last.position
          break
        }
      }
      if rest.isEmpty { return }
      if let unmet = findUnmet(rest[0]) {
        pending.append((nodes, rest.filter { !$0.eventuallyAlways.contains(unmet) }))
        pending.append((nodes, rest.filter { $0.eventuallyAlways.contains(unmet) }))
      } else {
        firstModel = rest[0].position
      }
    }
    if members.count == 1 {
      let node = members[0]
      let edge = behavior.selfEdges[node]
      if edge == liveNoNode || !hasActions(edge, allowed) { return }
    }
    for promise in 0..<solution.promises.count where try !isFulfilled(members, promise) { return }
    var taken: Set<Int> = []
    var held: Set<Int> = []
    for node in members {
      held.formUnion(behavior.nodeResults[node])
      let startEdge = behavior.edgeStarts[node]
      for edge in startEdge..<(startEdge + behavior.edgeCounts[node]) {
        let target = behavior.edgeTargets[edge]
        if target < 0 || target >= components.count { continue }
        if components[target] != component || !hasActions(edge, allowed) { continue }
        taken.formUnion(behavior.edgeActions[edge])
      }
    }
    let remaining = models.filter {
      $0.position < firstModel && $0.actions.isSubset(of: taken) && $0.states.isSubset(of: held)
    }
    try finish(remaining)
  }
  func searchFrom(_ start: Int, _ region: Int, _ allowed: Set<Int>, _ models: [LiveFairnessModel]) throws {
    var stack: [(node: Int, edge: Int)] = [(start, 0)]
    var nextLink = 0
    var componentMembers: [Int] = []
    var memberCount = 0
    var depth = 0
    path[0] = start
    while depth >= 0 {
      let node = path[depth]
      if links[node] == -1 {
        links[node] = nextLink
        lowLinks[node] = nextLink
        nextLink += 1
        nextEdges[node] = behavior.edgeStarts[node]
        componentMembers.append(node)
        memberCount += 1
      }
      let edgeEnd = behavior.edgeStarts[node] + behavior.edgeCounts[node]
      if nextEdges[node] < edgeEnd {
        let edge = nextEdges[node]
        nextEdges[node] += 1
        let next = behavior.edgeTargets[edge]
        if next < 0 || next >= components.count { continue }
        if components[next] != region || !hasActions(edge, allowed) { continue }
        if links[next] == -1 {
          depth += 1
          path[depth] = next
        } else {
          lowLinks[node] = min(lowLinks[node], links[next])
        }
        continue
      }
      if lowLinks[node] == links[node] {
        var component: [Int] = []
        while let last = componentMembers.popLast() {
          component.append(last)
          components[last] = -2 - node
          memberCount -= 1
          if last == node { break }
        }
        try checkComponent(component.reversed(), allowed, models)
        if models[0].position >= firstModel { return }
      }
      depth -= 1
      if depth >= 0 { lowLinks[path[depth]] = min(lowLinks[path[depth]], lowLinks[node]) }
    }
  }
  func searchRegion(_ nodes: [Int], _ region: Int, _ allowed: Set<Int>, _ models: [LiveFairnessModel]) throws {
    for node in nodes {
      if models[0].position >= firstModel { return }
      if components[node] == region { try searchFrom(node, region, allowed, models) }
    }
  }
  if models.isEmpty { return nil }
  for node in 0..<nodeCount { components[node] = behavior.isWritten(node) ? 0 : liveNoNode }
  try searchRegion(behavior.initial, 0, [], models)
  while let item = pending.popLast() {
    let candidates = item.models.filter { $0.position < firstModel }
    if candidates.isEmpty { continue }
    lastRegion += 1
    for node in item.nodes {
      components[node] = lastRegion
      links[node] = -1
    }
    let allowed = candidates.dropFirst().reduce(candidates[0].allowed) { $0.intersection($1.allowed) }
    try searchRegion(item.nodes, lastRegion, allowed, candidates)
  }
  return firstModel < solution.models.count ? solution.models[firstModel] : nil
}


private func liveFindLassoInModel(
  _ behavior: LiveBehavior, _ model: LiveErrorModel, _ states: [State], _ spec: Specification
) throws -> LiveLasso? {
  let solution = behavior.solution
  let allowed = Set(model.eventuallyAlways)
  let nodeCount = behavior.nodeStates.count
  func edgeHasAllowed(_ edge: Int) -> Bool {
    allowed.allSatisfy { behavior.edgeActions[edge].contains($0) }
  }
  func getStateResult(_ node: Int, _ position: Int) -> Bool {
    behavior.nodeResults[node].contains(position)
  }
  func isStuttering(_ node: Int) -> Bool {
    let edge = behavior.selfEdges[node]
    return edge != liveNoNode && edgeHasAllowed(edge)
  }
  func isFulfilled(_ node: Int, _ promise: Int) throws -> Bool {
    if behavior.fulfillments[behavior.nodeTableaux[node]][promise] { return true }
    let stateIndex = behavior.nodeStates[node]
    guard stateIndex >= 0, stateIndex < states.count else { return false }
    let expression = solution.promises[promise]
    if case .eventually(let body) = expression.kind, liveLevel(body) <= .state {
      return try liveHoldsState(body, state: states[stateIndex], spec: spec)
    }
    return false
  }
  func getPath(_ target: Int) -> [Int] {
    if behavior.initial.contains(target) { return [target] }
    var parents: [Int: Int] = [:]
    var queue: [Int] = []
    for node in behavior.initial where behavior.isWritten(node) {
      queue.append(node)
      parents[node] = -1
    }
    var position = 0
    while position < queue.count {
      let current = queue[position]
      position += 1
      for next in behavior.nodeSuccessors(current) {
        if next == current && solution.tableau != nil { continue }
        if next == target {
          var path = [target]
          var node = current
          while node != -1 {
            path.append(node)
            node = parents[node] ?? -1
          }
          return path
        }
        if !behavior.isWritten(next) || parents[next] != nil { continue }
        parents[next] = current
        queue.append(next)
      }
    }
    return []
  }
  func getStatePath(_ target: Int) -> [Int] {
    let path = getPath(target).reversed().map { behavior.nodeStates[$0] }
    return removeRepeats(path)
  }
  func removeRepeats(_ path: [Int]) -> [Int] {
    path.enumerated().compactMap { index, node in index == 0 || path[index - 1] != node ? node : nil }
  }
  func getClosingPath(_ root: Int, _ end: Int, _ membersByState: [Int: [Int]]) -> [Int] {
    if end == root { return [] }
    let start = behavior.nodeStates[end]
    var parents: [Int: Int] = [:]
    var seen: Set<Int> = [start]
    var innerQueue: [(Int, Int)] = []
    var state = start
    var parent = -1
    var position = 0
    while true {
      for node in membersByState[state] ?? [] {
        let slice = behavior.nodeSuccessors(node)
        for (edge, next) in slice.enumerated() {
          if next == node || !edgeHasAllowed(behavior.edgeStarts[node] + edge) { continue }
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
          let nextState = behavior.nodeStates[next]
          if membersByState[nextState] == nil || seen.contains(nextState) { continue }
          seen.insert(nextState)
          innerQueue.append((nextState, state))
        }
      }
      parents[state] = parent
      guard position < innerQueue.count else { return [] }
      (state, parent) = innerQueue[position]
      position += 1
    }
  }
  func getLasso(_ root: Int, _ members: Set<Int>, _ membersByState: [Int: [Int]]) throws -> LiveLasso {
    let prefix = getStatePath(root)
    var cycleStack: [Int] = []
    var seen: Set<Int> = [root]
    var stateDone = [Bool](repeating: false, count: model.infinitelyOftenStates.count)
    var actionDone = [Bool](repeating: false, count: model.infinitelyOftenActions.count)
    var promiseDone = [Bool](repeating: false, count: solution.promises.count)
    var remainingCount = stateDone.count + actionDone.count + promiseDone.count
    var currentNode = root
    func moveTo(_ next: Int) { cycleStack.append(currentNode); currentNode = next }
    while remainingCount > 0 {
      let countAtStart = remainingCount
      while true {
        for (slot, position) in model.infinitelyOftenStates.enumerated()
        where !stateDone[slot] && getStateResult(currentNode, position) {
          stateDone[slot] = true
          remainingCount -= 1
        }
        for position in solution.promises.indices where !promiseDone[position] {
          if try isFulfilled(currentNode, position) {
            promiseDone[position] = true
            remainingCount -= 1
          }
        }
        if remainingCount <= 0 { break }
        var lastNext = -1
        var unvisitedNext = -1
        let countBeforeActions = remainingCount
        var isTaken = false
        let startEdge = behavior.edgeStarts[currentNode]
        let count = behavior.edgeCounts[currentNode]
        for edge in startEdge..<(startEdge + count) {
          let next = behavior.edgeTargets[edge]
          if next < 0 || next >= behavior.nodeStates.count { continue }
          if membersByState[behavior.nodeStates[next]] != nil {
            if !members.contains(next) || !edgeHasAllowed(edge) { continue }
            lastNext = next
            for (slot, position) in model.infinitelyOftenActions.enumerated()
            where !actionDone[slot] && behavior.edgeActions[edge].contains(position) {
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
          guard let previous = cycleStack.popLast() else { break }
          currentNode = previous
          let preStart = behavior.edgeStarts[previous]
          let preEnd = preStart + behavior.edgeCounts[previous]
          for edge in preStart..<preEnd {
            let next = behavior.edgeTargets[edge]
            if next >= 0 && next < behavior.nodeStates.count && members.contains(next)
              && !seen.contains(next)
            {
              unvisitedNext = next
              break
            }
          }
        }
        if unvisitedNext == -1 { break }
        moveTo(unvisitedNext)
        seen.insert(unvisitedNext)
      }
    }
    var postfix = getClosingPath(root, currentNode, membersByState)
    for raw in cycleStack.reversed() {
      let state = behavior.nodeStates[raw]
      if postfix.last != state { postfix.append(state) }
    }
    let cycleState = prefix.last ?? root
    if postfix.last == cycleState { postfix.removeLast() }
    let cycle = [cycleState] + postfix.reversed()
    return LiveLasso(prefix: Array(prefix.dropLast()), cycle: cycle, isCycleConstrained: liveIsCycleConstrained(solution))
  }

  var links = [Int](repeating: -1, count: nodeCount)
  var roots = [Int](repeating: liveNoNode, count: nodeCount)
  var isQueued = [Bool](repeating: false, count: nodeCount)
  var queue: [Int] = []
  func enqueue(_ node: Int) {
    if isQueued[node] { return }
    isQueued[node] = true
    queue.append(node)
  }
  for node in behavior.initial where behavior.isWritten(node) { enqueue(node) }
  var stack: [Int] = []
  var components: [Int] = []
  var component: [Int] = []
  func checkComponent(_ root: Int) throws -> LiveLasso? {
    guard let innerTop = components.popLast() else { return nil }
    if innerTop == root && !isStuttering(innerTop) {
      links[innerTop] = 2_000_000_000
      return nil
    }
    component.removeAll()
    var member = innerTop
    while true {
      component.append(member)
      roots[member] = root
      links[member] = 2_000_000_000
      if member == root { break }
      member = components.popLast() ?? root
    }
    let size = component.count
    for position in model.infinitelyOftenStates {
      var found = false
      for index in 0..<size where getStateResult(component[index], position) { found = true; break }
      if !found { return nil }
    }
    var taken: Set<Int> = []
    for index in 0..<size {
      let node = component[index]
      let start = behavior.edgeStarts[node]
      let end = start + behavior.edgeCounts[node]
      for edge in start..<end {
        let target = behavior.edgeTargets[edge]
        if target < 0 || target >= roots.count { continue }
        if roots[target] != root || !edgeHasAllowed(edge) { continue }
        taken.formUnion(behavior.edgeActions[edge])
      }
    }
    if !Set(model.infinitelyOftenActions).isSubset(of: taken) { return nil }
    for promise in solution.promises.indices {
      var found = false
      for index in 0..<size where try isFulfilled(component[index], promise) { found = true; break }
      if !found { return nil }
    }
    var byState: [Int: [Int]] = [:]
    for index in 0..<size {
      byState[behavior.nodeStates[component[index]], default: []].append(component[index])
    }
    return try getLasso(root, Set(component), byState)
  }
  let sccMarker = -2
  var position = 0
  while position < queue.count {
    let start = queue[position]
    position += 1
    if links[start] != -1 { continue }
    stack.removeAll()
    stack.append(start)
    stack.append(-1)
    stack.append(0)
    var nextLink = 0
    while stack.count >= 3 {
      let lowLink = stack.removeLast()
      let location = stack.removeLast()
      let node = stack.removeLast()
      if location == sccMarker {
        if links[node] == lowLink, let lasso = try checkComponent(node) { return lasso }
        if stack.isEmpty { stack.append(lowLink) }
        else { stack[stack.count - 1] = min(stack[stack.count - 1], lowLink) }
        continue
      }
      if links[node] != -1 {
        stack.append(min(lowLink, links[node]))
        continue
      }
      links[node] = nextLink
      stack.append(lowLink)
      stack.append(node)
      stack.append(sccMarker)
      components.append(node)
      var nextLowLink = nextLink
      nextLink += 1
      let begin = behavior.edgeStarts[node]
      let end = begin + behavior.edgeCounts[node]
      for edge in begin..<end {
        let next = behavior.edgeTargets[edge]
        if next < 0 || next >= links.count { continue }
        if !behavior.isWritten(next) { continue }
        if !edgeHasAllowed(edge) {
          if links[next] == -1 { enqueue(next) }
          continue
        }
        if links[next] == -1 {
          stack.append(next)
          stack.append(-1)
        } else {
          nextLowLink = min(nextLowLink, links[next])
        }
      }
      stack.append(nextLowLink)
    }
  }
  return nil
}

final class LiveLivenessChecker {
  let spec: Specification
  let solutions: [LiveSolution]
  let properties: [LiveTemporalProperty]
  let createWriter: ((Bool) throws -> LivenessWriter)?
  let getGraphState: ((State, Int, UInt64) -> GraphState)?

  var branches: Int { solutions.count }
  private var activeBuilder: LiveGraphBuilder?
  var hasSafety: Bool { !properties.isEmpty }

  init(
    properties: [LiveTemporalProperty], temporals: [LiveTemporalProperty], spec: Specification,
    createWriter: ((Bool) throws -> LivenessWriter)? = nil,
    getGraphState: ((State, Int, UInt64) -> GraphState)? = nil,
    allowsEmptySolutions: Bool = false
  ) throws {
    self.spec = spec
    self.properties = properties
    self.createWriter = createWriter
    self.getGraphState = getGraphState
    let formula = try liveFormula(properties: properties, temporals: temporals, spec: spec)
    self.solutions = try getLiveSolutions(formula)
    if self.solutions.isEmpty && !allowsEmptySolutions {
      throw ConfigError(Code.liveFormulaTautology)
    }
  }

  private func acceptedLasso(_ builder: LiveGraphBuilder) -> LiveLasso? {
    for behavior in builder.behaviors {
      guard let errorNode = behavior.errorNode else { continue }
      var parents: [Int: Int] = [:]
      var queue: [Int] = []
      for node in behavior.initial where behavior.isWritten(node) {
        queue.append(node)
        parents[node] = -1
      }
      var current = -1
      var position = 0
      while position < queue.count {
        let node = queue[position]
        position += 1
        if node == errorNode { current = node; break }
        if !behavior.isWritten(node) { continue }
        for next in behavior.nodeSuccessors(node) {
          if next == node && behavior.solution.tableau != nil { continue }
          if parents[next] != nil { continue }
          if next == errorNode { parents[next] = node; queue.append(next); continue }
          if !behavior.isWritten(next) { continue }
          parents[next] = node
          queue.append(next)
        }
      }
      if current != -1 {
        var path: [Int] = []
        var node = current
        while node != -1 { path.append(behavior.nodeStates[node]); node = parents[node] ?? -1 }
        let states = path.reversed().reduce(into: [Int]()) { result, state in
          if result.last != state { result.append(state) }
        }
        if let last = states.last { return LiveLasso(prefix: Array(states.dropLast()), cycle: [last], isCycleConstrained: liveIsCycleConstrained(behavior.solution)) }
      }
    }
    return nil
  }

  func beginIncremental() throws { activeBuilder = try LiveGraphBuilder(solutions: solutions, spec: spec, createWriter: createWriter, getGraphState: getGraphState) }

  func addInitialState(_ index: Int, states: [State], fingerprints: [UInt64], levels: [Int], transitions: [[LiveStep]]) throws {
    guard let builder = activeBuilder else { return }
    builder.prepare(states: states, fingerprints: fingerprints, levels: levels, transitions: transitions)
    try builder.addInitialState(index)
  }

  func addState(_ index: Int, states: [State], fingerprints: [UInt64], levels: [Int], transitions: [[LiveStep]]) throws -> LiveLasso? {
    guard let builder = activeBuilder else { return nil }
    builder.prepare(states: states, fingerprints: fingerprints, levels: levels, transitions: transitions)
    try builder.addState(index)
    return acceptedLasso(builder)
  }

  func findViolation(states: [State], fingerprints: [UInt64], levels: [Int], transitions: [[LiveStep]], initial: [Int]) throws -> LiveLasso? {
    let builder: LiveGraphBuilder
    if let activeBuilder {
      builder = activeBuilder
      if builder.states.count < states.count {
        builder.prepare(states: states, fingerprints: fingerprints, levels: levels, transitions: transitions)
      }
    } else {
      builder = try LiveGraphBuilder(solutions: solutions, spec: spec, createWriter: createWriter, getGraphState: getGraphState)
      builder.prepare(states: states, fingerprints: fingerprints, levels: levels, transitions: transitions)
      for index in initial { try builder.addInitialState(index) }
      for index in states.indices { try builder.addState(index) }
    }
    if let accepted = acceptedLasso(builder) { return accepted }
    for behavior in builder.behaviors {
      let model = behavior.solution.models.count == 1 ? behavior.solution.models[0] : try liveFindFirstModel(behavior)
      guard let model else { continue }
      if let lasso = try liveFindLassoInModel(behavior, model, states, spec) { return lasso }
    }
    return nil
  }

  func getViolatedProperties(states: [State], path: [Int], cycleStart: Int) throws -> [String] {
    var names: [String] = []
    let values = path.map { states[$0] }
    for property in properties {
      let expr = try toLiveExpression(property.expression, property.context, spec)
      let value = try evaluateLiveOnLasso(
        expr, values, cycleStart, 0, spec, LiveLassoCache())
      if !value && !names.contains(property.name) {
        names.append(property.name)
      }
    }
    return names
  }
}
