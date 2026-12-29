/// tla-ts src/tlc/replay.ts, lines 766-1065

private let builtInOperators: Set<String> = [
  "=",
  "#",
  "~",
  "<=>",
  "/\\",
  "\\/",
  "=>",
  "\\in",
  "\\notin",
  "\\subseteq",
  "\\cup",
  "\\cap",
  "\\",
  "SUBSET",
  "UNION",
  "DOMAIN",
  "~>",
  "-+->",
  "\\cdot",
]

func visitDefined(
  _ replay: Replay, _ expression: Expression, _ items: ActionItem?, _ scope: Scope?,
  _ partial: State, _ node: Int
) throws -> Bool {
  let context = getContext(replay, scope, partial)
  if expression.kind == .identifier {
    let binding = lookupScope(scope, expression.name!)
    // TLC's enabled enters a LazyValue that holds a value, where getNextStates takes the value.
    if case .thunk(let thunk)? = binding {
      let isThunkVisit: Bool
      if replay.isEnabled {
        isThunkVisit = !thunk.isReleased
      } else {
        isThunkVisit =
          (try !hasCachedValue(thunk, context)
            || getLetDefinition(expression.name, scope) != nil)
          && getBodyLiteral(thunk.expression, replay.environment) == nil
      }
      if isThunkVisit {
        let thunkNode: Int
        if case .node(let site)? = thunk.site { thunkNode = site } else { thunkNode = node }
        return try visit(replay, thunk.expression, items, thunk.scope, partial, thunkNode)
      }
    }
    if case .value(let valueBinding)? = binding, let argument = valueBinding.argument {
      return try visit(replay, argument, items, scope, partial, node)
    }
    if case .operator(.closure(let closure))? = binding, closure.params.isEmpty,
      getBodyLiteral(closure.body, replay.environment) == nil
    {
      return try visit(replay, closure.body, items, closure.scope, partial, node)
    }
    let definition: Definition?
    if binding != nil || replay.environment.constants.has(expression.name!) {
      definition = nil
    } else {
      definition = replay.environment.definitions.get(expression.name!)
    }
    let `operator`: Operator?
    if binding != nil {
      `operator` = nil
    } else {
      `operator` = try resolveEnteredOperator(expression.name!, replay.environment)
    }
    if case .closure(let closure)? = `operator`, closure.params.isEmpty,
      !replay.environment.variableIndex.has(expression.name!)
    {
      var isLookup = false
      if let definition {
        isLookup = try hasLookupValue(definition, replay.environment)
      }
      if !isLookup {
        return try visit(replay, closure.body, items, closure.scope, partial, node)
      }
    }
    let functionBody = try getEnteredFunctionBody(definition, replay.environment)
    if let functionBody {
      return try visit(replay, functionBody, items, nil, partial, node)
    }
    let variableIndex =
      binding != nil ? nil : replay.environment.variableIndex.get(expression.name!)
    let lookupState: State? =
      replay.isInit ? partial : replay.isEnabled ? replay.current : nil
    if variableIndex != nil, let lookupState, lookupState.getAssigned(variableIndex!) == nil {
      throw try createUnassignedConjunctError(
        replay.environment, replay.run, expression, variableIndex!)
    }
    // TLC's Tool#lookup returns a variable's own value, which CallStackTool#eval doesn't copy.
    let lookupValue: Value?
    if variableIndex == nil {
      lookupValue = nil
    } else {
      lookupValue = (replay.isInit ? partial : replay.current)?.getAssigned(variableIndex!)
    }
    let result = try lookupValue ?? evaluateOperatorAt(replay, node, expression, context)
    return try visitValue(replay, expression, result, items, partial, node)
  }
  let `operator` = resolveApplyOperator(expression, context)
  if case .closure(let closure)? = `operator`, closure.params.count == expression.args.count,
    getBodyLiteral(closure.body, replay.environment) == nil
  {
    let bound = try runAt(replay, node) {
      try bindOperatorArguments(closure, expression.args, context)
    }
    return try visit(replay, closure.body, items, bound, partial, node)
  }
  let value =
    try builtInOperators.contains(expression.operatorName!)
    ? evaluateAt(replay, node, expression, context)
    : evaluateOperatorAt(replay, node, expression, context)
  return try visitValue(replay, expression, value, items, partial, node)
}

func proceedWithValue(
  _ replay: Replay, _ items: ActionItem?, _ partial: State, _ index: Int, _ value: Value,
  _ node: Int
) throws -> Bool {
  let assigned = partial.getAssigned(index)
  if assigned == nil {
    return try proceed(replay, items, assign(partial, index, value), node)
  }
  return try isReceiverEqual(assigned!, value) && proceed(replay, items, partial, node)
}

func createItem(
  _ replay: Replay, _ kind: ExpressionItemKind, _ expression: Expression, _ scope: Scope?,
  _ node: Int, _ rest: ActionItem?
) -> ExpressionItem {
  ExpressionItem(
    kind: kind, expression: expression, scope: scope, node: node,
    frameDepth: replay.coverage?.frames.count ?? 0, rest: rest)
}

