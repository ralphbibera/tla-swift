/// tla-ts src/dependencies.ts

/// The fields of Environment that the facts are collected from.
protocol DefinitionNames {
  var definitions: OrderedMap<String, Definition> { get }
  var theorems: OrderedMap<String, SourceRange> { get }
  var substitutions: OrderedMap<String, String> { get }
  var constants: OrderedMap<String, Value> { get }
  var bodyValues: WeakMap<Expression, Value> { get }
  var boundSubstitutions: BoundSubstitutions { get }
  var variableIndex: OrderedMap<String, Int> { get }
  var originalNames: OrderedMap<String, String> { get }
  var builtins: OrderedMap<String, Builtin> { get }
  var variables: [String] { get }
  var replacedDefinitions: OrderedMap<String, Definition> { get }
}

extension Environment: DefinitionNames {}

private func isLetSubstitute(_ definition: Definition) -> Bool { definition.isLetSubstitute != nil }

private func getAnalyzedDefinition(_ environment: DefinitionNames, _ key: String) -> Definition? {
  environment.definitions.get(key)
    ?? (environment.builtins.get(key)?.isReplacedBodyAnalyzed == true
      ? environment.replacedDefinitions.get(key) : nil)
}

private func getFactExpressions(_ definition: Definition, _ environment: DefinitionNames)
  -> [Expression]
{
  environment.bodyValues.has(definition.body) ? [] : getDefinitionExpressions(definition)
}

struct DefinitionFacts {
  let ids: OrderedMap<ObjectIdentifier, Int>
  /// The definition of each id.
  let definitions: [Definition]
  let rows: [UInt32]
  let words: Int
  let hasTlcEval: Bool
  let hasEffectful: Bool
  let getShownExcept: (_ definition: Definition) -> Bool?
  let isFastDeferrableStartup: (_ id: Int) -> Bool
  /// 0 = non-constant (skip at startup), 1 = deferrable constant, 2 = needs full check
  let getFastStartupStatus: (_ id: Int) -> Int
  let getLetEffects: (_ definition: Definition) -> UInt32?
  let getReplayedDefinitions: () -> [Definition]
  let isVaryingBody: (_ body: Expression) -> Bool
  let isStreamedBody: (_ body: Expression) -> Bool
}

private struct VaryingParts {
  let hasBody: (_ body: Expression) -> Bool
  let hasEffectfulValue: Bool
  let getWalked: () -> WalkedBodies
}

private struct WalkedBodies {
  let parameterBodies: Set<ObjectIdentifier>
  let streamedBodies: Set<ObjectIdentifier>
}

private struct EffectRows {
  let ids: OrderedMap<ObjectIdentifier, Int>
  let effects: [UInt32]
  let rows: [UInt32]
  let words: Int
}

private let nonconstant: UInt32 = 1
private let impure: UInt32 = 2
private let repeatedEffect: UInt32 = 4
private let streamed: UInt32 = 8
private let readsImpure: UInt32 = 16
private let variableLevelFlags: UInt32 = 32
private let actionLevelFlags: UInt32 = variableLevelFlags | 64
private let temporalLevelFlags: UInt32 = actionLevelFlags | 128
private let random: UInt32 = 256
private let aboveConstantBound: UInt32 = 512
private let tlcEval: UInt32 = 1024
private let reevaluationShown: UInt32 = 2048
private let levelRead: UInt32 = 4096
private let traceRead: UInt32 = 8192
private let hasExcept: UInt32 = 16384
private let nonPrintEffect: UInt32 = 131072
private let shownExceptMask: UInt32 = hasExcept | repeatedEffect | random

private let parameterReach = 1
private let effectReach = 2
private let operatorName = 4
private let streamReach = 8

private func getOwnFlags(_ node: Expression) -> UInt32 {
  switch node.kind {
  case .prime, .unchanged, .boxAction, .angleAction:
    return actionLevelFlags | readsImpure
  case .enabled, .enabledVariable:
    return variableLevelFlags | readsImpure
  case .always, .eventually, .weakFairness, .strongFairness:
    return temporalLevelFlags | readsImpure
  case .unboundedQuantifier:
    return node.isTemporal == true ? temporalLevelFlags : 0
  case .apply:
    return node.operatorName == "\\cdot"
      ? actionLevelFlags
      : node.operatorName == "~>" || node.operatorName == "-+->" ? temporalLevelFlags : 0
  default:
    return 0
  }
}

private let impureBuiltins: Set<String> = [
  "Print",
  "PrintT",
  "Assert",
  "JavaTime",
  "RandomElement",
  "TLCGet",
  "TLCSet",
  "JsonSerialize",
  "ndJsonSerialize",
  "JsonDeserialize",
  "ndJsonDeserialize",
  "Serialize",
  "Deserialize",
  "IOSerialize",
  "IODeserialize",
  "CBORSerialize",
  "CBORDeserialize",
  "CSVWrite",
  "CSVWriteRecord",
  "CSVRead",
  "CSVRecords",
]

private let streamedBuiltins: Set<String> = ["UNION", "\\cup"]

private let randomBuiltins: Set<String> = [
  "RandomSubset", "RandomSetOfSubsets", "RandomSubsetSet",
]

private final class LetColumns {
  var numbers: [ObjectIdentifier: Int] = [:]
  var parents: [Int] = []
  var effects: [UInt32] = []
}

private final class Substitute {
  let body: Expression
  let substitutes: [String: Substitute]?

  init(body: Expression, substitutes: [String: Substitute]?) {
    self.body = body
    self.substitutes = substitutes
  }
}

private struct CollectedFacts {
  var row: [UInt32]
  var callees: [Definition] = []
  var edgeFlags: [UInt8] = []
  var owners: [Int] = []
  /// The names of the references to replaced definitions.
  var replacedReferences: [String] = []
}

private func isLevelReadOf(_ builtinName: String, _ node: Expression) -> Bool {
  builtinName == "TLCGet" && node.kind == .apply && node.args.count == 1
    && node.args[0].kind == .string && node.args[0].stringValue == "level"
}

private func isSpecialLet(_ node: Expression, _ environment: DefinitionNames) -> Bool {
  node.kind == .letIn
    && (environment.boundSubstitutions.lets.has(node)
      || node.definitions.contains { isLetSubstitute($0) || $0.standardDefinition != nil })
}

