/// tla-ts src/evaluate.ts, lines 2666-2850, 2890-3169

func findGlobalName(_ name: String, _ environment: Environment) throws -> GlobalName? {
  let variableIndex = environment.variableIndex.get(name)
  if let variableIndex { return .variable(index: variableIndex) }
  let constant = environment.constants.get(name)
  if let constant { return .value(value: constant) }
  let target = environment.substitutions.get(name)
  if let target {
    let substitute = environment.reevaluatedSubstitutes.get(name)
    if let substitute { return .definition(definition: substitute) }
    return try findGlobalName(target, environment)
  }
  let definition = environment.definitions.get(name)
  if let definition { return .definition(definition: definition) }
  let builtin = environment.builtins.get(name)
  if let builtin, builtin.arity == 0 && !builtin.isStateLevel && !builtin.isLazy {
    return .value(value: try builtin.evaluate(ValueArray(), nil))
  }
  return nil
}

func isStoredSubstitute(_ substitute: Expression?, _ environment: Environment) -> Bool {
  guard environment.coverage == nil, let substitute, substitute.kind == .identifier else {
    return false
  }
  return !isLocallyResolved(substitute)
    && environment.substitutions.has(substitute.name!)
    && !environment.reevaluatedSubstitutes.has(substitute.name!)
}

func getBoundDefinitions(_ expression: Expression, _ environment: Environment) -> [Definition] {
  environment.boundSubstitutions.lets.has(expression)
    ? expression.definitions.filter { definition in
      !isStoredSubstitute(definition.body, environment)
    }
    : expression.definitions
}

func getCalledBody(_ expression: Expression, _ body: Expression, _ environment: Environment)
  -> Expression?
{
  if body.kind != .letIn { return nil }
  guard let owners = environment.boundSubstitutions.calls.get(expression) else { return nil }
  let owner = environment.boundSubstitutions.lets.get(body)
  let isOwned = owner != nil && owners.contains { $0 === owner }
  return isOwned
    ? (getCalledBody(expression, body.body!, environment) ?? body.body!) : nil
}

func compileArgumentBinder(_ argument: Expression, _ environment: Environment) throws
  -> ArgumentBinder
{
  let isLiteral =
    (argument.kind == .string
      || (argument.kind == .number
        && (Int(exactly: argument.value).map { isTlcInteger($0) } ?? false)))
    && !(environment.coverage != nil && substitutedExpressions.has(argument))
  if isLiteral {
    let value: Value =
      argument.kind == .string
      ? .string(TlaString.get(argument.stringValue!)) : .number(Int(argument.value))
    let binding = ScopeBinding.value(
      ValueBinding(value: value, argument: argument, isSelf: false))
    return { _ in binding }
  }
  let coverage = environment.coverage
  if let coverage {
    return { context in
      .thunk(
        createThunk(
          argument, context, coverage.current == -1 ? nil : .node(coverage.current)))
    }
  }
  if argument.kind == .identifier && argument.resolution?.isSelf != true {
    let substitute = environment.boundSubstitutions.references.get(argument)
    if isStoredSubstitute(substitute, environment) {
      return try compileArgumentBinder(substitute!, environment)
    }
    let global: GlobalName?
    if isLocallyResolved(argument) {
      global = nil
    } else {
      global = try findGlobalName(argument.name!, environment)
    }
    // TLC's enabled enters an argument's LazyValue, so it reports a value where the argument was written.
    let runtime = environment.runtime
    if let global, case .value(let value) = global {
      let binding = ScopeBinding.value(
        ValueBinding(
          value: value, argument: environment.callStack != nil ? argument : nil, isSelf: false))
      if environment.callStack != nil { return { _ in binding } }
      let site: ThunkSite = .code(createCodeSite(argument))
      return { context in
        runtime.evalControl == .enabled
          ? .thunk(createThunk(argument, context, site)) : binding
      }
    }
    if global == nil && environment.callStack == nil {
      let site: ThunkSite = .code(createCodeSite(argument))
      return { context in
        let binding = lookupScope(context.scope, argument.name!)
        if let binding {
          if case .thunk = binding { return binding }
          if case .value = binding, runtime.evalControl != .enabled { return binding }
        }
        return .thunk(createThunk(argument, context, site))
      }
    }
  }
  let site: ThunkSite? = environment.callStack != nil ? nil : .code(createCodeSite(argument))
  return { context in .thunk(createThunk(argument, context, site)) }
}

