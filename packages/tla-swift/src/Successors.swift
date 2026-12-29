/// tla-ts src/successors.ts

func getContext(_ run: SuccessorRun, _ scope: Scope?, _ partial: State) -> Context {
  run.isInit
    ? Context(environment: run.environment, scope: scope, state: partial, next: nil, isNaming: true)
    : Context(
      environment: run.environment, scope: scope, state: run.current, next: partial, isNaming: true)
}

func holds(_ run: SuccessorRun, _ expression: Expression, _ context: Context) throws -> Bool {
  try holdsValue(run.kind, expression, try evaluate(expression, context))
}

// TLC's enabledUnchanged compares the next value with the current one, where processUnchanged compares the current value with the next.
func isUnchangedLikeTlc(_ run: SuccessorRun, _ value: Value, _ assigned: Value) throws -> Bool {
  try run.isEnabled ? isEqualLikeTlc(assigned, value) : isEqualLikeTlc(value, assigned)
}

func holdsUnchanged(_ run: SuccessorRun, _ unchanged: Expression, _ context: Context) throws
  -> HeldUnchanged
{
  do {
    return .held(try holds(run, unchanged, context))
  } catch let error as TlaUnassignedError where run.isEnabled {
    return .unassigned(error)
  }
}

func toEmptyNextContext(_ context: Context) -> Context {
  Context(environment: context.environment, scope: context.scope, state: context.next, next: nil)
}

private func evaluatePrimed(_ expression: Expression, _ context: Context) throws -> Value {
  let runtime = context.environment.runtime
  let outerControl = runtime.evalControl
  runtime.evalControl = .primed
  defer { runtime.evalControl = outerControl }
  return try evaluate(expression, context)
}

func holdsEnabledUnchanged(_ expression: Expression, _ context: Context) throws -> HeldUnchanged {
  do {
    let before = try evaluate(expression, toEmptyContext(context))
    let after = try evaluatePrimed(expression, toEmptyNextContext(context))
    return .held(try isReceiverEqual(before, after))
  } catch let error as TlaUnassignedError {
    return .unassigned(error)
  }
}

func evaluateCached(
  _ evaluators: EvaluatorCache, _ index: Int, _ expression: Expression, _ context: Context
) throws -> Value {
  if context.environment.callStack != nil || context.environment.coverage != nil {
    return try evaluate(expression, context)
  }
  let evaluator = try evaluators.get(index, expression, context.environment)
  return try evaluator(context)
}

@inline(__always) func getCachedEntryEvaluator(
  _ cached: inout Evaluator?, _ expression: Expression, _ environment: Environment
) throws -> Evaluator {
  if let existing = cached { return existing }
  let compiled = try getEntryEvaluator(expression, environment)
  cached = compiled
  return compiled
}

func isAssignmentOperator(_ op: String) -> Bool {
  op == "=" || op == "\\in" || op == "\\subseteq"
}

func getRunner(_ expression: Expression, _ environment: Environment, _ isInit: Bool) throws
  -> Runner
{
  let runners = isInit ? environment.initRunners : environment.nextRunners
  if let cached = runners.get(expression) { return cached }
  let deterministic = try compileAction(expression, environment, isInit)
  let random = isInit ? nil : try compileRandomAction(expression, environment)
  let runner: Runner
  if let random {
    runner = { run, scope, partial, action, isFixed, onComplete in
      try (run.generator != nil ? random : deterministic)(
        run, scope, partial, action, isFixed, onComplete)
    }
  } else {
    runner = deterministic
  }
  runners.set(expression, runner)
  return runner
}

func getAssignableIndex(_ target: Expression, _ environment: Environment, _ isInit: Bool) -> Int? {
  getStaticVariableIndex(target, environment, !isInit)
}

func isMembershipStep(_ expression: Expression, _ environment: Environment) -> Bool {
  guard expression.kind == .apply, expression.operatorName == "\\in",
    let target = getItem(expression.args, 0),
    getAssignableIndex(target, environment, false) != nil,
    let value = getItem(expression.args, 1)
  else { return false }
  return !isActionLevel(value, environment)
}