func visitAssignment(
  _ replay: Replay, _ expression: Expression, _ items: ActionItem?, _ scope: Scope?,
  _ partial: State, _ node: Int
) throws -> Bool {
  let target = expression.args[0]
  let source = expression.args[1]
  let index: Int?
  if replay.isInit {
    index = try getVariable(replay.environment, target, scope)
  } else {
    index = try getPrimedVariable(replay.environment, target, scope)
  }
  let context = getContext(replay, scope, partial)
  if index == nil {
    let condition = try evaluateAt(replay, node, expression, context)
    guard case .boolean(true) = condition else { return false }
    return try proceed(replay, items, partial, node)
  }
  let value = try evaluateAt(replay, node, source, context)
  let assigned = partial.getAssigned(index!)
  if expression.operatorName == "=" {
    return try proceedWithValue(replay, items, partial, index!, value, node)
  }
  let set: Value
  if expression.operatorName != "\\subseteq" {
    set = value
  } else if let coverage = replay.coverage {
    set = .object(
      SubsetValue(value, SetCost(node: node, charges: coverage, isConverted: false)))
  } else {
    set = .object(SubsetValue(value, nil))
  }
  if let setObject = set.object, set !== value {
    replay.callStack?.sources.set(setObject, source)
  }
  if let assigned {
    let isMember: MemberTest = replay.coverage?.isMember ?? isElementOf
    let sets = setTrace.sets
    sets?.push(set)
    let isContained = try runAt(replay, node) { try isMember(assigned, set) }
    sets?.pop()
    return try isContained && proceed(replay, items, partial, node)
  }
  if !isTlcEnumerable(set) {
    throw createRunError(replay.run, try getNotEnumerableMessage(replay.run, expression))
  }
  let generator = replay.generator
  let coverage = replay.coverage
  var isProduced = false
  let proceedWith: (Value) throws -> Bool = { element in
    let isProducedNow = try proceed(replay, items, assign(partial, index!, element), node)
    isProduced = isProducedNow || isProduced
    return false
  }
  if let generator {
    let runtime = replay.environment.runtime
    var isKeptProduced = false
    let isKept = try someRandomElement(
      set,
      runtime.getRandom(),
      runtime.version,
      coverage,
      { element in
        isKeptProduced = try proceed(replay, items, assign(partial, index!, element), node)
        return generator.kept > 0
      }
    )
    if isKept { return isKeptProduced }
  }
  if let coverage, try forEachChargedElement(coverage, set, { _ = try proceedWith($0) }) {
    return isProduced
  }
  var isUncachedFilter = false
  if case .object(let setObject) = set, setObject.kind == .filteredSet {
    isUncachedFilter = !setObject.asFilteredSet.isCached
  }
  if coverage == nil || isUncachedFilter {
    _ = try someStreamedElement(set, proceedWith)
    return isProduced
  }
  let drawn = try shareSubsetBase(set, coverage)
  let elements: BoundElements
  if case .object(let drawnObject) = drawn, drawnObject.kind == .interval {
    elements = .interval(drawnObject.asInterval)
  } else {
    elements = .values(try getChargedElements(coverage!, drawn) { try getStreamedElements(drawn) })
  }
  let enumerator = try createChargedEnumerator(coverage!, drawn, elements, false)
  // TLC's \in enumerates an interval without sizing it, which fails past 2^31 - 1 elements.
  let count: Int
  if case .interval(let interval) = elements {
    count = max(0, interval.high - interval.low + 1)
  } else {
    count = try getElementCount(elements)
  }
  var position = 0
  while position < count {
    _ = try enumerator.next()
    _ = try proceedWith(getElementAt(elements, position))
    position += 1
  }
  _ = try enumerator.next()
  return isProduced
}

private let enabledTemporalForms: [ExpressionKind: String] = [
  .always: "[]",
  .eventually: "<>",
  .weakFairness: "WF",
  .strongFairness: "SF",
]

func getEnabledFailure(_ expression: Expression) -> String? {
  let form: String?
  if expression.kind == .apply
    && (expression.operatorName == "~>" || expression.operatorName == "-+->")
  {
    form = expression.operatorName == "~>" ? "a ~> b" : "a -+-> formula"
  } else {
    form = enabledTemporalForms[expression.kind]
  }
  if let form {
    return
      "In computing ENABLED, TLC encountered a temporal formula (\(form)).\n\(describeRange(expression))"
  }
  if expression.kind == .unboundedQuantifier {
    return expression.isTemporal == true
      ? "In computing ENABLED, TLC encountered temporal quantifier.\n\(describeRange(expression))"
      : "In computing ENABLED, TLC encountered unbounded quantifier. Make sure that the expression is of form \(expression.quantifier == .forall ? "\\A" : "\\E") x \\in S: P(x).\n\(describeRange(expression))"
  }
  if expression.kind == .choose && expression.set == nil {
    return
      "In computing ENABLED, TLC encountered unbounded CHOOSE. Make sure that the expression is of form CHOOSE x \\in S: P(x).\n\(describeRange(expression))"
  }
  return nil
}

func forEachExistentialBinding(
  _ replay: Replay, _ bounds: [Bound], _ context: Context, _ node: Int,
  _ visitBinding: (Scope?) throws -> Bool
) throws -> Bool {
  if replay.generator != nil {
    let orders = try runAt(replay, node) {
      try mapBoundValues(
        bounds,
        { set in try evaluate(set, context) },
        { value, set in
          try createBoundOrder(value, set, replay.environment.runtime, replay.coverage)
        }
      )
    }
    let random = try replay.environment.runtime.getRandom()
    return try forEachRandomBinding(bounds, orders, context.scope, random, visitBinding)
  }
  if let coverage = replay.coverage {
    return try forEachChargedBinding(bounds, context, coverage, visitBinding, node)
  }
  return try forEachBinding(bounds, context, visitBinding)
}

func evaluateArgument(_ expression: Expression, _ context: Context) throws -> Value {
  let args = ValueArray(try expression.args.map { try evaluate($0, context) })
  return args.length == 1 ? args[0] : .object(createTuple(args))
}