private func collectLocalFacts(
  _ expressions: [Expression],
  _ environment: DefinitionNames,
  _ words: Int,
  _ lets: LetColumns? = nil
) -> CollectedFacts {
  var facts = CollectedFacts(row: [UInt32](repeating: 0, count: words))
  var owner = -1
  func addEffects(_ effects: UInt32) {
    facts.row[0] |= effects
    if owner != -1, let lets { lets.effects[owner] |= effects }
  }
  var contexts: [ObjectIdentifier: Int] = [:]
  let substitutions = environment.substitutions
  let constants = environment.constants
  let variableIndexes = environment.variableIndex
  let originalNames = environment.originalNames
  let theorems = environment.theorems
  let replacedDefinitions = environment.replacedDefinitions
  let builtins = environment.builtins
  let definitions = environment.definitions
  let boundLets = environment.boundSubstitutions.lets
  let hasVariables = variableIndexes.size > 0
  let hasSubstitutedFrames = hasVariables && !substitutionFrames.isEmpty
  func visit(
    _ node: Expression,
    _ isLevelCounted: Bool,
    _ isOperatorArgument: Bool,
    _ substitutes: [String: Substitute]?
  ) {
    let kind = node.kind
    switch kind {
    case .number, .string, .decimal, .exceptAt, .record, .recordSet, .tuple, .setEnumeration,
      .and, .or, .ifThenElse, .fieldAccess, .functionApplication, .caseOf:
      if hasSubstitutedFrames && hasSubstitutedName(node, variableIndexes) {
        if !isOperatorArgument { facts.row[0] |= aboveConstantBound }
        if isLevelCounted { facts.row[0] |= variableLevelFlags }
      }
      forEachChild(node) { visit($0, isLevelCounted, isOperatorArgument, substitutes) }
      return
    default:
      break
    }
    if kind == .except { facts.row[0] |= hasExcept }
    if kind == .selection {
      let selected = ObjectIdentifier(node.expression!)
      let seen = contexts[selected] ?? 0
      let context = isLevelCounted ? (isOperatorArgument ? 1 : 2) : isOperatorArgument ? 4 : 8
      if (seen & context) != 0 { return }
      contexts[selected] = seen | context
    }
    // TLC's getLevelBound takes an operator argument for a constant.
    let nonconstantFlags = isOperatorArgument ? nonconstant : nonconstant | aboveConstantBound
    let ownFlags = getOwnFlags(node)
    if ownFlags != 0 { facts.row[0] |= nonconstantFlags | (ownFlags & readsImpure) }
    if isLevelCounted { facts.row[0] |= ownFlags & temporalLevelFlags }
    let isInnerLevelCounted = isLevelCounted && ownFlags == 0
    let name = getReferencedName(node)
    let isLocal = name != nil && isLocallyResolved(node)
    // TLC's getLevelBoundAppl returns 1 for a name that a root variable shares.
    if hasVariables
      && ((isLocal && variableIndexes.has(originalNames.get(name!) ?? name!))
        || ((hasSubstitutedFrames || (isLocal && kind == .identifier))
          && hasSubstitutedName(node, variableIndexes)))
    {
      if !isOperatorArgument { facts.row[0] |= aboveConstantBound }
      if isInnerLevelCounted { facts.row[0] |= variableLevelFlags }
    }
    if let name, !isLocal {
      let target = substitutions.get(name) ?? name
      // Deviation from TLC: getLevelBoundAppl reads the body of a SANY built-in that an INSTANCE substitutes for an operator constant, so processConstantDefns throws a NullPointerException on a definition that applies it.
      let builtin = builtins.get(target)
      var definition = definitions.get(target)
      if definition == nil && builtin?.isReplacedBodyAnalyzed == true {
        definition = replacedDefinitions.get(target)
      }
      let isOverridden = constants.has(name)
      let variableIndex = variableIndexes.get(name)
      if variableIndex != nil || builtin?.isStateLevel == true
        || (hasVariables && definition != nil && variableIndexes.has(definition!.name))
      {
        // TLC's getLevelBound takes an operator argument for a constant.
        facts.row[0] |=
          kind == .identifier && builtin != nil && builtin!.arity > 0
          ? nonconstant : nonconstantFlags
      }
      if let variableIndex {
        if isInnerLevelCounted { facts.row[0] |= variableLevelFlags }
        if !isOverridden {
          facts.row[1 + (variableIndex >> 5)] |= 1 << UInt32(variableIndex & 31)
        }
      }
      if let definition {
        facts.callees.append(definition)
        var flags = isOverridden ? overriddenEdge : 0
        if isInnerLevelCounted { flags |= levelEdge }
        // TLC's getLevelBound reads neither an operator argument's body nor a theorem's.
        let isUnread =
          isOperatorArgument || kind == .operatorReference
          || (kind == .identifier && definition.kind == .operatorDef
            && definition.params.count > 0)
          || theorems.has(target)
        if !isUnread { flags |= boundEdge }
        if target != name { flags |= substituteEdge }
        facts.edgeFlags.append(flags)
        facts.owners.append(owner)
      } else {
        if replacedDefinitions.has(target) { facts.replacedReferences.append(name) }
        let builtinName = builtin?.name ?? target
        let isImpure = builtin?.isStateLevel == true || impureBuiltins.contains(builtinName)
        if isImpure {
          let isPrint = builtinName == "Print" || builtinName == "PrintT"
          var effects = impure
          if builtinName == "Assert" {
          } else if isLevelReadOf(builtinName, node) {
            effects |= levelRead
          } else if isPrint {
            effects |= repeatedEffect
          } else {
            effects |= repeatedEffect | nonPrintEffect
          }
          if builtinName == "Trace" { effects |= traceRead }
          addEffects(effects)
        }
        if streamedBuiltins.contains(builtinName) { addEffects(streamed) }
        let isRandom = builtin != nil && randomBuiltins.contains(builtin!.name)
        if isRandom { addEffects(random) }
        if builtinName == "TLCEval" { addEffects(tlcEval) }
        if !isOverridden && (isImpure || isRandom) { facts.row[0] |= readsImpure }
        if isInnerLevelCounted && !isOverridden && variableIndex == nil,
          let builtin, builtin.isStateLevel, !builtin.isLevelConstant
        {
          facts.row[0] |= builtin.isActionLevel ? actionLevelFlags : variableLevelFlags
        }
      }
    }
    if isLocal, let substitute = substitutes?[name!] {
      visit(substitute.body, isInnerLevelCounted, isOperatorArgument, substitute.substitutes)
    }
    if kind == .identifier || kind == .operatorReference { return }
    // TLC's SubstInNode binds an instance's substitute lazily, so its level counts only where the instanced definition reads it.
    if isSpecialLet(node, environment) {
      let isBound = boundLets.has(node)
      var innerSubstitutes = substitutes ?? [:]
      for definition in node.definitions where isBound || isLetSubstitute(definition) {
        innerSubstitutes[definition.name] = Substitute(
          body: definition.body, substitutes: substitutes)
      }
      for definition in node.definitions {
        if isBound || isLetSubstitute(definition) { continue }
        // TLC's getLevelBound reads a standard operator's TLA+ definition, not the builtin a LET instance's alias forwards to.
        if let standardDefinition = definition.standardDefinition {
          visit(definition.body, isInnerLevelCounted, true, innerSubstitutes)
          for expression in getDefinitionExpressions(standardDefinition) {
            visit(expression, false, isOperatorArgument, nil)
          }
          continue
        }
        for child in getDefinitionExpressions(definition) {
          visit(child, isInnerLevelCounted, isOperatorArgument, innerSubstitutes)
        }
      }
      visit(node.body!, isInnerLevelCounted, isOperatorArgument, innerSubstitutes)
      return
    }
    guard kind == .letIn, let lets else {
      forEachChild(node) {
        visit($0, isInnerLevelCounted, isOperatorArgument || kind == .lambda, substitutes)
      }
      return
    }
    let outer = owner
    for definition in node.definitions {
      owner = lets.parents.count
      lets.parents.append(outer)
      lets.effects.append(0)
      lets.numbers[ObjectIdentifier(definition)] = owner
      forEachDefinitionExpression(definition) {
        visit($0, isInnerLevelCounted, isOperatorArgument, substitutes)
      }
      owner = outer
    }
    visit(node.body!, isInnerLevelCounted, isOperatorArgument, substitutes)
  }
  for expression in expressions { visit(expression, true, false, nil) }
  return facts
}

