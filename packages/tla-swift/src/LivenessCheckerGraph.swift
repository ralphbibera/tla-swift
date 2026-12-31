/// tla-ts src/liveness-checker.ts

func createLiveGraph<StateType: AnyObject>(
  _ solutions: [Solution], _ evaluation: LiveEvaluation<StateType>,
  _ search: SearchGraph<StateType>,
  _ isAcceptingFound: Bool, _ createWriter: ((Bool) throws -> LivenessWriter)? = nil
) throws -> LiveGraph<StateType> {
  try LiveGraph(solutions, evaluation, search, isAcceptingFound, createWriter)
}

final class LiveGraph<StateType: AnyObject>: PeriodicGraph {
  let actionIds = OrderedMap<[UInt16], Int>()
  @exclusivity(unchecked) var capacityMultiplier = 1
  let evaluation: LiveEvaluation<StateType>
  let search: SearchGraph<StateType>
  let isAcceptingFound: Bool
  let compiler: LivenessCheckerCompiler<StateType>
  @exclusivity(unchecked) var behaviors: [LivenessCheckerBehaviorGraph<StateType>] = []

  // TLC iterates in the slot order of a SetOfStates, a hash set whose capacity grows with use.
  @exclusivity(unchecked) var plainSeenStamps: [Int32] = []
  @exclusivity(unchecked) var plainSeenStamp: Int32 = 0
  @exclusivity(unchecked) var successorSlots: [Int] = []
  @exclusivity(unchecked) var storedSuccessors: [LiveSuccessor<StateType>]?
  @exclusivity(unchecked) var storedOwn: LiveSuccessor<StateType>?
  @exclusivity(unchecked) var storedCount = 0
  @exclusivity(unchecked) var distinctCount = 0
  @exclusivity(unchecked) var ownSuccessor: LiveSuccessor<StateType>?
  @exclusivity(unchecked) var successorSet: [LiveSuccessor<StateType>]?

  fileprivate init(
    _ solutions: [Solution], _ evaluation: LiveEvaluation<StateType>,
    _ search: SearchGraph<StateType>,
    _ isAcceptingFound: Bool, _ createWriter: ((Bool) throws -> LivenessWriter)?
  ) throws {
    self.evaluation = evaluation
    self.search = search
    self.isAcceptingFound = isAcceptingFound
    compiler = LivenessCheckerCompiler(solutions, evaluation)
    for solution in solutions {
      let states = solution.stateChecks.map(compiler.compileCheck)
      let actions = solution.actionChecks.map(compiler.compileCheck)
      let nodes =
        solution.tableau?.nodes.map { node -> NodeChecks<StateType> in
          if evaluation.isShared,
            let literals = compiler.getLiterals(.junction(LiveJunction(.and, node.statePredicates)))
          {
            return .literals(literals)
          }
          return .checks(node.statePredicates.map(compiler.compileCheck))
        } ?? []
      let checks = BehaviorChecks(states: states, actions: actions, nodes: nodes)
      let ids = solution.actionKeys.map { key in
        let units = Array(key.utf16)
        let actionId = actionIds.get(units) ?? actionIds.size
        actionIds.set(units, actionId)
        return actionId
      }
      let fulfillments: [UInt8] = (solution.tableau?.nodes ?? []).flatMap { node in
        solution.promises.map { solution.isFulfilling(node.particle, $0) ? 1 : 0 }
      }
      let behavior = LivenessCheckerBehaviorGraph(solution, checks, ids, fulfillments)
      behavior.writer = try createWriter?(solution.tableau != nil)
      behaviors.append(behavior)
    }
  }

  // TLC's TLCStateMut#fingerPrint evaluates the VIEW each time LiveCheck and SetOfStates call it.
  func fingerprintSuccessor(_ source: LiveSource<StateType>, _ state: StateType) throws {
    guard let fingerprintView = search.fingerprintView else { return }
    evaluation.setSource(source)
    defer { evaluation.setSource(nil) }
    try fingerprintView(state)
  }

  func createEdgeRows(_ count: Int) -> [Int8] {
    [Int8](repeating: -1, count: count * actionIds.size)
  }

