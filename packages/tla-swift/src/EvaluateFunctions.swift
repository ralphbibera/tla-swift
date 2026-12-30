/// tla-ts src/evaluate.ts, lines 4825-5134

func compileQuantifier(_ expression: Expression, _ environment: Environment) throws -> Evaluator {
  let isForall = expression.kind == .forall
  let body = try getEvaluator(expression.body!, environment)
  let bound = expression.bounds[0]
  let coverage = environment.coverage
  if let coverage {
    return { context in
      let isFound = try forEachChargedBinding(
        expression.bounds,
        context,
        coverage,
        { scope in
          try expectBooleanBody(
            body(withScope(context, scope)), expression, context.environment) != isForall
        })
      return .boolean(isFound ? !isForall : isForall)
    }
  }
  if expression.bounds.count == 1 && bound.pattern.kind == .name {
    let name = bound.pattern.name!
    let set = try getEvaluator(bound.set, environment)
    let isUniform = isUniformPredicate(bound.pattern, expression.body!, environment)
    return { context in
      let elements = try getQuantifierElements(
        set(context), bound.set, environment.runtime.version)
      let isFound: Bool
      switch elements {
      case .values(let values):
        let items = values.items
        let count = items.count
        var index = 0
        var matched = false
        while index < count {
          if try expectBooleanBody(
            body(withScope(context, bindValue(context.scope, name, items[index]))),
            expression,
            context.environment) != isForall
          {
            matched = true
            break
          }
          index += 1
        }
        isFound = matched
      case .interval(let interval):
        if isUniform {
          if interval.low <= interval.high {
            isFound =
              try expectBooleanBody(
                body(withScope(context, bindValue(context.scope, name, .number(interval.low)))),
                expression,
                context.environment) != isForall
          } else {
            isFound = false
          }
        } else {
          var element = interval.low
          var matched = false
          while element <= interval.high {
            if try expectBooleanBody(
              body(withScope(context, bindValue(context.scope, name, .number(element)))),
              expression,
              context.environment) != isForall
            {
              matched = true
              break
            }
            element += 1
          }
          isFound = matched
        }
      case .subsets(let subsets):
        isFound = try someSubset(
          subsets.base, subsets.smallest, subsets.largest,
          { element in
            try expectBooleanBody(
              body(withScope(context, bindValue(context.scope, name, .object(element)))),
              expression,
              context.environment) != isForall
          },
          subsets.costNode)
      }
      return .boolean(isFound ? !isForall : isForall)
    }
  }
  let bounds = expression.bounds
  if bounds.allSatisfy({ $0.pattern.kind == .name }) {
    let names = bounds.map { item in item.pattern.kind == .name ? item.pattern.name! : "" }
    var setEvaluators: [Evaluator?] = Array(repeating: nil, count: bounds.count)
    return { context in
      var lists: [BoundElements] = []
      lists.reserveCapacity(bounds.count)
      var value: Value = .boolean(false)
      for index in 0..<bounds.count {
        let boundSet = bounds[index].set
        if !hasSameSetAsPrevious(bounds, index) {
          let evaluator: Evaluator
          if let cached = setEvaluators[index] {
            evaluator = cached
          } else {
            let compiled = try getEvaluator(boundSet, environment)
            setEvaluators[index] = compiled
            evaluator = compiled
          }
          value = try evaluator(context)
        }
        lists.append(try getQuantifierElements(value, boundSet, environment.runtime.version))
      }
      func visit(_ index: Int, _ scope: Scope?) throws -> Bool {
        if index < 0 {
          return try expectBooleanBody(
            body(withScope(context, scope)), expression, context.environment) != isForall
        }
        let name = names[index]
        switch lists[index] {
        case .values(let values):
          let items = values.items
          let count = items.count
          var position = 0
          while position < count {
            if try visit(index - 1, bindValue(scope, name, items[position])) { return true }
            position += 1
          }
          return false
        case .interval(let interval):
          var element = interval.low
          while element <= interval.high {
            if try visit(index - 1, bindValue(scope, name, .number(element))) { return true }
            element += 1
          }
          return false
        case .subsets(let subsets):
          return try someSubset(
            subsets.base, subsets.smallest, subsets.largest,
            { element in try visit(index - 1, bindValue(scope, name, .object(element))) },
            subsets.costNode)
        }
      }
      return .boolean(try visit(bounds.count - 1, context.scope) ? !isForall : isForall)
    }
  }
  return { context in
    let isFound = try forEachBinding(
      bounds,
      context,
      { scope in
        try expectBooleanBody(
          body(withScope(context, scope)), expression, context.environment) != isForall
      })
    return .boolean(isFound ? !isForall : isForall)
  }
}