func getRuntimeVariableIndex(
  _ expression: Expression, _ scope: Scope?, _ partial: State, _ run: SuccessorRun, _ isPrimed: Bool
) throws -> Int? {
  if expression.kind == .prime && isPrimed {
    return try getRuntimeVariableIndex(expression.expression!, scope, partial, run, false)
  }
  if expression.kind == .label {
    return try getRuntimeVariableIndex(expression.body!, scope, partial, run, isPrimed)
  }
  if expression.kind == .letIn {
    let letScope = bindDefinitions(expression.definitions, getContext(run, scope, partial))
    return try getRuntimeVariableIndex(expression.body!, letScope, partial, run, isPrimed)
  }
  if expression.kind == .apply && expression.resolution?.isSubstitute == true {
    guard let closure = getSubstituteClosure(expression, scope) else { return nil }
    let callScope = try bindOperatorArguments(
      closure, expression.args, getContext(run, scope, partial))
    return try getRuntimeVariableIndex(closure.body, callScope, partial, run, isPrimed)
  }
  if expression.kind != .identifier {
    return expression.kind == .enabledVariable && !isPrimed
      ? run.environment.variableIndex.get(expression.name!)
      : nil
  }
  let name = expression.name!
  let binding = lookupScope(scope, name)
  if case .thunk(let thunk)? = binding, !thunk.isReleased {
    return try getRuntimeVariableIndex(thunk.expression, thunk.scope, partial, run, isPrimed)
  }
  if case .operator(.closure(let local))? = binding, local.params.isEmpty {
    return try getRuntimeVariableIndex(local.body, local.scope, partial, run, isPrimed)
  }
  if binding != nil { return nil }
  if let index = run.environment.variableIndex.get(name) { return isPrimed ? nil : index }
  guard let definition = getZeroArityBody(name, run.environment) else { return nil }
  return try getRuntimeVariableIndex(definition.body, nil, partial, run, isPrimed)
}

func isPossiblyAssignable(_ target: Expression, _ isInit: Bool) -> Bool {
  target.kind == .letIn
    || (target.kind == .identifier && (isInit || isLocallyResolved(target)))
    || (target.kind == .apply && target.resolution?.isSubstitute == true)
    || (!isInit && target.kind == .prime)
}

private let actionKinds: Set<ExpressionKind> = [
  .label, .selection, .and, .or, .exists, .forall, .ifThenElse, .caseOf, .letIn, .unchanged,
  .boxAction, .angleAction, .functionApplication,
]

func isGuard(_ expression: Expression, _ environment: Environment, _ isInit: Bool) -> Bool {
  if actionKinds.contains(expression.kind) { return false }
  if expression.kind == .identifier {
    let name = expression.name!
    return (!isInit && environment.variableIndex.has(name)) || environment.constants.has(name)
  }
  if expression.kind != .apply { return true }
  let op = expression.operatorName!
  if op == "=>" { return false }
  if isAssignmentOperator(op), let target = getItem(expression.args, 0) {
    if isPossiblyAssignable(target, isInit) { return false }
    if getAssignableIndex(target, environment, isInit) != nil { return false }
  }
  if isLocallyResolved(expression) { return false }
  let definition = environment.definitions.get(environment.substitutions.get(op) ?? op)
  return definition == nil && environment.builtins.has(op)
}

let noNames: Set<String> = []

func getReadLocals(_ expression: Expression, _ bound: Set<String>) -> [String]? {
  if isLocallyResolved(expression) {
    guard expression.kind == .identifier else { return nil }
    let name = expression.name!
    return bound.contains(name) ? [] : [name]
  }
  var names: [String] = []
  var isReadOnly = true
  forEachChild(expression) { child, childNames in
    let childLocals =
      isReadOnly
      ? getReadLocals(child, childNames.isEmpty ? bound : bound.union(childNames))
      : []
    if let childLocals {
      names.append(contentsOf: childLocals)
    } else {
      isReadOnly = false
    }
  }
  return isReadOnly ? names : nil
}

func hasBranches(
  _ expression: Expression, _ environment: Environment, _ visited: OrderedSet<ObjectIdentifier>
) -> Bool {
  if expression.kind == .or || expression.kind == .exists { return true }
  let name =
    expression.kind == .identifier
    ? expression.name
    : expression.kind == .apply ? expression.operatorName : nil
  let definition =
    isLocallyResolved(expression) ? nil : name.flatMap { getDefinition($0, environment) }
  if let definition, !visited.has(ObjectIdentifier(definition)) {
    visited.add(ObjectIdentifier(definition))
    if hasBranches(definition.body, environment, visited) { return true }
  }
  return getChildren(expression).contains { hasBranches($0, environment, visited) }
}