  func writeInitialState(
    _ behavior: LivenessCheckerBehaviorGraph<StateType>, _ index: Int, _ state: StateType,
    _ tableauNode: Int
  ) throws {
    if let writer = behavior.writer, let getGraphState = search.getGraphState {
      try writer.writeInitialState(getGraphState(index, state, 1), tableauNode)
    }
  }

  func getSuccessorLevel(_ source: LiveSource<StateType>, _ successor: StateType) -> Int {
    successor === source.state ? source.level : source.level + 1
  }

  // TLC prints the result of the last action check first.
  func writeSuccessor(
    _ behavior: LivenessCheckerBehaviorGraph<StateType>, _ source: LiveSource<StateType>,
    _ tableauNode: Int, _ successor: LiveSuccessor<StateType>, _ successorNode: Int,
    _ actionResults: [UInt8], _ resultOffset: Int, _ isSeen: Bool, _ isDotted: Bool
  ) throws {
    guard let writer = behavior.writer, let getGraphState = search.getGraphState else { return }
    let actionCount = behavior.checks.actions.count
    let actionChecks = (0..<actionCount).map { position in
      actionResults[resultOffset + actionCount - 1 - position] == 1 ? "t" : "f"
    }.joined()
    try writer.writeSuccessor(
      getGraphState(source.index, source.state, source.level), tableauNode,
      getGraphState(successor.index, successor.state, getSuccessorLevel(source, successor.state)),
      successorNode, actionCount == 0 ? "" : "[\(actionChecks)]", isSeen, isDotted)
  }

  func checkState(
    _ behavior: LivenessCheckerBehaviorGraph<StateType>, _ source: LiveSource<StateType>,
    _ row: inout [Int8], _ offset: Int, _ results: inout [Int32], _ resultOffset: Int
  ) throws {
    evaluation.setSource(source)
    defer { evaluation.setSource(nil) }
    let checks = behavior.checks.states
    let stateWords = (checks.count + 31) >> 5
    for word in 0..<stateWords { results[resultOffset + word] = 0 }
    for position in checks.indices {
      if try compiler.runCheck(checks[position], source.state, &row, offset) {
        results[resultOffset + (position >> 5)] |= 1 << (position & 31)
      }
    }
  }

  func checkAction(
    _ behavior: LivenessCheckerBehaviorGraph<StateType>, _ source: LiveSource<StateType>,
    _ row: inout [Int8], _ offset: Int, _ successor: StateType, _ edges: inout [Int8],
    _ edgeOffset: Int, _ results: inout [UInt8], _ resultOffset: Int
  ) throws {
    let state = source.state
    evaluation.setSource(source)
    defer { evaluation.setSource(nil) }
    let actions = behavior.checks.actions
    compiler.isStepEvaluated = false
    for position in actions.indices {
      if !evaluation.isShared {
        results[resultOffset + position] =
          try compiler.runCheck(actions[position], state, &row, offset, successor) ? 1 : 0
        continue
      }
      let edge = edgeOffset + behavior.actionIds[position]
      if edges[edge] == -1 {
        edges[edge] = try actions[position](state, &row, offset, successor) ? 1 : 0
      }
      results[resultOffset + position] = UInt8(bitPattern: edges[edge])
    }
  }

  func holdsNode(
    _ behavior: LivenessCheckerBehaviorGraph<StateType>, _ node: Int, _ state: StateType,
    _ row: inout [Int8], _ offset: Int
  ) throws -> Bool {
    switch behavior.checks.nodes[node] {
    case .checks(let checks):
      for check in checks {
        if try !compiler.runCheck(check, state, &row, offset) { return false }
      }
    case .literals(let checks):
      for literal in checks {
        let cell = offset + (literal >> 1)
        if row[cell] == -1 {
          row[cell] =
            try evaluation.holds(compiler.atomPositions[literal >> 1], state, state) ? 1 : 0
        }
        if row[cell] != (literal & 1) { return false }
      }
    }
    return true
  }

  func isConsistent(
    _ behavior: LivenessCheckerBehaviorGraph<StateType>, _ node: Int,
    _ source: LiveSource<StateType>?,
    _ state: StateType, _ row: inout [Int8], _ offset: Int
  ) throws -> Bool {
    evaluation.setSource(source)
    defer { evaluation.setSource(nil) }
    return try holdsNode(behavior, node, state, &row, offset)
  }