func getBoundValue(_ pattern: BoundPattern, _ scope: Scope?) -> Value? {
  if pattern.kind == .tuple {
    return .object(
      createTuple(
        ValueArray(
          pattern.names.map { name -> Value in
            let binding = lookupScope(scope, name)
            if case .value(let value)? = binding { return value.value }
            return .boolean(false)
          })))
  }
  let binding = lookupScope(scope, pattern.name!)
  if case .value(let value)? = binding { return value.value }
  return nil
}

func keepLazy(_ expression: Expression, _ environment: Environment) {
  if expression.kind == .functionConstruction || expression.kind == .except {
    environment.keptLazyExpressions.add(expression)
  }
}

func getScopeNames(_ expression: Expression) -> [String]? {
  let names = OrderedSet<String>()
  func visit(_ node: Expression) -> Bool {
    if node.kind == .subexpression { return false }
    let name = getReferencedName(node)
    if let name { names.add(name) }
    if node.kind == .exceptAt { names.add(exceptAt) }
    return getChildren(node).allSatisfy(visit)
  }
  return visit(expression) ? names.items : nil
}

func trimScope(_ scope: Scope?, _ names: [String]?) -> Scope? {
  if names == nil || scope == nil { return scope }
  var trimmed = Scope(name: "", binding: callerScope.binding, parent: nil)
  for name in names! {
    if let binding = lookupScope(scope, name) {
      trimmed = Scope(name: name, binding: binding, parent: trimmed)
    }
  }
  return trimmed
}

func isKeptLazy(_ expression: Expression, _ environment: Environment) -> Bool {
  environment.keptLazyExpressions.has(expression)
}

func evaluateUnreported(_ coverage: Coverage, _ evaluator: Evaluator, _ context: Context) throws
  -> Value
{
  let outer = coverage.current
  coverage.current = -1
  do {
    defer { coverage.current = outer }
    return try evaluator(context)
  }
}

private let maxIntervalCheckDepth = 64

private func getIntervalArithmeticBounds(
  _ node: Expression, _ boundName: String, _ low: Int64, _ high: Int64,
  _ environment: Environment, _ depth: Int
) -> (low: Int64, high: Int64)? {
  guard depth < maxIntervalCheckDepth, low <= high else { return nil }
  let minInt = Int64(Int32.min)
  let maxInt = Int64(Int32.max)
  func inRange(_ value: Int64) -> Bool { value >= minInt && value <= maxInt }
  switch node.kind {
  case .number:
    let number = node.value
    guard number.isFinite, number.rounded(.towardZero) == number,
      number >= Double(minInt), number <= Double(maxInt)
    else { return nil }
    let intValue = Int64(number)
    return (intValue, intValue)
  case .identifier:
    guard !environment.boundSubstitutions.references.has(node), node.name == boundName else {
      return nil
    }
    return (low, high)
  case .apply:
    guard node.resolution == nil, node.hasSubstitutedOperator != true,
      !environment.boundSubstitutions.references.has(node),
      let op = node.operatorName,
      getDefinition(op, environment) == nil,
      !environment.constants.has(op),
      let builtin = getBuiltin(op, environment),
      isStandardIntegerArithmeticBuiltin(builtin)
    else { return nil }
    if builtin.name == "-." && node.args.count == 1 {
      guard
        let arg = getIntervalArithmeticBounds(
          node.args[0], boundName, low, high, environment, depth + 1)
      else { return nil }
      guard arg.low > minInt else { return nil }
      let resultLow = -arg.high
      let resultHigh = -arg.low
      return inRange(resultLow) && inRange(resultHigh) ? (resultLow, resultHigh) : nil
    }
    guard node.args.count == 2,
      let left = getIntervalArithmeticBounds(
        node.args[0], boundName, low, high, environment, depth + 1),
      let right = getIntervalArithmeticBounds(
        node.args[1], boundName, low, high, environment, depth + 1)
    else { return nil }
    let (a, b) = left
    let (c, d) = right
    let resultLow: Int64
    let resultHigh: Int64
    switch builtin.name {
    case "+":
      resultLow = a + c
      resultHigh = b + d
    case "-":
      resultLow = a - d
      resultHigh = b - c
    case "*":
      let (p1, o1) = a.multipliedReportingOverflow(by: c)
      let (p2, o2) = a.multipliedReportingOverflow(by: d)
      let (p3, o3) = b.multipliedReportingOverflow(by: c)
      let (p4, o4) = b.multipliedReportingOverflow(by: d)
      guard !o1 && !o2 && !o3 && !o4 else { return nil }
      resultLow = min(min(p1, p2), min(p3, p4))
      resultHigh = max(max(p1, p2), max(p3, p4))
    case "\\div":
      guard !(c <= 0 && d >= 0) else { return nil }
      guard !(a == minInt && c <= -1 && d >= -1) else { return nil }
      func floorDiv(_ x: Int64, _ y: Int64) -> Int64 {
        var q = x / y
        if (x < 0) != (y < 0) && x % y != 0 { q -= 1 }
        return q
      }
      let q1 = floorDiv(a, c)
      let q2 = floorDiv(a, d)
      let q3 = floorDiv(b, c)
      let q4 = floorDiv(b, d)
      resultLow = min(min(q1, q2), min(q3, q4))
      resultHigh = max(max(q1, q2), max(q3, q4))
    case "%":
      guard c > 0 else { return nil }
      resultLow = 0
      resultHigh = d - 1
    default:
      return nil
    }
    return inRange(resultLow) && inRange(resultHigh) ? (resultLow, resultHigh) : nil
  default:
    return nil
  }
}