private let deserializers: Set<String> = ["JsonDeserialize", "ndJsonDeserialize"]

func isWideString(_ text: String) -> Bool { text.utf16.contains { $0 > 0xff } }

func isDeserializer(_ name: String) -> Bool { deserializers.contains(name) }

private func isWideExpression(
  _ root: Expression, _ checked: WeakSet<Expression>, _ resolveName: ((String) -> String)?
) -> Bool {
  var pending = [root]
  while let expression = pending.popLast() {
    if expression.kind == .string {
      if isWideString(expression.stringValue!) { return true }
    } else if expression.kind == .identifier {
      if let resolveName, isDeserializer(resolveName(expression.name!)) { return true }
    } else if expression.kind == .selection {
      let selected = expression.expression!
      if !checked.has(selected) {
        checked.add(selected)
        pending.append(selected)
      }
    } else {
      if expression.kind == .apply
        && isDeserializer(
          resolveName.map { $0(expression.operatorName!) } ?? expression.operatorName!)
      {
        return true
      }
      pending.append(contentsOf: getChildren(expression).reversed())
    }
  }
  return false
}

func isWideDefinition(
  _ definition: Definition, _ checked: WeakSet<Expression>,
  _ resolveName: ((String) -> String)? = nil
) -> Bool {
  isWideExpression(definition.body, checked, resolveName)
    || (definition.kind == .function
      && definition.bounds.contains { isWideExpression($0.set, checked, resolveName) })
}

private let overriddenEdge: UInt8 = 1
private let levelEdge: UInt8 = 2
private let boundEdge: UInt8 = 4
private let substituteEdge: UInt8 = 8

private struct EdgeLists {
  let starts: [Int]
  let targets: [Int]
}

private struct SccOrder {
  let component: [Int]
  let nodes: [Int]
  let componentStarts: [Int]
  let componentCount: Int
}

private func computeSccOrder(_ edges: EdgeLists) -> SccOrder {
  let count = edges.starts.count - 1
  let starts = edges.starts
  let targets = edges.targets
  var index = [Int](repeating: -1, count: count)
  var lowLink = [Int](repeating: 0, count: count)
  var component = [Int](repeating: -1, count: count)
  var stack: [Int] = []
  var frameNodes: [Int] = []
  var framePositions: [Int] = []
  var nodes: [Int] = []
  var componentStarts = [Int](repeating: 0, count: count + 1)
  var nextIndex = 0
  var componentCount = 0
  for root in 0..<count {
    if index[root] != -1 { continue }
    frameNodes.append(root)
    framePositions.append(starts[root])
    index[root] = nextIndex
    lowLink[root] = nextIndex
    nextIndex += 1
    stack.append(root)
    while let node = frameNodes.last {
      let edge = framePositions[framePositions.count - 1]
      if edge < starts[node + 1] {
        framePositions[framePositions.count - 1] = edge + 1
        let callee = targets[edge]
        if callee < 0 { continue }
        if index[callee] == -1 {
          frameNodes.append(callee)
          framePositions.append(starts[callee])
          index[callee] = nextIndex
          lowLink[callee] = nextIndex
          nextIndex += 1
          stack.append(callee)
        } else if component[callee] == -1 {
          let calleeIndex = index[callee]
          if calleeIndex < lowLink[node] { lowLink[node] = calleeIndex }
        }
        continue
      }
      frameNodes.removeLast()
      framePositions.removeLast()
      if let caller = frameNodes.last {
        if lowLink[node] < lowLink[caller] { lowLink[caller] = lowLink[node] }
      }
      if lowLink[node] != index[node] { continue }
      componentStarts[componentCount] = nodes.count
      while true {
        let member = stack.removeLast()
        component[member] = componentCount
        nodes.append(member)
        if member == node { break }
      }
      componentCount += 1
    }
  }
  componentStarts[componentCount] = nodes.count
  return SccOrder(
    component: component, nodes: nodes, componentStarts: componentStarts,
    componentCount: componentCount)
}

private func closeMultiWord(
  _ local: [UInt32], _ words: Int, _ edges: EdgeLists, _ scc: SccOrder, _ mask: UInt32
) -> [UInt32] {
  var closed = local
  func add(_ target: Int, _ source: Int) {
    closed[target] |= closed[source] & mask
    var word = 1
    while word < words {
      closed[target + word] |= closed[source + word]
      word += 1
    }
  }
  for comp in 0..<scc.componentCount {
    let start = scc.componentStarts[comp]
    let end = scc.componentStarts[comp + 1]
    let first = scc.nodes[start]
    for position in start..<end {
      let member = scc.nodes[position]
      if member != first { add(first * words, member * words) }
      for edge in edges.starts[member]..<edges.starts[member + 1] {
        let callee = edges.targets[edge]
        if callee < 0 || scc.component[callee] == comp { continue }
        add(first * words, callee * words)
      }
    }
    for position in (start + 1)..<max(end, start + 1) {
      add(scc.nodes[position] * words, first * words)
    }
  }
  return closed
}

private let purityMask: UInt32 =
  impure | repeatedEffect | streamed | random | tlcEval | levelRead | traceRead | nonPrintEffect
private let effectMask: UInt32 = repeatedEffect | random
// TLC streams a fresh \cup or UNION as it streams the startup value.
private let shownMask: UInt32 = impure | repeatedEffect | random | tlcEval

private let readMask: UInt32 = nonconstant | readsImpure
private let startupMask: UInt32 = nonconstant | aboveConstantBound

private func isEvaluatedOnce(_ definition: Definition, _ flags: UInt32) -> Bool {
  definition.kind == .operatorDef && definition.params.count == 0 && (flags & startupMask) == 0
}

private struct ReverseEdges {
  let starts: [Int]
  let callers: [Int]
  let flags: [UInt8]
}

