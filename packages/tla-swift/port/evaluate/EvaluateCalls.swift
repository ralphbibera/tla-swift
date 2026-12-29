/// tla-ts src/evaluate.ts, lines 3291-3383, 3428-3484, 3819-4020, 4401-4477

func evaluateLocalIdentifier(_ name: String, _ expression: Expression, _ context: Context) throws
  -> Value
{
  let binding = lookupScope(context.scope, name)
  if case .value(let value)? = binding { return value.value }
  if case .thunk(let thunk)? = binding {
    return context.next === nullState && !thunk.isReleased
      ? try evaluateThunkAfresh(thunk, context)
      : try forceThunk(thunk, context)
  }
  if case .operator(let `operator`)? = binding {
    if getArity(`operator`) == 0 {
      return try callOperatorWithValues(`operator`, ValueArray(), context)
    }
    throw TlaEvaluationError("Operator \(name) is used without arguments")
  }
  let global = try findGlobalName(name, context.environment)
  if case .variable(let index)? = global {
    guard let value = context.state?.getAssigned(index) else {
      throw createUnassignedError(name, expression)
    }
    return value
  }
  if case .value(let value)? = global { return value }
  if case .definition(let definition)? = global {
    return try getDefinitionEvaluator(definition, context.environment)(context)
  }
  let builtin = context.environment.builtins.get(
    context.environment.substitutions.get(name) ?? name)
  if let builtin, builtin.arity == 0 { return try builtin.evaluate(ValueArray(), context) }
  throw createUndefinedError(name, expression)
}

func getReevaluatedDefinitions(_ definitions: [Definition], _ environment: Environment)
  -> ReevaluatedDefinitions
{
  return ReevaluatedDefinitions(
    impure: OrderedSet(
      definitions
        .filter { definition in
          environment.coverage != nil
            || isImpureDefinition(definition, environment, .reevaluated)
            || isDefinitionVarying(definition, environment)
        }
        .map { ObjectIdentifier($0) }),
    streamed: OrderedSet(
      definitions
        .filter { definition in isDefinitionStreamed(definition, environment) }
        .map { ObjectIdentifier($0) }),
    isFunctionRebuilt: true)
}

// TLC's SubstInNode binds a LET instance's substitute to a new LazyValue at each entry, and TLC evaluates the OpDefNodes the instanced body calls at each call.
func getUncachedDefinitions(_ definitions: [Definition], _ environment: Environment) -> OrderedSet<
  ObjectIdentifier
> {
  return OrderedSet(
    definitions
      .filter { definition in
        isCalledCopy(definition)
          || (definition.isLetSubstitute != nil
            && (environment.coverage != nil
              || isDefinitionVarying(definition, environment)))
      }
      .map { ObjectIdentifier($0) })
}

func isImpure(_ environment: Environment) -> Bool {
  return environment.facts.definitions.contains { definition in
    isImpureDefinition(definition, environment)
  }
}

func isReplayed(_ definition: Definition, _ environment: Environment) throws -> Bool {
  return !(try hasStartupValue(definition, environment))
}

func hasReplayedDefinition(_ environment: Environment) throws -> Bool {
  return try environment.facts.getReplayedDefinitions().contains { definition in
    try isReplayed(definition, environment)
  }
}

func hasReplayedConstant(_ environment: Environment) throws -> Bool {
  return try environment.facts.getReplayedDefinitions().contains { definition in
    try !(definition.kind == .operatorDef && definition.params.count > 0)
      && isConstantLevel(definition, environment)
      && isReplayed(definition, environment)
  }
}

func hasReplayedStartupValue(_ environment: Environment) throws -> Bool {
  return try environment.facts.getReplayedDefinitions().contains { definition in
    if let startup = try getStartupValue(definition, environment) {
      return hasLazyPart(startup)
    }
    return false
  }
}

func hasRepeatedEffects(_ environment: Environment) -> Bool {
  return environment.facts.definitions.contains { definition in
    isImpureDefinition(definition, environment, .repeated)
  }
}

func toNextContext(_ context: Context) -> Context {
  return Context(
    environment: context.environment,
    scope: context.scope,
    state: context.next,
    next: nullState,
    isKeepLazy: context.isKeepLazy,
    isPrimed: true)
}

