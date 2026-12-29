/// tla-ts src/evaluate.ts, lines 5136-5483

func hasExceptAt(_ expression: Expression) -> Bool {
  expression.kind == .exceptAt || getChildren(expression).contains(where: hasExceptAt)
}

func bindExceptAt(_ at: Expression, _ previous: Value, _ context: Context) -> Scope {
  let thunk = createThunk(at, context, nil)
  thunk.cache = previous
  return Scope(name: exceptAt, binding: .thunk(thunk), parent: context.scope)
}

func getSelectorTupleEvaluator(
  _ expression: Expression,
  _ elements: [Expression],
  _ range: SourceRange,
  _ environment: Environment
) throws -> Evaluator {
  let tuple = Expression(
    kind: .tuple,
    location: Point(line: range.start.line, column: range.start.column, range: range))
  tuple.elements = elements
  let evaluator = try getEvaluator(tuple, environment)
  guard let coverage = environment.coverage else { return evaluator }
  return { context in
    countSelectorTuple(coverage, coverage.current, expression, range)
    return try evaluator(context)
  }
}

func compileExcept(_ expression: Expression, _ environment: Environment) throws -> Evaluator {
  if isKeptLazy(expression, environment) { keepLazy(expression.function!, environment) }
  let evaluateFunction = try getEvaluator(expression.function!, environment)
  var updates: [(path: [CompiledStep], value: Evaluator, at: Expression?)] = []
  for (position, update) in expression.updates.enumerated() {
    var path: [CompiledStep] = []
    for step in update.path {
      switch step.kind {
      case .field:
        path.append(.field(name: step.name!))
      case .index:
        let args: [Evaluator] =
          step.args.count == 1
          ? [try getEvaluator(step.args[0], environment)]
          : [
            try getSelectorTupleEvaluator(
              expression, step.args, step.tupleRange!, environment)
          ]
        path.append(.index(args: args))
      }
    }
    updates.append(
      (
        path: path,
        value: try getEvaluator(update.value, environment),
        // Deviation from TLC: it binds @ to the value of f[d], so @' reads the current state, not (f[d])' (tlaplus/tlaplus#1521).
        at: hasExceptAt(update.value) && isActionLevel(update.value, environment)
          ? getExceptAtExpression(expression, position) : nil
      ))
  }
  let getKey: (CompiledStep, Context) throws -> Value = { step, context in
    switch step {
    case .field(let name): return .string(rankString(TlaString.get(name)))
    case .index(let args): return try args[0](context)
    }
  }
  let isCopied = environment.callStack !== nil || environment.coverage !== nil
  return { context in
    var current = try evaluateFunction(context)
    for item in updates {
      // eslint-disable-next-line unicorn/no-new-array
      let keys = ValueArray()
      for index in 0..<item.path.count {
        keys.push(try getKey(item.path[index], context))
      }
      var isFound = false
      let replace: (Value) throws -> Value = { previous in
        isFound = true
        return try item.value(
          withScope(
            context,
            item.at == nil
              ? bindValue(context.scope, exceptAt, previous)
              : bindExceptAt(item.at!, previous, context)))
      }
      current = try updateFunction(current, keys, 0, replace)
      if !isFound {
        try warnExceptMissed(expression, context)
      } else if isCopied {
        current = try copyExceptPath(current, keys, 0)
      }
    }
    return current
  }
}

func warnExceptMissed(_ expression: Expression, _ context: Context) throws {
  try context.environment.runtime.warn(
    MessageCode.exceptAppliedToUnknownField,
    "The EXCEPT was applied to non-existing fields of the value at\n\(describeRange(expression.function!))"
  )
}