private func isAlwaysDefinedOnInterval(
  _ body: Expression, _ boundName: String, _ low: Int, _ high: Int, _ environment: Environment
) -> Bool {
  guard low <= high else { return true }
  return getIntervalArithmeticBounds(
    body, boundName, Int64(low), Int64(high), environment, 0) != nil
}

func isUniform(_ body: Expression, _ pattern: BoundPattern, _ environment: Environment) -> Bool {
  if body.kind == .number || body.kind == .string { return true }
  if body.kind != .identifier || environment.boundSubstitutions.references.has(body) {
    return false
  }
  if pattern.kind == .name && pattern.name == body.name { return true }
  return !isLocallyResolved(body) && environment.variableIndex.has(body.name!)
}

func getFunctionBuilder(_ expression: Expression, _ environment: Environment) throws
  -> FunctionBuilder
{
  let isLazy = isKeptLazy(expression, environment) || isRecursiveConstruction(expression)
  let isVaryingBody = isBodyVarying([expression.body!], expression.body!, environment)
  let evaluateBody = try getEvaluator(expression.body!, environment)
  let coverage = environment.coverage
  var drawn = 0
  var isNormalizing = false
  let body: Evaluator
  if let coverage, environment.runtime.version == .v174 {
    body = { context in try evaluateUnreported(coverage, evaluateBody, context) }
  } else {
    body = evaluateBody
  }
  let evaluateDrawn: Evaluator
  if coverage != nil {
    evaluateDrawn = { context in
      drawn += 1
      return try body(context)
    }
  } else {
    evaluateDrawn = body
  }
  let bounds = expression.bounds
  let bound = bounds[0]
  let isSingleName = bounds.count == 1 && bound.pattern.kind == .name
  let isUniformBody = coverage == nil && isUniform(expression.body!, bound.pattern, environment)
  let shouldStreamDomain: (Value) -> Bool = { domain in
    isBeyondSetBound(domain)
      && ((coverage == nil && !isVaryingBody)
        || domain.object!.asInterval.high - domain.object!.asInterval.low >= maximumArrayLength)
  }
  func construct(_ domain: Value, _ context: Context) throws -> Value {
    if isSingleName && bound.pattern.kind == .name {
      let name = bound.pattern.name!
      let evaluateAt: (Value) throws -> Value = { key in
        try evaluateDrawn(withScope(context, bindValue(context.scope, name, key)))
      }
      // TLC's FcnLambdaValue#toFcnRcd sizes its domain first, which sorts a set literal in place.
      _ = try getCardinality(domain)
      // TLC evaluates the body at each element of a domain too large to hold.
      if shouldStreamDomain(domain) {
        let interval = domain.object!.asInterval
        if isUniformBody
          || (coverage == nil && !isVaryingBody
            && isAlwaysDefinedOnInterval(
              expression.body!, name, interval.low, interval.high, environment))
        {
          if interval.low <= interval.high {
            _ = try evaluateAt(.number(interval.low))
          }
        } else {
          try forEachElement(interval, { key in _ = try evaluateAt(key) })
        }
        // Deviation from TLC: toFcnRcd allocates the function before it evaluates the body and runs out of memory past the heap, where tla-ts keeps it lazy.
        return .object(try createLazy(domain, context))
      }
      let keys = try getFunctionDomain(domain, false)
      let values = try keys.map(evaluateAt)
      isNormalizing = true
      return .object(try createConstructedFunction(domain, keys, values))
    }
    let domains = getParameterDomains(bounds, domain)
    if let domains, try getParametersSize(domains, context.environment.runtime.version) == nil {
      throw try createParametersOverflowError(
        domains, getLazyFunctionSource(template, bounds, domain))
    }
    var pairs: [ValuePair] = []
    let sets = try mapBoundSets(
      bounds,
      { set, index in
        try getNormalizedElements(
          domains != nil ? domains![index] : domain,
          set,
          context.environment.runtime.version,
          false)
      })
    _ = try forEachBoundElement(
      bounds, sets, context.scope,
      { scope in
        let key: Value =
          bounds.count == 1
          ? (getBoundValue(bound.pattern, scope) ?? .boolean(false))
          : .object(
            createTuple(
              ValueArray(
                bounds.map { item in getBoundValue(item.pattern, scope) ?? .boolean(false) })))
        pairs.append((key, try evaluateDrawn(withScope(context, scope))))
        return false
      })
    isNormalizing = true
    let function =
      hasLazyKeys(domain) || hasTypedModelValues()
      ? try sortLikeFcnRcdValue(
        ValueArray(pairs.map { $0.0 }),
        ValueArray(pairs.map { $0.1 }))
      : try createFunction(pairs)
    return .object(function)
  }
  let template = getLazyFunctionTemplate(bounds, expression.body!)
  let buildLazy = getLazyFunctionBuilder(.construction(expression), template, isVaryingBody)
  let bodyNames = getScopeNames(expression.body!)
  let name = expression.definition?.isSelfReferential == true ? expression.definition?.name : nil
  func createLazy(_ domain: Value, _ context: Context) throws -> LazyFunctionValue {
    let outer = trimScope(context.scope, bodyNames)
    let lambdaContext = withScope(context, outer)
    let compute: (Value, LazyFunctionValue, Bool?) throws -> Value = {
      argument, applied, isKeepLazy in
      try body(
        withAppliedScope(
          lambdaContext,
          try bindArgument(
            bounds,
            name == nil ? outer : bindSelf(outer, name!, .object(applied)),
            argument, applied),
          isKeepLazy))
    }
    let value = try buildLazy(environment, domain, compute)
    keepLambda(
      LazyFunction(
        value: value, bounds: bounds, body: expression.body!, outerScope: outer, selfName: name,
        construction: expression, context: lambdaContext))
    return value
  }
  let callStack = environment.callStack
  func build(_ domain: Value, _ context: Context) throws -> Value {
    let isReducibleDomain: Bool? =
      bounds.count == 1
      ? isReducibleSet(domain)
      : getParameterDomains(bounds, domain)?.every { isReducibleSet($0) }
    if isLazy || context.isKeepLazy || !(isReducibleDomain ?? false) {
      return .object(try createLazy(domain, context))
    }
    if callStack == nil { return try construct(domain, context) }
    let depth = setTrace.sets?.length ?? 0
    do {
      return try construct(domain, context)
    } catch {
      if callStack!.isSourcing { try headFingerprint(callStack!, expression, error, depth) }
      throw error
    }
  }
  // TLC's toFcnRcd charges each domain element it draws, so a body that fails keeps the charges before it, and it charges the whole function before it normalizes it.
  func buildCharged(
    _ domain: Value, _ context: Context, _ chargeFailure: @escaping (Int?) throws -> Void
  ) throws -> Value {
    let outer = drawn
    let outerNormalizing = isNormalizing
    drawn = 0
    isNormalizing = false
    defer {
      drawn = outer
      isNormalizing = outerNormalizing
    }
    do {
      return try build(domain, context)
    } catch {
      if drawn > 0 { try chargeFailure(isNormalizing ? nil : drawn) }
      throw error
    }
  }
  return FunctionBuilder(
    build: build, createLazy: createLazy, buildCharged: buildCharged,
    shouldStreamDomain: shouldStreamDomain)
}

