import Foundation

struct LiveStep {
  let state: Int
  let action: Action?
  let nextState: State?

  init(_ state: Int, _ action: Action?, nextState: State? = nil) {
    self.state = state
    self.action = action
    self.nextState = nextState
  }
}

struct LiveLasso {
  let prefix: [Int]
  let cycle: [Int]
  let isCycleConstrained: Bool
}

private func liveSameState(_ left: State, _ right: State) throws -> Bool {
  guard left.values.count == right.values.count else { return false }
  for (first, second) in zip(left.values, right.values) {
    guard let first, let second else { return false }
    guard try first.isEqual(to: second) else { return false }
  }
  return true
}

struct EnabledTaker {
  let position: Int
  let atom: LiveExpr
}

private func liveInterpretedAtoms(_ spec: Specification) -> LiveAtoms {
  LiveAtoms(
    holdsState: { atom, state in try liveHoldsState(atom, state: state, spec: spec) },
    holdsAction: { atom, state, next in try liveHoldsAction(atom, state, next, spec) })
}

private func liveStaticVariableIndex(
  _ expression: Expression, _ context: Context?, primed: Bool, _ spec: Specification,
  _ visited: inout Set<ObjectIdentifier>
) -> Int? {
  if expression.operation == .prime && primed {
    return liveStaticVariableIndex(
      expression.arguments[0], context, primed: false, spec, &visited)
  }
  if expression.operation == .label {
    return liveStaticVariableIndex(expression.arguments[0], context, primed: primed, spec, &visited)
  }
  guard expression.operation == .apply, expression.arguments.isEmpty,
    let symbol = expression.symbol
  else { return nil }
  if symbol.kind == .parameter { return nil }
  switch spec.evaluator.lookup(symbol, context) {
  case .symbol(let found):
    if found.kind == .variable { return primed ? nil : found.index }
    guard let definition = found.definition, definition.parameters.isEmpty,
      !definition.isRecursive, definition.builtin == nil
    else { return nil }
    let key = ObjectIdentifier(definition)
    if visited.contains(key) { return nil }
    visited.insert(key)
    return liveStaticVariableIndex(
      definition.body, context, primed: primed, spec, &visited)
  case .lazy(let lazy):
    return liveStaticVariableIndex(lazy.expression, lazy.context, primed: primed, spec, &visited)
  default:
    return nil
  }
}

private func liveIsMembershipStep(_ expression: Expression, _ spec: Specification) -> Bool {
  guard expression.operation == .isIn, expression.arguments.count == 2 else { return false }
  var visited = Set<ObjectIdentifier>()
  guard liveStaticVariableIndex(
    expression.arguments[0], nil, primed: true, spec, &visited) != nil
  else { return false }
  return spec.getLevel(expression.arguments[1], nil) < .action
}

private func liveFindCallActions(
  _ expression: Expression, _ context: Context?, _ actions: [Action], _ spec: Specification
) -> [Action] {
  switch expression.operation {
  case .or, .disjunctionList:
    var result: [Action] = []
    for operand in expression.arguments {
      let called = liveFindCallActions(operand, context, actions, spec)
      if called.isEmpty { return [] }
      result.append(contentsOf: called)
    }
    return result
  case .boundedExists:
    var found: [Action] = []
    var isMissing = false
    do {
      _ = try spec.evaluator.forEachContext(expression, context, nil, nil, []) { inner in
        let called = liveFindCallActions(expression.arguments[0], inner, actions, spec)
        if called.isEmpty {
          isMissing = true
          return false
        }
        found.append(contentsOf: called)
        return true
      }
    } catch {
      return []
    }
    return isMissing ? [] : found
  default:
    break
  }
  guard expression.operation == .apply, let symbol = expression.symbol,
    symbol.kind != .parameter
  else { return [] }
  let definition: OperatorDefinition
  switch spec.evaluator.lookup(symbol, context) {
  case .symbol(let found):
    guard let called = found.definition, called.builtin == nil, !called.isRecursive,
      called.parameters.count == expression.arguments.count
    else { return [] }
    definition = called
  case nil:
    guard let called = symbol.definition, called.builtin == nil, !called.isRecursive,
      called.parameters.count == expression.arguments.count
    else { return [] }
    definition = called
  default:
    return []
  }
  var values: [Value] = []
  for argument in expression.arguments {
    guard argument.level == .constant,
      let value = try? spec.evaluator.evaluate(argument, context)
    else { return [] }
    values.append(value)
  }
  var result: [Action] = []
  for action in actions {
    if action.expression !== definition.body { continue }
    if action.parameters.count != values.count { continue }
    var isMatch = true
    for (left, right) in zip(action.parameters, values) {
      if (try? left.isEqual(to: right)) != true {
        isMatch = false
        break
      }
    }
    if isMatch { result.append(action) }
  }
  return result
}