func bindOperatorArguments(
  _ closure: Closure, _ args: [Expression], _ context: Context,
  _ binders: [ArgumentBinder]? = nil
) throws -> Scope? {
  if args.count != closure.params.count { throw createArityError(closure, args.count) }
  var scope = closure.scope
  for index in 0..<args.count {
    let param = closure.params[index]
    let binding: ScopeBinding
    if param.arity > 0 {
      binding = .operator(try evaluateOperatorArgument(args[index], context))
    } else {
      let binder: ArgumentBinder
      if let given = getItem(binders, index) {
        binder = given
      } else {
        binder = try compileArgumentBinder(args[index], context.environment)
      }
      binding = try binder(context)
    }
    scope = Scope(name: param.name, binding: binding, parent: scope)
  }
  return scope
}

func createCaseConditionError(_ condition: Expression, _ value: Value) -> TlaEvaluationError {
  TlaEvaluationError(
    "A non-boolean expression (\(getKindString(value))) was used as a condition of a CASE. \(describeNode(condition))"
  )
}

func decideCondition(_ context: Context, _ expression: Expression, _ value: Value) throws -> Bool {
  throw createConditionError(expression, value)
}

func decideCaseCondition(_ context: Context, _ condition: Expression, _ value: Value) throws
  -> Bool
{
  throw createCaseConditionError(condition, value)
}

func decideJunction(_ context: Context, _ expression: Expression, _ index: Int, _ value: Value)
  throws -> Bool
{
  throw createJunctionError(expression, index, value)
}

func createCaseExhaustedError(_ expression: Expression) -> TlaEvaluationError {
  TlaEvaluationError(
    "Attempted to evaluate a CASE with no conditions true.\n\(describeRange(expression))"
  )
}

func bindArgumentValues(_ callee: Closure, _ step: TailCallStep, _ context: Context) throws
  -> Scope?
{
  let args = step.expression.args
  if args.count != callee.params.count { throw createArityError(callee, args.count) }
  var scope = callee.scope
  for index in 0..<args.count {
    let param = callee.params[index]
    let argument = args[index]
    let binding: ScopeBinding
    if param.arity > 0 {
      binding = .operator(try evaluateOperatorArgument(argument, context))
    } else if argument.kind == .identifier || argument.kind == .string
      || argument.kind == .number
    {
      binding = try step.binders[index](context)
    } else {
      if step.values[index] == nil {
        step.values[index] = try getEntryEvaluator(argument, context.environment)
      }
      binding = .value(
        ValueBinding(
          value: try step.values[index]!(context), argument: nil, isSelf: false))
    }
    scope = Scope(name: param.name, binding: binding, parent: scope)
  }
  return scope
}

func hasLetDefinitionNamed(_ definitions: [Definition], _ name: String) -> Bool {
  for index in 0..<definitions.count {
    if definitions[index].name == name { return true }
  }
  return false
}

func withLetOperators(
  _ operators: OrderedMap<String, Definition>, _ expression: Expression
) -> OrderedMap<String, Definition> {
  let definitions = expression.definitions
  var updated: OrderedMap<String, Definition>? = nil
  for index in 0..<definitions.count {
    let definition = definitions[index]
    if definition.kind == .operatorDef && definition.params.count > 0 {
      if updated == nil { updated = operators.copy() }
      updated?.set(definition.name, definition)
    }
  }
  return updated ?? operators
}

func collectTailOperators(
  _ expression: Expression, _ name: String,
  _ operators: OrderedMap<String, Definition>,
  _ collected: OrderedMap<
    ObjectIdentifier, (`operator`: Definition, operators: OrderedMap<String, Definition>)
  >,
  _ visited: WeakSet<Definition>
) {
  if expression.kind == .ifThenElse {
    collectTailOperators(expression.consequent!, name, operators, collected, visited)
    collectTailOperators(expression.alternative!, name, operators, collected, visited)
    return
  }
  if expression.kind == .caseOf {
    for arm in expression.arms {
      collectTailOperators(arm.body, name, operators, collected, visited)
    }
    if let other = expression.other {
      collectTailOperators(other, name, operators, collected, visited)
    }
    return
  }
  if expression.kind == .letIn {
    if hasLetDefinitionNamed(expression.definitions, name) { return }
    collectTailOperators(
      expression.body!,
      name,
      withLetOperators(operators, expression),
      collected,
      visited)
    return
  }
  if operators.size == 0 || expression.kind != .apply { return }
  let operatorDef = operators.get(expression.operatorName!)
  guard let operatorDef, !visited.has(operatorDef) else { return }
  visited.add(operatorDef)
  collectTailOperators(operatorDef.body, name, operators, collected, visited)
  collected.set(ObjectIdentifier(operatorDef), (`operator`: operatorDef, operators: operators))
}

