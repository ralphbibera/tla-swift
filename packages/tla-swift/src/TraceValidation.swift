struct TlaTraceError: Error {
  let message: String
  init(_ message: String) { self.message = message }
}

private struct ObservedTraceNode {
  let state: State
  let step: TraceStep
  let parent: Int?
}

struct ReadStep {
  let state: ObservedState
  let action: String?
}

private func readStep(_ step: ObservedState, _ index: Int, _ variables: [String]) throws -> ReadStep
{
  let keys = variables.map { Array($0.utf16) }
  let stateKey = Array("state".utf16)
  let actionKey = Array("action".utf16)
  let wrapped =
    step.entries.contains { !keys.contains($0.key) }
    && step.entries.allSatisfy { $0.key == stateKey || $0.key == actionKey }
  var state = step
  var action: String?
  if wrapped {
    switch step.get(stateKey) {
    case .object(let fields): state = fields
    case nil, .null: state = ObservedState()
    default:
      throw TlaTraceError("The state of step \(index) of the trace isn't an object of variables")
    }
    if let taken = step.get(actionKey) {
      guard case .string(let units) = taken else {
        throw TlaTraceError("The action of step \(index) of the trace isn't a string")
      }
      action = String(decoding: units, as: UTF16.self)
    }
  }
  for (key, value) in state.entries {
    guard keys.contains(key) else {
      throw TlaTraceError(
        "Step \(index) of the trace holds \(toJsonText(String(decoding:key,as:UTF16.self))), which isn't a variable of the spec. Its variables are \(variables.joined(separator:", ")). A step is an object of variables, or { state, action }."
      )
    }
    try checkObserved(value)
  }
  return ReadStep(state: state, action: action)
}

enum TraceVerdict {
  case allowed(Int)
  case mismatch(String, Int, ReadStep, [TraceStep])
  case invariant(Violation)
  case assumption(Violation)
}

struct TraceValidation {
  let verdict: TraceVerdict
  let generated: Int
  let distinct: Int
}