  func isAccepting(_ tableau: Tableau, _ node: Int) -> Bool {
    if !isAcceptingFound { return false }
    let tableauNode = tableau.nodes[node]
    return tableauNode.particle.isEmpty && tableauNode.successors.count == 1
      && tableauNode.successors[0] == node
  }

  func getNodeId(
    _ behavior: LivenessCheckerBehaviorGraph<StateType>, _ state: Int, _ tableauNode: Int
  ) -> Int? {
    if behavior.solution.tableau == nil { return state }
    let known = behavior.scannedNodes[tableauNode]
    if known != noNode && behavior.nodeStates.data[known] == state { return known }
    if behavior.scannedState != state {
      behavior.scannedState = state
      behavior.lastScanned = noNode
    }
    let tableaux = behavior.nodeTableaux.data
    let siblings = behavior.nextSiblings.data
    var last = behavior.lastScanned
    var node = last == noNode ? getFirstNode(behavior, state) : siblings[last]
    while node != noNode {
      last = node
      behavior.scannedNodes[tableaux[node]] = node
      if tableaux[node] == tableauNode { break }
      node = siblings[node]
    }
    behavior.lastScanned = last
    return node == noNode ? nil : node
  }

  func linkNode(_ behavior: LivenessCheckerBehaviorGraph<StateType>, _ state: Int, _ node: Int) {
    let lists = state < 0 ? behavior.pendingNodes : behavior.storedNodes
    let position = state < 0 ? -2 - state : state
    let last = lists.last.data.indices.contains(position) ? lists.last.data[position] : noNode
    if last == noNode {
      setPoolValue(lists.first, position, node)
    } else {
      behavior.nextSiblings.data[last] = node
    }
    setPoolValue(lists.last, position, node)
    behavior.nextSiblings.data[node] = noNode
  }

  func hasState(_ behavior: LivenessCheckerBehaviorGraph<StateType>, _ state: Int) -> Bool {
    (behavior.isDone.data.indices.contains(state) && behavior.isDone.data[state] == 1)
      || getFirstNode(behavior, state) != noNode
  }

  func recordNode(
    _ behavior: LivenessCheckerBehaviorGraph<StateType>, _ state: Int, _ tableauNode: Int
  )
    -> Int
  {
    if !hasState(behavior, state) { behavior.stateCount += 1 }
    let node = pushNode(behavior, state, tableauNode)
    linkNode(behavior, state, node)
    return node
  }

  func writeNode(
    _ behavior: LivenessCheckerBehaviorGraph<StateType>, _ node: Int, _ targets: [Int],
    _ actionResults: [UInt8], _ actions: [Int], _ selfPosition: Int? = nil
  ) {
    let start = behavior.edgeTargets.length
    let actionCount = behavior.solution.actionChecks.count
    let words = getActionWords(behavior.solution)
    writeToPool(behavior.edgeTargets, start, targets)
    reservePool(behavior.edgeActions, (start + actions.count) * words)
    for edge in actions.indices {
      let results = actions[edge] * actionCount
      for action in 0..<actionCount {
        if actionResults[results + action] == 1 {
          behavior.edgeActions.data[(start + edge) * words + (action >> 5)] |= 1 << (action & 31)
        }
      }
    }
    behavior.edgeStarts.data[node] = start
    behavior.edgeCounts.data[node] = targets.count
    let own = selfPosition ?? (targets.firstIndex(of: node) ?? -1)
    behavior.selfEdges.data[node] = own == -1 ? noNode : start + own
  }

  func insertSuccessor(
    _ successors: [LiveSuccessor<StateType>], _ own: LiveSuccessor<StateType>, _ position: Int
  ) throws -> Int {
    let candidate = position == successors.count ? own : successors[position]
    var slot = try (search.getFingerprint(candidate) & 0x7fff_ffff) % successorSlots.count
    while true {
      let entry = successorSlots[slot]
      if entry == 0 {
        successorSlots[slot] = position + 1
        return position
      }
      let stored = entry - 1 == successors.count ? own : successors[entry - 1]
      if let isChargedSame = search.isChargedSame {
        if try isChargedSame(candidate.state, stored.state) { return entry - 1 }
      } else if try stored.index == candidate.index
        && evaluation.isSame(stored.state, candidate.state)
      {
        return entry - 1
      }
      slot = (slot + 1) % successorSlots.count
    }
  }