func isEnabledUnlikeSteps(_ expression: Expression, _ environment: Environment) -> Bool {
  let analysis = EnabledUnlikeSteps(environment)
  analysis.addAssigned(expression, OrderedMap(), OrderedSet())
  return analysis.isUnlike(expression, OrderedMap())
}

private final class EnabledUnlikeSteps {
  let environment: Environment

  init(_ environment: Environment) {
    self.environment = environment
  }

  func isValue(_ operand: Expression) -> Bool {
    (operand.kind == .apply && operand.operatorName == "="
      && getItem(operand.args, 0).flatMap { getAssignableIndex($0, environment, false) } != nil)
      || (operand.kind == .unchanged
        && getUnchangedVariables(operand.expression!, environment) != nil)
      || isGuard(operand, environment, false)
  }

  func getCalled(_ inner: Expression, _ locals: OrderedMap<String, Definition>) -> Definition? {
    let name =
      inner.kind == .identifier ? inner.name : inner.kind == .apply ? inner.operatorName : nil
    guard let name, !isValue(inner) else { return nil }
    return isLocallyResolved(inner) ? locals.get(name) : getDefinition(name, environment)
  }

  func getCalledLocals(_ inner: Expression, _ locals: OrderedMap<String, Definition>)
    -> OrderedMap<String, Definition>
  {
    isLocallyResolved(inner) ? locals : OrderedMap()
  }

  func getParts(_ inner: Expression) -> [Expression] {
    switch inner.kind {
    case .and: return inner.operands.filter { !isValue($0) }
    case .or: return inner.operands
    case .exists, .forall, .letIn, .label: return [inner.body!]
    case .ifThenElse: return [inner.consequent!, inner.alternative!]
    case .caseOf: return inner.arms.map(\.body) + (inner.other.map { [$0] } ?? [])
    case .selection: return [inner.expression!]
    case .angleAction, .boxAction: return [inner.action!]
    default: return []
    }
  }

  func getLocals(_ inner: Expression, _ locals: OrderedMap<String, Definition>)
    -> OrderedMap<String, Definition>
  {
    if inner.kind != .letIn { return locals }
    let result = locals.copy()
    for definition in inner.definitions { result.set(definition.name, definition) }
    return result
  }

  func isBranching(
    _ inner: Expression, _ locals: OrderedMap<String, Definition>,
    _ seen: OrderedSet<ObjectIdentifier>
  ) -> Bool {
    if inner.kind == .or || inner.kind == .exists || inner.kind == .boxAction
      || inner.kind == .functionApplication
    {
      return true
    }
    let called = getCalled(inner, locals)
    if called == nil && inner.kind == .apply && isLocallyResolved(inner) && !isValue(inner) {
      return true
    }
    if let called, !seen.has(ObjectIdentifier(called)) {
      seen.add(ObjectIdentifier(called))
      if isBranching(called.body, getCalledLocals(inner, locals), seen) { return true }
    }
    let innerLocals = getLocals(inner, locals)
    return getParts(inner).contains { isBranching($0, innerLocals, seen) }
  }

  private var assigned: Set<Int> = []

  func addAssigned(
    _ inner: Expression, _ locals: OrderedMap<String, Definition>,
    _ seen: OrderedSet<ObjectIdentifier>
  ) {
    let isAssignment = inner.kind == .apply && isAssignmentOperator(inner.operatorName!)
    let target = isAssignment ? getItem(inner.args, 0) : nil
    if let target, let index = getAssignableIndex(target, environment, false) {
      assigned.insert(index)
      return
    }
    if let target, isPossiblyAssignable(target, false) {
      for entry in environment.variableIndex.entries { assigned.insert(entry.value) }
    }
    if let called = getCalled(inner, locals), !seen.has(ObjectIdentifier(called)) {
      seen.add(ObjectIdentifier(called))
      addAssigned(called.body, getCalledLocals(inner, locals), seen)
    }
    let innerLocals = getLocals(inner, locals)
    for part in inner.kind == .and ? inner.operands : getParts(inner) {
      addAssigned(part, innerLocals, seen)
    }
  }