func validateTrace(_ options: CheckOptions, _ trace: [ObservedState]) throws -> TraceValidation {
  guard !trace.isEmpty else {
    throw TlaTraceError("The trace holds no steps, so it says nothing about the spec")
  }
  let prepared = try prepareSearch(options, getCheckerConfigStrings(options.seed ?? 0))
  let environment = prepared.environment
  let search = prepared.search
  let spec = search.spec
  let noInitial = TlaTraceError(
    "The spec has no initial states, so it has no behavior to compare")
  guard let initial = spec.`init` else { throw noInitial }
  let order = try search.getTlcOrder()
  let actions = try prepared.getDescription().actions
  let variables = order.map { environment.variables[$0] }
  let steps = try trace.enumerated().map {
    try readStep($0.element, $0.offset, variables)
  }
  var generated = 0
  var distinct = 0
  func result(_ verdict: TraceVerdict) -> TraceValidation {
    TraceValidation(verdict: verdict, generated: generated, distinct: distinct)
  }
  if let assumption = try findAssumptionViolation(prepared.specification.assumptions, environment) {
    return result(.assumption(assumption))
  }
  for (index, step) in steps.enumerated() {
    guard let name = step.action else { continue }
    if index == 0 {
      throw TlaTraceError(
        "Step 0 of the trace names the action \(toJsonText(name)), but no action reaches an initial state"
      )
    }
    let known = try actions.contains { action in
      if action.name == name { return true }
      return try getActionSignature(action) == name
    }
    if !known && !environment.definitions.has(getRootKey(name, environment)) {
      let names = actions.compactMap(getStepName)
      let distinct = names.indices.filter { names.firstIndex(of: names[$0]) == $0 }.map {
        names[$0]
      }
      throw TlaTraceError(
        "Step \(index) of the trace names the action \(toJsonText(name)), which the spec doesn't have. Its actions are \(distinct.joined(separator: ", "))."
      )
    }
  }
  var nodes: [ObservedTraceNode] = []
  var frontier: [Int] = []
  func getSteps(_ last: Int?) -> [TraceStep] {
    var path: [TraceStep] = []
    var current = last
    while let index = current {
      path.append(nodes[index].step)
      current = nodes[index].parent
    }
    return path.reversed()
  }
  for (index, step) in steps.enumerated() {
    let sources = frontier
    frontier = []
    var nodesByHash: [Int32: [State]] = [:]
    var closest: (misses: Int, text: String)?
    var violated: String?
    var parent: Int?
    func visitState(_ state: State, _ action: SpecAction?, _ name: String?) throws -> Bool {
      let taken: String?
      if let action, name == nil || name == action.name {
        taken = getStepName(action) == nil ? nil : try getActionSignature(action)
      } else {
        taken = name
      }
      if let wanted = step.action, wanted != name && wanted != action?.name && wanted != taken {
        return false
      }
      let record = try search.toRecord(state)
      var misses: [String] = []
      for (key, observed) in step.state.entries {
        guard let slot = record.names.firstIndex(where: { $0.units == key }) else {
          throw TlaTraceError("Missing trace variable")
        }
        let value = record.values[slot]
        if try !matchesValue(observed, value) {
          misses.append("\(record.names[slot].text) = \(try formatValue(value))")
        }
      }
      if !misses.isEmpty {
        if misses.count < (closest?.misses ?? Int.max) {
          let description =
            index == 0
            ? "an initial state has"
            : action == nil ? "a step that changes nothing keeps" : "\(taken ?? "a step") reaches"
          closest = (misses.count, description + " " + misses.joined(separator: ", "))
        }
        return false
      }
      let hash = try getModelStateHash(state, order)
      if hash == -1 { try fingerprintModelState(state, order) }
      if try nodesByHash[hash]?.contains(where: { try isSameState($0, state) }) == true {
        return false
      }
      nodesByHash[hash, default: []].append(state)
      let label =
        try action.map { try getActionLabel($0, ActionLabel(version: options.version)) }
        ?? (parent == nil ? nil : "Stuttering")
      frontier.append(nodes.count)
      nodes.append(
        ObservedTraceNode(
          state: state, step: TraceStep(action: name, label: label, state: record), parent: parent))
      distinct += 1
      violated = try search.findViolatedInvariant(state)?.name
      return violated != nil
    }
    if index == 0 {
      try forEachInitialState(
        initial, environment,
        { state in
          generated += 1
          return try visitState(state, nil, nil)
        }, spec.scope, spec.initPredicates)
      if generated == 0 { throw noInitial }
    }
    for sourceIndex in sources {
      parent = sourceIndex
      let source = nodes[sourceIndex].state
      for action in actions {
        _ = try forEachSuccessor(
          action.expression, source, environment,
          { successor in
            generated += 1
            return try visitState(successor.state, action, successor.action)
          }, action.scope)
        if violated != nil { break }
      }
      if violated != nil { break }
      if step.action == nil, try visitState(source, nil, nil) { break }
    }
    if let violated {
      return result(.invariant(Violation(name: violated, trace: getSteps(frontier.last))))
    }
    if frontier.isEmpty {
      let headline: String
      if index == 0 {
        headline = "Step 0 of the trace isn't an initial state of the spec"
      } else if let action = step.action {
        headline =
          "The action \(action) doesn't lead from step \(index-1) of the trace to step \(index)"
      } else {
        headline = "No step of the spec leads from step \(index-1) of the trace to step \(index)"
      }
      let detail =
        closest.map { "The closest that the spec comes: \($0.text)" }
        ?? "\(step.action ?? "A step") can't happen after step \(index-1)"
      return result(.mismatch("\(headline). \(detail).", index, step, getSteps(sources.first)))
    }
  }
  return result(.allowed(steps.count))
}
