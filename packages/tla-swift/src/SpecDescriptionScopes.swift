/// tla-ts src/spec-description.ts, lines 123-426

func toLocationValue(_ location: SourceLocation) throws -> FunctionValue {
  let range = location.range ?? builtinRange
  return try createTlcRecord([
    (TlaString.get("beginLine"), .number(range.start.line)),
    (TlaString.get("beginColumn"), .number(range.start.column)),
    (TlaString.get("endLine"), .number(range.end.line)),
    (TlaString.get("endColumn"), .number(range.end.column)),
    (TlaString.get("module"), .string(TlaString.get(range.module))),
  ])
}

func toActionValue(_ action: SpecAction, _ coverage: Value? = nil) throws -> FunctionValue {
  var fields: [(TlaString, Value)] = [
    (TlaString.get("name"), .string(TlaString.get(action.name))),
    (TlaString.get("location"), .object(try toLocationValue(action.location))),
  ]
  if let coverage {
    fields.append((TlaString.get("coverage"), coverage))
  }
  if action.parameters.count > 0 {
    fields.append(
      (
        TlaString.get("context"),
        .object(try createTlcRecord(action.parameters.map { (TlaString.get($0.0), $0.1) }))
      ))
    fields.append(
      (
        TlaString.get("parameters"),
        .object(createTuple(ValueArray(action.parameters.map { .string(TlaString.get($0.0)) })))
      ))
  }
  return try createTlcRecord(fields)
}

func createAction(_ name: String, _ expression: Expression, _ scope: Scope? = nil) -> SpecAction {
  SpecAction(
    name: name, location: expression.location, head: nil, body: nil, parameters: [], context: [],
    expression: expression, scope: scope)
}

func getConstantContext(_ environment: Environment, _ scope: Scope?) -> Context {
  Context(environment: environment, scope: scope, state: nil, next: nil)
}

func getSplitContext(_ environment: Environment, _ scope: Scope?) -> Context {
  Context(environment: environment, scope: scope, state: emptyState, next: nil)
}

func getSplitElements(_ bounds: [Bound], _ environment: Environment, _ scope: Scope?) throws
  -> [ElementList]
{
  let context = getSplitContext(environment, scope)
  return try mapBoundValues(
    bounds,
    { set in try evaluate(set, context) },
    { value, set in try getContextElements(value, set, environment.runtime.version) })
}

// Tool#getActionsAppl reads the level SANY gives each argument, which is constant for TLCGet.
func hasConstantArguments(_ args: [Expression], _ scope: Scope?, _ environment: Environment) throws
  -> Bool
{
  try args.allSatisfy { argument in
    try getSanyLevel(argument, scope, environment) == constantLevel
  }
}

func getOperatorName(_ expression: Expression) -> String? {
  if expression.kind == .identifier { return expression.name }
  if expression.kind == .apply { return expression.operatorName }
  return nil
}

// Tool#getActionsAppl names an action by the operator it applies, even one TLC implements, and declares it where the standard module defines the operator.
func getStandardDefinition(_ name: String, _ environment: Environment) throws -> Definition? {
  guard let module = getStandardModule(name),
    let source = getSanyStandardModuleText(module, environment.runtime.version)
  else { return nil }
  let definition = try parseModule(source).definitions.first { $0.name == name }
  return definition?.kind == .operatorDef ? definition : nil
}

func getArguments(_ expression: Expression) -> [Expression] {
  expression.kind == .apply ? expression.args : []
}

func getLocalDefinition(_ expression: Expression, _ scope: Scope?) -> Definition? {
  isLocallyResolved(expression)
    ? getLetDefinition(getOperatorName(expression), scope) : nil
}

func getDefinitionRanges(_ definition: Definition?) -> (head: SourceRange?, body: SourceRange?)? {
  guard let definition, definition.kind == .operatorDef else { return nil }
  return (head: definition.head, body: definition.body.location.range)
}

