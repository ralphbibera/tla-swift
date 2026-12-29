/// tla-ts src/evaluate.ts, lines 3393-3422, 3486-3817

func rebindLazyConstruction(_ value: LazyFunctionValue, _ tracing: Environment) throws
  -> LazyFunctionValue?
{
  guard isKeptLazyFunction(.object(value)), let kept = value as? KeptLazyFunctionValue else {
    return nil
  }
  let lambda = kept.lambda!
  guard let construction = lambda.construction, lambda.context.environment !== tracing else {
    return nil
  }
  var context = lambda.context
  context.environment = tracing
  let rebound = try getFunctionBuilder(construction, tracing).createLazy(value.domain, context)
  rebound.enumerated = value.enumerated
  return rebound
}

func isRebindable(_ value: Value) -> Bool {
  guard case .object(let object) = value else { return false }
  if object.kind == .filteredSet { return object.asFilteredSet.rebind != nil }
  if object.kind == .lazyFunction {
    guard let kept = object as? KeptLazyFunctionValue else { return false }
    return kept.rebind != nil
  }
  return false
}

// TLC's CallStackTool#eval hands out each FcnLambdaValue as a copy.
func getTracedValue(_ computed: Value, _ tracing: Environment) throws -> Value {
  if isRebindable(computed), case .object(let object) = computed {
    if object.kind == .filteredSet {
      return try object.asFilteredSet.rebind!(tracing, getFilterInput(object.asFilteredSet))
    }
    if let kept = object as? KeptLazyFunctionValue {
      return try kept.rebind!(tracing)
    }
  }
  guard case .object(let object) = computed, object.kind == .lazyFunction else { return computed }
  let lazy = object.asLazyFunction
  if let rebound = try rebaseLazyFunction(
    lazy,
    { base in
      try rebindLazyConstruction(base, tracing)
    })
  {
    return .object(rebound)
  }
  return lazy.isApplicationObserved ? .object(copyLazyValue(lazy)) : computed
}

/// `{ ...computed }` of a value that \cap or \ returned whole.
private func copyObject(_ object: ObjectValue) -> ObjectValue {
  let copy: ObjectValue
  switch object.kind {
  case .set:
    let set = object.asSet
    let copied = SetValue(set.elements)
    copied.writtenElements = set.writtenElements
    copied.hash = set.hash
    copied.fingerprint = set.fingerprint
    copied.fpCache = set.fpCache
    copied.costNode = set.costNode
    copy = copied
  case .interval:
    copy = IntervalValue(object.asInterval.low, object.asInterval.high)
  case .infiniteSet:
    copy = InfiniteSetValue(object.asInfiniteSet.name)
  case .mixedSet:
    copy = MixedSetValue(object.asMixedSet.elements)
  case .subset:
    copy = SubsetValue(object.asSubset.base, object.asSubset.cost)
  case .kSubset:
    let set = object.asKSubset
    copy = KSubsetValue(set.base, set.size, set.cost)
  case .functionSet:
    let set = object.asFunctionSet
    copy = FunctionSetValue(set.domain, set.range, set.hasFilter, set.cost)
  case .recordSet:
    let set = object.asRecordSet
    copy = RecordSetValue(set.names, set.sets, set.hasFilter, set.cost)
  case .productSet:
    let set = object.asProductSet
    copy = ProductSetValue(set.factors, set.hasFilter, set.cost)
  case .sequenceSet:
    copy = SequenceSetValue(object.asSequenceSet.base)
  case .setOperation:
    let set = object.asSetOperation
    copy = SetOperationValue(set.operator, set.left, set.right, set.hasFilter, set.cost)
  case .union:
    copy = UnionValue(object.asUnion.base, object.asUnion.cost)
  case .filteredSet:
    let set = object.asFilteredSet
    let copied = FilteredSetValue(set.base, set.test)
    copied.isPassObserved = set.isPassObserved
    copied.startPass = set.startPass
    copied.charges = set.charges
    copied.source = set.source
    copied.enumerateCompiled = set.enumerateCompiled
    copied.rebind = set.rebind
    copy = copied
  default:
    return object
  }
  copy.flags = object.flags
  if isLazySet(object) {
    copy.asLazySet.enumerated = object.asLazySet.enumerated
    copy.asLazySet.isCached = object.asLazySet.isCached
  }
  return copy
}