func compileTailStep(
  _ expression: Expression, _ name: String,
  _ operators: OrderedMap<String, Definition>,
  _ environment: Environment,
  _ entries: OrderedMap<ObjectIdentifier, TailStep?>,
  _ isRuntime: Bool
) throws -> TailStep? {
  if expression.kind == .ifThenElse {
    let consequent = try compileTailStep(
      expression.consequent!, name, operators, environment, entries, isRuntime)
    let alternative = try compileTailStep(
      expression.alternative!, name, operators, environment, entries, isRuntime)
    if consequent == nil && alternative == nil { return nil }
    let condition = try getEntryEvaluator(expression.condition!, environment)
    let consequentStep: TailStep
    if let consequent {
      consequentStep = consequent
    } else {
      consequentStep = .other(
        evaluator: try getEntryEvaluator(expression.consequent!, environment))
    }
    let alternativeStep: TailStep
    if let alternative {
      alternativeStep = alternative
    } else {
      alternativeStep = .other(
        evaluator: try getEntryEvaluator(expression.alternative!, environment))
    }
    return .ifThenElse(
      expression: expression,
      condition: condition,
      consequent: consequentStep,
      alternative: alternativeStep)
  }
  // A spec's CASE recursion nests as TLC's does, and overflows where the stack runs out.
  if expression.kind == .caseOf && isRuntime {
    let compile: (Expression) throws -> TailStep? = { body in
      try compileTailStep(body, name, operators, environment, entries, isRuntime)
    }
    let arms = try expression.arms.map { arm in try compile(arm.body) }
    let other: TailStep?
    if let otherExpression = expression.other {
      other = try compile(otherExpression)
    } else {
      other = nil
    }
    if arms.allSatisfy({ $0 == nil }) && other == nil { return nil }
    let orOther: (TailStep?, Expression) throws -> TailStep = { step, body in
      if let step { return step }
      return .other(evaluator: try getEntryEvaluator(body, environment))
    }
    let caseArms = try expression.arms.enumerated().map { index, arm in
      (
        source: arm.condition,
        condition: try getEntryEvaluator(arm.condition, environment),
        body: try orOther(arms[index], arm.body)
      )
    }
    let otherStep: TailStep?
    if let otherExpression = expression.other {
      otherStep = try orOther(other, otherExpression)
    } else {
      otherStep = nil
    }
    return .caseOf(expression: expression, arms: caseArms, other: otherStep)
  }
  if expression.kind == .letIn {
    if hasLetDefinitionNamed(expression.definitions, name) { return nil }
    let body = try compileTailStep(
      expression.body!,
      name,
      withLetOperators(operators, expression),
      environment,
      entries,
      isRuntime)
    let definitions = getBoundDefinitions(expression, environment)
    if let body {
      return .letIn(definitions: definitions, sites: getLetSites(definitions), body: body)
    }
    return nil
  }
  if expression.kind != .apply { return nil }
  let operatorDef = operators.get(expression.operatorName!)
  let entered: TailStep? =
    operatorDef == nil ? nil : (entries.get(ObjectIdentifier(operatorDef!)) ?? nil)
  if getKeyName(expression.operatorName!) != name && entered == nil { return nil }
  let binders = try expression.args.map { argument in
    try compileArgumentBinder(argument, environment)
  }
  let values = expression.args.map { _ in nil as Evaluator? }
  let evaluator = try getEntryEvaluator(expression, environment)
  let enteredStep: (body: Expression, step: TailStep)?
  if let operatorDef, let entered {
    enteredStep = (body: operatorDef.body, step: entered)
  } else {
    enteredStep = nil
  }
  return .call(
    TailCallStep(
      expression: expression, binders: binders, values: values, evaluator: evaluator,
      entered: enteredStep))
}

func compileTailCalls(_ name: String, _ body: Expression, _ environment: Environment) throws
  -> TailStep?
{
  let kind = body.kind
  if kind != .ifThenElse && kind != .caseOf && kind != .letIn && kind != .apply { return nil }
  let isRuntime = isRuntimeBody(body, environment)
  let collected = OrderedMap<
    ObjectIdentifier, (`operator`: Definition, operators: OrderedMap<String, Definition>)
  >()
  collectTailOperators(body, name, emptyTailOperators, collected, WeakSet())
  if collected.size == 0 {
    return try compileTailStep(
      body, name, emptyTailOperators, environment, emptyTailEntries, isRuntime)
  }
  let entries = OrderedMap<ObjectIdentifier, TailStep?>()
  for entry in collected.entries {
    let operatorDef = entry.value.`operator`
    entries.set(
      ObjectIdentifier(operatorDef),
      try compileTailStep(
        operatorDef.body, name, entry.value.operators, environment, entries, isRuntime))
  }
  return try compileTailStep(
    body, name, emptyTailOperators, environment, entries, isRuntime)
}