private func getReverseEdges(_ edgeStarts: [Int], _ callees: [Int], _ edgeFlags: [UInt8])
  -> ReverseEdges
{
  let count = edgeStarts.count - 1
  var starts = [Int](repeating: 0, count: count + 1)
  for target in callees where target >= 0 { starts[target + 1] += 1 }
  for id in 0..<count { starts[id + 1] += starts[id] }
  var positions = starts
  var callers = [Int](repeating: 0, count: starts[count])
  var flags = [UInt8](repeating: 0, count: starts[count])
  for caller in 0..<count {
    for edge in edgeStarts[caller]..<edgeStarts[caller + 1] {
      let target = callees[edge]
      if target < 0 { continue }
      callers[positions[target]] = caller
      flags[positions[target]] = edgeFlags[edge]
      positions[target] += 1
    }
  }
  return ReverseEdges(starts: starts, callers: callers, flags: flags)
}

private func closeSingleWordReverse(
  _ source: [UInt32],
  _ stride: Int,
  _ mask: UInt32,
  _ reverse: ReverseEdges,
  _ isIncluded: (_ callee: Int, _ flags: UInt8) -> Bool
) -> [UInt32] {
  let count = reverse.starts.count - 1
  var closed = [UInt32](repeating: 0, count: count)
  var isQueued = [Bool](repeating: false, count: count)
  var queue: [Int] = []
  for id in 0..<count {
    let bits = source[id * stride] & mask
    if bits != 0 {
      closed[id] = bits
      isQueued[id] = true
      queue.append(id)
    }
  }
  var head = 0
  while head < queue.count {
    let callee = queue[head]
    head += 1
    isQueued[callee] = false
    let bits = closed[callee]
    for edge in reverse.starts[callee]..<reverse.starts[callee + 1] {
      if !isIncluded(callee, reverse.flags[edge]) { continue }
      let caller = reverse.callers[edge]
      let next = closed[caller] | bits
      if next != closed[caller] {
        closed[caller] = next
        if !isQueued[caller] {
          isQueued[caller] = true
          queue.append(caller)
        }
      }
    }
  }
  return closed
}

func createDefinitionFacts(_ environment: DefinitionNames, _ assumptions: [Expression])
  -> DefinitionFacts
{
  let ids = OrderedMap<ObjectIdentifier, Int>()
  var definitions: [Definition] = []
  func add(_ definition: Definition) {
    if ids.has(ObjectIdentifier(definition)) { return }
    ids.set(ObjectIdentifier(definition), definitions.count)
    definitions.append(definition)
  }
  for (_, definition) in environment.definitions.entries { add(definition) }
  for (name, replaced) in environment.replacedDefinitions.entries
  where environment.builtins.get(name)?.isReplacedBodyAnalyzed == true { add(replaced) }
  let definitionCount = definitions.count
  let words = 1 + ((environment.variables.count + 31) >> 5)
  var local = [UInt32](repeating: 0, count: definitionCount * words)
  var localImpurity = [UInt32](repeating: 0, count: definitionCount)
  let lets = LetColumns()
  var extraReplaced: [Definition] = []
  var extraIds: [ObjectIdentifier: Int] = [:]
  for (_, replaced) in environment.replacedDefinitions.entries
  where !ids.has(ObjectIdentifier(replaced)) && extraIds[ObjectIdentifier(replaced)] == nil {
    extraIds[ObjectIdentifier(replaced)] = definitionCount + extraReplaced.count
    extraReplaced.append(replaced)
  }
  /// The replaced definitions that a definition or a replaced definition names, by its id.
  var extraEdges: [(caller: Int, target: Int)] = []
  func addReplacedEdges(_ caller: Int, _ names: [String]) {
    for name in names {
      let target = environment.substitutions.get(name) ?? name
      if let replaced = environment.replacedDefinitions.get(target),
        let targetId = extraIds[ObjectIdentifier(replaced)]
      {
        extraEdges.append((caller, targetId))
      }
    }
  }
  var edgeStarts = [Int](repeating: 0, count: definitionCount + 1)
  var callees: [Int] = []
  var edgeFlags: [UInt8] = []
  var owners: [Int] = []
  for id in 0..<definitionCount {
    edgeStarts[id] = callees.count
    let facts = collectLocalFacts(
      getFactExpressions(definitions[id], environment), environment, words, lets)
    for edge in 0..<facts.callees.count {
      callees.append(ids.get(ObjectIdentifier(facts.callees[edge])) ?? -1)
      edgeFlags.append(facts.edgeFlags[edge])
      owners.append(facts.owners[edge])
    }
    addReplacedEdges(id, facts.replacedReferences)
    for word in 0..<words { local[id * words + word] = facts.row[word] }
    localImpurity[id] = facts.row[0] & purityMask
  }
  edgeStarts[definitionCount] = callees.count
  var readStarts = [Int](repeating: 0, count: definitionCount + 1)
  var readTargets: [Int] = []
  for id in 0..<definitionCount {
    readStarts[id] = readTargets.count
    for edge in edgeStarts[id]..<edgeStarts[id + 1] where (edgeFlags[edge] & overriddenEdge) == 0 {
      readTargets.append(callees[edge])
    }
  }
  readStarts[definitionCount] = readTargets.count
  let readEdges = EdgeLists(starts: readStarts, targets: readTargets)
  let reads = closeMultiWord(local, words, readEdges, computeSccOrder(readEdges), readMask)
  let reverse = getReverseEdges(edgeStarts, callees, edgeFlags)
  let levels = closeSingleWordReverse(local, words, temporalLevelFlags, reverse) { _, flags in
    (flags & (overriddenEdge | levelEdge)) == levelEdge
  }
  let startup = closeSingleWordReverse(local, words, aboveConstantBound, reverse) { _, flags in
    (flags & (overriddenEdge | boundEdge)) == boundEdge
  }
  let closedShown =
    environment.substitutions.size > 0
    ? closeSingleWordReverse(localImpurity, 1, shownMask, reverse) { _, flags in
      (flags & overriddenEdge) == 0
    } : localImpurity
  let effects = closeSingleWordReverse(localImpurity, 1, effectMask, reverse) { _, flags in
    (flags & overriddenEdge) == 0
  }
  let purity = closeSingleWordReverse(localImpurity, 1, purityMask, reverse) { callee, flags in
    !isEvaluatedOnce(definitions[callee], reads[callee * words] | startup[callee])
      || ((flags & substituteEdge) != 0 && (closedShown[callee] & shownMask) != 0)
  }
  var rows = reads
  var hasTlcEval = false
  var hasEffectful = false
  for id in 0..<definitionCount {
    let position = id * words
    var combined = reads[position] & readMask
    combined |= startup[id] & aboveConstantBound
    combined |= levels[id] & temporalLevelFlags
    combined |= purity[id] & purityMask
    if (closedShown[id] & shownMask) != 0 { combined |= reevaluationShown }
    rows[position] = combined
    if (combined & tlcEval) != 0 { hasTlcEval = true }
    if (combined & effectMask) != 0 { hasEffectful = true }
  }
  for edge in 0..<callees.count {
    let edgeOwner = owners[edge]
    if edgeOwner == -1 || callees[edge] < 0 { continue }
    let callee = rows[callees[edge] * words]
    if isPurityInherited(definitions[callees[edge]], edgeFlags[edge], callee) {
      lets.effects[edgeOwner] |= callee & purityMask
    }
  }
  for number in stride(from: lets.parents.count - 1, through: 0, by: -1) {
    let parent = lets.parents[number]
    if parent != -1 { lets.effects[parent] |= lets.effects[number] }
  }
  let getLetEffects = { (definition: Definition) -> UInt32? in
    if ids.has(ObjectIdentifier(definition)) { return nil }
    return lets.numbers[ObjectIdentifier(definition)].map { lets.effects[$0] }
  }
  func initShownExcept() -> [Bool] {
    let totalCount = definitionCount + extraReplaced.count
    var reached = [Bool](repeating: false, count: totalCount)
    var queue: [Int] = []
    for id in 0..<definitionCount where (local[id * words] & shownExceptMask) != 0 {
      reached[id] = true
      queue.append(id)
    }
    var extraCallers: [Int: [Int]] = [:]
    var seenExtra = [Bool](repeating: false, count: extraReplaced.count)
    var cursor = 0
    while cursor < extraEdges.count {
      let (caller, target) = extraEdges[cursor]
      cursor += 1
      extraCallers[target, default: []].append(caller)
      let extraIndex = target - definitionCount
      if seenExtra[extraIndex] { continue }
      seenExtra[extraIndex] = true
      let collected = collectLocalFacts(
        getFactExpressions(extraReplaced[extraIndex], environment), environment, words)
      if (collected.row[0] & shownExceptMask) != 0 {
        reached[target] = true
        queue.append(target)
      }
      for callee in collected.callees {
        if let targetId = ids.get(ObjectIdentifier(callee)) {
          extraCallers[targetId, default: []].append(target)
        }
      }
      addReplacedEdges(target, collected.replacedReferences)
    }
    var head = 0
    while head < queue.count {
      let target = queue[head]
      head += 1
      var callers = extraCallers[target] ?? []
      if target < definitionCount {
        callers += reverse.callers[reverse.starts[target]..<reverse.starts[target + 1]]
      }
      for caller in callers where !reached[caller] {
        reached[caller] = true
        queue.append(caller)
      }
    }
    return reached
  }
  var shownExcept: [Bool]?
  let getShownExceptById = { (id: Int) -> Bool in
    if shownExcept == nil { shownExcept = initShownExcept() }
    return shownExcept![id]
  }
  let getFastStartupStatus = { (id: Int) -> Int in
    let flags = rows[id * words]
    if (flags & aboveConstantBound) != 0 { return 0 }
    if (flags & effectMask) != 0 { return 2 }
    return getShownExceptById(id) ? 2 : 1
  }
  let varying = collectReachedBodies(
    definitions, assumptions, environment,
    EffectRows(ids: ids, effects: effects, rows: rows, words: words))
  let hasEffectfulValue = varying.hasEffectfulValue
  var replayed: [Definition]?
  return DefinitionFacts(
    ids: ids,
    definitions: definitions,
    rows: rows,
    words: words,
    hasTlcEval: hasTlcEval,
    hasEffectful: hasEffectful,
    getShownExcept: { definition in
      ids.get(ObjectIdentifier(definition)).map(getShownExceptById)
    },
    isFastDeferrableStartup: { getFastStartupStatus($0) != 2 },
    getFastStartupStatus: getFastStartupStatus,
    getLetEffects: getLetEffects,
    getReplayedDefinitions: {
      if replayed == nil {
        replayed = []
        for id in 0..<definitionCount
        where (rows[id * words] & getEffectFlags(.replayed)) != 0 {
          replayed!.append(definitions[id])
        }
      }
      return replayed!
    },
    isVaryingBody: { body in
      varying.hasBody(body)
        || (hasEffectfulValue
          && varying.getWalked().parameterBodies.contains(ObjectIdentifier(body)))
    },
    isStreamedBody: { body in
      varying.getWalked().streamedBodies.contains(ObjectIdentifier(body))
    })
}