func resolveClosure(
  _ expression: Expression,
  _ scope: Scope?,
  _ environment: Environment
) -> Closure? {
  guard let name = getOperatorName(expression) else { return nil }
  if isLocallyResolved(expression) {
    let binding = lookupScope(scope, name)
    if case .operator(.closure(let closure))? = binding { return closure }
    return nil
  }
  if environment.constants.has(name) || environment.variableIndex.has(name) { return nil }
  let `operator` = resolveGlobalOperator(name, environment)
  if case .closure(let closure)? = `operator` { return closure }
  return nil
}

func isConstantValue(_ definition: Definition?, _ environment: Environment) throws -> Bool {
  guard let definition, definition.kind == .operatorDef else { return false }
  if definition.body.kind == .number || definition.body.kind == .string { return false }
  if definition.params.count != 0 { return false }
  if environment.evaluatedSubstitutes.has(definition) { return false }
  return try hasStartupValue(definition, environment)
}

func getCalledDefinition(
  _ expression: Expression,
  _ scope: Scope?,
  _ environment: Environment
) -> Definition? {
  isLocallyResolved(expression)
    ? getLocalDefinition(expression, scope)
    : getDefinition(getOperatorName(expression) ?? "", environment)
}

func isConstantDefinition(
  _ closure: Closure,
  _ expression: Expression,
  _ scope: Scope?,
  _ environment: Environment
) throws -> Bool {
  let definition = getCalledDefinition(expression, scope, environment)
  guard let definition, definition.body === closure.body else { return false }
  if try !hasLookupValue(definition, environment) { return false }
  // TLC's lookup gives a name the configuration substitutes the substitute's OpDefNode, not its value.
  return isLocallyResolved(expression)
    || !environment.substitutions.has(getOperatorName(expression) ?? "")
}

func specGetThunk(_ expression: Expression, _ scope: Scope?) -> Thunk? {
  if expression.kind != .identifier || !isLocallyResolved(expression) { return nil }
  let binding = lookupScope(scope, expression.name!)
  if case .thunk(let thunk)? = binding { return thunk }
  return nil
}

func unwrapBinding(
  _ expression: Expression,
  _ scope: Scope?,
  _ environment: Environment
) throws -> (expression: Expression, scope: Scope?)? {
  if expression.kind == .letIn {
    return (
      expression: expression.body!,
      scope: try bindLetDefinitions(expression, scope, environment)
    )
  }
  guard let thunk = specGetThunk(expression, scope) else { return nil }
  return (expression: thunk.expression, scope: thunk.scope)
}

func getCallScope(
  _ called: Closure,
  _ expression: Expression,
  _ scope: Scope?,
  _ environment: Environment
) throws -> Scope? {
  if expression.kind == .apply {
    return try bindOperatorArguments(
      called, expression.args, getConstantContext(environment, scope))
  }
  return called.scope
}

func getBoundValues(_ names: [String], _ scope: Scope?) -> [(String, Value)] {
  var values: [(String, Value)] = []
  for name in names {
    if case .value(let binding)? = lookupScope(scope, name) {
      values.append((name, binding.value))
    }
  }
  return values
}

func getStepName(_ action: SpecAction) -> String? {
  action.name == unnamedAction ? nil : action.name
}

// TLC's Action#getParameters counts an operator argument's OpLambdaValue as a value.
func getParameters(_ closure: Closure?, _ scope: Scope?) -> [(String, Value)] {
  var parameters: [(String, Value)] = []
  for param in closure?.params ?? [] {
    let binding = lookupScope(scope, param.name)
    if case .value(let value)? = binding {
      parameters.append((param.name, value.value))
    } else if case .operator(.value(let operatorValue))? = binding {
      parameters.append((param.name, .object(operatorValue)))
    }
  }
  return parameters
}