func isRuntimeBody(_ body: Expression, _ environment: Environment) -> Bool {
  environment.runtimeModules.has(body.location.range?.module ?? "")
}

func evaluateTailCalls(_ closure: Closure, _ body: TailStep, _ bodyContext: Context) throws
  -> Value
{
  var context = bodyContext
  var step = body
  let isRuntime = isRuntimeBody(closure.body, bodyContext.environment)
  let limit = isRuntime ? Int.max : tailCallLimit
  var turn = 0
  while turn < limit {
    switch step {
    case .ifThenElse(let expression, let condition, let consequent, let alternative):
      let value = try condition(context)
      guard case .boolean(let truth) = value else {
        throw createConditionError(expression, value)
      }
      step = truth ? consequent : alternative
    case .caseOf(let expression, let arms, let other):
      var arm: (source: Expression, condition: Evaluator, body: TailStep)? = nil
      for candidate in arms {
        let value = try candidate.condition(context)
        guard case .boolean(let truth) = value else {
          throw createCaseConditionError(candidate.source, value)
        }
        if truth {
          arm = candidate
          break
        }
      }
      if let arm {
        step = arm.body
      } else if let other {
        step = other
      } else {
        throw createCaseExhaustedError(expression)
      }
    case .letIn(let definitions, let sites, let bodyStep):
      context = withScope(
        context,
        bindDefinitions(definitions, context, nil, sites))
      step = bodyStep
    case .call(let call):
      let callee = resolveApplyOperator(call.expression, context)
      let entered = call.entered
      guard let callee, case .closure(let calleeClosure) = callee,
        calleeClosure.body === (entered?.body ?? closure.body)
      else {
        return try call.evaluator(context)
      }
      context = withScope(
        context,
        isRuntime
          ? try bindArgumentValues(calleeClosure, call, context)
          : try bindOperatorArguments(calleeClosure, call.expression.args, context, call.binders))
      step = entered?.step ?? body
      turn += entered == nil ? 1 : 0
    case .other(let evaluator):
      return try evaluator(context)
    }
  }
  throw createTailCallOverflow()
}

func createTailCallOverflow() -> EngineStackOverflow { EngineStackOverflow() }

func getTailCalls(_ closure: Closure, _ environment: Environment) throws -> TailStep? {
  if environment.callStack != nil || environment.coverage != nil { return nil }
  let site = closure.site
  if let site {
    if case .undecided = site.tail {
      if let compiled = try compileTailCalls(closure.name, closure.body, environment) {
        site.tail = .step(compiled)
      } else {
        site.tail = .none
      }
    }
    switch site.tail {
    case .step(let tail): return tail
    case .undecided, .none: return nil
    }
  }
  if closure.scope == nil && closure.name != "LAMBDA" {
    return try compileTailCalls(closure.name, closure.body, environment)
  }
  return nil
}

func bindUncachedArguments(_ closure: Closure, _ args: [Expression], _ context: Context) throws
  -> Scope?
{
  try bindOperatorArguments(
    closure,
    args,
    context,
    args.map { argument in
      { inner -> ScopeBinding in
        let thunk = createThunk(argument, inner, nil)
        thunk.isUncached = true
        return .thunk(thunk)
      }
    })
}

func callOperator(
  _ `operator`: Operator, _ args: [Expression], _ context: Context,
  _ binders: [ArgumentBinder]
) throws -> Value {
  switch `operator` {
  case .closure(let closure):
    let bodyContext = withScope(
      context, try bindOperatorArguments(closure, args, context, binders))
    let tail = try getTailCalls(closure, context.environment)
    if let tail {
      return try evaluateTailCalls(closure, tail, bodyContext)
    }
    return try evaluate(closure.body, bodyContext)
  case .value(let operatorValue):
    let values = ValueArray(try args.map { argument in try evaluate(argument, context) })
    if let callIn = operatorValue.callIn {
      return try callIn(values, context)
    }
    return try operatorValue.call(values)
  case .builtin(let builtin):
    if builtin.isLazy {
      if let evaluateLazy = builtin.evaluateLazy {
        return try evaluateLazy(args, context)
      }
      return try builtin.evaluate(getLazyArguments(args, context), context)
    }
    return try builtin.evaluate(try evaluateBuiltinArguments(args, context), context)
  }
}