private func liveIsEnabledUnlikeSteps(_ expression: Expression, _ spec: Specification) -> Bool {
  func isValue(_ operand: Expression) -> Bool {
    switch operand.operation {
    case .equal, .isIn, .isSubset:
      guard let lhs = operand.arguments.first else { return false }
      var visited = Set<ObjectIdentifier>()
      return liveStaticVariableIndex(lhs, nil, primed: true, spec, &visited) != nil
    case .unchanged:
      guard let expression = operand.arguments.first else { return false }
      var visited = Set<ObjectIdentifier>()
      return liveUnchangedVariables(expression, spec, &visited) != nil
    case .squareAction:
      guard operand.arguments.count > 1 else { return false }
      var visited = Set<ObjectIdentifier>()
      return liveUnchangedVariables(operand.arguments[1], spec, &visited) != nil
    default:
      return spec.getLevel(operand, nil) <= .state
    }
  }
  func isBranching(_ operand: Expression, _ seen: inout Set<ObjectIdentifier>) -> Bool {
    switch operand.operation {
    case .or, .disjunctionList, .boundedExists, .unboundedExists, .squareAction, .functionApply:
      return true
    default:
      break
    }
    if operand.operation == .apply, !isValue(operand), let symbol = operand.symbol,
      symbol.kind != .parameter, let definition = symbol.definition, definition.builtin == nil,
      seen.insert(ObjectIdentifier(definition)).inserted
    {
      if isBranching(definition.body, &seen) { return true }
    }
    return liveEnabledParts(operand, isValue).contains { isBranching($0, &seen) }
  }
  var visited = Set<ObjectIdentifier>()
  return liveEnabledUnlike(expression, spec, isValue, [], &visited, isBranching)
}

private func liveEnabledParts(
  _ expression: Expression, _ isValue: (Expression) -> Bool
) -> [Expression] {
  switch expression.operation {
  case .and, .conjunctionList:
    return expression.arguments.filter { !isValue($0) }
  case .or, .disjunctionList:
    return expression.arguments
  case .boundedExists, .boundedForall, .letIn, .label:
    return expression.arguments.first.map { [$0] } ?? []
  case .ifThenElse:
    return Array(expression.arguments.dropFirst())
  case .caseOf:
    var parts: [Expression] = []
    for argument in expression.arguments where argument.operation != .implies {
      parts.append(argument)
    }
    return parts
  case .angleAction, .squareAction:
    return expression.arguments.first.map { [$0] } ?? []
  default:
    return []
  }
}

private func liveEnabledUnlike(
  _ expression: Expression, _ spec: Specification,
  _ isValue: (Expression) -> Bool, _ actionKinds: Set<Operation>,
  _ visited: inout Set<ObjectIdentifier>,
  _ isBranching: (Expression, inout Set<ObjectIdentifier>) -> Bool
) -> Bool {
  let unchanged: Expression?
  switch expression.operation {
  case .unchanged:
    unchanged = expression.arguments.first
  case .squareAction:
    unchanged = expression.arguments.count > 1 ? expression.arguments[1] : nil
  default:
    unchanged = nil
  }
  if let unchanged {
    var unchangedVisited = Set<ObjectIdentifier>()
    if liveUnchangedVariables(unchanged, spec, &unchangedVisited) == nil { return true }
  }
  if expression.operation == .and || expression.operation == .conjunctionList {
    var seenBranch = Set<ObjectIdentifier>()
    for (index, operand) in expression.arguments.enumerated() where index > 0 {
      if !isValue(operand) && isBranching(operand, &seenBranch) { return true }
    }
  }
  if expression.operation == .apply, !expression.arguments.isEmpty,
    let symbol = expression.symbol, symbol.kind != .parameter,
    let definition = symbol.definition, definition.builtin == nil,
    visited.insert(ObjectIdentifier(definition)).inserted
  {
    if liveEnabledUnlike(
      definition.body, spec, isValue, actionKinds, &visited, isBranching)
    {
      return true
    }
  }
  for part in liveEnabledParts(expression, isValue) {
    var inner = visited
    if liveEnabledUnlike(part, spec, isValue, actionKinds, &inner, isBranching) { return true }
  }
  return false
}