  func getAssignedUnchanged(_ unchanged: Expression, _ isEnabled: Bool) -> [UnchangedVariable] {
    getUnchangedVariables(unchanged, environment, isEnabled)?.filter { assigned.contains($0.index) }
      ?? []
  }

  // TLC's Tool#enabledUnchanged warns about the first changed variable in its own order, which can differ from the step's.
  func isWarningUnlike(_ unchanged: Expression) -> Bool {
    let enabledOrder = getAssignedUnchanged(unchanged, true)
    return getAssignedUnchanged(unchanged, false).enumerated().contains { position, variable in
      variable.expression !== getItem(enabledOrder, position)?.expression
    }
  }

  private let visited = OrderedSet<ObjectIdentifier>()

  func isUnlike(_ inner: Expression, _ locals: OrderedMap<String, Definition>) -> Bool {
    let unchanged =
      inner.kind == .unchanged
      ? inner.expression
      : inner.kind == .boxAction ? inner.subscript : nil
    // TLC's Tool#enabledUnchanged checks a tuple's elements in its own order, so ENABLED can fail on one the step never reaches.
    if let unchanged, getUnchangedVariables(unchanged, environment) == nil { return true }
    if let unchanged, isWarningUnlike(unchanged) { return true }
    if inner.kind == .and
      && inner.operands.contains(where: {
        $0.kind == .unchanged && isWarningUnlike($0.expression!)
      })
    {
      return true
    }
    if inner.kind == .and
      && inner.operands.dropFirst().contains(where: {
        !isValue($0) && isBranching($0, locals, OrderedSet())
      })
    {
      return true
    }
    if let called = getCalled(inner, locals), !visited.has(ObjectIdentifier(called)) {
      visited.add(ObjectIdentifier(called))
      if isUnlike(called.body, getCalledLocals(inner, locals)) { return true }
    }
    let innerLocals = getLocals(inner, locals)
    return getParts(inner).contains { isUnlike($0, innerLocals) }
  }
}

private func isStateOnlyExpression(
  _ expression: Expression, _ environment: Environment, _ isInit: Bool
) -> Bool {
  if isInit || isActionLevel(expression, environment) { return false }
  return getReadLocals(expression, noNames)?.isEmpty == true
}

func toConjunct(_ expression: Expression, _ environment: Environment, _ isInit: Bool) throws
  -> Conjunct
{
  if expression.kind == .enabledVariable {
    return try toConjunct(expression.substitution!, environment, isInit)
  }
  if expression.kind == .apply && expression.operatorName == "=",
    let target = getItem(expression.args, 0),
    let index = getAssignableIndex(target, environment, isInit),
    let value = getItem(expression.args, 1)
  {
    return .assign(
      expression: expression, index: index, value: value,
      isAction: !isStateOnlyExpression(value, environment, isInit))
  }
  if !isInit && expression.kind == .unchanged {
    let variables = getUnchangedVariables(expression.expression!, environment)
    let enabledVariables = getUnchangedVariables(expression.expression!, environment, true)
    if let variables, let enabledVariables {
      return .unchanged(
        expression: expression, variables: variables, enabledVariables: enabledVariables)
    }
  }
  if isGuard(expression, environment, isInit) {
    return .guard(
      expression: expression, isAction: !isStateOnlyExpression(expression, environment, isInit))
  }
  return .branch(expression: expression, runner: try getRunner(expression, environment, isInit))
}

func getHoistedGuards(_ expression: Expression, _ environment: Environment)
  -> (names: [String], guards: [Expression], rest: [Expression])?
{
  guard expression.bounds.count >= 2, let body = expression.body, body.kind == .and else {
    return nil
  }
  let names = expression.bounds.compactMap { $0.pattern.kind == .name ? $0.pattern.name : nil }
  if names.count != expression.bounds.count { return nil }
  let innerNames = Set(names.dropLast())
  let operands = body.operands
  let index = operands.firstIndex { operand in
    if getReadVariables(operand, environment) == nil { return true }
    if hasBranches(operand, environment, OrderedSet()) { return true }
    guard let readLocals = getReadLocals(operand, noNames) else { return true }
    return readLocals.contains { innerNames.contains($0) }
  }
  let count = index ?? operands.count
  if count == 0 { return nil }
  return (names, Array(operands.prefix(count)), Array(operands.dropFirst(count)))
}
