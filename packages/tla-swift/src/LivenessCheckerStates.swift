/// tla-ts src/liveness-checker.ts

private final class LateExpansion {
  let node: Int
  var actions: [Int] = []
  var successors: [Int] = []
  var seenSuccessors: Set<Int>?
  var selfPosition = -1
  var actionBatches: [[UInt8]] = []
  var stepCount = 1

  init(_ node: Int) { self.node = node }

  func hasSuccessor(_ target: Int) -> Bool {
    seenSuccessors?.contains(target) ?? successors.contains(target)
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

extension LiveGraph {
  func expandLate(
    _ behavior: LivenessCheckerBehaviorGraph<StateType>, _ tableau: Tableau,
    _ source: LiveSource<StateType>, _ node: Int, _ row: inout [Int8], _ offset: Int
  ) throws {
    let state = source.state
    let index = source.index
    try checkState(
      behavior, source, &row, offset, &behavior.nodeResults.data,
      node * behavior.stateResults.count)
    let tableauNode = tableau.nodes[behavior.nodeTableaux.data[node]]
    let actionCount = behavior.checks.actions.count
    let expansion = LateExpansion(node)
    var selfResults = [UInt8](repeating: 0, count: actionCount)
    if !tableauNode.successors.isEmpty {
      var edges = createEdgeRows(1)
      try checkAction(behavior, source, &row, offset, state, &edges, 0, &selfResults, 0)
    }
    for next in tableauNode.successors {
      if try !isConsistent(behavior, next, source, state, &row, offset) { continue }
      if isAccepting(tableau, next) && behavior.errorNode == nil
        && behavior.solution.models.contains(where: isEmptyModel)
      {
        behavior.errorNode = node
        return
      }
      let existing = getNodeId(behavior, index, next)
      if let existing, expansion.hasSuccessor(existing) { continue }
      let target = existing ?? recordNode(behavior, index, next)
      expansion.pushSuccessor(target, 0)
      if existing == nil { try expandLate(behavior, tableau, source, target, &row, offset) }
    }
    expansion.actionBatches.append(selfResults)
    try search.forEachActionSuccessors(
      source,
      { nextStates in
        var edges = createEdgeRows(nextStates.count)
        var results = [UInt8](repeating: 0, count: nextStates.count * actionCount)
        for (position, successor) in nextStates.enumerated() {
          var successorRow = compiler.createRows(1)
          try checkAction(
            behavior, source, &row, offset, successor.state, &edges, position * actionIds.size,
            &results, position * actionCount)
          let isDone =
            behavior.isDone.data.indices.contains(successor.index)
            && behavior.isDone.data[successor.index] == 1
          for next in tableauNode.successors {
            if try !isConsistent(behavior, next, source, successor.state, &successorRow, 0) {
              continue
            }
            let existing = getNodeId(behavior, successor.index, next)
            if let existing, expansion.hasSuccessor(existing) { continue }
            let target = existing ?? recordNode(behavior, successor.index, next)
            expansion.pushSuccessor(target, expansion.stepCount + position)
            try writeSuccessor(
              behavior, source, behavior.nodeTableaux.data[node], successor, next, results,
              position * actionCount, true, true)
            if existing == nil && isDone {
              try expandLate(
                behavior, tableau,
                LiveSource(index: successor.index, state: successor.state, level: source.level + 1),
                target, &successorRow, 0)
            }
          }
        }
        expansion.actionBatches.append(results)
        expansion.stepCount += nextStates.count
      }, nil)
    if !expansion.successors.isEmpty {
      var actionResults = [UInt8](repeating: 0, count: expansion.stepCount * actionCount)
      var resultOffset = 0
      for batch in expansion.actionBatches {
        actionResults.replaceSubrange(resultOffset..<(resultOffset + batch.count), with: batch)
        resultOffset += batch.count
      }
      writeNode(
        behavior, node, expansion.successors, actionResults, expansion.actions,
        expansion.selfPosition)
    }
  }

  func addTableauState(
    _ behavior: LivenessCheckerBehaviorGraph<StateType>, _ tableau: Tableau,
    _ set: [LiveSuccessor<StateType>], _ rows: inout [Int8], _ actionResults: [UInt8],
    _ source: LiveSource<StateType>
  ) throws -> [Int]? {
    let index = source.index
    let atomCount = compiler.stateAtoms.size
    var consistency = [UInt8](repeating: 0, count: tableau.nodes.count * set.count)
    evaluation.setSource(source)
    do {
      defer { evaluation.setSource(nil) }
      for node in tableau.nodes.indices {
        for position in set.indices {
          if try holdsNode(behavior, node, set[position].state, &rows, position * atomCount) {
            consistency[node * set.count + position] = 1
          }
        }
      }
    }
    if !hasState(behavior, index) { behavior.stateCount += 1 }
    setPoolValue(behavior.isDone, index, 1)
    // TLC expands the nodes recorded before the loop, not the ones the loop records.
    for node in getStateNodes(behavior, index) {
      setStateResults(behavior, node)
      var successors: [Int] = []
      var actions: [Int] = []
      var seenSuccessors: Set<Int>?
      var selfPosition = -1
      for (position, successor) in set.enumerated() {
        try fingerprintSuccessor(source, successor.state)
        let isDone =
          behavior.isDone.data.indices.contains(successor.index)
          && behavior.isDone.data[successor.index] == 1
        for next in tableau.nodes[behavior.nodeTableaux.data[node]].successors {
          if consistency[next * set.count + position] == 0 { continue }
          let existing = getNodeId(behavior, successor.index, next)
          if let existing, seenSuccessors?.contains(existing) ?? successors.contains(existing) {
            continue
          }
          let target = existing ?? recordNode(behavior, successor.index, next)
          if target == node && selfPosition == -1 { selfPosition = successors.count }
          successors.append(target)
          actions.append(position)
          if seenSuccessors != nil {
            seenSuccessors!.insert(target)
          } else if successors.count == 16 {
            seenSuccessors = Set(successors)
          }
          try writeSuccessor(
            behavior, source, behavior.nodeTableaux.data[node], successor, next, actionResults,
            position * behavior.checks.actions.count, false, false)
          if existing == nil && isDone {
            try expandLate(
              behavior, tableau,
              LiveSource(
                index: successor.index, state: successor.state,
                level: getSuccessorLevel(source, successor.state)),
              target, &rows, position * atomCount)
          }
        }
      }
      writeNode(behavior, node, successors, actionResults, actions, selfPosition)
    }
    guard let errorNode = behavior.errorNode else { return nil }
    return try getStatePath(behavior, errorNode)
  }

  func addPlainState(
    _ behavior: LivenessCheckerBehaviorGraph<StateType>, _ set: [LiveSuccessor<StateType>],
    _ actionResults: [UInt8], _ index: Int
  ) {
    while behavior.nodeStates.length <= index {
      pushNode(behavior, behavior.nodeStates.length, -1)
    }
    setStateResults(behavior, index)
    var successors: [Int] = []
    var actions: [Int] = []
    var selfPosition = -1
    if plainSeenStamp == Int32.max {
      for slot in plainSeenStamps.indices { plainSeenStamps[slot] = 0 }
      plainSeenStamp = 1
    } else {
      plainSeenStamp += 1
    }
    let stamp = plainSeenStamp
    for (position, successor) in set.enumerated() {
      let target = successor.index
      if target >= 0 {
        if target >= plainSeenStamps.count {
          var size = max(1024, plainSeenStamps.count * 2)
          while size <= target { size *= 2 }
          var grown = [Int32](repeating: 0, count: size)
          grown.replaceSubrange(0..<plainSeenStamps.count, with: plainSeenStamps)
          plainSeenStamps = grown
        }
        if isWritten(behavior, target) && plainSeenStamps[target] == stamp { continue }
        plainSeenStamps[target] = stamp
      }
      if target == index && selfPosition == -1 { selfPosition = successors.count }
      successors.append(target)
      actions.append(position)
    }
    if !isWritten(behavior, index) { behavior.stateCount += 1 }
    writeNode(behavior, index, successors, actionResults, actions, selfPosition)
  }

  func getPath(_ behavior: LivenessCheckerBehaviorGraph<StateType>, _ target: Int) throws -> [Int] {
    if behavior.initial.contains(target) { return [target] }
    var parents: [Int: Int] = [:]
    var queue: [Int] = []
    for node in behavior.initial {
      if !isWritten(behavior, node) { continue }
      queue.append(node)
      parents[node] = -1
    }
    var position = 0
    while position < queue.count {
      let current = queue[position]
      for next in getNodeSuccessors(behavior, current) {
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
        if !isWritten(behavior, next) || parents[next] != nil { continue }
        parents[next] = current
        queue.append(next)
      }
      position += 1
    }
    throw TlaEvaluationError("Couldn't re-create liveness trace (path) starting at: \(target)")
  }

  func getStatePath(_ behavior: LivenessCheckerBehaviorGraph<StateType>, _ target: Int) throws
    -> [Int]
  {
    removeRepeats(try getPath(behavior, target).reversed().map { behavior.nodeStates.data[$0] })
  }
}