private func getRow(_ definition: Definition, _ environment: Environment) -> [UInt32] {
  let facts = environment.facts!
  guard let id = facts.ids.get(ObjectIdentifier(definition)) else {
    return getExpressionsRow(getFactExpressions(definition, environment), environment)
  }
  return Array(facts.rows[(id * facts.words)..<((id + 1) * facts.words)])
}

private func getRowFlags(_ definition: Definition, _ environment: Environment) -> UInt32 {
  let facts = environment.facts!
  guard let id = facts.ids.get(ObjectIdentifier(definition)) else {
    return getExpressionsRow(getFactExpressions(definition, environment), environment)[0]
  }
  return facts.rows[id * facts.words]
}

private func getExpressionsRow(_ expressions: [Expression], _ environment: Environment)
  -> [UInt32]
{
  let words = environment.facts.words
  let local = collectLocalFacts(expressions, environment, words)
  var row = local.row
  for edge in 0..<local.callees.count {
    let flags = local.edgeFlags[edge]
    let callee = getRow(local.callees[edge], environment)
    if (flags & overriddenEdge) == 0 {
      row[0] |= callee[0] & readMask
      if (flags & boundEdge) != 0 { row[0] |= callee[0] & aboveConstantBound }
      if (flags & levelEdge) != 0 { row[0] |= callee[0] & temporalLevelFlags }
      for word in 1..<words { row[word] |= callee[word] }
    }
    if isPurityInherited(local.callees[edge], flags, callee[0]) {
      row[0] |= callee[0] & purityMask
    }
  }
  return row
}

private func isPurityInherited(_ callee: Definition, _ edgeFlags: UInt8, _ flags: UInt32) -> Bool {
  !isEvaluatedOnce(callee, flags)
    || ((edgeFlags & substituteEdge) != 0 && (flags & reevaluationShown) != 0)
}

private func getOuterReach(
  _ expressions: [Expression],
  _ scope: [String: Int],
  _ mask: Int = parameterReach | effectReach
) -> Int {
  if scope.isEmpty { return 0 }
  var reach = 0
  func visit(_ node: Expression) -> Bool {
    if let name = getReferencedName(node),
      isLocallyResolved(node) || node.kind == .operatorReference
    {
      reach |= scope[name] ?? 0
      if (reach & mask) == mask { return true }
    }
    return someChild(node, visit)
  }
  for expression in expressions {
    if visit(expression) { break }
  }
  return reach & mask
}

private func isParameterized(_ definition: Definition) -> Bool {
  definition.kind != .function && definition.params.count > 0
}