func traceEvaluator(
  _ expression: Expression, _ evaluator: @escaping Evaluator, _ environment: Environment,
  _ callStack: CallStack
) -> Evaluator {
  { context in
    try checkEngineStack()
    callStack.expressions.append(expression)
    let outerChildStart = callStack.childStart
    let childStart = callStack.childExpressions.count
    callStack.childStart = childStart
    let outerSets = setTrace.sets
    let outerCallStack = setTrace.callStack
    let sets = outerSets ?? ValueArray()
    let depth = sets.length
    setTrace.sets = sets
    setTrace.callStack = callStack
    do {
      defer {
        if !callStack.isFrozen { callStack.expressions.removeLast() }
        callStack.childStart = outerChildStart
        if sets.length > depth { sets.items.removeLast(sets.length - depth) }
        setTrace.sets = outerSets
        setTrace.callStack = outerCallStack
      }
      do {
        let computed = try evaluator(context)
        let traced = callStack.isSourcing ? try getTracedValue(computed, environment) : computed
        // TLC's CallStackTool#eval hands out a new value for \cap and \, so their source never lands on an operand they return whole.
        let value: Value
        if traced === computed, case .object(let computedObject) = computed,
          expression.kind == .apply,
          expression.operatorName == "\\cap" || expression.operatorName == "\\",
          expression.args.contains(where: { argument in
            guard let child = getChildValue(callStack, argument) else { return false }
            return child === computed
          })
        {
          value = .object(copyObject(computedObject))
        } else {
          value = traced
        }
        let coverage = environment.coverage
        if let coverage, value !== computed, case .object(let computedObject) = computed,
          case .object(let valueObject) = value
        {
          let node = coverage.values.get(computedObject)
          if let node { coverage.values.set(valueObject, node) }
        }
        if callStack.childExpressions.count > childStart {
          callStack.childExpressions.removeSubrange(childStart...)
        }
        if callStack.childValues.count > childStart {
          callStack.childValues.removeSubrange(childStart...)
        }
        let last = childStart - 1
        if last >= outerChildStart
          && getItem(callStack.childExpressions, last) === expression
        {
          callStack.childValues[last] = value
        } else {
          callStack.childExpressions.append(expression)
          callStack.childValues.append(value)
        }
        if isSourced(expression) && !environment.bodyValues.has(expression) {
          setSource(callStack, value, expression)
        }
        return value
      } catch {
        let failed: Expression?
        if let tlaError = error as? TlaError {
          failed = callStack.failures.get(tlaError)
        } else {
          failed = nil
        }
        if let tlaError = error as? TlaError { callStack.failures.set(tlaError, expression) }
        let receiver =
          error is TlaWarningAsError
          ? nil : getReceiver(expression, callStack, context.scope)
        var isChildFailure = getChildren(expression).contains { $0 === failed }
        if !isChildFailure && expression.kind == .functionApplication,
          let failed, failed.kind == .tuple,
          failed.location === expression.location,
          failed.elements.elementsEqual(expression.args, by: { $0 === $1 })
        {
          isChildFailure = true
        }
        let received: Value?
        if !isChildFailure, let receiver {
          received = getChildValue(callStack, receiver)
        } else {
          received = nil
        }
        if callStack.childExpressions.count > childStart {
          callStack.childExpressions.removeSubrange(childStart...)
        }
        if callStack.childValues.count > childStart {
          callStack.childValues.removeSubrange(childStart...)
        }
        try freezeCallStack(
          callStack,
          [received] + sets.slice(depth).items.map { Optional($0) },
          error)
        throw error
      }
    }
  }
}

// TLC's value methods turn a RuntimeException or an OutOfMemoryError into a FingerprintException.
func isFingerprintedError(_ error: any Error) -> Bool {
  error is TlaEvaluationError || error is TlaOutOfMemoryError
}

