/// tla-ts src/evaluate.ts, lines 4497-4823

func isSetOperator(_ `operator`: String) -> Bool {
  `operator` == "\\cup" || `operator` == "\\cap" || `operator` == "\\"
}

func chargeJavaCall<Result>(_ builtin: Builtin, _ charge: () throws -> Result) throws -> Result {
  let depth = setTrace.sets?.length ?? 0
  do {
    return try charge()
  } catch {
    // TLC's UnionValue#isFinite charges each set it draws, also the one that fails inside MethodValue.
    guard let signature = builtin.signature else { throw error }
    throw try getJavaFailure(builtin, signature, error, depth)
  }
}

func compileCoveredBuiltin(
  _ builtin: Builtin, _ expression: Expression, _ coverage: Coverage, _ environment: Environment
) throws -> Evaluator? {
  let args = expression.args
  if builtin.name == "\\subseteq", let evaluateBinary = builtin.evaluateBinary, args.count == 2 {
    let left = try getEvaluator(args[0], environment)
    let right = try getEvaluator(args[1], environment)
    let subset = getSubsetOperator(expression, evaluateBinary)
    return { context in
      try getCoveredSubset(coverage, subset, try left(context), try right(context))
    }
  }
  if (builtin.name == "=" || builtin.name == "#") && args.count == 2 {
    let left = try getEvaluator(args[0], environment)
    let right = try getEvaluator(args[1], environment)
    let isEquality = builtin.name == "="
    return { context in
      .boolean((try isChargedEqual(coverage, try left(context), try right(context))) == isEquality)
    }
  }
  if (builtin.name == "\\in" || builtin.name == "\\notin") && args.count == 2
    && isValueArgument(args[0], environment)
    && isValueArgument(args[1], environment)
  {
    let element = try getEvaluator(args[0], environment)
    let set = try getEvaluator(args[1], environment)
    let isIn = builtin.name == "\\in"
    return { context in
      .boolean((try coverage.isMember(try element(context), try set(context))) == isIn)
    }
  }
  if builtin.name == "RandomSetOfSubsets" && args.count == 3
    && args.allSatisfy({ isValueArgument($0, environment) })
  {
    let picks = try getEvaluator(args[0], environment)
    let size = try getEvaluator(args[1], environment)
    let set = try getEvaluator(args[2], environment)
    return { context in
      let values = ValueArray([try picks(context), try size(context), try set(context)])
      return .object(
        try chargeJavaCall(builtin) {
          try getRandomSetOfSubsets(values, environment.runtime, coverage)
        })
    }
  }
  if builtin.name == "IsFiniteSet" && args.count == 1 && isValueArgument(args[0], environment) {
    let set = try getEvaluator(args[0], environment)
    return { context in
      let value = try set(context)
      return .boolean(try chargeJavaCall(builtin) { try chargeIsFinite(coverage, value) })
    }
  }
  if builtin.name == "RandomSubset" && args.count == 2
    && isValueArgument(args[0], environment)
    && isValueArgument(args[1], environment)
  {
    let count = try getEvaluator(args[0], environment)
    let set = try getEvaluator(args[1], environment)
    return { context in
      let picks = try count(context)
      let value = try set(context)
      return .object(
        try chargeJavaCall(builtin) {
          try drawRandomSubset(picks, value, environment.runtime, coverage)
        })
    }
  }
  if builtin.name == "SUBSET" && args.count == 1 && isValueArgument(args[0], environment) {
    let base = try getEvaluator(args[0], environment)
    return { context in
      let set = try base(context)
      return .object(SubsetValue(set, getSetCost(coverage, expression, .value(set))))
    }
  }
  if builtin.name == "UNION" && args.count == 1 && isValueArgument(args[0], environment) {
    let base = try getEvaluator(args[0], environment)
    return { context in
      let sets = try base(context)
      let union = try builtin.evaluate(ValueArray([sets]), context)
      let node = getValueNode(coverage, sets)
      guard case .object(let unionObject) = union else { return union }
      if unionObject.kind != .union {
        guard let node else { return union }
        let set: ObjectValue =
          union === .object(emptySet) ? createSortedSet(ValueArray()) : unionObject
        coverage.values.set(set, node)
        return .object(set)
      }
      // TLC's SetEnumValue#cup builds its result without a cost model, but the sets inside keep theirs.
      return .object(
        markStreamedSet(
          createUnion(
            unionObject.asUnion.base,
            SetCost(node: node, charges: coverage, isConverted: false))))
    }
  }
  if isSetOperator(builtin.name) && args.count == 2 {
    let left = try getEvaluator(args[0], environment)
    let right = try getEvaluator(args[1], environment)
    let `operator`: SetOperator =
      builtin.name == "\\cup" ? .cup : builtin.name == "\\cap" ? .cap : .minus
    let combineCharged: CombineSets = { leftValue, rightValue, onDraw in
      try combineSets(`operator`, leftValue, rightValue, coverage.isMember, onDraw, false)
    }
    return { context in
      let leftValue = try left(context)
      let rightValue = try right(context)
      return try chargeSetOperation(
        coverage,
        `operator`,
        leftValue,
        rightValue,
        combineCharged,
        (getItem(coverage.expressions, coverage.current) ?? nil) === expression
          ? coverage.current : nil)
    }
  }
  return nil
}