func liveUnchangedVariables(
  _ expression: Expression, _ spec: Specification, _ visited: inout Set<ObjectIdentifier>
) -> [Int]? {
  if expression.operation == .tuple {
    var result: [Int] = []
    for element in expression.arguments {
      guard let variables = liveUnchangedVariables(element, spec, &visited) else { return nil }
      result.append(contentsOf: variables)
    }
    return result
  }
  if expression.operation == .label {
    var inner = Set<ObjectIdentifier>()
    guard let index = liveStaticVariableIndex(
      expression.arguments[0], nil, primed: false, spec, &inner)
    else { return nil }
    return [index]
  }
  guard expression.operation == .apply, expression.arguments.isEmpty,
    let symbol = expression.symbol
  else { return nil }
  if symbol.kind == .parameter { return nil }
  switch spec.evaluator.lookup(symbol, nil) {
  case .symbol(let found):
    if found.kind == .variable { return Array(found.index >= 0 ? [found.index] : []) }
    guard let definition = found.definition, definition.parameters.isEmpty,
      !definition.isRecursive, definition.builtin == nil
    else { return nil }
    let key = ObjectIdentifier(definition)
    if !visited.insert(key).inserted { return nil }
    return liveUnchangedVariables(definition.body, spec, &visited)
  default:
    return nil
  }
}

private func liveGetStepTakers(
  _ liveAtoms: [LiveExpr], _ actions: [Action]?, _ spec: Specification
) -> ([[Action]], [ObjectIdentifier: [EnabledTaker]], [Action?]) {
  var takers = [[Action]](repeating: [], count: liveAtoms.count)
  var firstTakers = [Action?](repeating: nil, count: liveAtoms.count)
  var enabledTakers: [ObjectIdentifier: [EnabledTaker]] = [:]
  guard let actions else { return (takers, enabledTakers, firstTakers) }
  for (atomIndex, atom) in liveAtoms.enumerated() {
    guard case .action(let expression, let subscriptExpr, let subscriptVariables, let scope,
      let enabled) = atom.kind,
      let enabled,
      case .enabled(let step, _) = enabled.kind,
      step.operation == .angleAction,
      step.arguments.count >= 2,
      step.arguments[0] === expression,
      let subscriptExpr,
      step.arguments[1] === subscriptExpr,
      subscriptVariables != nil
    else { continue }
    let called = liveFindCallActions(expression, scope, actions, spec)
    let enabledPosition = liveAtoms.firstIndex { $0 === enabled } ?? -1
    if enabledPosition == -1
      || called.contains(where: { liveIsEnabledUnlikeSteps($0.expression, spec) })
    {
      continue
    }
    takers[enabledPosition] = called
    if let first = called.first, liveIsMembershipStep(first.expression, spec) {
      firstTakers[atomIndex] = first
    }
    for action in called {
      enabledTakers[ObjectIdentifier(action), default: []].append(
        EnabledTaker(position: enabledPosition, atom: atom))
    }
  }
  return (takers, enabledTakers, firstTakers)
}

private func liveGetCheckedExpressions(_ formula: LiveExpr) -> [Expression] {
  var atoms: [LiveExpr] = []
  var seen = Set<ObjectIdentifier>()
  liveCollectAtoms(formula, &atoms, &seen)
  var result: [Expression] = []
  for atom in atoms {
    switch atom.kind {
    case .state(let expression, _), .enabled(let expression, _):
      result.append(expression)
    case .action(let expression, let subscriptExpr, _, _, _):
      result.append(expression)
      if let subscriptExpr { result.append(subscriptExpr) }
    default:
      break
    }
  }
  return result
}

