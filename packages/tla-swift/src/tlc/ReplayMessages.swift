/// tla-ts src/tlc/replay.ts, lines 142-143, 152-152, 172-480

func getExpressionItem(_ item: ActionItem) throws -> ExpressionItem {
  switch item {
  case .bound(let bound):
    return ExpressionItem(
      kind: .predicate,
      expression: bound.expression,
      scope: try bound.bindings.getScopeAt(bound.position),
      node: bound.node,
      frameDepth: bound.frameDepth,
      rest: bound.position > 1
        ? .bound(
          BoundItem(
            expression: bound.expression, bindings: bound.bindings, position: bound.position - 1,
            node: bound.node, frameDepth: bound.frameDepth, rest: bound.rest))
        : bound.rest)
  case .expression(let expression):
    return expression
  }
}

func withFrame<Result>(_ replay: Replay, _ expression: Expression, _ run: () throws -> Result)
  throws
  -> Result
{
  guard let callStack = replay.callStack else { return try run() }
  let isEntered = callStack.expressions.last === expression
  let frames = isEntered ? [] : substitutionFrames.get(expression) ?? []
  let isTraced = !untracedExpressions.has(expression)
  callStack.expressions.append(contentsOf: frames)
  if isTraced { callStack.expressions.append(expression) }
  let outerSets = setTrace.sets
  let outerCallStack = setTrace.callStack
  let sets = outerSets ?? ValueArray()
  let depth = sets.length
  setTrace.sets = sets
  setTrace.callStack = callStack
  defer {
    if !callStack.isFrozen {
      callStack.expressions.removeLast(frames.count + (isTraced ? 1 : 0))
    }
    sets.items.removeSubrange(depth...)
    setTrace.sets = outerSets
    setTrace.callStack = outerCallStack
  }
  do {
    return try run()
  } catch {
    try freezeCallStack(callStack, sets.slice(depth).items.map { Optional($0) }, error)
    throw error
  }
}

func getNode(_ replay: Replay, _ node: Int, _ expression: Expression) -> Int {
  if let coverage = replay.coverage, node >= 0 {
    return getCoverageNode(coverage, node, expression)
  }
  return -1
}

func runAt<Result>(_ replay: Replay, _ node: Int, _ run: () throws -> Result) throws -> Result {
  if let coverage = replay.coverage {
    return try runAtCoverageNode(coverage, node, run)
  }
  return try run()
}

func evaluateAt(_ replay: Replay, _ node: Int, _ expression: Expression, _ context: Context) throws
  -> Value
{
  try runAt(replay, node, { try evaluate(expression, context) })
}

func evaluateOperatorAt(
  _ replay: Replay, _ node: Int, _ expression: Expression, _ context: Context
) throws -> Value {
  defer {
    let coverage = replay.coverage
    if let coverage, getCoverageSite(coverage, expression).isCovered {
      var item = node
      while item != -1 {
        coverage.primary[item] -= 1
        item = coverage.prefixes[item]
      }
    }
  }
  return try evaluateAt(replay, node, expression, context)
}

func getContext(_ replay: Replay, _ scope: Scope?, _ partial: State) -> Context {
  replay.isInit
    ? Context(
      environment: replay.environment, scope: scope, state: partial, next: nil, isNaming: true)
    : Context(
      environment: replay.environment, scope: scope, state: replay.current, next: partial,
      isNaming: true)
}

func getEmptyState(_ environment: Environment) -> State {
  State.unassignedState(environment.variables.count)
}

func assign(_ partial: State, _ index: Int, _ value: Value) -> State {
  let copy = partial.slice()
  copy.setAssigned(index, value)
  return copy
}

func getPrefix(_ expression: Expression, _ count: Int) -> Expression {
  let first = expression.operands[0].location
  let range = expression.location.range
  let end = getItem(expression.prefixEnds, count - 2)
  let location: SourceLocation
  if let range, let end {
    location = Point(line: first.line, column: first.column, range: withRangeEnd(range, end))
  } else {
    location = expression.location
  }
  let copy = expression.copy()
  copy.operands = Array(expression.operands.prefix(count))
  copy.location = location
  return copy
}

func getPrefixNode(_ replay: Replay, _ node: Int) -> Int {
  if let coverage = replay.coverage {
    return getItem(coverage.prefixes, node) ?? -1
  }
  return -1
}

private func getIdentifierName(_ expression: Expression) -> String? {
  expression.kind == .identifier ? expression.name : nil
}

// TLC's Spec#collectPrimedLocs ignores the substitutions of an instance it enters.
func getNamedOccurrence(_ expression: Expression, _ frames: [Expression]) -> (
  name: String, expression: Expression
)? {
  let substitution = substitutedExpressions.get(expression)
  if let substitution, !frames.contains(where: { $0 === substitution.frame }) { return nil }
  guard let name = getSubstitutedName(expression) else { return nil }
  return (name: name, expression: getSubstitutedOccurrence(expression) ?? expression)
}

