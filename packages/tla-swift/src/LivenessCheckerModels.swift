/// tla-ts src/liveness-checker.ts

private struct FairnessModel {
  let position: Int
  let eventuallyAlways: [Int]
  let allowed: [Int32]
  let actions: [Int32]
  let states: [Int32]
}

private struct FairnessRegion {
  let nodes: [Int]
  let models: [FairnessModel]
}

private final class FirstModelSearch<StateType> {
  let behavior: LivenessCheckerBehaviorGraph<StateType>
  let solution: Solution
  let nodeCount: Int
  let promiseCount: Int
  let actionWords: Int
  let stateWords: Int
  let edgeStarts: [Int]
  let edgeCounts: [Int]
  let edgeActions: [Int32]
  let targets: [Int]
  var components: [Int]
  var links: [Int]
  var lowLinks: [Int]
  var nextEdges: [Int]
  var path: [Int]
  var members: [Int]
  var taken: [Int32]
  var held: [Int32]
  var pending: [FairnessRegion] = []
  var lastRegion = 0
  var firstModel: Int

  init(_ behavior: LivenessCheckerBehaviorGraph<StateType>) {
    self.behavior = behavior
    solution = behavior.solution
    nodeCount = behavior.nodeStates.length
    promiseCount = solution.promises.count
    actionWords = getActionWords(solution)
    stateWords = behavior.stateResults.count
    edgeStarts = behavior.edgeStarts.data
    edgeCounts = behavior.edgeCounts.data
    edgeActions = behavior.edgeActions.data
    targets = behavior.edgeTargets.data
    components = [Int](repeating: 0, count: nodeCount)
    links = [Int](repeating: unvisited, count: nodeCount)
    lowLinks = [Int](repeating: 0, count: nodeCount)
    nextEdges = [Int](repeating: 0, count: nodeCount)
    path = [Int](repeating: 0, count: nodeCount)
    members = [Int](repeating: 0, count: nodeCount)
    taken = [Int32](repeating: 0, count: actionWords)
    held = [Int32](repeating: 0, count: stateWords)
    firstModel = solution.models.count
  }

  func isFulfilled(_ start: Int, _ end: Int, _ promise: Int) -> Bool {
    for position in start..<end {
      let tableauNode = behavior.nodeTableaux.data[members[position]]
      if behavior.fulfillments[tableauNode * promiseCount + promise] == 1 { return true }
    }
    return false
  }

  func popComponent(_ root: Int, _ end: Int) -> Int {
    var start = end
    repeat {
      start -= 1
      components[members[start]] = noNode - 1 - root
    } while members[start] != root
    return start
  }

  func checkComponent(_ start: Int, _ end: Int, _ allowed: [Int32], _ models: [FairnessModel]) {
    let component = components[members[start]]
    if end - start == 1 {
      let edge = behavior.selfEdges.data[members[start]]
      if edge == noNode || !hasActions(edgeActions, edge * actionWords, allowed) { return }
    }
    for promise in 0..<promiseCount {
      if !isFulfilled(start, end, promise) { return }
    }
    for word in taken.indices { taken[word] = 0 }
    for word in held.indices { held[word] = 0 }
    for position in start..<end {
      let node = members[position]
      for word in 0..<stateWords {
        held[word] |= behavior.nodeResults.data[node * stateWords + word]
      }
      let lastEdge = edgeStarts[node] + edgeCounts[node]
      for edge in edgeStarts[node]..<lastEdge {
        let target = targets[edge]
        if !components.indices.contains(target) || components[target] != component
          || !hasActions(edgeActions, edge * actionWords, allowed)
        {
          continue
        }
        for word in 0..<actionWords {
          taken[word] |= edgeActions[edge * actionWords + word]
        }
      }
    }
    var remaining: [FairnessModel] = []
    for model in models {
      if model.position < firstModel && hasActions(taken, 0, model.actions)
        && hasActions(held, 0, model.states)
      {
        remaining.append(model)
      }
    }
    if remaining.isEmpty { return }
    let nodes = Array(members[start..<end])
    func findUnmet(_ model: FairnessModel) -> Int? {
      model.eventuallyAlways.first { check in
        ((UInt32(bitPattern: allowed[check >> 5]) >> (check & 31)) & 1) == 0
      }
    }
    while let last = remaining.last {
      guard let unmet = findUnmet(last) else {
        firstModel = last.position
        break
      }
      pending.append(
        FairnessRegion(
          nodes: nodes, models: remaining.filter { $0.eventuallyAlways.contains(unmet) }))
      remaining = remaining.filter { !$0.eventuallyAlways.contains(unmet) }
    }
    guard let first = remaining.first else { return }
    guard let unmet = findUnmet(first) else {
      firstModel = first.position
      return
    }
    pending.append(
      FairnessRegion(
        nodes: nodes, models: remaining.filter { !$0.eventuallyAlways.contains(unmet) }))
    pending.append(
      FairnessRegion(
        nodes: nodes, models: remaining.filter { $0.eventuallyAlways.contains(unmet) }))
  }

