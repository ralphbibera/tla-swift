/// tla-ts src/liveness-checker.ts

private final class LassoSearch<StateType: AnyObject> {
  let graph: LiveGraph<StateType>
  let behavior: LivenessCheckerBehaviorGraph<StateType>
  let model: ErrorModel
  let solution: Solution
  let words: Int
  let edgeActions: [Int32]
  let targets: [Int]
  let allowed: [Int32]
  let nodeCount: Int
  var links: [Int]
  var roots: [Int]
  var taken: [Int32]
  var isQueued: [UInt8]
  var queue: [Int]
  var queueSize = 0
  var stack = [Int](repeating: 0, count: 1024)
  var top = 0
  var components: [Int] = []
  var component: [Int] = []

  init(
    _ graph: LiveGraph<StateType>, _ behavior: LivenessCheckerBehaviorGraph<StateType>,
    _ model: ErrorModel
  ) {
    self.graph = graph
    self.behavior = behavior
    self.model = model
    solution = behavior.solution
    words = getActionWords(solution)
    edgeActions = behavior.edgeActions.data
    targets = behavior.edgeTargets.data
    allowed = createMask(words, model.eventuallyAlways)
    nodeCount = behavior.nodeStates.length
    links = [Int](repeating: unvisited, count: nodeCount)
    roots = [Int](repeating: noNode, count: nodeCount)
    taken = [Int32](repeating: 0, count: words)
    isQueued = [UInt8](repeating: 0, count: nodeCount)
    queue = [Int](repeating: 0, count: nodeCount)
  }

  func getAction(_ node: Int, _ edge: Int, _ position: Int) -> Bool {
    let offset = (behavior.edgeStarts.data[node] + edge) * words + (position >> 5)
    return ((UInt32(bitPattern: edgeActions[offset]) >> (position & 31)) & 1) == 1
  }

  func isAllowed(_ node: Int, _ edge: Int) -> Bool {
    hasActions(edgeActions, (behavior.edgeStarts.data[node] + edge) * words, allowed)
  }

  func enqueue(_ node: Int) {
    if isQueued[node] == 1 { return }
    isQueued[node] = 1
    queue[queueSize] = node
    queueSize += 1
  }

  func push(_ value: Int) {
    if top == stack.count { stack.append(contentsOf: [Int](repeating: 0, count: top)) }
    stack[top] = value
    top += 1
  }

  func isStuttering(_ node: Int) -> Bool {
    let edge = behavior.selfEdges.data[node]
    return edge != noNode && hasActions(edgeActions, edge * words, allowed)
  }

  func isFulfilled(_ node: Int, _ promise: Int) -> Bool {
    behavior.fulfillments[behavior.nodeTableaux.data[node] * solution.promises.count + promise] == 1
  }

  func checkComponent(_ root: Int) throws -> Lasso? {
    let innerTop = components.popLast() ?? root
    if innerTop == root && !isStuttering(innerTop) {
      links[innerTop] = maximumLink
      return nil
    }
    var size = 0
    var member = innerTop
    while true {
      if size == component.count { component.append(member) } else { component[size] = member }
      size += 1
      roots[member] = root
      links[member] = maximumLink
      if member == root { break }
      member = components.popLast() ?? root
    }
    let states = model.infinitelyOftenStates
    for state in states {
      var member = 0
      while member < size && !getStateResult(behavior, component[member], state) { member += 1 }
      if member == size { return nil }
    }
    for word in taken.indices { taken[word] = 0 }
    for member in 0..<size {
      let start = behavior.edgeStarts.data[component[member]]
      let end = start + behavior.edgeCounts.data[component[member]]
      for edge in start..<end {
        let target = targets[edge]
        if !roots.indices.contains(target) || roots[target] != root
          || !hasActions(edgeActions, edge * words, allowed)
        {
          continue
        }
        for word in 0..<words { taken[word] |= edgeActions[edge * words + word] }
      }
    }
    let actions = model.infinitelyOftenActions
    for action in actions {
      if ((UInt32(bitPattern: taken[action >> 5]) >> (action & 31)) & 1) == 0 { return nil }
    }
    for promise in solution.promises.indices {
      var member = 0
      while member < size && !isFulfilled(component[member], promise) { member += 1 }
      if member == size { return nil }
    }
    let members = OrderedSet(component.prefix(size))
    let membersByState = OrderedMap<Int, [Int]>()
    for member in members {
      let state = behavior.nodeStates.data[member]
      membersByState.set(state, (membersByState.get(state) ?? []) + [member])
    }
    return try getLasso(root, members, membersByState)
  }

