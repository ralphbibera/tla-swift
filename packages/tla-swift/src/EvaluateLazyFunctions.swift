/// tla-ts src/evaluate.ts, lines 1391-1658

func isKeptLazyFunction(_ value: Value) -> Bool {
  guard case .object(let object) = value, object.kind == .lazyFunction else { return false }
  return (object as? KeptLazyFunctionValue)?.lambda != nil
}

func keepLambda(_ lambda: LazyFunction) {
  (lambda.value as? KeptLazyFunctionValue)?.lambda = lambda
}

// TLC runs a FcnLambdaValue's body as an action only until toFcnRcd builds its record.
// Deviation from TLC: it also runs the body of a FcnLambdaValue that an EXCEPT changed, which drops the change (upstream issue 1515), but the copy has no lambda here.
func getLazyFunction(_ value: Value) -> LazyFunction? {
  guard isKeptLazyFunction(value), let kept = value.object as? KeptLazyFunctionValue,
    kept.enumerated == nil
  else { return nil }
  return kept.lambda
}

// SANY makes the arguments of f[a, b] a $Tuple at the application's location, which TLC's call stack holds while they evaluate.
func getArgumentTuple(_ expression: Expression) -> Expression {
  let tuple = Expression(kind: .tuple, location: expression.location)
  tuple.elements = expression.args
  return tuple
}

func bindLazyArguments(
  _ lambda: LazyFunction, _ expression: Expression, _ argument: Value, _ isMember: MemberTest
) throws -> Scope? {
  guard let value = lambda.value else {
    throw TlaEvaluationError("LazyFunctionValue was released")
  }
  func describeArgument(_ ordinal: String, _ element: Value, _ problem: String) throws -> String {
    "In applying the function\n\(prettyPrint(try formatValue(.object(value)))),\nthe \(ordinal) is:\n\(prettyPrint(try formatValue(element)))\(problem).\n\(describeRange(expression.function!))"
  }
  let bounds = lambda.bounds
  if bounds.count == 1 {
    if !(try isMember(argument, value.domain)) {
      throw TlaEvaluationError(
        try describeArgument("first argument", argument, "which is not in its domain"))
    }
    return try bindArgument(bounds, try lambda.scope, argument, value)
  }
  let elements = try getSequenceElements(argument)
  let domains = getParameterDomains(bounds, value.domain) ?? ValueArray()
  guard let elements else {
    throw TlaEvaluationError(
      "Attempted to apply a function to an argument not in its domain.\n\(describeRange(expression.function!))"
    )
  }
  // Deviation from TLC: Tool#getFcnContext indexes past an argument tuple shorter than the bounds and ignores a longer one.
  func createListError() throws -> TlaEvaluationError {
    TlaEvaluationError(
      "In applying the function\n\(prettyPrint(try formatValue(.object(value)))),\nthe argument list is:\n\(prettyPrint(try formatValue(argument)))\nwhich does not match its formal parameter.\n"
    )
  }
  var components = elements
  for index in 0..<bounds.count {
    let pattern = bounds[index].pattern
    if index >= elements.length { throw try createListError() }
    let element = elements[index]
    let ordinal = "argument number \(index + 1)"
    if !(try isMember(element, domains[index])) {
      throw TlaEvaluationError(
        try describeArgument(
          ordinal, element,
          "\(pattern.kind == .name ? "" : "\n")which is not in its domain"))
    }
    if pattern.kind == .tuple {
      guard let tupleElements = try getSequenceElements(element),
        tupleElements.length == pattern.names.count
      else {
        throw TlaEvaluationError(
          try describeArgument(ordinal, element, "which does not match its formal parameter"))
      }
      let tuple = toBoundTuple(element, tupleElements)
      if Value.object(tuple) !== element {
        if components === elements { components = elements.slice() }
        components[index] = .object(tuple)
      }
    }
  }
  if elements.length > bounds.count { throw try createListError() }
  return try bindArgument(
    bounds,
    try lambda.scope,
    components === elements
      ? .object(toBoundTuple(argument, elements)) : .object(createTuple(components)),
    value)
}

func getLazyFunctionTemplate(_ bounds: [Bound], _ body: Expression) -> LazyFunctionTemplate? {
  let range = body.location.range
  if range == nil { return nil }
  return LazyFunctionTemplate(
    parameters: bounds.enumerated().flatMap { index, bound -> [(index: Int, name: String)] in
      hasSameSetAsPrevious(bounds, index)
        ? []
        : [
          (
            index: index,
            name: bound.pattern.kind == .name
              ? bound.pattern.name!
              : "<<\(bound.pattern.names.joined(separator: ", "))>>"
          )
        ]
    },
    body: describeNode(body))
}

func getLazyFunctionSource(
  _ template: LazyFunctionTemplate?, _ bounds: [Bound], _ domain: Value
) -> LazyFunctionSource? {
  guard let template else { return nil }
  let domains = getParameterDomains(bounds, domain)
  return LazyFunctionSource(
    parameters: template.parameters.map { parameter in
      LazyFunctionParameter(
        name: parameter.name,
        domain: domains.map { $0[parameter.index] } ?? domain)
    },
    body: template.body)
}

// TLC's FcnLambdaValue#apply runs the body under its caller's control, and toFcnRcd under the control it was built in.
func withAppliedScope(_ context: Context, _ scope: Scope?, _ isKeepLazy: Bool?) -> Context {
  Context(
    environment: context.environment,
    scope: scope,
    state: context.state,
    next: context.next,
    isKeepLazy: isKeepLazy ?? context.isKeepLazy,
    isPrimed: context.isPrimed)
}