// TLC evaluates a built-in passed as an operator argument through the same opcode case as an inline call.
func compileBuiltinApply(
  _ builtin: Builtin, _ expression: Expression, _ environment: Environment
) throws -> Evaluator {
  let args = expression.args
  // TLC's Tool#evalAppl returns a value the configuration substitutes for an operator, such as TRUE, without evaluating the arguments.
  if builtin.arity == 0 && builtin.signature == nil && args.count > 0 {
    let value = try builtin.evaluate(ValueArray(), nil)
    return { _ in value }
  }
  if builtin.name == "DOMAIN" {
    let operand = try getEvaluator(args[0], environment)
    let domain = getDomainOperator(expression)
    return { context in try domain(try operand(context)) }
  }
  let coverage = environment.coverage
  let covered: Evaluator?
  if let coverage = coverage {
    covered = try compileCoveredBuiltin(builtin, expression, coverage, environment)
  } else {
    covered = nil
  }
  if let covered { return covered }
  // TLC's Tool#evalAppl evaluates a connective that an operator argument names as that connective at the application.
  if builtin.name == "=>" || builtin.name == "/\\" || builtin.name == "\\/" {
    let left = try getEvaluator(args[0], environment)
    let right = try getEvaluator(args[1], environment)
    let `operator` = builtin.name
    let isDisjunction = `operator` == "\\/"
    return { context in
      let value = try left(context)
      guard case .boolean(let first) = value else {
        throw createOperandError(`operator`, .p, value, expression)
      }
      if first == isDisjunction { return .boolean(`operator` != "/\\") }
      let other = try right(context)
      guard case .boolean(let second) = other else {
        throw createOperandError(`operator`, .q, other, expression)
      }
      return .boolean(second)
    }
  }
  if builtin.name == "<=>" {
    let left = try getEvaluator(args[0], environment)
    let right = try getEvaluator(args[1], environment)
    return { context in
      return .boolean(
        try isEquivalent(try left(context), try right(context), expression, context.environment))
    }
  }
  if builtin.name == "\\subseteq", let evaluateBinary = builtin.evaluateBinary, args.count == 2 {
    let left = try getEvaluator(args[0], environment)
    let right = try getEvaluator(args[1], environment)
    let subset = getSubsetOperator(expression, evaluateBinary)
    return { context in try subset(try left(context), try right(context)) }
  }
  return try compileBuiltinCall(builtin, args, environment)
}

