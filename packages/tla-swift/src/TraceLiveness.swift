import Foundation

struct TraceLasso {
  let positions: [Int]
  let cyclePosition: Int
  let backPosition: Int?
}

private final class TraceGraphNode {
  let fingerprint: UInt64
  let tableau: Int
  let position: Int
  let stateChecks: [Bool]
  var successors: [TraceGraphNode] = []
  var actionChecks: [[Bool]] = []
  var stepPositions: [Int] = []
  var number = 0

  init(_ fingerprint: UInt64, _ tableau: Int, _ position: Int, _ stateChecks: [Bool]) {
    self.fingerprint = fingerprint
    self.tableau = tableau
    self.position = position
    self.stateChecks = stateChecks
  }
}

extension TraceGraphNode: Equatable, Hashable {
  static func == (left: TraceGraphNode, right: TraceGraphNode) -> Bool { left === right }
  func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
}

private struct TraceBehaviorGraph {
  var initial: [TraceGraphNode] = []
  var isPartial = false
}

private final class TraceChecks {
  let length: Int
  let getFingerprint: (Int) -> UInt64
  let getStates: (Int) throws -> [Bool]
  let getSteps: (Int) throws -> [Bool]
  let getStutters: (Int) throws -> [Bool]
  let isConsistent: (Int, Int) throws -> Bool

  init(
    length: Int,
    getFingerprint: @escaping (Int) -> UInt64,
    getStates: @escaping (Int) throws -> [Bool],
    getSteps: @escaping (Int) throws -> [Bool],
    getStutters: @escaping (Int) throws -> [Bool],
    isConsistent: @escaping (Int, Int) throws -> Bool
  ) {
    self.length = length
    self.getFingerprint = getFingerprint
    self.getStates = getStates
    self.getSteps = getSteps
    self.getStutters = getStutters
    self.isConsistent = isConsistent
  }
}

private func traceCreateNode(
  _ fingerprint: UInt64, _ tableau: Int, _ position: Int, _ stateChecks: [Bool]
) -> TraceGraphNode {
  TraceGraphNode(fingerprint, tableau, position, stateChecks)
}

private func traceAddTransition(
  _ source: TraceGraphNode, _ target: TraceGraphNode, _ actionChecks: [Bool], _ position: Int
) {
  source.successors.append(target)
  source.actionChecks.append(actionChecks)
  source.stepPositions.append(position)
}

private func traceStepTo(_ source: TraceGraphNode, _ target: TraceGraphNode) -> Int {
  source.stepPositions[source.successors.firstIndex(of: target)!]
}

private func traceGetPath(_ start: TraceGraphNode, _ end: TraceGraphNode) -> [TraceGraphNode] {
  var parents: [ObjectIdentifier: TraceGraphNode] = [:]
  if start !== end {
    var visited: Set<ObjectIdentifier> = [ObjectIdentifier(start)]
    var queue: [(node: TraceGraphNode, parent: TraceGraphNode?)] = [(start, nil)]
    var isFound = false
    var head = 0
    while !isFound {
      let current = queue[head]
      head += 1
      for target in current.node.successors {
        let id = ObjectIdentifier(target)
        if visited.contains(id) { continue }
        if target === end {
          parents[ObjectIdentifier(end)] = current.node
          isFound = true
          break
        }
        visited.insert(id)
        queue.append((target, current.node))
      }
      if let parent = current.parent { parents[ObjectIdentifier(current.node)] = parent }
    }
  }
  var path: [TraceGraphNode] = []
  var node: TraceGraphNode? = end
  while let current = node {
    path.append(current)
    node = parents[ObjectIdentifier(current)]
  }
  return path.reversed()
}

private func tracePop(_ nodes: inout [TraceGraphNode]) -> TraceGraphNode {
  nodes.removeLast()
}

