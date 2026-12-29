/// tla-ts src/trace-liveness.ts, lines 1-588

private final class GraphNode {
  let fingerprint: UInt64
  let tableau: Int
  let position: Int
  let stateChecks: [Bool]
  var successors: [GraphNode] = []
  var actionChecks: [[Bool]] = []
  var stepPositions: [Int] = []
  var number: Int = 0

  init(_ fingerprint: UInt64, _ tableau: Int, _ position: Int, _ stateChecks: [Bool]) {
    self.fingerprint = fingerprint
    self.tableau = tableau
    self.position = position
    self.stateChecks = stateChecks
  }
}

private struct TraceChecks {
  let length: Int
  let getFingerprint: (Int) throws -> UInt64
  let getStates: (Int) throws -> [Bool]
  let getSteps: (Int) throws -> [Bool]
  let getStutters: (Int) throws -> [Bool]
  let isConsistent: (Int, Int) throws -> Bool
}

private struct NodeAndParent {
  let node: GraphNode
  let parent: GraphNode?
}

private struct BehaviorGraph {
  var initial: [GraphNode]
  var isPartial: Bool
}

struct TraceLasso {
  let positions: [Int]
  let cyclePosition: Int
  let backPosition: Int?
}

private final class NodeRow {
  var nodes: [GraphNode?] = []

  subscript(index: Int) -> GraphNode? {
    get { index < nodes.count ? nodes[index] : nil }
    set {
      if index >= nodes.count {
        nodes.append(contentsOf: Array(repeating: nil, count: index + 1 - nodes.count))
      }
      nodes[index] = newValue
    }
  }
}

private let maxFirst = 1 << 50
private let maxSecond = 1 << 51

private func createNode(
  _ fingerprint: UInt64,
  _ tableau: Int,
  _ position: Int,
  _ stateChecks: [Bool]
) -> GraphNode {
  GraphNode(fingerprint, tableau, position, stateChecks)
}

private func addTransition(
  _ source: GraphNode,
  _ target: GraphNode,
  _ actionChecks: [Bool],
  _ position: Int
) {
  source.successors.append(target)
  source.actionChecks.append(actionChecks)
  source.stepPositions.append(position)
}

private func getStepTo(_ source: GraphNode, _ target: GraphNode) -> Int {
  source.stepPositions[source.successors.firstIndex { $0 === target } ?? -1]
}

private func getPath(_ start: GraphNode, _ end: GraphNode) -> [GraphNode] {
  let parents = OrderedMap<ObjectIdentifier, GraphNode?>()
  if start !== end {
    let visited = OrderedSet<ObjectIdentifier>([ObjectIdentifier(start)])
    var queue: [NodeAndParent] = [NodeAndParent(node: start, parent: nil)]
    var isFound = false
    var head = 0
    while !isFound {
      let current = queue[head]
      let successors = current.node.successors
      for index in 0..<successors.count {
        let target = successors[index]
        if visited.has(ObjectIdentifier(target)) { continue }
        if target === end {
          parents.set(ObjectIdentifier(end), current.node)
          isFound = true
          break
        }
        visited.add(ObjectIdentifier(target))
        queue.append(NodeAndParent(node: target, parent: current.node))
      }
      parents.set(ObjectIdentifier(current.node), current.parent)
      head += 1
    }
  }
  var path: [GraphNode] = []
  var node: GraphNode? = end
  while let current = node {
    path.append(current)
    node = parents.get(ObjectIdentifier(current)) ?? nil
  }
  return Array(path.reversed())
}

private func pop(_ nodes: inout [GraphNode]) -> GraphNode {
  let top = nodes[nodes.count - 1]
  nodes.removeLast()
  return top
}