func compileFunctionConstruction(_ expression: Expression, _ environment: Environment) throws
  -> Evaluator
{
  let builder = try getFunctionBuilder(expression, environment)
  let build = builder.build
  let bounds = expression.bounds
  let coverage = environment.coverage
  if let coverage {
    let site = getCoverageSite(coverage, expression)
    return { context in
      let domain = try getBoundsDomain(bounds, context)
      let node = site.isCovered ? coverage.current : -1
      let charge: (Int?, Int?) throws -> Void = { size, drawn in
        let domains = getParameterDomains(bounds, domain)
        if shouldChargeFunction(
          coverage, domains != nil ? .values(domains!) : .value(domain))
        {
          try chargeFunctionConstruction(
            coverage, node, domains ?? ValueArray([domain]), size, drawn)
        }
      }
      let value = try builder.buildCharged(
        domain, context, { drawn in try charge(nil, drawn) })
      if case .object(let object) = value, object.kind == .function {
        if node >= 0 { object.asFunction.costModel = coverage.getCostModel(node) }
        try charge(object.asFunction.domain.length, nil)
      }
      return value
    }
  }
  if bounds.count == 1 && bounds[0].pattern.kind == .name {
    let set = try getEvaluator(bounds[0].set, environment)
    return { context in try build(set(context), context) }
  }
  return { context in try build(try getBoundsDomain(bounds, context), context) }
}
