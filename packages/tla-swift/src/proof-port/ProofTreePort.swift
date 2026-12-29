/// tla-ts src/typescript/proof-tree.ts
import Foundation

// Minimal placeholders for ts.Symbol and ts.FunctionDeclaration | ArrowFunction | FunctionExpression.
final class ProofTreeSymbol: Hashable {
  let name: String

  init(_ name: String = "") {
    self.name = name
  }

  static func == (left: ProofTreeSymbol, right: ProofTreeSymbol) -> Bool {
    left === right
  }

  func hash(into hasher: inout Hasher) {
    hasher.combine(ObjectIdentifier(self))
  }
}

final class ProofTreeFunctionNode {}

final class ProofTreeClosure {
  let node: ProofTreeFunctionNode
  let values: OrderedMap<ProofTreeSymbol, ProofPortValue>
  let functions: OrderedMap<ProofTreeSymbol, ProofTreeClosure>

  init(
    node: ProofTreeFunctionNode,
    values: OrderedMap<ProofTreeSymbol, ProofPortValue>,
    functions: OrderedMap<ProofTreeSymbol, ProofTreeClosure>
  ) {
    self.node = node
    self.values = values
    self.functions = functions
  }
}

struct ProofTreeEnvironment {
  var values: OrderedMap<ProofTreeSymbol, ProofPortValue>
  var functions: OrderedMap<ProofTreeSymbol, ProofTreeClosure>
  var carried: OrderedMap<ProofTreeSymbol, ProofLoopCarried>
  var returned: ProofPortValue?
  var returnedClosure: ProofTreeClosure?
}

enum ProofTreeExit {
  case returnExit
  case breakExit(label: String?)
  case continueExit(label: String?)
}

struct ProofTreeLeaf {
  let environment: ProofTreeEnvironment
  let exit: ProofTreeExit?
}

indirect enum ProofTree {
  case leaf(ProofTreeLeaf)
  case branch(condition: ProofPortValue, whenTrue: ProofTree, whenFalse: ProofTree)
}

let proofTreeAnyShape = "*"

func proofTreeIsUnder(_ shape: String, _ written: String) -> Bool {
  let base = shape.hasSuffix("*") ? String(shape.dropLast()) : shape
  if base.isEmpty || base == written { return true }
  guard written.hasPrefix(base) else { return false }
  let suffixUnits = Array(written.utf16.dropFirst(base.utf16.count))
  guard let first = suffixUnits.first else { return false }
  return first == 46 || first == 91
}

func proofTreeExtendShape(_ shape: String?, _ suffix: String) -> String? {
  guard let shape else { return nil }
  return shape.hasSuffix("*") ? shape : "\(shape)\(suffix)"
}

func proofTreeGetHeldShape(_ shapes: [String?]) -> String? {
  let held = OrderedSet<String>()
  for shape in shapes {
    if let shape { held.add(shape) }
  }
  if held.size == 0 { return nil }
  if held.size > 1 { return proofTreeAnyShape }
  let only = held.items[0]
  return only.hasSuffix("*") ? only : "\(only)*"
}

func proofTreeLeaf(_ environment: ProofTreeEnvironment, _ exit: ProofTreeExit?) -> ProofTree {
  .leaf(ProofTreeLeaf(environment: environment, exit: exit))
}

func proofTreeHasExit(_ tree: ProofTree) -> Bool {
  switch tree {
  case .leaf(let inner):
    return inner.exit != nil
  case .branch(_, let whenTrue, let whenFalse):
    return proofTreeHasExit(whenTrue) || proofTreeHasExit(whenFalse)
  }
}

func proofTreeGetLeaves(_ tree: ProofTree) -> [ProofTreeLeaf] {
  switch tree {
  case .leaf(let inner):
    return [inner]
  case .branch(_, let whenTrue, let whenFalse):
    return proofTreeGetLeaves(whenTrue) + proofTreeGetLeaves(whenFalse)
  }
}

func proofTreeMapLeaves(
  _ tree: ProofTree, _ map: (ProofTreeLeaf) throws -> ProofTree
) throws -> ProofTree {
  switch tree {
  case .leaf(let inner):
    return try map(inner)
  case .branch(let condition, let whenTrue, let whenFalse):
    return .branch(
      condition: condition,
      whenTrue: try proofTreeMapLeaves(whenTrue, map),
      whenFalse: try proofTreeMapLeaves(whenFalse, map))
  }
}