private func createGraph(
  _ solution: Solution,
  _ checks: TraceChecks,
  _ isComplete: Bool
) throws -> BehaviorGraph {
  var graph = BehaviorGraph(initial: [], isPartial: false)
  guard let tableau = solution.tableau else {
    let nodes = OrderedMap<UInt64, GraphNode>()
    let initialFingerprint = try checks.getFingerprint(0)
    var source = createNode(initialFingerprint, -1, 0, try checks.getStates(0))
    addTransition(source, source, try checks.getStutters(0), 0)
    nodes.set(initialFingerprint, source)
    graph.initial.append(source)
    var position = 1
    while position < checks.length {
      let fingerprint = try checks.getFingerprint(position)
      guard let existing = nodes.get(fingerprint) else {
        let target = createNode(fingerprint, -1, position, try checks.getStates(position))
        addTransition(target, target, try checks.getStutters(position), position)
        addTransition(source, target, try checks.getSteps(position), position)
        nodes.set(fingerprint, target)
        source = target
        position += 1
        continue
      }
      if !source.successors.contains(where: { $0 === existing }) {
        addTransition(source, existing, try checks.getSteps(position), position)
      }
      source = existing
      position += 1
    }
    return graph
  }
  let rows = OrderedMap<UInt64, NodeRow>()
  func getRow(_ fingerprint: UInt64) -> NodeRow {
    if let row = rows.get(fingerprint) { return row }
    let row = NodeRow()
    rows.set(fingerprint, row)
    return row
  }
  func extend(
    _ targets: inout [GraphNode],
    _ sources: [GraphNode]?,
    _ row: NodeRow,
    _ position: Int,
    _ stateChecks: [Bool],
    _ actionChecks: [Bool]
  ) throws {
    var index = 0
    while index < (sources?.count ?? targets.count) {
      let source = sources?[index] ?? targets[index]
      index += 1
      let successors = tableau.nodes[source.tableau].successors
      for successor in 0..<successors.count {
        let tableauNode = successors[successor]
        if let existing = row[tableauNode] {
          if !source.successors.contains(where: { $0 === existing }) {
            addTransition(source, existing, actionChecks, position)
          }
          if existing.position == position { continue }
          graph.isPartial = true
          if isComplete && !targets.contains(where: { $0 === existing }) {
            targets.append(existing)
          }
          continue
        }
        guard try checks.isConsistent(tableauNode, position) else { continue }
        let target = createNode(
          try checks.getFingerprint(position),
          tableauNode,
          position,
          stateChecks
        )
        addTransition(source, target, actionChecks, position)
        targets.append(target)
        row[tableauNode] = target
      }
    }
  }
  let initialRow = getRow(try checks.getFingerprint(0))
  let initialChecks = try checks.getStates(0)
  let initialStutters = try checks.getStutters(0)
  for tableauNode in 0..<tableau.initialCount {
    guard try checks.isConsistent(tableauNode, 0) else { continue }
    let node = createNode(try checks.getFingerprint(0), tableauNode, 0, initialChecks)
    graph.initial.append(node)
    initialRow[tableauNode] = node
  }
  for source in graph.initial {
    for tableauNode in tableau.nodes[source.tableau].successors {
      guard let target = initialRow[tableauNode] else {
        graph.isPartial = true
        continue
      }
      addTransition(source, target, initialStutters, 0)
    }
  }
  var sources = graph.initial
  if isComplete {
    try extend(&sources, nil, initialRow, 0, initialChecks, initialStutters)
  }
  var position = 1
  while position < checks.length {
    let row = getRow(try checks.getFingerprint(position))
    let stateChecks = try checks.getStates(position)
    var targets: [GraphNode] = []
    try extend(&targets, sources, row, position, stateChecks, try checks.getSteps(position))
    try extend(&targets, nil, row, position, stateChecks, try checks.getStutters(position))
    sources = targets
    position += 1
  }
  return graph
}