private let liveImpureBuiltins: Set<String> = [
  "Print", "PrintT", "Assert", "JavaTime", "RandomElement", "TLCGet", "TLCSet",
  "JsonSerialize", "ndJsonSerialize", "JsonDeserialize", "ndJsonDeserialize",
  "Serialize", "Deserialize", "IOSerialize", "IODeserialize", "CBORSerialize",
  "CBORDeserialize", "CSVWrite", "CSVWriteRecord", "CSVRead", "RandomSubset",
  "RandomSetOfSubsets", "RandomSubsetSet",
]

private func liveExpressionHasEffects(
  _ expression: Expression, _ spec: Specification, _ visited: inout Set<ObjectIdentifier>,
  _ check: (Expression) -> Bool
) -> Bool {
  if check(expression) { return true }
  if expression.operation == .apply, let symbol = expression.symbol,
    symbol.kind != .parameter
  {
    if let name = symbol.name as String? {
      let definition = symbol.definition
      let builtin = definition?.builtin != nil ? (definition?.name ?? name) : name
      if liveImpureBuiltins.contains(builtin) { return true }
    }
    if let definition = symbol.definition, definition.builtin == nil, !definition.isRecursive {
      let key = ObjectIdentifier(definition)
      if visited.insert(key).inserted,
        liveExpressionHasEffects(definition.body, spec, &visited, check)
      {
        return true
      }
    }
  }
  for argument in expression.arguments {
    if liveExpressionHasEffects(argument, spec, &visited, check) { return true }
  }
  for bound in expression.bounds {
    if let domain = bound.domain,
      liveExpressionHasEffects(domain, spec, &visited, check)
    {
      return true
    }
  }
  if let other = expression.other,
    liveExpressionHasEffects(other, spec, &visited, check)
  {
    return true
  }
  for update in expression.updates {
    for path in update.path {
      if liveExpressionHasEffects(path, spec, &visited, check) { return true }
    }
    if liveExpressionHasEffects(update.value, spec, &visited, check) { return true }
  }
  return false
}

private func liveExpressionReadsLevel(
  _ expression: Expression, _ spec: Specification, _ visited: inout Set<ObjectIdentifier>
) -> Bool {
  if expression.operation == .apply, let symbol = expression.symbol {
    let name = symbol.definition?.name ?? symbol.name
    if name == "TLCGet", expression.arguments.count == 1,
      case .string(let text) = expression.arguments[0].value,
      text.text == "level"
    {
      return true
    }
  }
  return liveExpressionHasEffects(expression, spec, &visited) { expression in
    if expression.operation == .apply, let symbol = expression.symbol {
      let name = symbol.definition?.name ?? symbol.name
      if name == "TLCGet", expression.arguments.count == 1,
        case .string(let text) = expression.arguments[0].value,
        text.text == "level"
      {
        return true
      }
    }
    return false
  }
}

private func liveIsReadingLevel(_ formula: LiveExpr, _ spec: Specification) -> Bool {
  for expression in liveGetCheckedExpressions(formula) {
    var visited = Set<ObjectIdentifier>()
    if liveExpressionReadsLevel(expression, spec, &visited) { return true }
  }
  return false
}

private func liveIsSharingResults(_ formula: LiveExpr, _ spec: Specification) -> Bool {
  for expression in liveGetCheckedExpressions(formula) {
    var visited = Set<ObjectIdentifier>()
    if liveExpressionHasEffects(expression, spec, &visited, { _ in false }) { return false }
  }
  return true
}

final class LiveLivenessContext {
  final class Expansion {
    var state: State?
    var isTaken = false
    var hasFailedStep = false
    var enabled: ContiguousArray<UInt8>
    var stepCounts: [ObjectIdentifier: Int] = [:]
    var firstSteps: [ObjectIdentifier: Int] = [:]
    var indexes: [ObjectIdentifier: Int] = [:]

    init(count: Int) {
      enabled = ContiguousArray<UInt8>(repeating: 0, count: count)
    }
  }

  let spec: Specification
  let atoms: LiveAtoms
  let liveAtoms: [LiveExpr]
  let takers: [[Action]]
  let enabledTakers: [ObjectIdentifier: [EnabledTaker]]
  let firstTakers: [Action?]
  let firstActions: Set<ObjectIdentifier>
  let expansion: Expansion
  var currentSource: LiveSource?