  func getLasso(_ root: Int, _ members: OrderedSet<Int>, _ membersByState: OrderedMap<Int, [Int]>)
    throws -> Lasso
  {
    let prefix = try graph.getStatePath(behavior, root)
    var cycleStack: [Int] = []
    var seen: Set<Int> = [root]
    var stateDone = model.infinitelyOftenStates.map { _ in false }
    var actionDone = model.infinitelyOftenActions.map { _ in false }
    var promiseDone = solution.promises.map { _ in false }
    var remainingCount = stateDone.count + actionDone.count + promiseDone.count
    var currentNode = root
    func moveTo(_ next: Int) {
      cycleStack.append(currentNode)
      currentNode = next
    }
    while remainingCount > 0 {
      let countAtStart = remainingCount
      while true {
        for (slot, position) in model.infinitelyOftenStates.enumerated() {
          if !stateDone[slot] && getStateResult(behavior, currentNode, position) {
            stateDone[slot] = true
            remainingCount -= 1
          }
        }
        for position in solution.promises.indices {
          if !promiseDone[position] && isFulfilled(currentNode, position) {
            promiseDone[position] = true
            remainingCount -= 1
          }
        }
        if remainingCount <= 0 { break }
        var lastNext = -1
        var unvisitedNext = -1
        let countBeforeActions = remainingCount
        let isTaken = getNodeSuccessors(behavior, currentNode).enumerated().contains { edge, next in
          if behavior.nodeStates.data.indices.contains(next),
            membersByState.has(behavior.nodeStates.data[next])
          {
            if !members.has(next) || !isAllowed(currentNode, edge) { return false }
            lastNext = next
            for (slot, position) in model.infinitelyOftenActions.enumerated() {
              if !actionDone[slot] && getAction(currentNode, edge, position) {
                actionDone[slot] = true
                remainingCount -= 1
              }
            }
          }
          if remainingCount < countBeforeActions {
            moveTo(next)
            seen.removeAll()
            return true
          }
          if members.has(next) && !seen.contains(next) { unvisitedNext = next }
          return false
        }
        if isTaken { break }
        if remainingCount < countAtStart {
          moveTo(lastNext)
          seen.removeAll()
          break
        }
        while unvisitedNext == -1 {
          guard let previous = cycleStack.popLast() else {
            throw TlaEvaluationError(
              "TLC failed to build the counterexample of a liveness property")
          }
          currentNode = previous
          unvisitedNext =
            getNodeSuccessors(behavior, previous).first {
              members.has($0) && !seen.contains($0)
            } ?? -1
        }
        moveTo(unvisitedNext)
        seen.insert(unvisitedNext)
      }
    }
    var postfix = try getClosingPath(root, currentNode, membersByState)
    for node in cycleStack.reversed() {
      let state = behavior.nodeStates.data[node]
      if postfix.last != state { postfix.append(state) }
    }
    let cycleState = prefix[prefix.count - 1]
    if postfix.last == cycleState { postfix.removeLast() }
    return Lasso(
      prefix: Array(prefix.dropLast()), cycle: [cycleState] + postfix.reversed(),
      isCycleConstrained: isCycleConstrained(solution))
  }

  func getClosingPath(_ root: Int, _ end: Int, _ membersByState: OrderedMap<Int, [Int]>)
    throws -> [Int]
  {
    if end == root { return [] }
    let start = behavior.nodeStates.data[end]
    var parents: [Int: Int] = [:]
    var seen: Set<Int> = [start]
    var innerQueue: [(Int, Int)] = []
    var state = start
    var parent = -1
    var position = 0
    while true {
      for node in membersByState.get(state) ?? [] {
        for (edge, next) in getNodeSuccessors(behavior, node).enumerated() {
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
          guard behavior.nodeStates.data.indices.contains(next) else { continue }
          let nextState = behavior.nodeStates.data[next]
          if !membersByState.has(nextState) || seen.contains(nextState) { continue }
          seen.insert(nextState)
          innerQueue.append((nextState, state))
        }
      }
      guard position < innerQueue.count else {
        throw TlaEvaluationError("TLC failed to build the counterexample of a liveness property")
      }
      parents[state] = parent
      (state, parent) = innerQueue[position]
      position += 1
    }
  }

  func findLassoInModel() throws -> Lasso? {
    for node in behavior.initial {
      if isWritten(behavior, node) { enqueue(node) }
    }
    let edgeStarts = behavior.edgeStarts.data
    let edgeCounts = behavior.edgeCounts.data
    var position = 0
    while position < queueSize {
      let entry = queue[position]
      position += 1
      if links[entry] != unvisited { continue }
      top = 0
      push(entry)
      push(unvisited)
      push(0)
      var nextLink = 0
      while top >= 3 {
        top -= 3
        let lowLink = stack[top + 2]
        let location = stack[top + 1]
        let node = stack[top]
        if location == sccMarker {
          if links[node] == lowLink, let lasso = try checkComponent(node) { return lasso }
          if top == 0 { push(lowLink) } else { stack[top - 1] = min(stack[top - 1], lowLink) }
          continue
        }
        if links[node] != unvisited {
          push(min(lowLink, links[node]))
          continue
        }
        links[node] = nextLink
        push(lowLink)
        push(node)
        push(sccMarker)
        components.append(node)
        var nextLowLink = nextLink
        nextLink += 1
        let start = edgeStarts[node]
        let end = start + edgeCounts[node]
        for edge in start..<end {
          let next = targets[edge]
          if !isWritten(behavior, next) { continue }
          if !hasActions(edgeActions, edge * words, allowed) {
            if links[next] == unvisited { enqueue(next) }
            continue
          }
          if links[next] == unvisited {
            push(next)
            push(unvisited)
          } else {
            nextLowLink = min(nextLowLink, links[next])
          }
        }
        push(nextLowLink)
      }
    }
    return nil
  }
}