func compileApply(
  _ expression: Expression, _ environment: Environment
) throws -> Evaluator {
  let args = expression.args
  if isAssumeProve(expression) {
    return { _ in
      throw TlaEvaluationError(
        "Attempted to evaluate an expression that cannot be evaluated.\n\(describeRange(expression))"
      )
    }
  }
  if expression.operatorName! == "=>" {
    let left = try getEvaluator(args[0], environment)
    let right = try getEvaluator(args[1], environment)
    return { context in
      .boolean(
        try !(expectImplication(try left(context), expression, .p, context.environment))
          || expectImplication(try right(context), expression, .q, context.environment))
    }
  }
  if expression.operatorName! == "~" && args.count == 1 {
    let operand = try getEvaluator(args[0], environment)
    return { context in
      .boolean(try negate(try operand(context), expression, context.environment))
    }
  }
  if expression.operatorName! == "<=>" {
    let left = try getEvaluator(args[0], environment)
    let right = try getEvaluator(args[1], environment)
    return { context in
      .boolean(
        try isEquivalent(try left(context), try right(context), expression, context.environment))
    }
  }
  if expression.operatorName! == "~>" || expression.operatorName! == "-+->" {
    return { _ in
      throw createTemporalFormulaError(
        expression.operatorName! == "~>" ? "a ~> b" : "a -+-> formula",
        expression)
    }
  }
  let global =
    isLocallyResolved(expression)
    ? nil
    : resolveGlobalOperator(expression.operatorName!, environment)
  let called: Operator?
  if case .some(.closure(let closure)) = global, closure.body.kind == .apply,
    environment.standardAliasBodies.has(closure.body)
  {
    called = resolveGlobalOperator(closure.body.operatorName!, environment)
  } else {
    called = global
  }
  if case .some(.builtin(let builtin)) = called, builtin.name == "TLCEval", args.count > 0 {
    // Deviation from TLC: Tool#evalAppl passes TLCEval an instance's arguments too, so through an instance with parameters it answers with the first.
    let forwarded = Array(args.dropFirst(args.count - 1))
    // Deviation from TLC: TLCEval#tlcEval evaluates an argument SANY takes for constant, such as Print(v, TRUE) or TLCGet("action"), once in an empty state.
    let isCached =
      !contextualApplications.has(expression) && !isNonconstant(forwarded[0], environment)
    let tlcEvalValues = environment.tlcEvalValues
    return { context in
      if !isCached || !isTlcContextEmpty(context.scope) {
        return try builtin.evaluate(getLazyArguments(forwarded, context), context)
      }
      let cached = tlcEvalValues.get(expression)
      if let cached { return cached }
      // TLC's tlcEvalConst uses EvalControl.Clear, so an application around it keeps nothing lazy.
      let value = try builtin.evaluate(
        getLazyArguments(
          forwarded,
          Context(
            environment: context.environment,
            scope: context.scope,
            state: context.state,
            next: context.next)),
        nil)
      tlcEvalValues.set(expression, value)
      return value
    }
  }
  if case .some(.closure(let closure)) = global {
    return try compileClosureCall(
      closure,
      args,
      environment,
      getCalledBody(expression, closure.body, environment))
  }
  if case .some(.builtin(let builtin)) = global {
    return try compileBuiltinApply(builtin, expression, environment)
  }
  if expression.operatorName! == "\\cdot" && args.count == 2 {
    return { context in
      if isActionCompositionEnabled(environment.runtime) {
        return .boolean(
          try environment.compiler.holdsComposition(args[0], args[1], context))
      }
      throw TlaEvaluationError(
        environment.runtime.version == .v174
          ? "The current version of TLC does not support action composition."
          : "The current version of TLC does not support action composition.  An incomplete implementation can be enabled via the tlc2.tool.impl.Tool.cdot=true java property."
      )
    }
  }
  let binders = try args.map { try compileArgumentBinder($0, environment) }
  let call: Evaluator = { context in
    let `operator` = resolveOperator(expression.operatorName!, context)
    if case .some(.builtin(let builtin)) = `operator` {
      let value = try compileBuiltinApply(builtin, expression, environment)(context)
      let callStack = environment.callStack
      if let callStack, sourcedOperators.contains(builtin.name) {
        setSource(callStack, value, expression)
      }
      return value
    }
    if let `operator` { return try callOperator(`operator`, args, context, binders) }
    let definition = environment.definitions.get(expression.operatorName!)
    if let definition, definition.kind == .function {
      throw TlaEvaluationError("\(definition.name) is a function; apply it with brackets")
    }
    throw TlaEvaluationError(
      "Unknown operator \(expression.operatorName!) at \(describeLocation(expression))")
  }
  if !environment.boundSubstitutions.calls.has(expression) { return call }
  return { context in
    let binding = lookupScope(context.scope, expression.operatorName!)
    let `operator`: Operator?
    if case .some(.operator(let found)) = binding {
      `operator` = found
    } else {
      `operator` = nil
    }
    guard case .some(.closure(let closure)) = `operator` else { return try call(context) }
    guard let innerCalled = getCalledBody(expression, closure.body, environment) else {
      return try call(context)
    }
    return try callOperator(
      .closure(
        Closure(
          name: closure.name,
          params: closure.params,
          body: innerCalled,
          scope: context.scope,
          site: nil)),
      args,
      context,
      binders)
  }
}
