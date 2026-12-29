/// tla-ts src/typescript/spec/linearize.ts
import Foundation

struct ServiceVariables {
  let heap: String
  let calls: String
}

struct CallGraph {
  let stateGraph: StateGraph
  let getResult: (CheckResult) throws -> CheckResult
}

private struct LinearizeRunningCall {
  let id: String
  let call: String
}

private struct LinearizeReturned {
  let id: String
  let call: String
  let result: String
}

private final class LinearizeCallNode: Hashable {
  let state: GraphState
  let heap: Int
  let isIdle: Bool
  let running: [LinearizeRunningCall]
  let returned: [LinearizeReturned]
  var steps: [LinearizeCallStep] = []

  init(
    state: GraphState,
    heap: Int,
    isIdle: Bool,
    running: [LinearizeRunningCall],
    returned: [LinearizeReturned]
  ) {
    self.state = state
    self.heap = heap
    self.isIdle = isIdle
    self.running = running
    self.returned = returned
  }

  static func == (left: LinearizeCallNode, right: LinearizeCallNode) -> Bool {
    left === right
  }

  func hash(into hasher: inout Hasher) {
    hasher.combine(ObjectIdentifier(self))
  }
}

private struct LinearizeCallStep {
  let node: LinearizeCallNode
  let action: GraphAction?
}

private struct LinearizeOutcome {
  let heap: Int
  let result: String
}

private struct LinearizeShadow {
  let heap: Int
  let pending: [String]
  let linearized: [String]
}

private final class Linearization {
  let node: LinearizeCallNode
  let shadows: [LinearizeShadow]?
  let previous: Linearization?
  let action: GraphAction?

  init(
    node: LinearizeCallNode,
    shadows: [LinearizeShadow]?,
    previous: Linearization?,
    action: GraphAction?
  ) {
    self.node = node
    self.shadows = shadows
    self.previous = previous
    self.action = action
  }
}

private func compareUtf16(_ left: String, _ right: String) -> Int {
  let leftUnits = Array(left.utf16)
  let rightUnits = Array(right.utf16)
  let limit = min(leftUnits.count, rightUnits.count)
  for index in 0..<limit {
    if leftUnits[index] != rightUnits[index] {
      return leftUnits[index] < rightUnits[index] ? -1 : 1
    }
  }
  return leftUnits.count < rightUnits.count ? -1 : (leftUnits.count > rightUnits.count ? 1 : 0)
}

private func jsonEscapeString(_ text: String) -> String {
  var result = "\""
  for unit in text.utf16 {
    switch unit {
    case 34: result += "\\\""
    case 92: result += "\\\\"
    case 8: result += "\\b"
    case 12: result += "\\f"
    case 10: result += "\\n"
    case 13: result += "\\r"
    case 9: result += "\\t"
    case 0..<32:
      let hex = String(unit, radix: 16)
      result += "\\u\(String(repeating: "0", count: max(0, 4 - hex.count)))\(hex)"
    default:
      if let scalar = Unicode.Scalar(unit) {
        result.unicodeScalars.append(scalar)
      } else {
        let hex = String(unit, radix: 16)
        result += "\\u\(hex)"
      }
    }
  }
  result += "\""
  return result
}

private func jsonStringArray(_ items: [String]) -> String {
  "[\(items.map(jsonEscapeString).joined(separator: ","))]"
}

private func getShadowKey(_ shadow: LinearizeShadow) -> String {
  "[\(shadow.heap),\(jsonStringArray(shadow.pending)),\(jsonStringArray(shadow.linearized))]"
}

private func getLinearizationKey(_ linearization: Linearization) throws -> String {
  let fp = Int64(bitPattern: try linearization.node.state.getFingerprint())
  guard let shadows = linearization.shadows else { return "\(fp) idle" }
  let sorted = try ArraySort.sort(shadows.map(getShadowKey), compareUtf16)
  return "\(fp) \(sorted.joined(separator: "\n"))"
}