private func traceCreateGraph(
  _ solution: LiveSolution, _ checks: TraceChecks, _ isComplete: Bool
) throws -> TraceBehaviorGraph {
  var graph = TraceBehaviorGraph()
  guard let tableau = solution.tableau else {
    var nodes: [UInt64: TraceGraphNode] = [:]
    let initialFingerprint = checks.getFingerprint(0)
    var source = traceCreateNode(initialFingerprint, -1, 0, try checks.getStates(0))
    traceAddTransition(source, source, try checks.getStutters(0), 0)
    nodes[initialFingerprint] = source
    graph.initial.append(source)
    for position in 1..<checks.length {
      let fingerprint = checks.getFingerprint(position)
      if let existing = nodes[fingerprint] {
        if !source.successors.contains(existing) {
          traceAddTransition(source, existing, try checks.getSteps(position), position)
        }
        source = existing
      } else {
        let target = traceCreateNode(fingerprint, -1, position, try checks.getStates(position))
        traceAddTransition(target, target, try checks.getStutters(position), position)
        traceAddTransition(source, target, try checks.getSteps(position), position)
        nodes[fingerprint] = target
        source = target
      }
    }
    return graph
  }
  var rows: [UInt64: [TraceGraphNode?]] = [:]
  func getRow(_ fingerprint: UInt64) -> [TraceGraphNode?] {
    if let row = rows[fingerprint] { return row }
    let row: [TraceGraphNode?] = [TraceGraphNode?](repeating: nil, count: tableau.nodes.count)
    rows[fingerprint] = row
    return row
  }
  func extend(
    _ sources: [TraceGraphNode], _ targets: inout [TraceGraphNode], _ row: inout [TraceGraphNode?],
    _ position: Int, _ stateChecks: [Bool], _ actionChecks: [Bool]
  ) throws {
    for source in sources {
      let successors = tableau.nodes[source.tableau].successors
      for tableauNode in successors {
        if let existing = row[tableauNode] {
          if !source.successors.contains(existing) {
            traceAddTransition(source, existing, actionChecks, position)
          }
          if existing.position == position { continue }
          graph.isPartial = true
          if isComplete && !targets.contains(existing) { targets.append(existing) }
          continue
        }
        if try !checks.isConsistent(tableauNode, position) { continue }
        let target = traceCreateNode(
          checks.getFingerprint(position), tableauNode, position, stateChecks)
        traceAddTransition(source, target, actionChecks, position)
        targets.append(target)
        row[tableauNode] = target
      }
    }
  }
  let initialFingerprint = checks.getFingerprint(0)
  var initialRow = getRow(initialFingerprint)
  let initialChecks = try checks.getStates(0)
  let initialStutters = try checks.getStutters(0)
  for tableauNode in 0..<tableau.initialCount {
    if try !checks.isConsistent(tableauNode, 0) { continue }
    let node = traceCreateNode(initialFingerprint, tableauNode, 0, initialChecks)
    graph.initial.append(node)
    if initialRow.count <= tableauNode { initialRow += [TraceGraphNode?](repeating: nil, count: tableauNode + 1 - initialRow.count) }
    initialRow[tableauNode] = node
  }
  rows[initialFingerprint] = initialRow
  for source in graph.initial {
    for tableauNode in tableau.nodes[source.tableau].successors {
      if let target = initialRow[tableauNode] {
        traceAddTransition(source, target, initialStutters, 0)
      } else {
        graph.isPartial = true
      }
    }
  }
  var sources = graph.initial
  if isComplete { try extend(sources, &sources, &initialRow, 0, initialChecks, initialStutters) }
  rows[initialFingerprint] = initialRow
  for position in 1..<checks.length {
    let fingerprint = checks.getFingerprint(position)
    var row = getRow(fingerprint)
    let stateChecks = try checks.getStates(position)
    var targets: [TraceGraphNode] = []
    try extend(sources, &targets, &row, position, stateChecks, try checks.getSteps(position))
    try extend(targets, &targets, &row, position, stateChecks, try checks.getStutters(position))
    rows[fingerprint] = row
    sources = targets
  }
  return graph
}

private let traceMaxFirst = 1 << 50
private let traceMaxSecond = 1 << 51