func proofTreeGetCondition(
  _ tree: ProofTree, _ isPicked: (ProofTreeLeaf) throws -> Bool
) throws -> ProofPortValue {
  switch tree {
  case .leaf(let inner):
    return try isPicked(inner) ? proofPortTrue : proofPortFalse
  case .branch(let condition, let whenTrue, let whenFalse):
    return proofPortGetChoice(
      condition,
      try proofTreeGetCondition(whenTrue, isPicked),
      try proofTreeGetCondition(whenFalse, isPicked))
  }
}

func proofTreePrune(
  _ tree: ProofTree, _ isKept: (ProofTreeLeaf) throws -> Bool
) throws -> ProofTree? {
  switch tree {
  case .leaf(let inner):
    return try isKept(inner) ? tree : nil
  case .branch(let condition, let whenTrue, let whenFalse):
    let keptTrue = try proofTreePrune(whenTrue, isKept)
    let keptFalse = try proofTreePrune(whenFalse, isKept)
    guard let keptTrue else { return keptFalse }
    guard let keptFalse else { return keptTrue }
    return .branch(condition: condition, whenTrue: keptTrue, whenFalse: keptFalse)
  }
}

func proofTreeIsOwnLabel(_ label: String?, _ labels: [String]) -> Bool {
  guard let label else { return true }
  return labels.contains(label)
}

func proofTreeCopyEnvironment(_ environment: ProofTreeEnvironment) -> ProofTreeEnvironment {
  ProofTreeEnvironment(
    values: environment.values.copy(),
    functions: environment.functions.copy(),
    carried: environment.carried.copy(),
    returned: environment.returned,
    returnedClosure: environment.returnedClosure)
}

func proofTreeWithValue(
  _ environment: ProofTreeEnvironment, _ symbol: ProofTreeSymbol, _ value: ProofPortValue
) -> ProofTreeEnvironment {
  let values = environment.values.copy()
  values.set(symbol, value)
  return ProofTreeEnvironment(
    values: values,
    functions: environment.functions,
    carried: environment.carried,
    returned: environment.returned,
    returnedClosure: environment.returnedClosure)
}

func proofTreeWithFunction(
  _ environment: ProofTreeEnvironment, _ symbol: ProofTreeSymbol, _ closure: ProofTreeClosure
) -> ProofTreeEnvironment {
  let functions = environment.functions.copy()
  functions.set(symbol, closure)
  return ProofTreeEnvironment(
    values: environment.values,
    functions: functions,
    carried: environment.carried,
    returned: environment.returned,
    returnedClosure: environment.returnedClosure)
}

private func mergeValues(
  _ condition: ProofPortValue, _ whenTrue: ProofPortValue?, _ whenFalse: ProofPortValue?
) -> ProofPortValue? {
  guard let whenTrue, let whenFalse else { return nil }
  if whenTrue.text == whenFalse.text { return whenTrue }
  let alias: String?
  if whenTrue.alias == nil {
    alias = whenFalse.alias
  } else if whenFalse.alias == nil || whenTrue.alias == whenFalse.alias {
    alias = whenTrue.alias
  } else {
    alias = proofTreeAnyShape
  }
  let combined = proofPortGetConditional(condition, whenTrue, whenFalse)
  return ProofPortValue(
    text: combined.text,
    precedence: combined.precedence,
    operatorToken: combined.operatorToken,
    isSimple: combined.isSimple,
    conditional: combined.conditional,
    alias: alias,
    stale: whenTrue.stale ?? whenFalse.stale,
    constant: combined.constant,
    isFresh: whenTrue.isFresh && whenFalse.isFresh,
    negated: combined.negated)
}

private func mergeEnvironments(
  _ condition: ProofPortValue,
  _ whenTrue: ProofTreeEnvironment,
  _ whenFalse: ProofTreeEnvironment
) throws -> ProofTreeEnvironment {
  let carried = OrderedMap<ProofTreeSymbol, ProofLoopCarried>()
  let symbols = OrderedSet<ProofTreeSymbol>()
  for (symbol, _) in whenTrue.carried.entries { symbols.add(symbol) }
  for (symbol, _) in whenFalse.carried.entries { symbols.add(symbol) }
  for symbol in symbols.items {
    let left = whenTrue.carried.get(symbol)
    let right = whenFalse.carried.get(symbol)
    guard let base = left ?? right else { continue }
    let delta =
      left === right
      ? base.delta : try proofLoopGetMerged(base, condition, left?.delta, right?.delta)
    carried.set(
      symbol,
      ProofLoopCarried(name: base.name, initial: base.initial, delta: delta, node: base.node))
  }
  let values = OrderedMap<ProofTreeSymbol, ProofPortValue>()
  for (symbol, value) in whenTrue.values.entries {
    if carried.has(symbol) { continue }
    if let merged = mergeValues(condition, value, whenFalse.values.get(symbol)) {
      values.set(symbol, merged)
    }
  }
  let functions = OrderedMap<ProofTreeSymbol, ProofTreeClosure>()
  for (symbol, closure) in whenTrue.functions.entries {
    if whenFalse.functions.get(symbol) === closure {
      functions.set(symbol, closure)
    }
  }
  let returnedClosure =
    whenTrue.returnedClosure === whenFalse.returnedClosure ? whenTrue.returnedClosure : nil
  return ProofTreeEnvironment(
    values: values,
    functions: functions,
    carried: carried,
    returned: mergeValues(condition, whenTrue.returned, whenFalse.returned),
    returnedClosure: returnedClosure)
}