private func bindLetDefinitions(
  _ environment: Environment, _ expression: Expression, _ scope: Scope?
) -> Scope? {
  bindDefinitions(
    expression.definitions,
    Context(environment: environment, scope: scope, state: nil, next: nil))
}

func resolveEnteredOperator(_ name: String, _ environment: Environment) -> Operator? {
  environment.constants.has(name) ? nil : resolveGlobalOperator(name, environment)
}

func getVariable(
  _ environment: Environment,
  _ expression: Expression,
  _ scope: Scope?,
  _ frames: [Expression]? = nil
) throws -> Int? {
  if let frames, let occurrence = getNamedOccurrence(expression, frames) {
    return environment.variableIndex.get(occurrence.name)
  }
  if expression.kind == .label {
    return try getVariable(environment, expression.body!, scope, frames)
  }
  if expression.kind == .letIn {
    return try getVariable(
      environment,
      expression.body!,
      bindLetDefinitions(environment, expression, scope),
      frames)
  }
  if expression.kind == .apply && expression.resolution?.isSubstitute == true {
    let closure = getSubstituteClosure(expression, scope)
    guard let closure else { return nil }
    return try getVariable(
      environment,
      closure.body,
      try bindOperatorArguments(
        closure, expression.args,
        Context(environment: environment, scope: scope, state: nil, next: nil)),
      frames)
  }
  guard let name = getIdentifierName(expression) else {
    if expression.kind == .enabledVariable, let enabledName = expression.name {
      return environment.variableIndex.get(enabledName)
    }
    return nil
  }
  let binding = lookupScope(scope, name)
  if let binding, case .thunk(let thunk) = binding {
    return try getVariable(environment, thunk.expression, thunk.scope, frames)
  }
  if let binding, case .value = binding { return nil }
  let index: Int? = binding == nil ? environment.variableIndex.get(name) : nil
  if let index { return index }
  let operatorValue: Operator?
  if let binding {
    if case .operator(let value) = binding {
      operatorValue = value
    } else {
      operatorValue = nil
    }
  } else {
    operatorValue = resolveEnteredOperator(name, environment)
  }
  if case .closure(let closure)? = operatorValue, closure.params.count == 0 {
    return try getVariable(environment, closure.body, closure.scope, frames)
  }
  return nil
}

func getPrimedVariable(
  _ environment: Environment,
  _ expression: Expression,
  _ scope: Scope?,
  _ frames: [Expression]? = nil
) throws -> Int? {
  if expression.kind == .prime {
    return try getVariable(environment, expression.expression!, scope, frames)
  }
  if expression.kind == .label {
    return try getPrimedVariable(environment, expression.body!, scope, frames)
  }
  if expression.kind == .letIn {
    return try getPrimedVariable(
      environment,
      expression.body!,
      bindLetDefinitions(environment, expression, scope),
      frames)
  }
  guard let name = getIdentifierName(expression) else { return nil }
  let binding = lookupScope(scope, name)
  if let binding, case .thunk(let thunk) = binding {
    return try getPrimedVariable(environment, thunk.expression, thunk.scope, frames)
  }
  if let binding, case .value = binding { return nil }
  let operatorValue: Operator?
  if let binding {
    if case .operator(let value) = binding {
      operatorValue = value
    } else {
      operatorValue = nil
    }
  } else {
    operatorValue = resolveEnteredOperator(name, environment)
  }
  if case .closure(let closure)? = operatorValue, closure.params.count == 0 {
    return try getPrimedVariable(environment, closure.body, closure.scope, frames)
  }
  return nil
}

private func getComputation(_ run: RunKind) -> String {
  run.isInit ? "initial states" : run.isEnabled ? "ENABLED" : "next states"
}

private func setRunExitCode(_ run: RunKind, _ error: TlaEvaluationError) -> TlaEvaluationError {
  run.isInit || run.isEnabled ? error : setExitCode(error, ExitStatus.error)
}

func createRunError(_ run: RunKind, _ message: String) -> TlaEvaluationError {
  setRunExitCode(run, TlaEvaluationError(message))
}

func createBoundValueError(_ run: RunKind, _ expression: Expression, _ value: Value) throws
  -> TlaEvaluationError
{
  setRunExitCode(
    run, TlaBoundValueError(getExpectedBooleanMessage(run, try formatValue(value), expression)))
}

func getRelationMessage(_ run: RunKind, _ expression: Expression) -> String {
  let node = describeNode(expression)
  return run.isEnabled
    ? "Attempted to compute ENABLED on a non-boolean expression.\n\(node)"
    : "The \(run.isInit ? "init" : "next") state relation is not a boolean expression.\n\(node)"
}