private func getFieldOf(_ value: Value, _ field: TlaString, _ name: String) throws -> Value {
  guard case .object(let object) = value else {
    throw TlaTypeScriptPortError("a record without \(name)")
  }
  if object.kind == .function {
    let function = object.asFunction
    if function.shape > 0 {
      let slots = getFieldSlots(field)
      if function.shape < slots.count && slots[function.shape] >= 0 {
        return function.range[slots[function.shape]]
      }
      throw TlaTypeScriptPortError("a record without \(name)")
    }
    let domain = function.domain
    let key = Value.string(field)
    for index in 0..<domain.length where domain[index] === key {
      return function.range[index]
    }
    throw TlaTypeScriptPortError("a record without \(name)")
  }
  if object.kind == .lazyFunction {
    let lazy = object.asLazyFunction
    if let enumerated = lazy.enumerated {
      return try getFieldOf(.object(enumerated), field, name)
    }
    if !lazy.isApplicationObserved, try isElementOf(.string(field), lazy.domain) {
      return try applyFunction(value, .string(field))
    }
  }
  throw TlaTypeScriptPortError("a record without \(name)")
}

private func getList(_ value: Value) throws -> [Value] {
  guard case .object(let object) = value else {
    throw TlaTypeScriptPortError("a list that isn't a tuple")
  }
  let isList: Bool
  if object.kind == .function {
    isList = true
  } else if object.kind == .lazyFunction {
    let lazy = object.asLazyFunction
    isList = !lazy.isApplicationObserved && lazy.domain.kind == .interval
  } else {
    isList = false
  }
  guard isList, let elements = try getSequenceElements(value) else {
    throw TlaTypeScriptPortError("a list that isn't a tuple")
  }
  return Array(elements)
}

private func getNumber(_ value: Value) throws -> Int {
  guard case .number(let number) = value else {
    throw TlaTypeScriptPortError("a number that isn't an integer")
  }
  return number
}

private func getString(_ value: Value) throws -> String {
  guard case .string(let string) = value else {
    throw TlaTypeScriptPortError("a string that isn't one")
  }
  return string.text
}

private func getStateValue(_ record: StateRecord, _ name: TlaString) throws -> Value {
  for index in 0..<record.names.count where record.names[index] === name {
    return record.values[index]
  }
  throw TlaTypeScriptPortError("Missing state variable \(name.text)")
}

private func getRunningCall(
  _ value: Value, _ fieldCall: TlaString, _ fieldSlot: TlaString
) throws -> LinearizeRunningCall {
  let call = try getString(try getFieldOf(value, fieldCall, "call"))
  let slot = try getNumber(try getFieldOf(value, fieldSlot, "slot"))
  return LinearizeRunningCall(id: "\(slot) \(call)", call: call)
}

private func getCallOf(_ id: String) -> String {
  guard let space = id.firstIndex(of: " ") else { return id }
  return String(id[id.index(after: space)...])
}

private func getStarted(
  _ node: LinearizeCallNode, _ next: LinearizeCallNode
) -> [LinearizeRunningCall] {
  var combined = next.running
  combined.append(contentsOf: next.returned.map { LinearizeRunningCall(id: $0.id, call: $0.call) })
  return combined.filter { call in !node.running.contains { $0.id == call.id } }
}

private func getHistoryLines(_ path: [Linearization]) -> [String] {
  guard let last = path.last else { return [] }
  var start = -1
  if path.count >= 2 {
    for index in stride(from: path.count - 2, through: 0, by: -1) {
      if path[index].node.isIdle {
        start = index
        break
      }
    }
  }
  var results: [String] = []
  if start + 1 < path.count {
    for linearization in path[(start + 1)...] {
      for returned in linearization.node.returned {
        results.append("\(returned.call) \(returned.result)")
      }
    }
  }
  if last.node.isIdle {
    return [
      "No order of the calls after state \(start + 1), run one at a time, gives these results and ends in state \(path.count):"
    ] + results
  }
  return [
    "No order of the calls after state \(start + 1), run one at a time, gives these results:"
  ] + results + last.node.running.map { "\($0.call) is still running" }
}

