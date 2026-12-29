/// tla-ts src/evaluate.ts, lines 2274-2328, 2375-2447, 2468-2660

func isStateWithin(_ state: State?, _ cached: State?) throws -> Bool {
  if cached == nil || state === cached { return true }
  do {
    for index in 0..<cached!.length {
      let value = cached!.getAssigned(index)
      if value == nil { continue }
      if state == nil { return false }
      let current = state!.getAssigned(index)
      if current == nil { return false }
      if !(try valuesEqual(current!, value!)) { return false }
    }
    return true
  } catch {
    if error is TlaEvaluationError { return false }
    throw error
  }
}

// TLC's LazyValue#getCachedValue, which getNextStatesAppl asks before it enters an operator argument.
func hasCachedValue(_ thunk: Thunk, _ context: Context) throws -> Bool {
  if thunk.cache == nil { return false }
  if thunk.control != context.environment.runtime.evalControl { return false }
  if !(try isStateWithin(context.state, thunk.state)) { return false }
  if !(try isStateWithin(context.next, thunk.next)) { return false }
  return true
}

// forceThunk keeps this code inline, since V8 runs it up to 2% slower on LetInv when it calls a helper.
func evaluateCoveredThunk(_ thunk: Thunk, _ context: Context, _ coverage: Coverage) throws -> Value
{
  let node = thunk.site
  if case .node(let node) = node {
    return try runAtCoverageNode(
      coverage, node,
      {
        try evaluate(thunk.expression, withScope(context, thunk.scope))
      })
  }
  return try evaluate(thunk.expression, withScope(context, thunk.scope))
}

func evaluateThunkAfresh(_ thunk: Thunk, _ context: Context) throws -> Value {
  if let code = thunk.code {
    return try code(context)
  }
  if case .code(let codeSite) = thunk.site,
    context.environment.coverage == nil,
    context.environment.callStack == nil
  {
    if codeSite.evaluator == nil {
      codeSite.evaluator = try getEntryEvaluator(codeSite.expression, context.environment)
    }
    try checkEngineStack()
    return try codeSite.evaluator!(withScope(context, thunk.scope))
  }
  return try evaluate(thunk.expression, withScope(context, thunk.scope))
}

func readBinding(_ binding: ArgumentBinding, _ context: Context) throws -> Value {
  switch binding {
  case .value(let value):
    return value.value
  case .thunk(let thunk):
    let cache = thunk.cache
    if thunk.isReleased && cache != nil
      && thunk.control == context.environment.runtime.evalControl
      && isUnassigned(thunk.state)
      && isUnassigned(thunk.next)
    {
      return cache!
    }
    return context.next === nullState && !thunk.isReleased
      ? try evaluateThunkAfresh(thunk, context)
      : try forceThunk(thunk, context)
  }
}

func isUnassigned(_ state: State?) -> Bool {
  guard let state else { return true }
  for index in 0..<state.length {
    if state.getAssigned(index) != nil { return false }
  }
  return true
}

func forceThunk(_ thunk: Thunk, _ context: Context) throws -> Value {
  let cache = thunk.cache
  let control = context.environment.runtime.evalControl
  if try cache != nil
    && thunk.control == control
    && (thunk.isReleased || context.isPrimed != true)
    && (context.state === thunk.state || isStateWithin(context.state, thunk.state))
    && (context.next === thunk.next || isStateWithin(context.next, thunk.next))
    // TLC evaluates a LazyValue again under a state, so its CallStackTool replay sources a substitute's sets anew.
    && (context.environment.callStack == nil
      || !context.environment.definitionThunks.has(thunk))
    // TLC builds the function again at each reference, and outside KeepLazy evaluates each element.
    && !(thunk.isRebuilt && !context.isKeepLazy && cache!.kind == .lazyFunction)
  {
    return cache!
  }
  let isUncached = context.isPrimed == true && !thunk.isReleased
  let environment = context.environment
  let coverage = environment.coverage
  let site = thunk.site
  let value: Value
  if let code = thunk.code {
    value = try code(context)
  } else if let coverage, case .node(let node) = site {
    value = try runAtCoverageNode(
      coverage, node,
      {
        try evaluate(thunk.expression, withScope(context, thunk.scope))
      })
  } else if case .code(let codeSite) = site, coverage == nil, environment.callStack == nil {
    if codeSite.evaluator == nil {
      codeSite.evaluator = try getEntryEvaluator(codeSite.expression, environment)
    }
    value = try codeSite.evaluator!(withScope(context, thunk.scope))
  } else {
    value = try evaluate(thunk.expression, withScope(context, thunk.scope))
  }
  if isUncached { return value }
  if !thunk.isUncached && (!thunk.isStreamed || isSettledValue(value)) {
    thunk.cache = value
    thunk.state = context.state
    thunk.next = context.next
    thunk.control = control
  }
  if thunk.cache != nil && !thunk.isRebuilt
    && ((thunk.state == nil && thunk.next == nil)
      || (!thunk.isNamed && isUnassigned(thunk.state) && isUnassigned(thunk.next)))
  {
    thunk.isReleased = true
  }
  return value
}