  func storeSuccessor(
    _ successors: [LiveSuccessor<StateType>], _ own: LiveSuccessor<StateType>, _ position: Int
  ) throws -> Int {
    if distinctCount >= successorSlots.count >> 1 {
      let old = successorSlots
      successorSlots = [Int](repeating: 0, count: 2 * old.count + 1)
      for entry in old where entry != 0 {
        let moved = entry - 1
        try search.fingerprintView?(moved == successors.count ? own.state : successors[moved].state)
        _ = try insertSuccessor(successors, own, moved)
      }
    }
    let storedPosition = try insertSuccessor(successors, own, position)
    if storedPosition == position { distinctCount += 1 }
    return storedPosition
  }

  func storeSuccessors(_ successors: [LiveSuccessor<StateType>], _ own: LiveSuccessor<StateType>)
    throws
  {
    let isSameList =
      storedOwn?.index == own.index
      && storedOwn?.state === own.state
      && (storedSuccessors?.enumerated().allSatisfy { position, successor in
        position < successors.count && successors[position] === successor
      } ?? false)
    if !isSameList {
      let capacity = successorCapacity * capacityMultiplier
      if successorSlots.count == capacity {
        for slot in successorSlots.indices { successorSlots[slot] = 0 }
      } else {
        successorSlots = [Int](repeating: 0, count: capacity)
      }
      storedCount = 0
      distinctCount = 0
    }
    storedSuccessors = successors
    storedOwn = own
    while storedCount < successors.count {
      _ = try storeSuccessor(successors, own, storedCount)
      storedCount += 1
    }
  }

  func getSuccessorSet(
    _ index: Int, _ state: StateType, _ successors: [LiveSuccessor<StateType>]
  ) throws -> [LiveSuccessor<StateType>] {
    let own = LiveSuccessor(index: index, state: state)
    successorSet = nil
    try search.fingerprintView?(state)
    try storeSuccessors(successors, own)
    let storedPosition = try storeSuccessor(successors, own, successors.count)
    let count = distinctCount
    storedSuccessors = nil
    storedOwn = nil
    ownSuccessor = storedPosition == successors.count ? own : successors[storedPosition]
    var set: [LiveSuccessor<StateType>] = []
    set.reserveCapacity(count)
    for entry in successorSlots where entry != 0 {
      set.append(entry - 1 == successors.count ? own : successors[entry - 1])
    }
    successorSet = set
    return set
  }
}

final class LivenessCheckerCompiler<StateType> {
  let evaluation: LiveEvaluation<StateType>
  let positions = OrderedMap<ObjectIdentifier, Int>()
  let stepAtoms: OrderedSet<LiveAtom>
  @exclusivity(unchecked) var stepResults: [Int8]
  @exclusivity(unchecked) var isStepEvaluated = false
  let stateAtoms = OrderedMap<ObjectIdentifier, Int>()
  @exclusivity(unchecked) var atomPositions: [Int] = []

  init(_ solutions: [Solution], _ evaluation: LiveEvaluation<StateType>) {
    self.evaluation = evaluation
    for (position, atom) in getLiveAtoms(solutions).enumerated() {
      positions.set(atom.identity, position)
    }
    stepAtoms = getStepAtoms(solutions)
    stepResults = [Int8](repeating: 0, count: positions.size)
  }

  func getPosition(_ atom: LiveAtom) -> Int {
    positions.get(atom.identity) ?? -1
  }

  func holdsStepAtom(_ position: Int, _ state: StateType, _ next: StateType) throws -> Bool {
    if !isStepEvaluated {
      for index in stepResults.indices { stepResults[index] = -1 }
      try evaluation.holdsStep?(state, next, &stepResults)
      isStepEvaluated = true
    }
    let result = stepResults[position]
    return result == -1 ? try evaluation.holds(position, state, next) : result == 1
  }

  func getAtomId(_ atom: LiveAtom) -> Int {
    let id = stateAtoms.get(atom.identity) ?? stateAtoms.size
    stateAtoms.set(atom.identity, id)
    let position = getPosition(atom)
    if id == atomPositions.count {
      atomPositions.append(position)
    } else {
      atomPositions[id] = position
    }
    return id
  }