func createCallGraph(_ variables: ServiceVariables) throws -> CallGraph {
  let heapName = TlaString.get(variables.heap)
  let callsName = TlaString.get(variables.calls)
  let fieldIsIdle = TlaString.get("isIdle")
  let fieldRunning = TlaString.get("running")
  let fieldReturned = TlaString.get("returned")
  let fieldCall = TlaString.get("call")
  let fieldSlot = TlaString.get("slot")
  let fieldResult = TlaString.get("result")
  let nodes = OrderedMap<UInt64, LinearizeCallNode>()
  var initialNodes: [LinearizeCallNode] = []
  var heaps: [Value] = []
  let heapIds = OrderedMap<Int32, [Int]>()

  func getHeapId(_ heap: Value) throws -> Int {
    let hash = try getValueHash(heap)
    var ids = heapIds.get(hash) ?? []
    for id in ids where try valuesEqual(heaps[id], heap) {
      return id
    }
    let nextId = heaps.count
    ids.append(nextId)
    heapIds.set(hash, ids)
    heaps.append(heap)
    return nextId
  }

  func getNode(_ state: GraphState) throws -> LinearizeCallNode {
    let fingerprint = try state.getFingerprint()
    if let known = nodes.get(fingerprint) { return known }
    let record = try state.getRecord()
    let calls = try getStateValue(record, callsName)
    let isIdle: Bool
    if case .boolean(let flag) = try getFieldOf(calls, fieldIsIdle, "isIdle") {
      isIdle = flag
    } else {
      isIdle = false
    }
    let running = try getList(try getFieldOf(calls, fieldRunning, "running")).map {
      try getRunningCall($0, fieldCall, fieldSlot)
    }
    let returned = try getList(try getFieldOf(calls, fieldReturned, "returned")).map { item in
      let info = try getRunningCall(item, fieldCall, fieldSlot)
      let result = try getString(try getFieldOf(item, fieldResult, "result"))
      return LinearizeReturned(id: info.id, call: info.call, result: result)
    }
    let node = LinearizeCallNode(
      state: state,
      heap: try getHeapId(try getStateValue(record, heapName)),
      isIdle: isIdle,
      running: running,
      returned: returned)
    nodes.set(fingerprint, node)
    return node
  }

  let stateGraph = StateGraph(
    addInitialState: { state in
      initialNodes.append(try getNode(state))
    },
    addStep: { state, successor, action in
      try getNode(state).steps.append(
        LinearizeCallStep(node: try getNode(successor), action: action))
    })

  func getAloneOutcomes(_ start: LinearizeCallNode, _ call: String) throws -> [LinearizeOutcome] {
    let heapsByResult = OrderedMap<String, OrderedSet<Int>>()
    let seen = OrderedMap<LinearizeCallNode, OrderedSet<String?>>()
    let predecessors = OrderedMap<LinearizeCallNode, [LinearizeCallNode]>()
    var frontier: [(node: LinearizeCallNode, result: String?)] = [
      (node: start, result: start.returned.first?.result)
    ]
    while !frontier.isEmpty {
      var next: [(node: LinearizeCallNode, result: String?)] = []
      for reached in frontier {
        let results = seen.get(reached.node) ?? OrderedSet<String?>()
        if results.has(reached.result) { continue }
        results.add(reached.result)
        seen.set(reached.node, results)
        if reached.node.isIdle {
          if let result = reached.result {
            let ends = heapsByResult.get(result) ?? OrderedSet<Int>()
            ends.add(reached.node.heap)
            heapsByResult.set(result, ends)
          }
          continue
        }
        for step in reached.node.steps {
          if !getStarted(reached.node, step.node).isEmpty { continue }
          var reaching = predecessors.get(step.node) ?? []
          reaching.append(reached.node)
          predecessors.set(step.node, reaching)
          next.append((node: step.node, result: reached.result ?? step.node.returned.first?.result))
        }
      }
      frontier = next
    }
    let finishing = OrderedSet<LinearizeCallNode>()
    for (node, _) in seen.entries where node.isIdle {
      finishing.add(node)
    }
    var waiting = finishing.items
    while let node = waiting.popLast() {
      for predecessor in predecessors.get(node) ?? [] {
        if finishing.has(predecessor) { continue }
        finishing.add(predecessor)
        waiting.append(predecessor)
      }
    }
    if finishing.size < seen.size {
      throw TlaTypeScriptPortError(
        "tla-ts can't compare \(call) with a run of it alone: run alone, it leaves work running that never finishes"
      )
    }
    var outcomes: [LinearizeOutcome] = []
    for (result, ends) in heapsByResult.entries {
      for heap in ends.items {
        outcomes.append(LinearizeOutcome(heap: heap, result: result))
      }
    }
    return outcomes
  }

  func getSequentialOutcomes() throws -> OrderedMap<Int, OrderedMap<String, [LinearizeOutcome]>> {
    let sequential = OrderedMap<Int, OrderedMap<String, [LinearizeOutcome]>>()
    for (_, node) in nodes.entries {
      if !node.isIdle || sequential.has(node.heap) { continue }
      let calls = OrderedMap<String, [LinearizeOutcome]>()
      for step in node.steps {
        for started in getStarted(node, step.node) {
          var existing = calls.get(started.call) ?? []
          existing.append(contentsOf: try getAloneOutcomes(step.node, started.call))
          calls.set(started.call, existing)
        }
      }
      sequential.set(node.heap, calls)
    }
    return sequential
  }

  func findViolation() throws -> Linearization? {
    let sequential = try getSequentialOutcomes()
    func getLinearized(
      _ shadows: [LinearizeShadow], _ returned: LinearizeReturned
    ) throws -> [LinearizeShadow] {
      let entry = jsonStringArray([returned.id, returned.result])
      let found = OrderedMap<String, LinearizeShadow>()
      let seen = OrderedSet<String>(shadows.map(getShadowKey))
      var frontier = shadows
      while !frontier.isEmpty {
        var next: [LinearizeShadow] = []
        for shadow in frontier {
          if let position = shadow.linearized.firstIndex(of: entry) {
            var remaining = shadow.linearized
            remaining.remove(at: position)
            let kept = LinearizeShadow(
              heap: shadow.heap, pending: shadow.pending, linearized: remaining)
            found.set(getShadowKey(kept), kept)
            continue
          }
          for call in shadow.pending {
            let outcomes = sequential.get(shadow.heap)?.get(getCallOf(call)) ?? []
            for outcome in outcomes {
              var pending = shadow.pending
              if let removeIndex = pending.firstIndex(of: call) {
                pending.remove(at: removeIndex)
              }
              let linearized = try ArraySort.sort(
                shadow.linearized + [jsonStringArray([call, outcome.result])], compareUtf16)
              let moved = LinearizeShadow(
                heap: outcome.heap, pending: pending, linearized: linearized)
              let key = getShadowKey(moved)
              if seen.has(key) { continue }
              seen.add(key)
              next.append(moved)
            }
          }
        }
        frontier = next
      }
      return found.entries.map(\.value)
    }

    func getShadows(
      _ from: Linearization, _ step: LinearizeCallStep
    ) throws -> [LinearizeShadow]? {
      let started = getStarted(from.node, step.node)
      let baseShadows =
        from.shadows ?? [LinearizeShadow(heap: from.node.heap, pending: [], linearized: [])]
      var shadows: [LinearizeShadow] = []
      for shadow in baseShadows {
        let pending = try ArraySort.sort(shadow.pending + started.map(\.id), compareUtf16)
        shadows.append(
          LinearizeShadow(heap: shadow.heap, pending: pending, linearized: shadow.linearized))
      }
      for returned in step.node.returned {
        shadows = try getLinearized(shadows, returned)
      }
      if !step.node.isIdle { return shadows }
      return shadows.contains { $0.heap == step.node.heap } ? nil : []
    }

    let seen = OrderedSet<String>()
    var frontier: [Linearization] = []
    for node in initialNodes {
      if !node.isIdle {
        throw TlaTypeScriptPortError(
          "tla-ts can't check a service's calls while its modules wait on requests they make as they load"
        )
      }
      let linearization = Linearization(node: node, shadows: nil, previous: nil, action: nil)
      seen.add(try getLinearizationKey(linearization))
      frontier.append(linearization)
    }
    while !frontier.isEmpty {
      var next: [Linearization] = []
      for from in frontier {
        for step in from.node.steps {
          let reached = Linearization(
            node: step.node,
            shadows: try getShadows(from, step),
            previous: from,
            action: step.action)
          if let reachedShadows = reached.shadows, reachedShadows.isEmpty { return reached }
          let key = try getLinearizationKey(reached)
          if seen.has(key) { continue }
          seen.add(key)
          next.append(reached)
        }
      }
      frontier = next
    }
    return nil
  }

  return CallGraph(
    stateGraph: stateGraph,
    getResult: { result in
      if result.status != .success { return result }
      guard let violation = try findViolation() else { return result }
      var path: [Linearization] = []
      var cursor: Linearization? = violation
      while let current = cursor {
        path.append(current)
        cursor = current.previous
      }
      path.reverse()
      let trace = try path.map { linearization in
        TraceStep(
          action: linearization.action?.name,
          label: linearization.action?.label,
          state: try linearization.node.state.getAlias() ?? linearization.node.state.getRecord())
      }
      var updated = result
      updated.status = .invariantViolation
      updated.outDegrees = nil
      updated.fingerprintDistance = nil
      updated.violation = Violation(
        name: "Linearizable",
        trace: trace,
        traceOutput: getHistoryLines(path).map { .text($0) },
        loopStart: nil)
      return updated
    })
}