private func findLasso(_ solution: Solution, _ initial: [GraphNode]) -> TraceLasso? {
  let promises = solution.promises
  let tableauNodes = solution.tableau?.nodes ?? []
  var stack: [GraphNode] = []
  var firstNumber = 1
  var secondNumber = maxFirst + 1
  var thirdNumber = maxSecond + 1
  var startSecondNumber = secondNumber
  var startThirdNumber = thirdNumber
  var firstComponentNumber = secondNumber
  var secondComponentNumber = thirdNumber
  var model = solution.models[0]
  var initialNode: GraphNode? = initial.first
  var lasso: TraceLasso?

  func isEventuallyAlways(_ node: GraphNode, _ transition: Int) -> Bool {
    let actionChecks = node.actionChecks[transition]
    let checks = model.eventuallyAlways
    for index in 0..<checks.count {
      if !actionChecks[checks[index]] { return false }
    }
    return true
  }
  func getLasso(_ node: GraphNode) -> TraceLasso {
    var cycle: [GraphNode] = []
    let lowNumber = thirdNumber - 1
    let states = model.infinitelyOftenStates
    let actions = model.infinitelyOftenActions
    var isStateFound = states.map { _ in false }
    var isActionFound = actions.map { _ in false }
    var isPromiseFound = promises.map { _ in false }
    var count = states.count + actions.count + promises.count
    var current = node
    while count > 0 {
      current.number = thirdNumber
      let countBefore = count
      search: while true {
        for index in 0..<states.count {
          if !isStateFound[index] && current.stateChecks[states[index]] {
            isStateFound[index] = true
            count -= 1
          }
        }
        for index in 0..<promises.count {
          if !isPromiseFound[index]
            && solution.isFulfilling(tableauNodes[current.tableau].particle, promises[index])
          {
            isPromiseFound[index] = true
            count -= 1
          }
        }
        if count <= 0 { break }
        var inComponent: GraphNode?
        var unvisited: GraphNode?
        let countBeforeActions = count
        for index in 0..<current.successors.count {
          let target = current.successors[index]
          let targetNumber = target.number
          if lowNumber <= targetNumber && targetNumber <= thirdNumber {
            inComponent = target
            for action in 0..<actions.count {
              if !isActionFound[action] && current.actionChecks[index][actions[action]] {
                isActionFound[action] = true
                count -= 1
              }
            }
          }
          if count < countBeforeActions {
            cycle.append(current)
            current = target
            thirdNumber += 1
            break search
          }
          if lowNumber <= targetNumber && targetNumber < thirdNumber { unvisited = target }
        }
        if count < countBefore, let inComponent {
          cycle.append(current)
          current = inComponent
          thirdNumber += 1
          break
        }
        while unvisited == nil {
          current = pop(&cycle)
          for index in 0..<current.successors.count {
            let target = current.successors[index]
            if lowNumber <= target.number && target.number < thirdNumber {
              cycle.append(current)
              unvisited = target
              break
            }
          }
        }
        cycle.append(current)
        current = unvisited!
        current.number = thirdNumber
      }
    }
    thirdNumber += 1
    current.number = thirdNumber
    close: while current !== node {
      var isFound = false
      for index in 0..<current.successors.count {
        let target = current.successors[index]
        if lowNumber <= target.number && target.number < thirdNumber {
          cycle.append(current)
          if target === node { break close }
          isFound = true
          current = target
          current.number = thirdNumber
          break
        }
      }
      if !isFound { current = pop(&cycle) }
    }
    if cycle.isEmpty { cycle.append(current) }
    // Deviation from TLC: LiveCheck1#printErrorTrace shows the behavior's states in order, not those of the lasso it found, which differ once the behavior revisits a state.
    let prefix = getPath(initialNode!, node)
    var positions = [0]
    for index in 1..<prefix.count {
      if prefix[index].fingerprint != prefix[index - 1].fingerprint {
        positions.append(getStepTo(prefix[index - 1], prefix[index]))
      }
    }
    let cyclePosition = positions.count
    for index in 1..<cycle.count {
      if cycle[index].fingerprint != cycle[index - 1].fingerprint {
        positions.append(getStepTo(cycle[index - 1], cycle[index]))
      }
    }
    let last = cycle[cycle.count - 1]
    // Deviation from TLC: LiveCheck1#printErrorTrace names the behavior's step after the lasso's last state as the step back, wherever it goes, and throws when there is none.
    return TraceLasso(
      positions: positions,
      cyclePosition: cyclePosition,
      backPosition: last.fingerprint == node.fingerprint ? nil : getStepTo(last, node)
    )
  }
  func checkSubcomponent(_ node: GraphNode) {
    let states = model.infinitelyOftenStates
    let actions = model.infinitelyOftenActions
    var isStateFound = states.map { _ in false }
    var isActionFound = actions.map { _ in false }
    var isPromiseFound = promises.map { _ in false }
    var pending = [node]
    node.number += 1
    while pending.count > 0 {
      let current = pop(&pending)
      for index in 0..<states.count {
        if !isStateFound[index] { isStateFound[index] = current.stateChecks[states[index]] }
      }
      for index in 0..<current.successors.count {
        let target = current.successors[index]
        let targetNumber = target.number
        if targetNumber >= thirdNumber {
          for action in 0..<actions.count {
            if !isActionFound[action] {
              isActionFound[action] = current.actionChecks[index][actions[action]]
            }
          }
        }
        if targetNumber == thirdNumber {
          target.number += 1
          pending.append(target)
        }
      }
      for index in 0..<promises.count {
        if solution.isFulfilling(tableauNodes[current.tableau].particle, promises[index]) {
          isPromiseFound[index] = true
        }
      }
    }
    thirdNumber += 2
    if lasso == nil && !isStateFound.contains(false) && !isActionFound.contains(false)
      && !isPromiseFound.contains(false)
    {
      lasso = getLasso(node)
    }
  }
  func canStutter(_ node: GraphNode) -> Bool {
    let stutter = node.successors.firstIndex { $0 === node } ?? -1
    return stutter != -1 && firstComponentNumber <= node.number
      && isEventuallyAlways(node, stutter)
  }
  func extractSubcomponent(_ node: GraphNode) -> Bool {
    var popped = pop(&stack)
    if popped === node && !canStutter(node) {
      node.number = thirdNumber
      thirdNumber += 1
      return false
    }
    popped.number = thirdNumber
    while popped !== node {
      popped = pop(&stack)
      popped.number = thirdNumber
    }
    return true
  }
  func checkSubcomponents(_ node: GraphNode) -> Int {
    var lowlink = secondNumber
    secondNumber += 1
    node.number = lowlink
    stack.append(node)
    for index in 0..<node.successors.count {
      let target = node.successors[index]
      var targetNumber = target.number
      if firstComponentNumber <= targetNumber && isEventuallyAlways(node, index) {
        if targetNumber < startSecondNumber
          || (secondComponentNumber <= targetNumber && targetNumber < startThirdNumber)
        {
          targetNumber = checkSubcomponents(target)
        }
        if targetNumber < lowlink { lowlink = targetNumber }
      }
    }
    if lowlink == node.number && extractSubcomponent(node) { checkSubcomponent(node) }
    return lowlink
  }
  func extractComponent(_ node: GraphNode) -> [GraphNode]? {
    var popped = pop(&stack)
    if popped === node && !node.successors.contains(where: { $0 === node }) {
      node.number = maxFirst
      return nil
    }
    var nodes: [GraphNode] = []
    firstComponentNumber = secondNumber
    secondNumber += 1
    secondComponentNumber = thirdNumber
    popped.number = firstComponentNumber
    nodes.append(popped)
    while popped !== node {
      popped = pop(&stack)
      popped.number = firstComponentNumber
      nodes.append(popped)
    }
    return nodes
  }
  func checkComponent(_ node: GraphNode) {
    guard let nodes = extractComponent(node) else { return }
    for errorModel in solution.models {
      model = errorModel
      startSecondNumber = secondNumber
      startThirdNumber = thirdNumber
      var index = nodes.count - 1
      while index >= 0 {
        if nodes[index].number < startThirdNumber { _ = checkSubcomponents(nodes[index]) }
        index -= 1
      }
    }
  }
  func checkComponents(_ node: GraphNode) -> Int {
    var lowlink = firstNumber
    firstNumber += 1
    node.number = lowlink
    stack.append(node)
    for index in 0..<node.successors.count {
      let target = node.successors[index]
      let targetNumber = target.number == 0 ? checkComponents(target) : target.number
      if targetNumber < lowlink { lowlink = targetNumber }
    }
    if lowlink == node.number { checkComponent(node) }
    return lowlink
  }
  for node in initial {
    initialNode = node
    if node.number == 0 { _ = checkComponents(node) }
    if let lasso { return lasso }
  }
  return nil
}