// TLC reads a parameter again at each use, which evaluates its LazyValue again under a prime.
func isReadCached(_ binding: ScopeBinding?, _ value: Value, _ context: Context) -> Bool {
  if case .value = binding { return true }
  guard case .thunk(let thunk) = binding else { return false }
  return (thunk.isReleased || (context.isPrimed != true && context.next !== nullState))
    && (thunk.cache.map { $0 === value } ?? false)
    && thunk.control == context.environment.runtime.evalControl
    && (thunk.state == nil || thunk.state === context.state)
    && (thunk.next == nil || thunk.next === context.next)
}

func getDefinitionClosure(_ definition: Definition) -> Closure {
  Closure(
    name: definition.name, params: definition.params, body: definition.body, scope: nil, site: nil,
    definition: definition)
}

func resolveGlobalOperator(_ name: String, _ environment: Environment) -> Operator? {
  if let target = environment.substitutions.get(name) {
    return resolveGlobalOperator(target, environment)
  }
  if let definition = environment.definitions.get(name), definition.kind == .operatorDef {
    return .closure(getDefinitionClosure(definition))
  }
  if let builtin = environment.builtins.get(name) { return .builtin(builtin) }
  return nil
}

func resolveApplyOperator(_ expression: Expression, _ context: Context) -> Operator? {
  isLocallyResolved(expression)
    ? resolveOperator(expression.operatorName!, context)
    : (resolveGlobalOperator(expression.operatorName!, context.environment)
      ?? resolveOperator(expression.operatorName!, context))
}

func resolveOperator(_ name: String, _ context: Context) -> Operator? {
  let binding = lookupScope(context.scope, name)
  if let binding, case .operator(let `operator`) = binding { return `operator` }
  if binding != nil { return nil }
  return resolveGlobalOperator(name, context.environment)
}

func getArity(_ `operator`: Operator) -> Int {
  switch `operator` {
  case .closure(let closure): return closure.params.count
  case .builtin(let builtin): return builtin.arity
  case .value(let value): return value.arity
  }
}

func evaluateOperatorArgument(_ expression: Expression, _ context: Context) throws -> Operator {
  if expression.kind == .lambda
    && (expression.operatorName == nil || expression.body!.kind != .apply)
  {
    return .closure(
      Closure(
        name: "LAMBDA",
        params: expression.params.map { OperatorParam(name: $0, arity: 0) },
        body: expression.body!, scope: context.scope, site: nil))
  }
  let name: String? =
    expression.kind == .operatorReference
    ? expression.operatorName
    : expression.kind == .identifier
      ? expression.name
      : expression.kind == .lambda && expression.body!.kind == .apply
        ? expression.body!.operatorName
        : nil
  let `operator` = name == nil ? nil : resolveOperator(name!, context)
  guard let `operator` else {
    throw TlaEvaluationError("Expected an operator argument at \(describeLocation(expression))")
  }
  let scope = context.scope
  guard case .closure(let closure) = `operator`, let scope else { return `operator` }
  let called = getCalledBody(expression, closure.body, context.environment)
  return called == nil
    ? `operator`
    : .closure(
      Closure(
        name: closure.name, params: closure.params, body: called!, scope: scope, site: nil))
}

func callOperatorWithValues(_ `operator`: Operator, _ args: ValueArray, _ context: Context) throws
  -> Value
{
  switch `operator` {
  case .builtin(let builtin):
    if builtin.isLazy {
      return try builtin.evaluate(
        args.map { value in
          Value.object(
            OperatorValue(
              name: "argument", arity: 0, javaClass: .opLambdaValue, call: { _ in value }))
        },
        context)
    }
    return try builtin.evaluate(args, context)
  case .value(let value):
    return try value.call(args)
  case .closure(let closure):
    var current = closure.scope
    for (index, param) in closure.params.enumerated() {
      current = bindValue(current, param.name, args[index])
    }
    return try evaluate(closure.body, withScope(context, current))
  }
}