private func isOperatorName(
  _ node: Expression, _ scope: [String: Int], _ environment: DefinitionNames
) -> Bool {
  guard let name = getReferencedName(node), node.kind != .apply else { return false }
  if isLocallyResolved(node) || scope[name] != nil {
    return ((scope[name] ?? 0) & operatorName) != 0
  }
  let target = environment.substitutions.get(name) ?? name
  guard let definition = environment.definitions.get(target) else {
    return (environment.builtins.get(target)?.arity ?? 0) > 0
  }
  return isParameterized(definition)
}

private func collectReachedBodies(
  _ definitions: [Definition],
  _ assumptions: [Expression],
  _ environment: DefinitionNames,
  _ effectRows: EffectRows
) -> VaryingParts {
  var varyingBodies = Set<ObjectIdentifier>()
  var streamedBodies = Set<ObjectIdentifier>()
  var parameterBodies = Set<ObjectIdentifier>()
  var hasEffectfulValue = false
  let words = effectRows.words
  func isEffectfulDefinition(_ id: Int) -> Bool { (effectRows.effects[id] & effectMask) != 0 }
  func isEffectful(_ definition: Definition) -> Bool {
    effectRows.ids.get(ObjectIdentifier(definition)).map(isEffectfulDefinition) ?? false
  }
  func getFlags(_ definition: Definition) -> UInt32 {
    effectRows.ids.get(ObjectIdentifier(definition)).map { effectRows.rows[$0 * words] } ?? 0
  }
  func hasEffect(_ expressions: [Expression]) -> Bool {
    func visitNode(_ node: Expression) -> Bool {
      if isSpecialLet(node, environment) {
        let facts = collectLocalFacts([node], environment, words)
        return (facts.row[0] & effectMask) != 0
          || facts.callees.indices.contains { edge in
            (facts.edgeFlags[edge] & overriddenEdge) == 0 && isEffectful(facts.callees[edge])
          }
      }
      if let name = getReferencedName(node), !isLocallyResolved(node) {
        let target = environment.substitutions.get(name) ?? name
        if let definition = getAnalyzedDefinition(environment, target) {
          if !environment.constants.has(name) && isEffectful(definition) { return true }
        } else {
          let builtin = environment.builtins.get(target)
          let builtinName = builtin?.name ?? target
          if impureBuiltins.contains(builtinName) || builtin?.isStateLevel == true {
            if builtinName != "Assert" && !isLevelReadOf(builtinName, node) { return true }
          }
          if let builtin, randomBuiltins.contains(builtin.name) { return true }
        }
      }
      return someChild(node, visitNode)
    }
    return expressions.contains(where: visitNode)
  }
  func hasStream(_ expressions: [Expression]) -> Bool {
    func visitNode(_ node: Expression) -> Bool {
      if isSpecialLet(node, environment) {
        let facts = collectLocalFacts([node], environment, words)
        return (facts.row[0] & streamed) != 0
          || facts.callees.indices.contains { edge in
            let flags = getFlags(facts.callees[edge])
            return isPurityInherited(facts.callees[edge], facts.edgeFlags[edge], flags)
              && (flags & streamed) != 0
          }
      }
      if let name = getReferencedName(node), !isLocallyResolved(node) {
        let target = environment.substitutions.get(name) ?? name
        if let definition = getAnalyzedDefinition(environment, target) {
          let flags = getFlags(definition)
          if (flags & streamed) != 0
            && isPurityInherited(definition, target != name ? substituteEdge : 0, flags)
          {
            return true
          }
        } else {
          let builtinName = environment.builtins.get(target)?.name ?? target
          if streamedBuiltins.contains(builtinName) { return true }
        }
      }
      return someChild(node, visitNode)
    }
    return expressions.contains(where: visitNode)
  }
  var scope: [String: Int] = [:]
  var savedBindings: [(name: String, value: Int?)] = []
  func getReach(_ expressions: [Expression], _ isEffectful: Bool) -> Int {
    (isEffectful && hasEffect(expressions) ? effectReach : 0) | getOuterReach(expressions, scope)
  }
  func getDefinitionReach(_ expressions: [Expression], _ isEffectful: Bool, _ isStreamed: Bool)
    -> Int
  {
    (isEffectful && hasEffect(expressions) ? effectReach : 0)
      | (isStreamed && hasStream(expressions) ? streamReach : 0)
      | getOuterReach(expressions, scope, parameterReach | effectReach | streamReach)
  }
  func pushBinding(_ name: String, _ value: Int) {
    savedBindings.append((name, scope[name]))
    scope[name] = value
  }
  func unwindBindings(_ mark: Int) {
    while savedBindings.count > mark {
      let saved = savedBindings.removeLast()
      scope[saved.name] = saved.value
    }
  }
  func addValue(_ expressions: [Expression], _ isEffectful: Bool) {
    if hasEffectfulValue { return }
    hasEffectfulValue = isEffectful && (getReach(expressions, true) & effectReach) != 0
  }
  func addBody(_ expressions: [Expression], _ body: Expression, _ isEffectful: Bool) {
    let reach = getOuterReach(expressions, scope)
    if (reach & effectReach) != 0 {
      varyingBodies.insert(ObjectIdentifier(body))
    } else if reach != 0 {
      parameterBodies.insert(ObjectIdentifier(body))
    }
    addValue(expressions, isEffectful)
  }
  func visitBounds(
    _ bounds: [Bound], _ body: Expression, _ reach: Int, _ isEffectful: Bool, _ isStreamed: Bool
  ) {
    let sets = bounds.map(\.set)
    for set in sets { visit(set, isEffectful, isStreamed) }
    let boundReach = reach | getReach(sets, isEffectful)
    if boundReach == 0 {
      visit(body, isEffectful, isStreamed)
      return
    }
    let mark = savedBindings.count
    for name in getBoundNames(bounds) { pushBinding(name, boundReach) }
    visit(body, isEffectful, isStreamed)
    unwindBindings(mark)
  }
  func visitDefinition(_ definition: Definition, _ isEffectful: Bool, _ isStreamed: Bool) {
    let mark = savedBindings.count
    if definition.kind != .function {
      for param in definition.params { pushBinding(param.name, parameterReach) }
      visit(definition.body, isEffectful, isStreamed)
      unwindBindings(mark)
      return
    }
    pushBinding(definition.name, 0)
    addBody([definition.body], definition.body, isEffectful)
    unwindBindings(mark)
    visitBounds(definition.bounds, definition.body, parameterReach, isEffectful, isStreamed)
  }
  func visit(_ node: Expression, _ isEffectful: Bool, _ isStreamed: Bool) {
    if isEffectful && node.kind == .apply {
      for argument in node.args where isOperatorName(argument, scope, environment) {
        addValue([argument], true)
      }
    }
    switch node.kind {
    case .lambda:
      addValue([node.body!], isEffectful)
      let mark = savedBindings.count
      for param in node.params { pushBinding(param, parameterReach) }
      visit(node.body!, isEffectful, isStreamed)
      unwindBindings(mark)
    case .letIn:
      let isRecursive = node.definitions.contains { $0.isRecursive }
      let sharedReach =
        isRecursive
        ? getDefinitionReach(
          node.definitions.flatMap(getDefinitionExpressions), isEffectful, isStreamed) : 0
      let mark = savedBindings.count
      for definition in node.definitions {
        let reach =
          isRecursive
          ? sharedReach
          : !isEffectful && !isStreamed && scope.isEmpty
            ? 0
            : getDefinitionReach(getDefinitionExpressions(definition), isEffectful, isStreamed)
        if (reach & effectReach) != 0 && definition.kind == .operatorDef {
          varyingBodies.insert(ObjectIdentifier(definition.body))
        }
        if (reach & streamReach) != 0 { streamedBodies.insert(ObjectIdentifier(definition.body)) }
        if reach != 0 {
          pushBinding(definition.name, isParameterized(definition) ? reach | operatorName : reach)
        }
      }
      for definition in node.definitions { visitDefinition(definition, isEffectful, isStreamed) }
      visit(node.body!, isEffectful, isStreamed)
      unwindBindings(mark)
    case .functionConstruction:
      addBody([node.body!], node.body!, isEffectful)
      visitBounds(node.bounds, node.body!, parameterReach, isEffectful, isStreamed)
    case .forall, .exists:
      visitBounds(node.bounds, node.body!, 0, isEffectful, isStreamed)
    case .setMap:
      visitBounds(node.bounds, node.expression!, 0, isEffectful, isStreamed)
    case .setFilter:
      addBody([node.bound!.set, node.predicate!], node.predicate!, isEffectful)
      visitBounds([node.bound!], node.predicate!, parameterReach, isEffectful, isStreamed)
    case .choose:
      if let set = node.set {
        visitBounds(
          [Bound(pattern: node.pattern!, set: set)], node.body!, 0, isEffectful, isStreamed)
      } else {
        visit(node.body!, isEffectful, isStreamed)
      }
    default:
      forEachChild(node) { visit($0, isEffectful, isStreamed) }
    }
  }
  let pureInfinity = 0x7fff_ffff
  func hasPureOuterReach(_ expressions: [Expression]) -> Bool {
    if scope.isEmpty { return false }
    func visitCheck(_ node: Expression) -> Bool {
      if let name = getReferencedName(node),
        isLocallyResolved(node) || node.kind == .operatorReference
      {
        if let boundDepth = scope[name], boundDepth > 0 { return true }
      }
      return someChild(node, visitCheck)
    }
    return expressions.contains(where: visitCheck)
  }
  func pushPureBinding(_ name: String, _ depthValue: Int) {
    let previous = scope[name]
    if let previous, previous > 0 && previous <= depthValue { return }
    savedBindings.append((name, previous))
    scope[name] = depthValue
  }
  func getPureDepth(_ name: String) -> Int {
    guard let boundDepth = scope[name], boundDepth > 0 else { return pureInfinity }
    return boundDepth
  }
  func visitPureBounds(_ bounds: [Bound], _ body: Expression, _ depth: Int) -> Int {
    var setMin = pureInfinity
    for bound in bounds { setMin = min(setMin, visitPure(bound.set, depth)) }
    if setMin > depth { return min(setMin, visitPure(body, depth)) }
    let mark = savedBindings.count
    for name in getBoundNames(bounds) { pushPureBinding(name, setMin) }
    let bodyMin = visitPure(body, depth)
    unwindBindings(mark)
    return min(setMin, bodyMin)
  }
  func visitPure(_ node: Expression, _ depth: Int) -> Int {
    switch node.kind {
    case .identifier:
      return isLocallyResolved(node) ? getPureDepth(node.name!) : pureInfinity
    case .operatorReference:
      return getPureDepth(node.operatorName!)
    case .apply:
      var result = isLocallyResolved(node) ? getPureDepth(node.operatorName!) : pureInfinity
      for argument in node.args { result = min(result, visitPure(argument, depth)) }
      return result
    case .lambda:
      let mark = savedBindings.count
      let innerDepth = depth + 1
      for param in node.params { pushPureBinding(param, innerDepth) }
      let bodyMin = visitPure(node.body!, innerDepth)
      unwindBindings(mark)
      return bodyMin <= depth ? bodyMin : pureInfinity
    case .letIn:
      let inner = node.definitions
      let isRecursive = inner.contains { $0.isRecursive }
      let mark = savedBindings.count
      var result = pureInfinity
      if isRecursive || inner.contains(where: { $0.kind == .function }) {
        let sharedReach =
          isRecursive ? hasPureOuterReach(inner.flatMap(getDefinitionExpressions)) : false
        for definition in inner {
          let reach =
            isRecursive ? sharedReach : hasPureOuterReach(getDefinitionExpressions(definition))
          if reach {
            pushPureBinding(definition.name, depth)
            result = min(result, depth)
          }
        }
        for definition in inner { result = min(result, visitPureDefinition(definition, depth)) }
      } else {
        for definition in inner {
          let definitionMin: Int
          if definition.params.count == 0 {
            definitionMin = visitPure(definition.body, depth)
          } else {
            let paramMark = savedBindings.count
            for param in definition.params { pushPureBinding(param.name, depth + 1) }
            definitionMin = visitPure(definition.body, depth + 1)
            unwindBindings(paramMark)
          }
          if definitionMin <= depth {
            result = min(result, definitionMin)
            pushPureBinding(definition.name, definitionMin)
          }
        }
      }
      let bodyMin = visitPure(node.body!, depth)
      unwindBindings(mark)
      return min(result, bodyMin)
    case .functionConstruction:
      var setMin = pureInfinity
      for bound in node.bounds { setMin = min(setMin, visitPure(bound.set, depth)) }
      let mark = savedBindings.count
      for name in getBoundNames(node.bounds) { pushPureBinding(name, depth + 1) }
      let bodyMin = visitPure(node.body!, depth + 1)
      unwindBindings(mark)
      if bodyMin <= depth { parameterBodies.insert(ObjectIdentifier(node.body!)) }
      return min(setMin, bodyMin <= depth ? bodyMin : pureInfinity)
    case .setFilter:
      let setMin = visitPure(node.bound!.set, depth)
      let mark = savedBindings.count
      for name in getBoundNames([node.bound!]) { pushPureBinding(name, depth + 1) }
      let predicateMin = visitPure(node.predicate!, depth + 1)
      unwindBindings(mark)
      if setMin <= depth || predicateMin <= depth {
        parameterBodies.insert(ObjectIdentifier(node.predicate!))
      }
      return min(setMin, predicateMin <= depth ? predicateMin : pureInfinity)
    case .forall, .exists:
      return visitPureBounds(node.bounds, node.body!, depth)
    case .setMap:
      return visitPureBounds(node.bounds, node.expression!, depth)
    case .choose:
      return node.set == nil
        ? visitPure(node.body!, depth)
        : visitPureBounds([Bound(pattern: node.pattern!, set: node.set!)], node.body!, depth)
    default:
      var result = pureInfinity
      forEachChild(node) { result = min(result, visitPure($0, depth)) }
      return result
    }
  }
  func visitPureDefinition(_ definition: Definition, _ depth: Int) -> Int {
    let innerDepth = depth + 1
    if definition.kind != .function {
      let mark = savedBindings.count
      for param in definition.params { pushPureBinding(param.name, innerDepth) }
      let bodyMin = visitPure(definition.body, innerDepth)
      unwindBindings(mark)
      return bodyMin <= depth ? bodyMin : pureInfinity
    }
    let functionMark = savedBindings.count
    pushBinding(definition.name, 0)
    if hasPureOuterReach([definition.body]) {
      parameterBodies.insert(ObjectIdentifier(definition.body))
    }
    unwindBindings(functionMark)
    var setMin = pureInfinity
    for bound in definition.bounds { setMin = min(setMin, visitPure(bound.set, depth)) }
    let mark = savedBindings.count
    for name in getBoundNames(definition.bounds) { pushPureBinding(name, innerDepth) }
    let bodyMin = visitPure(definition.body, innerDepth)
    unwindBindings(mark)
    return min(setMin, bodyMin <= depth ? bodyMin : pureInfinity)
  }
  func isStreamedDefinition(_ id: Int) -> Bool { (effectRows.rows[id * words] & streamed) != 0 }
  func visitBody(_ definition: Definition, _ isEffectful: Bool, _ isStreamed: Bool) {
    if environment.bodyValues.has(definition.body) { return }
    if !isEffectful && !isStreamed {
      _ = visitPureDefinition(definition, 0)
    } else {
      visitDefinition(definition, isEffectful, isStreamed)
    }
  }
  for id in 0..<definitions.count where isEffectfulDefinition(id) {
    visitBody(definitions[id], true, isStreamedDefinition(id))
  }
  for assumption in assumptions {
    visit(assumption, hasEffect([assumption]), hasStream([assumption]))
  }
  let isEveryBodyWalked = hasEffectfulValue
  var walkedCount = 0
  return VaryingParts(
    // The sets hold the identities of bodies, so the assumptions must stay alive with them.
    hasBody: { body in
      withExtendedLifetime(assumptions) { varyingBodies.contains(ObjectIdentifier(body)) }
    },
    hasEffectfulValue: hasEffectfulValue,
    getWalked: {
      while walkedCount < definitions.count {
        let id = walkedCount
        walkedCount += 1
        if isEffectfulDefinition(id) { continue }
        let isStreamed = isStreamedDefinition(id)
        if isEveryBodyWalked || isStreamed { visitBody(definitions[id], false, isStreamed) }
      }
      return WalkedBodies(parameterBodies: parameterBodies, streamedBodies: streamedBodies)
    })
}