// TLC evaluates the first side of UNCHANGED, [A]_e and <A>_e with s1 as TLCState.Empty.
func toEmptyContext(_ context: Context) -> Context {
  return Context(
    environment: context.environment,
    scope: context.scope,
    state: context.state,
    next: nil,
    isKeepLazy: context.isKeepLazy)
}

func evaluateWithNextState(
  _ coverage: Coverage,
  _ nextState: NextStateMode,
  _ evaluator: Evaluator,
  _ context: Context
) throws -> Value {
  let outer = coverage.nextState
  coverage.nextState = nextState
  defer { coverage.nextState = outer }
  return try evaluator(context)
}

func compileUnchanged(
  _ evaluator: @escaping Evaluator,
  _ expression: Expression,
  _ environment: Environment
) -> Evaluator {
  let coverage = environment.coverage
  if let coverage {
    return { context in
      return .boolean(
        try isReceiverEqual(
          try evaluateWithNextState(
            coverage, .empty, evaluator, toEmptyContext(context)),
          try evaluator(toNextContext(context))))
    }
  }
  let evaluateUnchanged: Evaluator = { context in
    return .boolean(
      try isReceiverEqual(
        try evaluator(toEmptyContext(context)), try evaluator(toNextContext(context))))
  }
  // The tracing replay evaluates the subscript, whose tuple TLC names in the frames.
  let variables: [UnchangedVariable]?
  if environment.callStack != nil {
    variables = nil
  } else {
    variables = getUnchangedVariables(expression, environment)
  }
  guard let variables else { return evaluateUnchanged }
  let indexes = variables.map { $0.index }
  return { context in
    if let result = try isUnchangedState(indexes, context.state, context.next) {
      return .boolean(result)
    }
    return try evaluateUnchanged(context)
  }
}

func getEvaluator(_ expression: Expression, _ environment: Environment) throws -> Evaluator {
  if let cached = environment.evaluators.get(expression) { return cached }
  let compiled = try compile(expression, environment)
  let callStack = environment.callStack
  let frames = callStack != nil ? substitutionFrames.get(expression) : nil
  let traced: Evaluator
  if let callStack, !untracedExpressions.has(expression) {
    traced = traceEvaluator(expression, compiled, environment, callStack)
  } else {
    traced = compiled
  }
  let framed: Evaluator
  if let callStack, let frames {
    framed = traceFrames(expression, frames, traced, callStack)
  } else {
    framed = traced
  }
  let evaluator: Evaluator
  if let coverage = environment.coverage {
    evaluator = getCoverageEvaluator(expression, framed, coverage)
  } else {
    evaluator = framed
  }
  environment.evaluators.set(expression, evaluator)
  return evaluator
}

func getBoundEvaluator(
  _ expression: Expression,
  _ environment: Environment,
  _ getBody: (Expression, Environment) throws -> Evaluator
) throws -> Evaluator {
  let isBound =
    expression.kind == .letIn && environment.boundSubstitutions.lets.has(expression)
  let entry = isBound ? expression.body! : expression
  let body = try getBody(entry, environment)
  let definitions = isBound ? getBoundDefinitions(expression, environment) : []
  return definitions.isEmpty
    ? body
    : { context in
      try body(withScope(context, bindDefinitions(definitions, context)))
    }
}

func getEntryEvaluator(_ expression: Expression, _ environment: Environment) throws -> Evaluator {
  if environment.callStack != nil || environment.coverage != nil {
    return try getEvaluator(expression, environment)
  }
  if let compiled = environment.entryEvaluators.get(expression) { return compiled }
  let evaluator = try getBoundEvaluator(expression, environment, getEvaluator)
  environment.entryEvaluators.set(expression, evaluator)
  return evaluator
}

func getInterpretedEntryEvaluator(_ expression: Expression, _ environment: Environment) throws
  -> Evaluator
{
  if environment.callStack != nil || environment.coverage != nil {
    return try getEvaluator(expression, environment)
  }
  if let cached = environment.entryEvaluators.get(expression) { return cached }
  return try getBoundEvaluator(expression, environment, getEvaluator)
}

func evaluate(_ expression: Expression, _ context: Context) throws -> Value {
  try checkEngineStack()
  return try getEntryEvaluator(expression, context.environment)(context)
}