// Deviation from TLC: OpLambdaValue#eval throws a NullPointerException on a built-in operator such as SUBSET, whose OpDefNode has no body.
func toOperatorValue(_ `operator`: Operator, _ name: String, _ context: Context) -> OperatorValue {
  if case .value(let value) = `operator` { return value }
  let coverage = context.environment.coverage
  let arity = getArity(`operator`)
  // TLC's OpLambdaValue#eval evaluates its body with the Tool that built it, so a value the search built records no frames while a trace is rebuilt.
  let environment = context.environment
  let getCallContext: (Context) -> Context = { caller in
    if caller.environment === environment { return caller }
    var copy = caller
    copy.environment = environment
    return copy
  }
  // TLC's OpLambdaValue#eval, which a Java override or a split action calls, evaluates the operator's body without a cost model.
  let callIn: (ValueArray, Context) throws -> Value
  if let coverage {
    callIn = { args, caller in
      try runAtCoverageNode(
        coverage, -1,
        {
          try callOperatorWithValues(`operator`, args, getCallContext(caller))
        })
    }
  } else {
    callIn = { args, caller in
      try callOperatorWithValues(`operator`, args, getCallContext(caller))
    }
  }
  let call: (ValueArray) throws -> Value = { args in
    try callIn(args, context)
  }
  if case .builtin(let builtin) = `operator`, let signature = builtin.signature {
    let value = OperatorValue(
      name: name, arity: arity, javaClass: .methodValue, signature: signature, call: call)
    value.callIn = callIn
    return value
  }
  let value = OperatorValue(name: name, arity: arity, javaClass: .opLambdaValue, call: call)
  value.callIn = callIn
  return value
}

func evaluateOperatorValue(_ expression: Expression, _ context: Context) throws -> OperatorValue {
  let `operator` = try evaluateOperatorArgument(expression, context)
  let symbol =
    expression.kind == .operatorReference || expression.kind == .lambda
    ? expression.operatorName
    : nil
  if let symbol {
    return toOperatorValue(`operator`, resolveSynonym(symbol), context)
  }
  let instanceName =
    expression.kind == .identifier && !isLocallyResolved(expression)
    ? context.environment.instanceNames.get(expression.name!)
    : nil
  let operatorName: String
  switch `operator` {
  case .closure(let closure): operatorName = closure.name
  case .builtin(let builtin): operatorName = builtin.name
  case .value(let value): operatorName = value.name
  }
  return toOperatorValue(`operator`, instanceName ?? operatorName, context)
}

func isOperatorArgument(_ expression: Expression, _ context: Context) -> Bool {
  if expression.kind == .lambda || expression.kind == .operatorReference { return true }
  if expression.kind != .identifier { return false }
  let `operator` = resolveOperator(expression.name!, context)
  return `operator` != nil && getArity(`operator`!) > 0
}

// Deviation from TLC: SymbolNodeValueLookupProvider#lookup takes an operator whose body is a literal for that literal, so a Java override rejects it as an argument.
func evaluateBuiltinArgument(_ argument: Expression, _ context: Context) throws -> Value {
  if isOperatorArgument(argument, context) {
    return try Value.object(evaluateOperatorValue(argument, context))
  }
  return try evaluate(argument, context)
}

func evaluateBuiltinArguments(_ args: [Expression], _ context: Context) throws -> ValueArray {
  ValueArray(try args.map { try evaluateBuiltinArgument($0, context) })
}

func compileBuiltinArguments(
  _ args: [Expression], _ environment: Environment
) -> (Context) throws -> ValueArray {
  let isValue = args.map { argument in
    argument.kind != .identifier && argument.kind != .lambda
      && argument.kind != .operatorReference
  }
  var evaluators: [Evaluator?] = args.map { _ in nil }
  return { context in
    ValueArray(
      try args.enumerated().map { index, argument in
        if isValue[index] {
          if evaluators[index] == nil {
            evaluators[index] = try getEntryEvaluator(argument, environment)
          }
          return try evaluators[index]!(context)
        }
        return try evaluateBuiltinArgument(argument, context)
      })
  }
}

func createArityError(_ closure: Closure, _ count: Int) -> TlaEvaluationError {
  TlaEvaluationError(
    "Operator \(closure.name) expects \(closure.params.count) arguments but received \(count)")
}

func createThunk(_ expression: Expression, _ context: Context, _ site: ThunkSite?) -> Thunk {
  Thunk(
    expression: expression, site: site, scope: context.scope, state: context.state,
    next: context.next, control: .clear, cache: nil, isStreamed: false, isRebuilt: false,
    isNamed: context.isNaming == true)
}