func proofTreeMerge(_ tree: ProofTree) throws -> ProofTreeEnvironment {
  switch tree {
  case .leaf(let inner):
    return inner.environment
  case .branch(let condition, let whenTrue, let whenFalse):
    return try mergeEnvironments(condition, proofTreeMerge(whenTrue), proofTreeMerge(whenFalse))
  }
}

func proofTreeMergePicked(
  _ tree: ProofTree, _ isPicked: (ProofTreeLeaf) throws -> Bool
) throws -> ProofTreeEnvironment? {
  switch tree {
  case .leaf(let inner):
    return try isPicked(inner) ? inner.environment : nil
  case .branch(let condition, let whenTrue, let whenFalse):
    let mergedTrue = try proofTreeMergePicked(whenTrue, isPicked)
    let mergedFalse = try proofTreeMergePicked(whenFalse, isPicked)
    guard let mergedTrue else { return mergedFalse }
    guard let mergedFalse else { return mergedTrue }
    return try mergeEnvironments(condition, mergedTrue, mergedFalse)
  }
}

func proofTreeRunThen(
  _ tree: ProofTree, _ rest: (ProofTreeEnvironment) throws -> ProofTree
) throws -> ProofTree {
  if proofTreeHasExit(tree) {
    return try proofTreeMapLeaves(tree) { inner in
      inner.exit == nil ? try rest(inner.environment) : .leaf(inner)
    }
  }
  return try rest(proofTreeMerge(tree))
}

func proofTreeRunAfter(
  _ tree: ProofTree, _ rest: (ProofTreeEnvironment) throws -> ProofTree
) throws -> ProofTree {
  let isNormal: (ProofTreeLeaf) -> Bool = { $0.exit == nil }
  let normal = try proofTreeMergePicked(tree, isNormal)
  let early = try proofTreePrune(tree) { !isNormal($0) }
  guard let normal else {
    guard let early else {
      throw TlaInvariantError("Tree has neither normal nor early exits")
    }
    return early
  }
  guard let early else { return try rest(normal) }
  let condition = try proofTreeGetCondition(tree, isNormal)
  let stopping = try proofTreeGetCondition(tree) { !isNormal($0) }
  if stopping.text.utf16.count < condition.text.utf16.count {
    return .branch(condition: stopping, whenTrue: early, whenFalse: try rest(normal))
  }
  return .branch(condition: condition, whenTrue: try rest(normal), whenFalse: early)
}

func proofTreeFormat(
  _ tree: ProofTree,
  _ column: Int?,
  _ formatLeaf: (ProofTreeEnvironment, Int?) throws -> [String]
) throws -> String {
  switch tree {
  case .leaf(let inner):
    let lines = try formatLeaf(inner.environment, column)
    if lines.count == 1 { return lines[0] }
    return lines.map { "/\\ \($0)" }.joined(separator: "\n\(proofPortPad(column ?? 0))")
  case .branch(let condition, let whenTrueTree, let whenFalseTree):
    let inner = column.map { $0 + 7 }
    let whenTrue = try proofTreeFormat(whenTrueTree, inner, formatLeaf)
    let whenFalse = try proofTreeFormat(whenFalseTree, inner, formatLeaf)
    let single = "IF \(condition.text) THEN \(whenTrue) ELSE \(whenFalse)"
    if let column, single.contains("\n") || column + single.utf16.count > proofPortLineWidth {
      return
        "IF \(condition.text)\n\(proofPortPad(column + 2))THEN \(whenTrue)\n\(proofPortPad(column + 2))ELSE \(whenFalse)"
    }
    return single
  }
}