func compileIdentifier(_ expression: Expression, _ environment: Environment) throws -> Evaluator {
  let substitute = environment.boundSubstitutions.references.get(expression)
  if isStoredSubstitute(substitute, environment) {
    return try compileIdentifier(substitute!, environment)
  }
  let name = expression.name!
  let global: GlobalName?
  if isLocallyResolved(expression) {
    global = nil
  } else {
    global = try findGlobalName(name, environment)
  }
  if let global {
    switch global {
    case .variable(let index):
      return { context in
        guard let value = context.state?.getAssigned(index) else {
          throw createUnassignedError(name, expression)
        }
        return value
      }
    case .value(let value):
      return { _ in value }
    case .definition(let definition):
      var compiled: Evaluator?
      let evaluateDefinition: Evaluator = { context in
        if compiled == nil { compiled = getDefinitionEvaluator(definition, environment) }
        return try compiled!(context)
      }
      let called = getCalledBody(expression, definition.body, environment)
      if called == nil { return evaluateDefinition }
      var calledBody: Evaluator?
      return { context in
        if context.scope == nil { return try evaluateDefinition(context) }
        if let startup = try getStartupValue(definition, environment) { return startup }
        if calledBody == nil {
          calledBody = try getEntryEvaluator(called!, environment)
        }
        return try calledBody!(context)
      }
    }
  }
  if expression.resolution?.isSelf == true {
    return { context in
      if case .value(let binding)? = lookupScope(context.scope, name), binding.isSelf {
        return binding.value
      }
      throw createUndefinedError(name, expression)
    }
  }
  let coverage = environment.coverage
  // TLC's Tool#evalAppl evaluates a LazyValue afresh where s1 is TLCState.Null.
  let local: Evaluator
  if let coverage {
    local = { context in
      let binding = lookupScope(context.scope, name)
      if case .thunk(let thunk)? = binding {
        if thunk.isReleased {
          return try evaluateLocalIdentifier(name, expression, context)
        }
        if context.next === nullState {
          return try evaluateCoveredThunk(thunk, context, coverage)
        }
        return try forceThunk(thunk, context)
      }
      return try evaluateLocalIdentifier(name, expression, context)
    }
  } else {
    local = { context in
      try evaluateLocalIdentifier(name, expression, context)
    }
  }
  if !environment.boundSubstitutions.calls.has(expression) { return local }
  return { context in
    let binding = lookupScope(context.scope, name)
    var called: Expression?
    if case .thunk(let thunk)? = binding {
      called = getCalledBody(expression, thunk.expression, environment)
    } else if case .operator(let `operator`)? = binding, case .closure(let closure) = `operator` {
      called = getCalledBody(expression, closure.body, environment)
    }
    if called == nil { return try local(context) }
    return try evaluate(called!, context)
  }
}

func isValueArgument(_ argument: Expression, _ environment: Environment) -> Bool {
  if argument.kind == .lambda || argument.kind == .operatorReference { return false }
  if argument.kind != .identifier || isLocallyResolved(argument) { return true }
  let `operator` = resolveGlobalOperator(argument.name!, environment)
  return `operator` == nil || getArity(`operator`!) == 0
}

func getLazyArgument(_ innerArgument: Expression, _ context: Context) -> OperatorValue {
  return OperatorValue(
    name: "argument",
    arity: 0,
    javaClass: .opLambdaValue,
    expression: innerArgument,
    call: { _ in try evaluate(innerArgument, context) })
}

func getLazyArguments(_ args: [Expression], _ context: Context) -> ValueArray {
  return ValueArray(args.map { argument in .object(getLazyArgument(argument, context)) })
}

func compileBuiltinCall(_ builtin: Builtin, _ args: [Expression], _ environment: Environment) throws
  -> Evaluator
{
  if builtin.isLazy {
    if let evaluateLazy = builtin.evaluateLazy {
      return { context in try evaluateLazy(args, context) }
    }
    return { context in
      try builtin.evaluate(getLazyArguments(args, context), context)
    }
  }
  if let unary = builtin.evaluateUnary, args.count == 1, isValueArgument(args[0], environment) {
    let operand = try getEvaluator(args[0], environment)
    return { context in try unary(try operand(context)) }
  }
  let binary = builtin.evaluateBinary
  let isBinary =
    args.count == 2
    && isValueArgument(args[0], environment)
    && isValueArgument(args[1], environment)
  if let binary, isBinary {
    let left = try getEvaluator(args[0], environment)
    let right = try getEvaluator(args[1], environment)
    return { context in try binary(try left(context), try right(context)) }
  }
  let evaluateArguments = compileBuiltinArguments(args, environment)
  return { context in try builtin.evaluate(try evaluateArguments(context), context) }
}