  init(
    spec: Specification, atoms: LiveAtoms, liveAtoms: [LiveExpr], takers: [[Action]],
    enabledTakers: [ObjectIdentifier: [EnabledTaker]], firstTakers: [Action?],
    firstActions: Set<ObjectIdentifier>, expansion: Expansion
  ) {
    self.spec = spec
    self.atoms = atoms
    self.liveAtoms = liveAtoms
    self.takers = takers
    self.enabledTakers = enabledTakers
    self.firstTakers = firstTakers
    self.firstActions = firstActions
    self.expansion = expansion
  }

  func setSource(_ source: LiveSource?) {
    currentSource = source
  }

  func startExpansion(_ state: State) {
    if expansion.state === state { return }
    expansion.state = state
    expansion.hasFailedStep = false
    for position in 0..<expansion.enabled.count { expansion.enabled[position] = 0 }
    expansion.stepCounts.removeAll()
  }

  func holds(_ position: Int, _ state: State, _ next: State) throws -> Bool {
    let atom = liveAtoms[position]
    if expansion.isTaken && state === expansion.state && !takers[position].isEmpty {
      return expansion.enabled[position] == 1
    }
    if let first = firstTakers[position], case .action = atom.kind,
      expansion.isTaken, state === expansion.state,
      expansion.stepCounts[ObjectIdentifier(first)] == 1,
      let nextIndex = expansion.indexes[ObjectIdentifier(next)],
      expansion.firstSteps[ObjectIdentifier(first)] == nextIndex
    {
      return try !liveIsUnchangedStep(atom, state, next, spec)
    }
    let savedLevel = CheckSession.current.level
    if let source = currentSource {
      CheckSession.current.level = state === source.state ? source.level : source.level + 1
    }
    defer { CheckSession.current.level = savedLevel }
    if case .action = atom.kind {
      return try atoms.holdsAction(atom, state, next)
    }
    return try atoms.holdsState(atom, state)
  }
}

final class LiveLivenessChecker {
  let spec: Specification
  let properties: [LiveTemporalProperty]
  let temporals: [LiveTemporalProperty]
  let solutions: [LiveSolution]
  let context: LiveLivenessContext
  let graph: LiveGraph

  var branches: Int { graph.branches }
  var hasSafety: Bool { !properties.isEmpty }
  var isTakingSteps: Bool { context.takers.contains { !$0.isEmpty } }

  init(
    properties: [LiveTemporalProperty], temporals: [LiveTemporalProperty], spec: Specification,
    createWriter: ((Bool) throws -> LivenessWriter)? = nil,
    getGraphState: ((Int, State, Int) throws -> GraphState)? = nil,
    allowsEmptySolutions: Bool = false,
    getFingerprint: ((LiveSuccessor) throws -> UInt64)? = nil,
    getLevel: ((Int) -> Int)? = nil,
    fingerprintView: ((State) throws -> Void)? = nil,
    forEachActionSuccessors: ((LiveSource, ([LiveSuccessor]) throws -> Void) throws -> Void)? = nil,
    actions: [Action]? = nil
  ) throws {
    self.spec = spec
    self.properties = properties
    self.temporals = temporals
    let formula = try liveFormula(properties: properties, temporals: temporals, spec: spec)
    let solutions = try getLiveSolutions(formula)
    if solutions.isEmpty && !allowsEmptySolutions {
      throw ConfigError(Code.liveFormulaTautology)
    }
    self.solutions = solutions
    let atoms = liveInterpretedAtoms(spec)
    let liveAtoms = liveGetLiveAtoms(solutions)
    let (takers, enabledTakers, firstTakers) = liveGetStepTakers(liveAtoms, actions, spec)
    let firstActions = Set(firstTakers.compactMap { $0 }.map { ObjectIdentifier($0) })
    let expansion = LiveLivenessContext.Expansion(count: liveAtoms.count)
    let context = LiveLivenessContext(
      spec: spec, atoms: atoms, liveAtoms: liveAtoms, takers: takers,
      enabledTakers: enabledTakers, firstTakers: firstTakers, firstActions: firstActions,
      expansion: expansion)
    self.context = context
    let fingerprintOf: (LiveSuccessor) throws -> UInt64 =
      getFingerprint ?? { try $0.state.getFingerprint() }
    let search = LiveGraphSearch(
      getFingerprint: fingerprintOf,
      getLevel: getLevel ?? { _ in 0 },
      isChargedSame: nil,
      fingerprintView: fingerprintView,
      forEachActionSuccessors: forEachActionSuccessors ?? { _, _ in },
      getGraphState: getGraphState)
    let evaluation = LiveEvaluation(
      holds: { position, state, next in try context.holds(position, state, next) },
      holdsStep: nil,
      isShared: liveIsSharingResults(formula, spec),
      isLevelRead: liveIsReadingLevel(formula, spec),
      isSame: liveSameState,
      setSource: { context.setSource($0) })
    self.graph = try LiveGraph(
      solutions: solutions, evaluation: evaluation, search: search,
      isAcceptingFound: true, createWriter: createWriter)
  }