extension LiveGraph {
  func findLassoInModel(_ behavior: LivenessCheckerBehaviorGraph<StateType>, _ model: ErrorModel)
    throws -> Lasso?
  {
    try LassoSearch(self, behavior, model).findLassoInModel()
  }

  var branches: Int { behaviors.count }

  func addInitialState(_ index: Int, _ state: StateType) throws {
    var row = compiler.createRows(1)
    for behavior in behaviors {
      guard let tableau = behavior.solution.tableau else {
        behavior.initial.append(index)
        try writeInitialState(behavior, index, state, -1)
        continue
      }
      for node in 0..<tableau.initialCount {
        if try !isConsistent(behavior, node, nil, state, &row, 0) { continue }
        let initial = getNodeId(behavior, index, node) ?? recordNode(behavior, index, node)
        behavior.initial.append(initial)
        try writeInitialState(behavior, index, state, node)
      }
    }
  }

  func storeSuccessors(_ index: Int, _ state: StateType, _ successors: [LiveSuccessor<StateType>])
    throws
  {
    evaluation.setSource(LiveSource(index: index, state: state, level: try search.getLevel(index)))
    defer { evaluation.setSource(nil) }
    try storeSuccessors(successors, LiveSuccessor(index: index, state: state))
  }

  func addState(
    _ index: Int, _ state: StateType, _ successors: [LiveSuccessor<StateType>],
    _ isRerun: Bool = false
  ) throws -> [Int]? {
    let source = LiveSource(index: index, state: state, level: try search.getLevel(index))
    evaluation.setSource(source)
    let set: [LiveSuccessor<StateType>]
    do {
      defer { evaluation.setSource(nil) }
      set = try (isRerun ? successorSet : nil) ?? getSuccessorSet(index, state, successors)
    }
    // TLC's Worker keeps a step that Next takes back to the state at one level more than the state.
    let ownPosition =
      evaluation.isLevelRead && ownSuccessor?.state !== state
      ? set.count : (set.firstIndex { $0 === ownSuccessor } ?? -1)
    var rows = compiler.createRows(ownPosition == set.count ? set.count + 1 : set.count)
    let offset = ownPosition * compiler.stateAtoms.size
    var edges = createEdgeRows(set.count)
    for behavior in behaviors {
      let actionCount = behavior.checks.actions.count
      var actionResults = [UInt8](repeating: 0, count: set.count * actionCount)
      for (position, successor) in set.enumerated() {
        try checkAction(
          behavior, source, &rows, offset, successor.state, &edges, position * actionIds.size,
          &actionResults, position * actionCount)
      }
      try checkState(behavior, source, &rows, offset, &behavior.stateResults, 0)
      let tableau = behavior.solution.tableau
      // TLC's rerun for a call stack fails an assertion, without a call stack, on a branch that has every edge of the state.
      if isRerun
        && (tableau != nil
          ? getStateNodes(behavior, index).contains { behavior.edgeCounts.data[$0] > 0 }
          : set.allSatisfy { isWritten(behavior, $0.index) })
      {
        throw TlaEvaluationError("The behavior graph holds every edge of the state already.")
      }
      guard let tableau else {
        if behavior.writer != nil {
          evaluation.setSource(source)
          do {
            defer { evaluation.setSource(nil) }
            for successor in set {
              try search.fingerprintView?(successor.state)
              let isSeen = isWritten(behavior, successor.index)
              try writeSuccessor(
                behavior, source, -1, successor, -1, actionResults, 0, isSeen, false)
            }
          }
        }
        if behavior.writer == nil && search.fingerprintView != nil {
          for successor in set { try fingerprintSuccessor(source, successor.state) }
        }
        addPlainState(behavior, set, actionResults, index)
        continue
      }
      if let accepted = try addTableauState(behavior, tableau, set, &rows, actionResults, source) {
        return accepted
      }
    }
    // TLC's Worker#doNextCheckLiveness grows the next SetOfStates only once LiveCheck#addNextState returns, so its rerun for a call stack sees the same order.
    if successorSlots.count > successorCapacity * capacityMultiplier { capacityMultiplier += 1 }
    return nil
  }

  func storeState(_ pending: Int, _ index: Int) {
    for behavior in behaviors {
      for node in getStateNodes(behavior, pending) {
        behavior.nodeStates.data[node] = index
        linkNode(behavior, index, node)
      }
    }
  }

  func getStateCounts() -> [Int] { behaviors.map { $0.stateCount } }

  func findViolation() throws -> Lasso? {
    for behavior in behaviors {
      let solution = behavior.solution
      let model = solution.models.count == 1 ? solution.models[0] : findFirstModel(behavior)
      if let model, let lasso = try findLassoInModel(behavior, model) { return lasso }
    }
    return nil
  }
}