func isConstantLevel(_ definition: Definition, _ environment: Environment) -> Bool {
  (getRowFlags(definition, environment) & startupMask) == 0
}

func isEvaluatedAtStartup(_ definition: Definition, _ environment: Environment) -> Bool {
  (getRowFlags(definition, environment) & aboveConstantBound) == 0
}

func isReevaluationShown(_ definition: Definition, _ environment: Environment) -> Bool {
  (getRowFlags(definition, environment) & (reevaluationShown | startupMask)) != 0
}

/// The keys of EFFECT_FLAGS.
enum DefinitionEffect: String {
  case any, repeated, streamed, replayed, varying, reevaluated, rethrown, traced, leveled, tlcEval
  case nonPrintEffect
}

private func getEffectFlags(_ effect: DefinitionEffect) -> UInt32 {
  switch effect {
  case .any: return impure
  case .repeated: return repeatedEffect
  case .streamed: return streamed
  case .replayed: return effectMask
  case .varying: return effectMask
  case .reevaluated: return impure | random
  case .rethrown: return repeatedEffect | random | tlcEval | levelRead
  case .traced: return traceRead
  case .leveled: return levelRead
  case .tlcEval: return tlcEval
  case .nonPrintEffect: return nonPrintEffect | random | levelRead | traceRead
  }
}

