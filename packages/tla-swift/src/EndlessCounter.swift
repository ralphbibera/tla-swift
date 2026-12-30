/// tla-ts src/endless-counter.ts

let countedSuccessors = 10_000
let countedStates = 500_000
private let mostUnknownStates = 8
private let heapPageSize = 256

struct StateCounter {
  let variable: Int
  let path: [Value]
  let step: Int
}

private final class PathNode {
  let key: Value
  let parent: PathNode?

  init(key: Value, parent: PathNode?) {
    self.key = key
    self.parent = parent
  }
}

private final class EndlessCounterUnprovedError: Error {}
private let unprovedError = EndlessCounterUnprovedError()

private func asFunction(_ value: Value?) -> FunctionValue? {
  guard case .object(let object) = value, object.kind == .function else { return nil }
  return object.asFunction
}

private func getField(_ value: Value?, _ name: String) throws -> Value? {
  guard let function = asFunction(value), function.domain.length > 0, function.domain[0].isString
  else { return nil }
  let position = try findKeyIndexLikeTlc(function, .string(TlaString.get(name))) {
    try describeMissingArgument(.object($0), $1)
  }
  if position == -1 || position >= function.range.length { return nil }
  return function.range[position]
}

private func getInteger(_ value: Value) throws -> Int? {
  guard let type = try getField(value, "type"), type === .string(TlaString.get("number")) else {
    return nil
  }
  guard case .number(let integer)? = try getField(try getField(value, "value"), "i") else {
    return nil
  }
  return integer
}

private func getOffset(_ value: Value) throws -> Int? {
  guard let host = try getField(value, "host"), host === .string(TlaString.get("count")) else {
    return nil
  }
  guard case .number(let offset)? = try getField(value, "by") else { return nil }
  return offset
}

private func createCount(_ offset: Int) throws -> Value {
  .object(
    try createRecord([
      (TlaString.get("type"), .string(TlaString.get("number"))),
      (TlaString.get("host"), .string(TlaString.get("count"))),
      (TlaString.get("by"), .number(offset)),
    ]))
}

private func toPath(_ node: PathNode?) -> [Value] {
  var path: [Value] = []
  var current = node
  while let node = current {
    path.append(node.key)
    current = node.parent
  }
  return path.reversed()
}

func findCounter(
  _ before: ValueArray, _ after: ValueArray
) throws -> StateCounter? {
  var changed: [Int] = []
  for index in 0..<before.length {
    if try index >= after.length || !isSameValue(before[index], after[index]) {
      changed.append(index)
    }
  }
  if changed.count != 1 { return nil }
  let variable = changed[0]
  guard variable < after.length else { return nil }
  var left = before[variable]
  var right = after[variable]
  var path: [Value] = []
  while true {
    if let start = try getInteger(left), let end = try getInteger(right) {
      return StateCounter(variable: variable, path: path, step: end &- start)
    }
    guard let leftFn = asFunction(left), let rightFn = asFunction(right) else { return nil }
    let domain = leftFn.domain
    if domain.length != rightFn.domain.length { return nil }
    var position = -1
    for index in 0..<domain.length {
      if !(try isSameValue(domain[index], rightFn.domain[index])) { return nil }
      if try isSameValue(leftFn.range[index], rightFn.range[index]) { continue }
      if position != -1 { return nil }
      position = index
    }
    if position == -1 { return nil }
    path.append(domain[position])
    left = leftFn.range[position]
    right = rightFn.range[position]
  }
}

private func forEachPart(_ value: Value, _ visit: (Value, Value?) throws -> Void) throws {
  guard case .object(let object) = value, object.kind != .modelValue, !(object is TextUnits) else {
    return
  }
  if object.kind == .lazyFunction, let enumerated = object.asLazyFunction.enumerated {
    try forEachPart(.object(enumerated)) { part, _ in try visit(part, nil) }
    return
  }
  if object.kind == .set {
    let elements = object.asSet.elements
    for index in 0..<elements.length { try visit(elements[index], nil) }
    return
  }
  if object.kind != .function { throw unprovedError }
  let function = object.asFunction
  let range = function.range
  for index in 0..<range.length {
    let key = function.domain[index]
    if key.isObject { try visit(key, nil) }
    try visit(range[index], key)
  }
}