// Deviation from TLC: getActionsAppl binds an OpLambdaValue that holds TLCState.Empty, so a LAMBDA that SANY levels constant through Naturals' a * b == TRUE fails to read a variable.
func bindSplitArguments(
  _ called: Closure,
  _ args: [Expression],
  _ scope: Scope?,
  _ environment: Environment
) throws -> Scope? {
  var current = called.scope
  for (index, argument) in args.enumerated() {
    let param = called.params[index]
    let context = getSplitContext(environment, scope)
    let binding: ScopeBinding =
      param.arity > 0
      ? .operator(.value(try evaluateOperatorValue(argument, context)))
      : .value(ValueBinding(value: try evaluate(argument, context), argument: nil, isSelf: false))
    current = Scope(name: param.name, binding: binding, parent: current)
  }
  return current
}

private func isSplitInItself(_ closure: SplitClosure?) -> Bool {
  var bodies = Set<ObjectIdentifier>()
  var current = closure
  while let item = current {
    if bodies.contains(ObjectIdentifier(item.closure.body)) { return true }
    bodies.insert(ObjectIdentifier(item.closure.body))
    current = item.caller
  }
  return false
}

// Deviation from TLC: Tool#getActionsAppl catches a stack overflow at every level of a Next that calls itself, so one that calls itself twice hangs TLC.
func tryCollect<Result>(
  _ collect: () throws -> Result,
  _ fallback: () throws -> Result,
  _ closure: SplitClosure? = nil
) throws -> Result {
  do {
    return try collect()
  } catch {
    if error is TlaError || (isStackOverflow(error) && !isSplitInItself(closure)) {
      return try fallback()
    }
    throw error
  }
}

private func removeArgumentSuffix(_ name: String) -> String {
  var index = name.endIndex
  var digits = 0
  while index > name.startIndex {
    let previous = name.index(before: index)
    let character = name[previous]
    if character < "0" || character > "9" { break }
    index = previous
    digits += 1
  }
  if digits > 0 && index > name.startIndex {
    let hash = name.index(before: index)
    if name[hash] == "#" { return String(name[..<hash]) }
  }
  return name
}

func getInstanceActions(
  _ instanceAction: InstanceAction,
  _ expression: Expression,
  _ scope: Scope?,
  _ called: Closure?,
  _ environment: Environment,
  _ context: [(String, Value)]
) throws -> [SpecAction] {
  let args = getArguments(expression)
  let callAction: () -> [SpecAction] = {
    return [
      SpecAction(
        name: instanceAction.name, location: expression.location, head: instanceAction.head,
        body: instanceAction.body, parameters: [], context: context, expression: expression,
        scope: scope)
    ]
  }
  if let called, try isConstantDefinition(called, expression, scope, environment) {
    return callAction()
  }
  if let called, args.count == 0 {
    return [
      SpecAction(
        name: instanceAction.name, location: instanceAction.location, head: instanceAction.head,
        body: instanceAction.body, parameters: [], context: context, expression: called.body,
        scope: called.scope)
    ]
  }
  guard let called else {
    return [
      SpecAction(
        name: instanceAction.name, location: instanceAction.location, head: instanceAction.head,
        body: instanceAction.body, parameters: [], context: context, expression: expression,
        scope: scope)
    ]
  }
  if try !hasConstantArguments(args, scope, environment) { return callAction() }
  return try tryCollect(
    {
      let boundScope = try bindSplitArguments(called, args, scope, environment)
      let parameters = getParameters(called, boundScope).map { parameter -> (String, Value) in
        (removeArgumentSuffix(parameter.0), parameter.1)
      }
      return [
        SpecAction(
          name: instanceAction.name, location: instanceAction.location, head: instanceAction.head,
          body: instanceAction.body, parameters: parameters, context: context + parameters,
          expression: called.body, scope: boundScope)
      ]
    },
    callAction)
}

func createRelationError(_ expression: Expression) -> TlaEvaluationError {
  setExitCode(
    TlaEvaluationError(
      "\(unexpectedException)The next state relation is not a boolean expression.\n\(describeNode(expression))"
    ),
    ExitStatus.error)
}