func getLazyFilter(_ expression: Expression, _ environment: Environment) throws
  -> (Value, Context, Int) throws -> FilteredSetValue
{
  let predicate = try getEvaluator(expression.predicate!, environment)
  let pattern = expression.bound!.pattern
  let predicateNode = describeNode(expression.predicate!)
  var source: FilteredSetSource? = nil
  if expression.predicate!.location.range != nil {
    source = FilteredSetSource(
      names: pattern.kind == .name ? pattern.name! : pattern.names.joined(separator: ", "),
      predicate: predicateNode)
  }
  let coverage = environment.coverage
  let isTestObserved = isBodyVarying(
    [expression.bound!.set, expression.predicate!], expression.predicate!, environment)
  let hasEffects = hasEffectfulDefinition(environment)
  func createFiltered(
    _ base: Value, _ context: Context, _ evaluator: @escaping Evaluator, _ node: Int
  ) throws -> FilteredSetValue {
    let test: (Value, Bool) throws -> Bool = { element, isMember in
      let bound = withScope(
        context,
        try bindPattern(context.scope, pattern, element, describeNonTupleFilterElement))
      let value: Value
      if node < 0, let coverage = context.environment.coverage {
        value = try evaluateUnreported(coverage, evaluator, bound)
      } else {
        value = try evaluator(bound)
      }
      if case .boolean(let truth) = value { return truth }
      throw TlaEvaluationError(
        "\(isMember ? "The evaluation of predicate" : "Evaluating predicate") \(predicateNode) yielded non-Boolean value."
      )
    }
    let rebind: (Environment, Value) throws -> Value = { tracing, input in
      let traced = try getEvaluator(expression.predicate!, tracing)
      if let coverage = coverage, node >= 0, input !== base, case .object(let object) = input {
        coverage.values.set(object, node)
      }
      var reboundContext = context
      reboundContext.environment = tracing
      return .object(try createFiltered(input, reboundContext, traced, node))
    }
    guard let coverage = coverage else {
      if isTestObserved {
        let filtered = FilteredSetValue(base) { element, isMember in
          try stopFirstAttempt()
          return try test(element, isMember)
        }
        filtered.isPassObserved = true
        filtered.source = source
        filtered.rebind = rebind
        return filtered
      }
      let filtered = FilteredSetValue(base, test)
      if hasEffects, try hasObservedPass(base) {
        filtered.isPassObserved = true
      }
      filtered.source = source
      filtered.rebind = rebind
      return filtered
    }
    let filtered = FilteredSetValue(base) { element, isMember in
      try stopFirstAttempt()
      return try runAtCoverageNode(coverage, isMember ? -1 : node) {
        try test(element, isMember)
      }
    }
    filtered.isPassObserved = true
    filtered.charges = coverage
    filtered.startPass = { isMaterialized in
      try stopFirstAttempt()
      let draws = try createFilterBaseEnumerator(coverage, base, node)
      var kept = 0
      return FilterPass(
        test: { element in
          _ = try draws?.next()
          if node >= 0 { coverage.secondary[node] += 1 }
          let value = try runAtCoverageNode(coverage, node) {
            try test(element, false)
          }
          if value { kept += 1 }
          return value
        },
        end: {
          _ = try draws?.next()
          if isMaterialized && node >= 0 { coverage.secondary[node] += kept }
        })
    }
    filtered.source = source
    filtered.rebind = rebind
    return filtered
  }
  return { base, context, node in
    markStreamedSet(try createFiltered(base, context, predicate, node))
  }
}

func hasLocalName(_ expression: Expression) -> Bool {
  isLocallyResolved(expression)
    || expression.kind == .operatorReference
    || getChildren(expression).contains(where: hasLocalName)
}

func isUniformPredicate(
  _ pattern: BoundPattern, _ predicate: Expression, _ environment: Environment
) -> Bool {
  pattern.kind == .name
    && environment.coverage == nil
    && !hasLocalName(predicate)
    && !isExpressionImpure([predicate], environment, .varying)
}

func expectFilterPredicate(
  _ value: Value, _ expression: Expression, _ environment: Environment? = nil
) throws -> Bool {
  if case .boolean(let truth) = value { return truth }
  throw TlaEvaluationError(
    "Attempted to evaluate an expression of form {x \\in S : P(x)} when P was \(getKindString(value)).\n\(describeNode(expression.predicate!))"
  )
}

func normalizeChoices(_ base: Value, _ expression: Expression) throws {
  if !isSetValue(base) || isOverriddenSet(base) {
    throw TlaEvaluationError(
      "Attempted to compute the value of an expression of\nform CHOOSE x \\in S: P, but S was not enumerable.\n\(describeRange(expression))"
    )
  }
  try normalizeShallowly(base)
}

func getChoiceElements(
  _ base: Value, _ expression: Expression, _ set: Expression, _ version: TlcVersion
) throws -> BoundElements {
  try normalizeChoices(base, expression)
  // Deviation from TLC: Tool's OPCODE_bc takes elements(Ordering.NORMALIZED), and EnumerableValue's default answers an interval with a toSetEnum that allocates every element, so a large interval exhausts the heap.
  return try getNormalizedElements(base, set, version)
}