private func findCounts(_ root: Value) throws -> [[Value]] {
  let holders = OrderedMap<ObjectIdentifier, Bool>()
  var pending: [Value] = [root]
  while let value = pending.last {
    guard case .object(let object) = value else {
      pending.removeLast()
      continue
    }
    let id = ObjectIdentifier(object)
    if holders.get(id) == true {
      pending.removeLast()
      continue
    }
    if try getOffset(value) != nil {
      holders.set(id, true)
      continue
    }
    let isEntered = holders.has(id)
    var isHolder = false
    try forEachPart(value) { part, _ in
      guard case .object(let partObject) = part else { return }
      let partId = ObjectIdentifier(partObject)
      if isEntered {
        isHolder = isHolder || holders.get(partId) == true
      } else if !holders.has(partId) {
        pending.append(part)
      }
    }
    if isEntered { pending.removeLast() }
    holders.set(id, isHolder)
  }
  var paths: [[Value]] = []
  var held: [(value: Value, node: PathNode?)] = [(root, nil)]
  while let entry = held.popLast() {
    guard case .object(let object) = entry.value, holders.get(ObjectIdentifier(object)) == true
    else { continue }
    let node = entry.node
    if try getOffset(entry.value) != nil {
      paths.append(toPath(node))
      continue
    }
    try forEachPart(entry.value) { part, key in
      guard case .object(let partObject) = part,
        holders.get(ObjectIdentifier(partObject)) == true
      else { return }
      guard let key else { throw unprovedError }
      held.append((part, PathNode(key: key, parent: node)))
    }
  }
  return paths
}

private func getAt(_ value: Value, _ path: [Value]) throws -> Value? {
  var found: Value? = value
  for key in path {
    guard let function = asFunction(found) else { return nil }
    let position = try findKeyIndexLikeTlc(function, key) {
      try describeMissingArgument(.object($0), $1)
    }
    if position == -1 || position >= function.range.length { return nil }
    found = function.range[position]
  }
  return found
}

private func replaceAt(
  _ state: ValueArray, _ variable: Int, _ path: [Value], _ replacement: Value
) throws -> ValueArray {
  let result = ValueArray()
  for index in 0..<state.length {
    if index == variable {
      result.push(try updateFunction(state[index], ValueArray(path), 0) { _ in replacement })
    } else {
      result.push(state[index])
    }
  }
  return result
}

private func getUnknownState(
  _ state: ValueArray, _ counter: StateCounter
) throws -> ValueArray {
  var copies: [(variable: Int, path: [Value])] = []
  for variable in 0..<state.length {
    for path in try findCounts(state[variable]) { copies.append((variable, path)) }
  }
  guard counter.variable >= 0, counter.variable < state.length,
    let counted = try getAt(state[counter.variable], counter.path)
  else { throw unprovedError }
  guard let counterOffset = try getOffset(counted) else {
    if try !copies.isEmpty || getInteger(counted) == nil { throw unprovedError }
    return try replaceAt(state, counter.variable, counter.path, try createCount(0))
  }
  if counterOffset == 0 { return state }
  var moved = state
  for copy in copies {
    let copyOffset = try getOffset(try getAt(state[copy.variable], copy.path) ?? .number(0)) ?? 0
    let distanceFromCounter = copyOffset &- counterOffset
    moved = try replaceAt(moved, copy.variable, copy.path, try createCount(distanceFromCounter))
  }
  return moved
}

private func isProgramFault(_ error: any Error) throws -> Bool {
  guard let error = error as? TlaAssertionError else { return false }
  return !(try error.message).contains(
    "The first argument of Assert evaluated to FALSE; the second argument was:\n\"tla-swift ")
}

struct CounterFault {
  let root: Int
  let steps: [Int]
}

enum CounterProof {
  case proved(fault: CounterFault?)
  case unproved
}

struct CounterSearch {
  var roots: [(state: ValueArray, level: Int)]
  var expand:
    (
      _ states: [ValueArray], _ levels: [Int], _ position: Int,
      _ isSeen: (Int32, Int32, Int32) -> Bool, _ onSuccessor: (Successor?) throws -> Void
    ) throws -> Int
  var isViolated: (ValueArray) throws -> Bool
  var isDeadlockChecked: Bool
}

private func addSeenState(_ seen: SeenFingerprints, _ state: ValueArray) throws -> Bool {
  for index in 0..<state.length {
    if try getFingerprintError(state[index]) != nil { throw unprovedError }
  }
  let fingerprint = FingerprintArray(2)
  try writeStateFingerprint(state, fingerprint)
  let size = seen.size
  addSeenFingerprint(seen, try getStateHash(state), fingerprint.items[0], fingerprint.items[1])
  return seen.size > size
}