func getIfConditionMessage(_ run: RunKind, _ value: Value, _ expression: Expression) -> String {
  let kind = getKindString(value)
  let range = describeRange(expression)
  if run.isEnabled {
    return
      "In computing ENABLED, a non-boolean expression(\(kind)) was used as the guard condition of an IF.\n\(range)"
  }
  return
    "In computing \(getComputation(run)), a non-boolean expression (\(kind)) was used as the condition of an IF.\(run.isInit ? "\n" : "")\(range)"
}

func getNotEnumerableMessage(_ run: RunKind, _ expression: Expression) -> String {
  run.isEnabled
    ? "The right side of \\IN is not enumerable.\n\(describeRange(expression))"
    : "In computing \(getComputation(run)), the right side of \\IN is not enumerable.\n\(describeRange(expression))"
}

func getNonFunctionMessage(_ run: RunKind, _ value: Value, _ expression: Expression) -> String {
  "In computing \(getComputation(run)), a non-function (\(getKindString(value))) was applied as a function.\n\(describeRange(expression))"
}

func getFunctionResultMessage(_ run: RunKind, _ expression: Expression) -> String {
  "In computing \(getComputation(run)), TLC expected a boolean expression,\nbut didn't find one.\n\(describeRange(expression))"
}

func getCaseGuardMessage(_ run: RunKind, _ value: Value, _ body: Expression) -> String {
  "In computing \(getComputation(run)), a non-boolean expression\(run.isEnabled ? "" : " ")(\(getKindString(value))) was used as a guard condition of a CASE.\n\(describeNode(body))"
}

func getCaseOtherMessage(_ run: RunKind, _ expression: Expression) -> String {
  "In computing \(getComputation(run)), TLC encountered a CASE with no conditions true.\n\(describeRange(expression))"
}

func getImpliesConditionMessage(_ run: RunKind, _ value: Value, _ expression: Expression) -> String
{
  let kind = getKindString(value)
  let range = describeRange(expression)
  if run.isInit {
    return "In computing initial states of a predicate of form P => Q, P was \(kind)\n.\(range)"
  }
  return run.isEnabled
    ? "While computing ENABLED of an expression of the form P => Q, P was \(kind).\n\(range)"
    : "In computing next states of a predicate of the form P => Q, P was\n\(kind).\n\(range)"
}

private let coreOperatorNames: Set<String> = Set(coreOperators.map { $0.name })

private func isBuiltInOperation(_ expression: Expression) -> Bool {
  expression.kind == .apply
    ? coreOperatorNames.contains(expression.operatorName!)
    : expression.kind != .identifier && !literalKinds.contains(expression.kind)
}

private func getExpectedBooleanMessage(_ run: RunKind, _ found: String, _ expression: Expression)
  -> String
{
  "In computing \(getComputation(run)), TLC expected a boolean expression,\nbut instead found \(found).\n\(describeNode(expression))"
}

func holdsValue(_ run: RunKind, _ expression: Expression, _ value: Value, _ isWalked: Bool = true)
  throws -> Bool
{
  if case .boolean(let truth) = value { return truth }
  let message: String
  if isWalked && literalKinds.contains(expression.kind) {
    message = getRelationMessage(run, expression)
  } else {
    message = getExpectedBooleanMessage(
      run,
      try formatValue(value),
      isWalked
        ? expression
        : (run.initPredicates?.get(ObjectIdentifier(expression))
          ?? getSubstitutedOccurrence(expression)
          ?? getActionPredicate(expression)))
  }
  if run.isInit && isWalked && isBuiltInOperation(expression) {
    throw TlaUncodedError(message)
  }
  throw createRunError(run, message)
}

// TLC looks up an unassigned variable as its declaration and prints that as the value it found.
func createUnassignedConjunctError(
  _ environment: Environment, _ run: RunKind, _ expression: Expression, _ index: Int
) -> TlaEvaluationError {
  let range = getItem(environment.variableLocations, index)?.range
  let declaration = range != nil ? formatRange(range!) : "Unknown location"
  return createRunError(run, getExpectedBooleanMessage(run, declaration, expression))
}

// Deviation from TLC: Tool#getNextStates0 takes its all-assigned path when warnings are on, though its comment says off, so it evaluates UNCHANGED as a boolean and doesn't warn.
func findChangedVariable(
  _ variables: [UnchangedVariable], _ partial: State, _ current: State
) throws -> UnchangedVariable? {
  for variable in variables {
    let assigned = partial.getAssigned(variable.index)
    let value = current.getAssigned(variable.index)
    if let assigned, let value, !(try isEqualLikeTlc(value, assigned)) { return variable }
  }
  return nil
}

func isAssignedShortcut(_ environment: Environment, _ run: RunKind) -> Bool {
  !run.isEnabled && (run.isInit || environment.runtime.isWarningEnabled)
}