func isExpressionImpure(
  _ expressions: [Expression], _ environment: Environment, _ effect: DefinitionEffect
) -> Bool {
  (getExpressionsRow(expressions, environment)[0] & getEffectFlags(effect)) != 0
}

func hasEffectfulDefinition(_ environment: Environment) -> Bool { environment.facts.hasEffectful }

func isBodyVarying(_ expressions: [Expression], _ body: Expression, _ environment: Environment)
  -> Bool
{
  environment.facts.isVaryingBody(body) || isExpressionImpure(expressions, environment, .varying)
}

func isImpureDefinition(
  _ definition: Definition, _ environment: Environment, _ effect: DefinitionEffect = .any
) -> Bool {
  ((environment.facts.getLetEffects(definition) ?? getRowFlags(definition, environment))
    & getEffectFlags(effect)) != 0
}

func isDefinitionVarying(_ definition: Definition, _ environment: Environment) -> Bool {
  environment.facts.isVaryingBody(definition.body)
    || isImpureDefinition(definition, environment, .varying)
}

func isDefinitionStreamed(_ definition: Definition, _ environment: Environment) -> Bool {
  environment.facts.isStreamedBody(definition.body)
    || isImpureDefinition(definition, environment, .streamed)
}

func isDefinitionTlcEval(_ definition: Definition, _ environment: Environment) -> Bool {
  isImpureDefinition(definition, environment, .tlcEval)
}

func hasShownExcept(_ definition: Definition, _ environment: Environment) -> Bool? {
  environment.facts.getShownExcept(definition)
}

func getDefinitionLevel(_ definition: Definition, _ environment: Environment) -> Int {
  let flags = getRowFlags(definition, environment) & temporalLevelFlags
  return flags == temporalLevelFlags
    ? temporalLevel
    : flags == actionLevelFlags
      ? actionLevel : flags == variableLevelFlags ? variableLevel : constantLevel
}

private func toVariables(_ row: [UInt32]) -> [Int] {
  var variables: [Int] = []
  for word in 1..<row.count {
    var bits = row[word]
    while bits != 0 {
      variables.append(((word - 1) << 5) + bits.trailingZeroBitCount)
      bits &= bits - 1
    }
  }
  return variables
}

func getReadVariables(_ expression: Expression, _ environment: Environment) -> [Int]? {
  let row = getExpressionsRow([expression], environment)
  return (row[0] & readsImpure) != 0 ? nil : toVariables(row)
}

func isNonconstant(_ expression: Expression, _ environment: Environment) -> Bool {
  (getExpressionsRow([expression], environment)[0] & nonconstant) != 0
}

func isActionLevel(_ expression: Expression, _ environment: Environment) -> Bool {
  (getExpressionsRow([expression], environment)[0] & actionLevelFlags) == actionLevelFlags
}