func proveCounter(_ counter: StateCounter, _ search: CounterSearch) throws -> CounterProof {
  var states: [ValueArray] = []
  var levels: [Int] = []
  var origins: [(parent: Int, step: Int)] = []
  let known = createSeenFingerprints()
  let generated = createSeenFingerprints()
  func add(_ state: ValueArray, _ level: Int, _ parent: Int, _ step: Int) throws -> Bool {
    let unknown = try getUnknownState(state, counter)
    if !(try addSeenState(known, unknown)) { return false }
    if states.count == mostUnknownStates { throw unprovedError }
    states.append(unknown)
    levels.append(level)
    origins.append((parent, step))
    return try search.isViolated(unknown)
  }
  func isGenerated(_ hash: Int32, _ first: Int32, _ second: Int32) -> Bool {
    hasSeenFingerprint(generated.slots, hash, first, second)
  }
  func isFaulty(_ position: Int) throws -> Bool {
    var step = 0
    var isFaulted = false
    do {
      let count = try search.expand(states, levels, position, isGenerated) { successor in
        var isViolated = false
        if let successor, try addSeenState(generated, successor.state) {
          isViolated = try add(successor.state, levels[position] + 1, position, step)
        }
        isFaulted = isFaulted || isViolated
        step += 1
      }
      return isFaulted || (count == 0 && search.isDeadlockChecked)
    } catch {
      if try isProgramFault(error) { return true }
      throw error
    }
  }
  func createFault(_ position: Int) -> CounterFault {
    var steps: [Int] = []
    var origin = origins[position]
    while origin.parent != -1 {
      steps.append(origin.step)
      origin = origins[origin.parent]
    }
    return CounterFault(root: origin.step, steps: steps.reversed())
  }
  do {
    var fault: CounterFault?
    for root in 0..<search.roots.count {
      if try add(search.roots[root].state, search.roots[root].level, -1, root) {
        throw unprovedError
      }
    }
    var position = 0
    while position < states.count {
      if try isFaulty(position) && fault == nil { fault = createFault(position) }
      position += 1
    }
    return .proved(fault: fault)
  } catch {
    if error is EndlessCounterUnprovedError || error is TlaError || isVirtualMachineError(error) {
      return .unproved
    }
    throw error
  }
}

private func getKeyText(_ key: Value) throws -> String? {
  let units = try getField(key, "value") ?? key
  guard let function = asFunction(units), function.functionClass == .tuple else { return nil }
  let range = function.range
  var codeUnits: [UInt16] = []
  codeUnits.reserveCapacity(range.length)
  for index in 0..<range.length {
    guard case .number(let unit) = range[index] else { return nil }
    codeUnits.append(UInt16(truncatingIfNeeded: unit))
  }
  return String(decoding: codeUnits, as: UTF16.self)
}

private func findHolder(_ environments: Value, _ id: Int) throws -> String? {
  var visited = Set<ObjectIdentifier>()
  var pending: [(value: Value, name: String?)] = [(environments, nil)]
  while let entry = pending.popLast() {
    guard case .object(let object) = entry.value else { continue }
    let objectId = ObjectIdentifier(object)
    if visited.contains(objectId) { continue }
    visited.insert(objectId)
    if let type = try getField(entry.value, "type"), type === .string(TlaString.get("object")),
      case .number(let foundId)? = try getField(entry.value, "id"), foundId == id
    {
      return entry.name
    }
    let name = entry.name
    try forEachPart(entry.value) { part, key in
      if let key {
        pending.append((part, try getKeyText(key) ?? name))
      }
    }
  }
  return nil
}

func getCounterName(
  _ state: ValueArray, _ counter: StateCounter, variableNames: [String] = []
) throws -> String {
  if counter.path.isEmpty, counter.variable >= 0, counter.variable < variableNames.count {
    return variableNames[counter.variable]
  }
  var texts: [String] = []
  for key in counter.path {
    if let text = try getKeyText(key) { texts.append(text) }
  }
  let name = texts.last ?? "a number"
  guard counter.path.count > 3,
    counter.path[0] === .string(TlaString.get("objs")),
    counter.variable >= 0, counter.variable < state.length,
    let environments = try getField(state[counter.variable], "envs")
  else { return name }
  guard case .number(let page) = counter.path[2], case .number(let slot) = counter.path[3] else {
    return name
  }
  let holder = try findHolder(environments, (page &- 1) &* heapPageSize &+ slot)
  return holder.map { "\($0).\(name)" } ?? name
}