private func traceFindLasso(_ solution: LiveSolution, _ initial: [TraceGraphNode]) -> TraceLasso? {
  let promises = solution.promises
  let tableauNodes = solution.tableau?.nodes ?? []
  var stack: [TraceGraphNode] = []
  var firstNumber = 1
  var secondNumber = traceMaxFirst + 1
  var thirdNumber = traceMaxSecond + 1
  var startSecondNumber = secondNumber
  var startThirdNumber = thirdNumber
  var firstComponentNumber = secondNumber
  var secondComponentNumber = thirdNumber
  var model = solution.models[0]
  var initialNode = initial[0]
  var lasso: TraceLasso?

  func isEventuallyAlways(_ node: TraceGraphNode, _ transition: Int) -> Bool {
    let actionChecks = node.actionChecks[transition]
    return model.eventuallyAlways.allSatisfy { actionChecks[$0] }
  }
  func getLasso(_ node: TraceGraphNode) -> TraceLasso {
    var cycle: [TraceGraphNode] = []
    let lowNumber = thirdNumber - 1
    let states = model.infinitelyOftenStates
    let actions = model.infinitelyOftenActions
    var isStateFound = [Bool](repeating: false, count: states.count)
    var isActionFound = [Bool](repeating: false, count: actions.count)
    var isPromiseFound = [Bool](repeating: false, count: promises.count)
    var count = states.count + actions.count + promises.count
    var current = node
    while count > 0 {
      current.number = thirdNumber
      let countBefore = count
      searching: while true {
        for index in states.indices where !isStateFound[index] && current.stateChecks[states[index]] {
          isStateFound[index] = true
          count -= 1
        }
        for index in promises.indices where !isPromiseFound[index]
          && solution.isFulfilling(tableauNodes[current.tableau].particle, promises[index])
        {
          isPromiseFound[index] = true
          count -= 1
        }
        if count <= 0 { break }
        var inComponent: TraceGraphNode?
        var unvisited: TraceGraphNode?
        let countBeforeActions = count
        for index in current.successors.indices {
          let target = current.successors[index]
          let targetNumber = target.number
          if lowNumber <= targetNumber && targetNumber <= thirdNumber {
            inComponent = target
            for action in actions.indices
            where !isActionFound[action] && current.actionChecks[index][actions[action]] {
              isActionFound[action] = true
              count -= 1
            }
          }
          if count < countBeforeActions {
            cycle.append(current)
            current = target
            thirdNumber += 1
            break searching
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
          current = tracePop(&cycle)
          for target in current.successors
          where lowNumber <= target.number && target.number < thirdNumber {
            cycle.append(current)
            unvisited = target
            break
          }
        }
        cycle.append(current)
        current = unvisited!
        current.number = thirdNumber
      }
    }
    thirdNumber += 1
    current.number = thirdNumber
    closing: while current !== node {
      var isFound = false
      for target in current.successors
      where lowNumber <= target.number && target.number < thirdNumber {
        cycle.append(current)
        if target === node { break closing }
        isFound = true
        current = target
        current.number = thirdNumber
        break
      }
      if !isFound { current = tracePop(&cycle) }
    }
    if cycle.isEmpty { cycle.append(current) }
    let prefix = traceGetPath(initialNode, node)
    var positions = [0]
    for index in 1..<prefix.count
    where prefix[index].fingerprint != prefix[index - 1].fingerprint {
      positions.append(traceStepTo(prefix[index - 1], prefix[index]))
    }
    let cyclePosition = positions.count
    for index in 1..<cycle.count
    where cycle[index].fingerprint != cycle[index - 1].fingerprint {
      positions.append(traceStepTo(cycle[index - 1], cycle[index]))
    }
    let last = cycle[cycle.count - 1]
    return TraceLasso(
      positions: positions,
      cyclePosition: cyclePosition,
      backPosition: last.fingerprint == node.fingerprint ? nil : traceStepTo(last, node))
  }
  func checkSubcomponent(_ node: TraceGraphNode) {
    let states = model.infinitelyOftenStates
    let actions = model.infinitelyOftenActions
    var isStateFound = [Bool](repeating: false, count: states.count)
    var isActionFound = [Bool](repeating: false, count: actions.count)
    var isPromiseFound = [Bool](repeating: false, count: promises.count)
    var pending = [node]
    node.number += 1
    while !pending.isEmpty {
      let current = tracePop(&pending)
      for index in states.indices where !isStateFound[index] {
        isStateFound[index] = current.stateChecks[states[index]]
      }
      for index in current.successors.indices {
        let target = current.successors[index]
        let targetNumber = target.number
        if targetNumber >= thirdNumber {
          for action in actions.indices where !isActionFound[action] {
            isActionFound[action] = current.actionChecks[index][actions[action]]
          }
        }
        if targetNumber == thirdNumber {
          target.number += 1
          pending.append(target)
        }
      }
      for index in promises.indices
      where solution.isFulfilling(tableauNodes[current.tableau].particle, promises[index]) {
        isPromiseFound[index] = true
      }
    }
    thirdNumber += 2
    if lasso == nil && !isStateFound.contains(false) && !isActionFound.contains(false)
      && !isPromiseFound.contains(false)
    {
      lasso = getLasso(node)
    }
  }
  func canStutter(_ node: TraceGraphNode) -> Bool {
    guard let stutter = node.successors.firstIndex(of: node) else { return false }
    return firstComponentNumber <= node.number && isEventuallyAlways(node, stutter)
  }
  func extractSubcomponent(_ node: TraceGraphNode) -> Bool {
    var popped = tracePop(&stack)
    if popped === node && !canStutter(node) {
      node.number = thirdNumber
      thirdNumber += 1
      return false
    }
    popped.number = thirdNumber
    while popped !== node {
      popped = tracePop(&stack)
      popped.number = thirdNumber
    }
    return true
  }
  func checkSubcomponents(_ node: TraceGraphNode) -> Int {
    var lowlink = secondNumber
    secondNumber += 1
    node.number = lowlink
    stack.append(node)
    for index in node.successors.indices {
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
  func extractComponent(_ node: TraceGraphNode) -> [TraceGraphNode]? {
    var popped = tracePop(&stack)
    if popped === node && !node.successors.contains(node) {
      node.number = traceMaxFirst
      return nil
    }
    var nodes: [TraceGraphNode] = []
    firstComponentNumber = secondNumber
    secondNumber += 1
    secondComponentNumber = thirdNumber
    popped.number = firstComponentNumber
    nodes.append(popped)
    while popped !== node {
      popped = tracePop(&stack)
      popped.number = firstComponentNumber
      nodes.append(popped)
    }
    return nodes
  }
  func checkComponent(_ node: TraceGraphNode) {
    guard let nodes = extractComponent(node) else { return }
    for errorModel in solution.models {
      model = errorModel
      startSecondNumber = secondNumber
      startThirdNumber = thirdNumber
      for index in nodes.indices.reversed() where nodes[index].number < startThirdNumber {
        checkSubcomponents(nodes[index])
      }
    }
  }
  func checkComponents(_ node: TraceGraphNode) -> Int {
    var lowlink = firstNumber
    firstNumber += 1
    node.number = lowlink
    stack.append(node)
    for target in node.successors {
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
  trace: [State], fingerprints: [UInt64], solutions: [LiveSolution], spec: Specification
) throws -> TraceLasso? {
  func holds(_ check: LiveExpr, _ position: Int, _ next: Int?) throws -> Bool {
    if let next {
      return try liveHoldsAction(check, trace[position], trace[next], spec)
    }
    return try liveHoldsState(check, state: trace[position], spec: spec)
  }
  let solutionChecks = solutions.map { solution -> TraceChecks in
    var states: [[Bool]] = []
    var steps: [[Bool]] = []
    var stutters: [[Bool]] = []
    var consistent: [[Bool?]] = []
    let statePredicates = solution.tableau?.nodes.map(\.statePredicates) ?? []
    return TraceChecks(
      length: trace.count,
      getFingerprint: { position in fingerprints[position] },
      getStates: { position in
        if states.count <= position {
          states += [[Bool]](repeating: [], count: position - states.count + 1)
        }
        if states[position].isEmpty {
          states[position] = try solution.stateChecks.map { try holds($0, position, nil) }
        }
        return states[position]
      },
      getSteps: { position in
        if steps.count <= position {
          steps += [[Bool]](repeating: [], count: position - steps.count + 1)
        }
        if steps[position].isEmpty {
          steps[position] = try solution.actionChecks.map { try holds($0, position - 1, position) }
        }
        return steps[position]
      },
      getStutters: { position in
        if stutters.count <= position {
          stutters += [[Bool]](repeating: [], count: position - stutters.count + 1)
        }
        if stutters[position].isEmpty {
          stutters[position] = try solution.actionChecks.map { try holds($0, position, position) }
        }
        return stutters[position]
      },
      isConsistent: { tableauNode, position in
        if consistent.count <= position {
          consistent += [[Bool?]](repeating: [], count: position - consistent.count + 1)
        }
        if consistent[position].count <= tableauNode {
          consistent[position] += [Bool?](repeating: nil, count: tableauNode - consistent[position].count + 1)
        }
        if let known = consistent[position][tableauNode] { return known }
        let value = try statePredicates[tableauNode].allSatisfy { try holds($0, position, nil) }
        consistent[position][tableauNode] = value
        return value
      })
  }
  var partial: [Int] = []
  for index in solutions.indices {
    let graph = try traceCreateGraph(solutions[index], solutionChecks[index], false)
    if let lasso = traceFindLasso(solutions[index], graph.initial) { return lasso }
    if graph.isPartial { partial.append(index) }
  }
  for index in partial {
    let graph = try traceCreateGraph(solutions[index], solutionChecks[index], true)
    if let lasso = traceFindLasso(solutions[index], graph.initial) { return lasso }
  }
  return nil
}