func freezeCallStack(
  _ callStack: CallStack, _ values: [Value?], _ error: any Error
) throws {
  let sources = getValueSources(callStack, values)
  let isFingerprinted = sources.count > 0 && isFingerprintedError(error)
  // TLC's CallStackTool doesn't catch the WrongInvocationException of -maxSetSize or an OutOfMemoryError, so it pops the frames.
  if !isFingerprinted
    && (error is TlaSetBoundError || error is TlaOutOfMemoryError)
  {
    return
  }
  if isFingerprinted {
    if !callStack.isFrozen { callStack.expressions.append(contentsOf: sources) }
    let inner = callStack.fingerprint
    let reason: String
    if let inner {
      reason = inner.reason
    } else if let tlaError = error as? TlaError {
      reason = try tlaError.message
    } else {
      reason = ""
    }
    callStack.fingerprint = FingerprintFailure(
      sources: sources + (inner?.sources ?? []),
      reason: reason)
  }
  callStack.isFrozen = true
}

// Deviation from TLC: CallStackTool#setSource writes the source onto a shared value, such as a cached IntValue or BoolValue.TRUE, so TLC names the source of one 3 for every 3.
// TLC's FingerprintException#getNewHead adds a frame each time a value method catches, so a set that a method of another value re-enters repeats.
func getValueSources(_ callStack: CallStack, _ values: [Value?]) -> [Expression] {
  var sources: [Expression] = []
  for index in 0..<values.count {
    let item = values[index]
    if index > 0 {
      switch (values[index - 1], item) {
      case (nil, nil): continue
      case (let previous?, let current?) where previous === current: continue
      default: break
      }
    }
    var source: Expression? = nil
    if let item, case .object(let object) = item {
      source = callStack.sources.get(object)
    }
    if let source { sources.append(source) }
  }
  return sources
}

func headFingerprint(
  _ callStack: CallStack, _ source: Expression, _ error: any Error, _ depth: Int
) throws {
  if !isFingerprintedError(error) { return }
  var removed = ValueArray()
  if let sets = setTrace.sets {
    removed = sets.slice(depth)
    if sets.length > depth { sets.items.removeSubrange(depth...) }
  }
  let sources = [source] + getValueSources(callStack, removed.items.map { Optional($0) })
  if !callStack.isFrozen { callStack.expressions.append(contentsOf: sources) }
  callStack.isFrozen = true
  let inner = callStack.fingerprint
  let reason: String
  if let inner {
    reason = inner.reason
  } else if let tlaError = error as? TlaError {
    reason = try tlaError.message
  } else {
    reason = ""
  }
  callStack.fingerprint = FingerprintFailure(
    sources: sources + (inner?.sources ?? []),
    reason: reason)
}

func createTracingEnvironment(_ environment: Environment) -> TracingEnvironment {
  let copy = environment.copy()
  copy.evaluators = WeakMap()
  copy.entryEvaluators = WeakMap()
  copy.definitionEvaluators = WeakMap()
  let callStack = CallStack()
  callStack.isSourcing = true
  copy.callStack = callStack
  return copy
}

func createViewTracingEnvironment(_ tracing: TracingEnvironment) -> TracingEnvironment {
  let copy = createTracingEnvironment(tracing)
  let callStack = CallStack()
  callStack.isSourcing = false
  if let sources = tracing.callStack?.sources { callStack.sources = sources }
  copy.callStack = callStack
  return copy
}

// TLC evaluates `a /\ b /\ c` as `(a /\ b) /\ c`, so its call stack holds each prefix.
func compileTracedJunction(
  _ expression: Expression, _ operands: [Evaluator], _ callStack: CallStack?
) -> Evaluator? {
  let range = expression.location.range
  let prefixEnds = expression.prefixEnds
  guard let callStack, expression.isBulleted != true, let range, let prefixEnds,
    operands.count >= 3
  else {
    return nil
  }
  let prefixes = Array(
    prefixEnds.prefix(operands.count - 2).map { end in
      expression.copy(
        location: Point(
          line: expression.location.line, column: expression.location.column,
          range: withRangeEnd(range, end)))
    }.reversed())
  let isAnd = expression.kind == .and
  return { context in
    callStack.expressions.append(contentsOf: prefixes)
    for index in 0..<operands.count {
      if index >= 2 && !callStack.isFrozen { callStack.expressions.removeLast() }
      let value = try operands[index](context)
      guard case .boolean(let bool) = value else {
        throw createJunctionError(expression, index, value)
      }
      if bool != isAnd {
        if !callStack.isFrozen {
          callStack.expressions.removeLast(prefixes.count - max(index - 1, 0))
        }
        return .boolean(bool)
      }
    }
    return .boolean(isAnd)
  }
}