  func searchFrom(_ start: Int, _ region: Int, _ allowed: [Int32], _ models: [FairnessModel]) {
    var nextLink = 0
    var memberCount = 0
    var depth = 0
    path[0] = start
    while depth >= 0 {
      let node = path[depth]
      if links[node] == unvisited {
        links[node] = nextLink
        lowLinks[node] = nextLink
        nextLink += 1
        nextEdges[node] = edgeStarts[node]
        members[memberCount] = node
        memberCount += 1
      }
      if nextEdges[node] < edgeStarts[node] + edgeCounts[node] {
        let edge = nextEdges[node]
        nextEdges[node] += 1
        let next = targets[edge]
        if !components.indices.contains(next) || components[next] != region
          || !hasActions(edgeActions, edge * actionWords, allowed)
        {
          continue
        }
        if links[next] == unvisited {
          depth += 1
          path[depth] = next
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
      if depth >= 0 { lowLinks[path[depth]] = min(lowLinks[path[depth]], lowLinks[node]) }
    }
  }

  func searchRegion(_ nodes: [Int], _ region: Int, _ allowed: [Int32], _ models: [FairnessModel]) {
    for node in nodes {
      guard let first = models.first, first.position < firstModel else { return }
      if components.indices.contains(node), components[node] == region {
        searchFrom(node, region, allowed, models)
      }
    }
  }

  func findFirstModel() -> ErrorModel? {
    let models = solution.models.enumerated().map { position, model in
      FairnessModel(
        position: position, eventuallyAlways: model.eventuallyAlways,
        allowed: createMask(actionWords, model.eventuallyAlways),
        actions: createMask(actionWords, model.eventuallyAlways + model.infinitelyOftenActions),
        states: createMask(stateWords, model.infinitelyOftenStates))
    }
    for node in 0..<nodeCount {
      components[node] = isWritten(behavior, node) ? 0 : noNode
    }
    searchRegion(behavior.initial, 0, [Int32](repeating: 0, count: actionWords), models)
    while let item = pending.popLast() {
      let candidates = item.models.filter { $0.position < firstModel }
      guard let first = candidates.first else { continue }
      lastRegion += 1
      let region = lastRegion
      for node in item.nodes {
        components[node] = region
        links[node] = unvisited
      }
      let allowed = first.allowed.enumerated().map { word, bits in
        candidates.reduce(bits) { common, model in common & model.allowed[word] }
      }
      searchRegion(item.nodes, region, allowed, candidates)
    }
    return firstModel < solution.models.count ? solution.models[firstModel] : nil
  }
}

func findFirstModel<StateType>(_ behavior: LivenessCheckerBehaviorGraph<StateType>) -> ErrorModel? {
  FirstModelSearch(behavior).findFirstModel()
}