  func addInitialState(_ index: Int, _ state: State) throws {
    try graph.addInitialState(index, state)
  }

  func addState(
    _ index: Int, _ state: State, _ successors: LiveSuccessorList, isExpanded: Bool
  ) throws -> LiveLasso? {
    context.startExpansion(state)
    context.expansion.isTaken =
      isExpanded && !context.expansion.hasFailedStep
      && successors.items.allSatisfy { $0.action != nil }
    if context.expansion.isTaken && !context.firstActions.isEmpty {
      for successor in successors.items {
        context.expansion.indexes[ObjectIdentifier(successor.state)] = successor.index
        if let action = successor.action,
          context.firstActions.contains(ObjectIdentifier(action))
        {
          context.expansion.firstSteps[ObjectIdentifier(action)] = successor.index
        }
      }
    }
    let result = try graph.addState(index, state, successors, false)
    context.expansion.isTaken = false
    context.expansion.firstSteps.removeAll()
    context.expansion.indexes.removeAll()
    guard let result, let last = result.path.last else { return nil }
    return LiveLasso(
      prefix: Array(result.path.dropLast()), cycle: [last],
      isCycleConstrained: liveGraphIsCycleConstrained(result.solution))
  }

  func takeStep(_ state: State, _ next: State, _ action: Action) throws {
    context.startExpansion(state)
    if context.expansion.hasFailedStep { return }
    let key = ObjectIdentifier(action)
    if context.firstActions.contains(key) {
      context.expansion.stepCounts[key, default: 0] += 1
    }
    guard let enabled = context.enabledTakers[key] else { return }
    do {
      for taker in enabled {
        if try !liveIsUnchangedStep(taker.atom, state, next, spec) {
          context.expansion.enabled[taker.position] = 1
        }
      }
    } catch let error as EvaluationError {
      _ = error
      context.expansion.hasFailedStep = true
    }
  }

  func storeSuccessors(_ index: Int, _ state: State, _ list: LiveSuccessorList) throws {
    try graph.storeSuccessors(index, state, list)
  }

  func storeState(_ pending: Int, _ index: Int) {
    graph.storeState(pending, index)
  }

  func getStateCounts() -> [Int] { graph.getStateCounts() }

  func findViolation() throws -> LiveLasso? {
    try graph.findViolation()
  }

  func getViolatedProperties(states: [State], path: [Int], cycleStart: Int) throws -> [String] {
    var names: [String] = []
    let values = path.map { states[$0] }
    for property in properties {
      let expr = try toLiveExpression(property.expression, property.context, spec)
      let value = try evaluateLiveOnLasso(
        expr, values, cycleStart, 0, spec, LiveLassoCache())
      if !value && !names.contains(property.name) {
        names.append(property.name)
      }
    }
    return names
  }

  func getViolatedProperties(
    states: [State], path: [Int], cycleStart: Int,
    onFailure: (EvaluationError) -> Void
  ) throws -> [String] {
    var names: [String] = []
    let values = path.map { states[$0] }
    for property in properties {
      let expr = try toLiveExpression(property.expression, property.context, spec)
      do {
        let value = try evaluateLiveOnLasso(
          expr, values, cycleStart, 0, spec, LiveLassoCache())
        if !value && !names.contains(property.name) {
          names.append(property.name)
        }
      } catch let error as EvaluationError {
        onFailure(error)
      }
    }
    return names
  }
}