func createNoChoiceError(_ expression: Expression) -> TlaEvaluationError {
  TlaEvaluationError(
    "Attempted to compute the value of an expression of form\nCHOOSE x \\in S: P, but no element of S satisfied P.\n\(describeRange(expression))"
  )
}

func compileSetComprehension(_ expression: Expression, _ environment: Environment) throws
  -> Evaluator
{
  if expression.kind == .setFilter {
    let predicate = try getEvaluator(expression.predicate!, environment)
    let set = try getEvaluator(expression.bound!.set, environment)
    let filterLazily = try getLazyFilter(expression, environment)
    let pattern = expression.bound!.pattern
    let coverage = environment.coverage
    let isUniform = isUniformPredicate(pattern, expression.predicate!, environment)
    return { context in
      let base = try set(context)
      if !isReducibleSet(base) {
        return .object(try filterLazily(base, context, coverage?.current ?? -1))
      }
      let kept = ValueArray()
      try markSortedSet(base)
      var elements: ValueArray? = nil
      var interval: IntervalValue? = nil
      if base.kind == .interval {
        interval = base.object!.asInterval
      } else {
        elements = try toFiniteSet(base).elements
      }
      let size = elements?.length ?? interval!.high - interval!.low + 1
      var position = 0
      while position < size {
        let element: Value =
          elements != nil ? elements![position] : .number(interval!.low + position)
        if let coverage = coverage { costCoverage(coverage, base, 1) }
        let value = try predicate(
          withScope(context, try bindPattern(context.scope, pattern, element)))
        if try expectFilterPredicate(value, expression, context.environment) {
          try addBoundedElement(kept, element)
        } else if isUniform {
          break
        }
        position += 1
      }
      if let coverage = coverage { costCoverage(coverage, base, 1) }
      return .object(createNormalizedSet(kept))
    }
  }
  if expression.kind == .setMap {
    let mapped = try getEvaluator(expression.expression!, environment)
    let coverage = environment.coverage
    return { context in
      let elements = ValueArray()
      let add: (Scope?) throws -> Bool = { scope in
        try addBoundedElement(elements, mapped(withScope(context, scope)))
        return false
      }
      if let coverage = coverage {
        _ = try forEachChargedBinding(expression.bounds, context, coverage, add)
      } else {
        _ = try forEachBinding(expression.bounds, context, add)
      }
      return .object(try createEnumeratedSet(elements))
    }
  }
  let set = expression.set
  if set == nil {
    return { _ in
      throw TlaEvaluationError(
        "TLC attempted to evaluate an unbounded CHOOSE.\nMake sure that the expression is of form CHOOSE x \\in S: P(x).\n\(describeRange(expression))"
      )
    }
  }
  let body = try getEvaluator(expression.body!, environment)
  let evaluateSet = try getEvaluator(set!, environment)
  let coverage = environment.coverage
  let isUniform = isUniformPredicate(expression.pattern!, expression.body!, environment)
  let describeNonTupleChoice: (BoundPattern, Value) throws -> String = { _, _ in
    "Attempted to compute the value of an expression of form\nCHOOSE <<x1, ... , xN>> \\in S: P, but S was not a set\nof N-tuples.\n\(describeRange(expression))"
  }
  let choose: (Context, BoundElements, ChargedEnumerator?) throws -> Value = {
    context, elements, enumerator in
    var chosen: Value? = nil
    _ = try someElement(elements) { element in
      _ = try enumerator?.next()
      let scope = try bindPattern(
        context.scope, expression.pattern!, element, describeNonTupleChoice)
      if !(try expectBooleanBody(
        try body(withScope(context, scope)), expression, context.environment))
      {
        return isUniform
      }
      chosen = element
      return true
    }
    if chosen != nil { return chosen! }
    _ = try enumerator?.next()
    throw createNoChoiceError(expression)
  }
  if let coverage = coverage {
    return { context in
      let base = try evaluateSet(context)
      try normalizeChoices(base, expression)
      let bound = try getChargedBound(coverage, base, .normalized) { value in
        try getNormalizedElements(value, set!, context.environment.runtime.version)
      }
      return try choose(context, bound.elements, try createBoundEnumerator(coverage, bound))
    }
  }
  return { context in
    try choose(
      context,
      try getChoiceElements(
        try evaluateSet(context), expression, set!, context.environment.runtime.version),
      nil)
  }
}