  func getLiterals(_ expression: LiveExpression) -> [Int]? {
    if case .state(let atom) = expression { return [getAtomId(.state(atom)) * 2 + 1] }
    if case .enabled(let atom) = expression { return [getAtomId(.enabled(atom)) * 2 + 1] }
    if case .unary(let unary) = expression, unary.kind == .not {
      switch unary.body {
      case .state(let atom): return [getAtomId(.state(atom)) * 2]
      case .enabled(let atom): return [getAtomId(.enabled(atom)) * 2]
      default: return nil
      }
    }
    guard case .junction(let junction) = expression, junction.kind == .and else { return nil }
    let operands = junction.operands.map(getLiterals)
    return operands.allSatisfy { $0 != nil } ? operands.flatMap { $0 ?? [] } : nil
  }

  func createRows(_ count: Int) -> [Int8] {
    [Int8](repeating: -1, count: count * stateAtoms.size)
  }

  func runCheck(
    _ check: LivenessCheckerCheck<StateType>, _ state: StateType, _ row: inout [Int8],
    _ offset: Int,
    _ next: StateType? = nil
  ) throws -> Bool {
    if evaluation.isShared { return try check(state, &row, offset, next) }
    var freshRow = createRows(1)
    return try check(state, &freshRow, 0, next)
  }

  func compileCheck(_ expression: LiveExpression) -> LivenessCheckerCheck<StateType> {
    switch expression {
    case .boolean(let boolean): return { _, _, _, _ in boolean.value }
    case .state(let atom): return compileStateCheck(.state(atom))
    case .enabled(let atom): return compileStateCheck(.enabled(atom))
    case .action(let atom): return compileActionCheck(atom)
    case .unary(let unary):
      switch unary.kind {
      case .not: return compileNotCheck(unary.body)
      case .next: return compileNextCheck(unary.body)
      case .always, .eventually:
        return { _, _, _, _ in
          throw TlaEvaluationError("TLC cannot evaluate a temporal formula in a single step")
        }
      }
    case .junction(let junction):
      switch junction.kind {
      case .and: return compileAndCheck(junction.operands)
      case .or: return compileOrCheck(junction.operands)
      }
    }
  }

  private func compileStateCheck(_ atom: LiveAtom) -> LivenessCheckerCheck<StateType> {
    let id = getAtomId(atom)
    let position = getPosition(atom)
    let holds = evaluation.holds
    return { state, row, offset, _ in
      if row[offset + id] == -1 {
        row[offset + id] = try holds(position, state, state) ? 1 : 0
      }
      return row[offset + id] == 1
    }
  }

  private func compileActionCheck(_ atom: LiveAction) -> LivenessCheckerCheck<StateType> {
    let position = getPosition(.action(atom))
    let holdsAction =
      evaluation.holdsStep != nil && stepAtoms.has(.action(atom))
      ? holdsStepAtom : evaluation.holds
    return { state, _, _, next in
      guard let next else { return false }
      return try holdsAction(position, state, next)
    }
  }

  private func compileNotCheck(_ expression: LiveExpression) -> LivenessCheckerCheck<StateType> {
    let body = compileCheck(expression)
    return { state, row, offset, next in try !body(state, &row, offset, next) }
  }

  private func compileAndCheck(_ expressions: [LiveExpression]) -> LivenessCheckerCheck<StateType> {
    let operands = expressions.map(compileCheck)
    return { state, row, offset, next in
      for operand in operands {
        if try !operand(state, &row, offset, next) { return false }
      }
      return true
    }
  }

  private func compileOrCheck(_ expressions: [LiveExpression]) -> LivenessCheckerCheck<StateType> {
    let operands = expressions.map(compileCheck)
    return { state, row, offset, next in
      for operand in operands {
        if try operand(state, &row, offset, next) { return true }
      }
      return false
    }
  }

  private func compileNextCheck(_ expression: LiveExpression) -> LivenessCheckerCheck<StateType> {
    let body = compileCheck(expression)
    return { state, _, _, next in
      var row = self.createRows(1)
      return try body(next ?? state, &row, 0, nil)
    }
  }
}