func findTraceLasso(
  _ trace: [ValueArray],
  _ getStateFingerprint: @escaping (ValueArray) throws -> UInt64,
  _ solutions: [Solution],
  _ atoms: LiveAtoms<ValueArray>,
  _ isShared: Bool,
  _ fingerprintView: ((ValueArray) throws -> Void)?
) throws -> TraceLasso? {
  var stateCache = WeakMap<AnyObject, Bool>()
  func holds(_ check: LiveExpression, _ position: Int, _ next: Int?) throws -> Bool {
    stateCache = WeakMap()
    return try evaluateLive(
      check,
      trace[position],
      next.map { trace[$0] },
      atoms,
      stateCache
    )
  }
  var statePositions = trace.indices.map { $0 }
  var stepPositions = trace.indices.map { $0 }
  let firstStates = OrderedMap<UInt64, Int>()
  let firstSteps = OrderedMap<Int, Int>()
  var fingerprints: [UInt64] = []
  // TLC's LiveCheck1#constructBEGraph fingerprints a state, which sorts its records, only after it checks the states before it.
  let getFingerprint: (Int) throws -> UInt64 = { position in
    if position < fingerprints.count { return fingerprints[position] }
    let fingerprint = try getStateFingerprint(trace[position])
    fingerprints.append(fingerprint)
    if !isShared { return fingerprint }
    let first = firstStates.get(fingerprint) ?? position
    firstStates.set(fingerprint, first)
    if try isSameState(trace[first], trace[position]) { statePositions[position] = first }
    if position == 0 { return fingerprint }
    let key = statePositions[position - 1] * trace.count + statePositions[position]
    stepPositions[position] = firstSteps.get(key) ?? position
    firstSteps.set(key, stepPositions[position])
    return fingerprint
  }
  let solutionChecks = solutions.map { solution -> TraceChecks in
    let states = OrderedMap<Int, [Bool]>()
    let steps = OrderedMap<Int, [Bool]>()
    let stutters = OrderedMap<Int, [Bool]>()
    let consistent = OrderedMap<Int, OrderedMap<Int, Bool>>()
    let statePredicates = solution.tableau?.nodes.map { $0.statePredicates } ?? []
    var fingerprinted = 0
    return TraceChecks(
      length: trace.count,
      getFingerprint: { position in
        // TLC's LiveCheck1#constructBEGraph fingerprints the trace again for each solution, which evaluates the VIEW.
        if position == fingerprinted {
          fingerprinted += 1
          if position < fingerprints.count { try fingerprintView?(trace[position]) }
        }
        return try getFingerprint(position)
      },
      getStates: { position in
        let first = statePositions[position]
        if let existing = states.get(first) { return existing }
        let value = try solution.stateChecks.map { check in
          try holds(check, first, nil)
        }
        states.set(first, value)
        return value
      },
      getSteps: { position in
        let first = stepPositions[position]
        if let existing = steps.get(first) { return existing }
        let value = try solution.actionChecks.map { check in
          try holds(check, first - 1, first)
        }
        steps.set(first, value)
        return value
      },
      getStutters: { position in
        let first = statePositions[position]
        if let existing = stutters.get(first) { return existing }
        let value = try solution.actionChecks.map { check in
          try holds(check, first, first)
        }
        stutters.set(first, value)
        return value
      },
      isConsistent: { tableauNode, position in
        let first = statePositions[position]
        let row: OrderedMap<Int, Bool>
        if let existing = consistent.get(first) {
          row = existing
        } else {
          row = OrderedMap<Int, Bool>()
          consistent.set(first, row)
        }
        let known = isShared ? row.get(tableauNode) : nil
        if let known { return known }
        let value = try statePredicates[tableauNode].allSatisfy { predicate in
          try holds(predicate, first, nil)
        }
        row.set(tableauNode, value)
        return value
      }
    )
  }
  var partial: [Int] = []
  for index in 0..<solutions.count {
    let graph = try createGraph(solutions[index], solutionChecks[index], false)
    let lasso = findLasso(solutions[index], graph.initial)
    if let lasso { return lasso }
    if graph.isPartial { partial.append(index) }
  }
  // Deviation from TLC: LiveCheck1#constructBEGraph gives the initial state no stuttering step to a tableau node that isn't initial and goes on from no node a revisited state reaches, so it misses a violation past them.
  for index in partial {
    let graph = try createGraph(solutions[index], solutionChecks[index], true)
    let lasso = findLasso(solutions[index], graph.initial)
    if let lasso { return lasso }
  }
  return nil
}