func compileArgumentScope(
  _ closure: Closure,
  _ args: [Expression],
  _ environment: Environment
) throws -> (Context, Scope?) throws -> Scope? {
  if args.count != closure.params.count {
    return { _, _ in
      throw createArityError(closure, args.count)
    }
  }
  let params = closure.params
  let binders = try args.enumerated().map { index, argument -> ArgumentBinder? in
    if params[index].arity == 0 {
      return try compileArgumentBinder(argument, environment)
    }
    if argument.kind != .identifier || isLocallyResolved(argument) { return nil }
    let `operator` = resolveGlobalOperator(argument.name!, environment)
    guard case .closure(let closure)? = `operator`,
      getCalledBody(argument, closure.body, environment) == nil
    else { return nil }
    let binding: ScopeBinding = .operator(
      .closure(
        Closure(
          name: closure.name, params: closure.params, body: closure.body, scope: closure.scope,
          site: createCodeSite(closure.body), definition: closure.definition)))
    return { _ in binding }
  }
  return { context, outer in
    var scope = outer
    for index in 0..<args.count {
      let binder = binders[index]
      let binding: ScopeBinding
      if let binder {
        binding = try binder(context)
      } else {
        binding = .operator(try evaluateOperatorArgument(args[index], context))
      }
      scope = Scope(name: params[index].name, binding: binding, parent: scope)
    }
    return scope
  }
}

func compileClosureCall(
  _ closure: Closure,
  _ args: [Expression],
  _ environment: Environment,
  _ called: Expression?
) throws -> Evaluator {
  if called == nil,
    environment.callStack == nil,
    environment.coverage == nil,
    closure.scope == nil,
    closure.params.count == 2,
    closure.params[0].arity == 1,
    closure.params[1].arity == 0,
    args.count == 2,
    args[0].kind == .identifier,
    !isLocallyResolved(args[0]),
    !environment.boundSubstitutions.references.has(args[0]),
    !environment.bodyValues.has(closure.body),
    closure.body.kind == .apply,
    closure.body.operatorName == closure.params[0].name,
    closure.body.args.count == 1,
    closure.body.args[0].kind == .identifier,
    closure.body.args[0].name == closure.params[1].name
  {
    let target = resolveGlobalOperator(args[0].name!, environment)
    if case .closure(let target)? = target, target.scope == nil, target.params.count == 1,
      target.params[0].arity == 0
    {
      return try compileClosureCall(target, [args[1]], environment, nil)
    }
  }
  let bindArguments = try compileArgumentScope(closure, args, environment)
  var body: Evaluator?
  let call: Evaluator = { context in
    try checkEngineStack()
    if body == nil {
      let tail: TailStep?
      if environment.callStack != nil || environment.coverage != nil {
        tail = nil
      } else {
        tail = try compileTailCalls(closure.name, closure.body, environment)
      }
      if let tail {
        body = { bodyContext in try evaluateTailCalls(closure, tail, bodyContext) }
      } else {
        body = try getEntryEvaluator(closure.body, environment)
      }
    }
    return try body!(
      Context(
        environment: environment,
        scope: try bindArguments(context, closure.scope),
        state: context.state,
        next: context.next,
        isKeepLazy: context.isKeepLazy,
        isPrimed: context.isPrimed))
  }
  if called == nil { return call }
  var calledBody: Evaluator?
  return { context in
    let scope = context.scope
    if scope == nil { return try call(context) }
    if calledBody == nil {
      calledBody = try getEntryEvaluator(called!, environment)
    }
    return try calledBody!(
      Context(
        environment: environment,
        scope: try bindArguments(context, scope),
        state: context.state,
        next: context.next,
        isKeepLazy: context.isKeepLazy,
        isPrimed: context.isPrimed))
  }
}