func getLazyFunctionBuilder(
  _ expression: ConstructedFunction, _ template: LazyFunctionTemplate?, _ isVaryingBody: Bool
) -> (Environment, Value, @escaping (Value, LazyFunctionValue, Bool?) throws -> Value) throws
  -> KeptLazyFunctionValue
{
  let bounds = expression.bounds
  let isDefinition: Bool
  if case .definition = expression { isDefinition = true } else { isDefinition = false }
  let sharedLengths: [Int?]? = isDefinition ? nil : getBoundTupleLengths(bounds)
  return { environment, domain, compute in
    let coverage = environment.coverage
    let node = coverage != nil && environment.callStack == nil ? coverage!.current : -1
    let bodyNode = isDefinition && environment.runtime.version == .v174 ? -1 : node
    let frames = coverage.flatMap { getCoverageFrames($0) }
    let source = getLazyFunctionSource(template, bounds, domain)
    let boundTupleLengths = isDefinition ? getBoundTupleLengths(bounds) : sharedLengths
    let costModel: CostModel? =
      coverage != nil
        && shouldChargeFunction(
          coverage!,
          getParameterDomains(bounds, domain).map { SetCostInput.values($0) }
            ?? SetCostInput.value(domain))
      ? CostModel(charges: coverage!, node: node, chargeConstruction: chargeFunctionConstruction)
      : nil
    let isApplicationObserved =
      try isVaryingBody || coverage != nil || hasObservedPass(domain)
    let apply: (Value, LazyFunctionValue, Bool?) throws -> Value
    if isApplicationObserved {
      apply = { argument, applied, isKeepLazy in
        try stopFirstAttempt()
        return coverage == nil || (coverage!.current == bodyNode && frames == nil)
          ? try compute(argument, applied, isKeepLazy)
          : try runInCoverageFrames(coverage!, bodyNode, frames) {
            try compute(argument, applied, isKeepLazy)
          }
      }
    } else {
      apply = { argument, applied, isKeepLazy in
        try compute(argument, applied, isKeepLazy)
      }
    }
    let selfValue = KeptLazyFunctionValue(
      domain, isApplicationObserved: isApplicationObserved, applySelf: apply)
    selfValue.source = source
    selfValue.boundTupleLengths = boundTupleLengths
    if let costModel { selfValue.costModel = costModel }
    return selfValue
  }
}

func getBoundTupleLengths(_ bounds: [Bound]) -> [Int?]? {
  bounds.count == 1
    ? nil
    : bounds.map { bound in
      bound.pattern.kind == .tuple ? bound.pattern.names.count : nil
    }
}

func hasSetCosts(_ coverage: Coverage, _ sets: SetCostInput) -> Bool {
  switch sets {
  case .value(let value):
    return hasSetCost(coverage, value)
  case .values(let values):
    for index in 0..<values.length {
      if hasSetCost(coverage, values[index]) { return true }
    }
    return false
  }
}

func shouldChargeFunction(_ coverage: Coverage, _ domains: SetCostInput) -> Bool {
  coverage.current >= 0 || hasSetCosts(coverage, domains)
}

func getRecursiveEvaluator(_ definition: Definition, _ environment: Environment) -> Evaluator {
  let isVaryingBody = isBodyVarying([definition.body], definition.body, environment)
  let template = getLazyFunctionTemplate(definition.bounds, definition.body)
  let build = getLazyFunctionBuilder(.definition(definition), template, isVaryingBody)
  func createRecursiveFunction(_ context: Context, _ domain: Value) throws -> KeptLazyFunctionValue
  {
    let compute: (Value, LazyFunctionValue, Bool?) throws -> Value = {
      argument, applied, isKeepLazy in
      try evaluate(
        definition.body,
        withAppliedScope(
          context,
          try bindArgument(
            definition.bounds,
            bindSelf(nil, definition.name, .object(applied)),
            argument,
            applied),
          isKeepLazy))
    }
    let functionValue = try build(context.environment, domain, compute)
    keepLambda(
      LazyFunction(
        value: functionValue,
        bounds: definition.bounds,
        body: definition.body,
        outerScope: nil,
        selfName: definition.name,
        construction: nil,
        context: context))
    functionValue.rebind = { [weak functionValue] tracing in
      guard let functionValue else {
        throw TlaEvaluationError("LazyFunctionValue was released")
      }
      var copy = context
      copy.environment = tracing
      let rebound = try createRecursiveFunction(copy, functionValue.domain)
      rebound.enumerated = functionValue.enumerated
      return .object(rebound)
    }
    return functionValue
  }
  return { context in
    .object(try createRecursiveFunction(context, try getBoundsDomain(definition.bounds, context)))
  }
}

func toStartupValue(_ definition: Definition, _ value: Value) throws -> Value {
  guard case .object(let object) = value, getFunctionClass(value) == .lambda else { return value }
  if definition.kind == .operatorDef || definition.isSelfReferential == true
    || object.kind != .lazyFunction || !isReducibleSet(object.asLazyFunction.domain)
  {
    return value
  }
  do {
    let finite = try toFiniteFunction(value)
    return .object(createSortedFunction(finite.domain, finite.range))
  } catch {
    if error is TlaEvaluationError { return value }
    throw error
  }
}