// Moves to Liveness.swift:

struct LiveAtoms<StateType> {
  let holdsState: (_ atom: LiveExpression, _ state: StateType) throws -> Bool
  let holdsAction: (_ atom: LiveAction, _ state: StateType, _ next: StateType) throws -> Bool
}

private func getLiveReference(_ expression: LiveExpression) -> AnyObject {
  switch expression {
  case .boolean(let boolean): return boolean
  case .state(let state): return state
  case .enabled(let enabled): return enabled
  case .action(let action): return action
  case .unary(let unary): return unary
  case .junction(let junction): return junction
  }
}

func evaluateLive<StateType>(
  _ expression: LiveExpression, _ state: StateType, _ next: StateType?,
  _ atoms: LiveAtoms<StateType>,
  _ stateCache: WeakMap<AnyObject, Bool>
) throws -> Bool {
  let recurse: (LiveExpression) throws -> Bool = { operand in
    try evaluateLive(operand, state, next, atoms, stateCache)
  }
  switch expression {
  case .boolean(let boolean):
    return boolean.value
  case .state, .enabled:
    let cached = stateCache.get(getLiveReference(expression))
    if let cached { return cached }
    let value = try atoms.holdsState(expression, state)
    stateCache.set(getLiveReference(expression), value)
    return value
  case .action(let action):
    guard let next else { return false }
    return try atoms.holdsAction(action, state, next)
  case .unary(let unary):
    switch unary.kind {
    case .not:
      return try !recurse(unary.body)
    case .next:
      return try evaluateLive(unary.body, next ?? state, nil, atoms, WeakMap())
    case .always, .eventually:
      throw TlaEvaluationError("TLC cannot evaluate a temporal formula in a single step")
    }
  case .junction(let junction):
    switch junction.kind {
    case .and:
      return try junction.operands.allSatisfy(recurse)
    case .or:
      return try junction.operands.contains(where: recurse)
    }
  }
}