func traceFrames(
  _ expression: Expression, _ frames: [Expression], _ evaluator: @escaping Evaluator,
  _ callStack: CallStack
) -> Evaluator {
  { context in
    if callStack.expressions.last === expression { return try evaluator(context) }
    callStack.expressions.append(contentsOf: frames)
    do {
      defer {
        if !callStack.isFrozen { callStack.expressions.removeLast(frames.count) }
      }
      return try evaluator(context)
    }
  }
}

func getTaggedValueTest(_ expression: Expression) -> ((Value) -> Bool)? {
  switch expression.kind {
  case .setEnumeration:
    return { _ in true }
  case .setMap:
    return isReducibleSet
  case .setFilter:
    return { value in
      if isReducibleSet(value) { return true }
      return value.object?.kind == .filteredSet
    }
  default:
    return nil
  }
}

func getSetCost(
  _ coverage: Coverage, _ expression: Expression, _ sets: SetCostInput, _ domain: Value? = nil
) -> SetCost? {
  let node =
    (getItem(coverage.expressions, coverage.current) ?? nil) === expression
    ? coverage.current : nil
  if node != nil || hasSetCosts(coverage, sets) {
    return SetCost(node: node, charges: coverage, isConverted: false)
  }
  if let domain, isCostedSet(coverage, domain) {
    return SetCost(node: node, charges: coverage, isConverted: false)
  }
  return nil
}

func countEvaluator(
  _ expression: Expression, _ evaluator: @escaping Evaluator, _ coverage: Coverage
) -> Evaluator {
  let site = getCoverageSite(coverage, expression)
  let isTagged = getTaggedValueTest(expression)
  let isCostModelled = expression.kind == .tuple || expression.kind == .record
  return { context in
    let outer = coverage.current
    if outer < 0 || !site.isCovered { return try evaluator(context) }
    let node = getCoverageNode(coverage, outer, expression, site)
    countCoverage(coverage, node)
    coverage.current = node
    do {
      defer { coverage.current = outer }
      let value = try evaluator(context)
      if isCostModelled, case .object(let object) = value, object.kind == .function {
        object.asFunction.costModel = coverage.getCostModel(node)
      } else if let isTagged, case .object(let object) = value, isTagged(value) {
        coverage.values.set(object, node)
      }
      return value
    }
  }
}

func countSubstitution(
  _ substitution: Substitution, _ evaluator: @escaping Evaluator, _ coverage: Coverage
) -> Evaluator {
  { context in
    let outer = coverage.current
    let node = getSubstitutionNode(coverage, substitution, context.next === nullState)
    coverage.current = node == -1 && outer < 0 ? outer : node
    do {
      defer { coverage.current = outer }
      return try evaluator(context)
    }
  }
}

func enterEvaluator(
  _ frames: [Expression], _ evaluator: @escaping Evaluator, _ coverage: Coverage
) -> Evaluator {
  { context in
    let entered = enterFrames(coverage, frames, coverage.current, true)
    if entered == 0 { return try evaluator(context) }
    do {
      defer { exitFrames(coverage, entered) }
      return try evaluator(context)
    }
  }
}

func getCoverageEvaluator(
  _ expression: Expression, _ evaluator: @escaping Evaluator, _ coverage: Coverage
) -> Evaluator {
  let frames = substitutionFrames.get(expression)
  if let frames, frames.contains(where: { frameSubstitutions.has($0) }) {
    return enterEvaluator(frames, countEvaluator(expression, evaluator, coverage), coverage)
  }
  let substitution = substitutedExpressions.get(expression)
  guard let substitution else { return countEvaluator(expression, evaluator, coverage) }
  if substitution.replacement === expression {
    return countSubstitution(
      substitution,
      countEvaluator(expression, evaluator, coverage),
      coverage)
  }
  var replaced: [Substitution] = []
  for frame in frames ?? [] {
    if let outer = substitutedExpressions.get(frame), outer.replacement !== frame {
      replaced.append(outer)
    }
  }
  var inner = evaluator
  for item in (replaced + [substitution]).reversed() {
    inner = countSubstitution(
      item, countEvaluator(item.replacement, inner, coverage), coverage)
  }
  return countEvaluator(expression, inner, coverage)
}
