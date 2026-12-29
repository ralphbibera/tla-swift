/// tla-ts src/evaluate.ts, lines 976-1049, 1065-1376

func getStaticVariableIndex(
  _ expression: Expression, _ environment: Environment, _ isPrimed: Bool,
  _ visited: WeakSet<Definition> = WeakSet()
) -> Int? {
  if expression.kind == .prime && isPrimed {
    return getStaticVariableIndex(expression.expression!, environment, false, visited)
  }
  if expression.kind == .label {
    return getStaticVariableIndex(expression.body!, environment, isPrimed, visited)
  }
  if expression.kind != .identifier || isLocallyResolved(expression) { return nil }
  let index = environment.variableIndex.get(expression.name!)
  if let index { return isPrimed ? nil : index }
  guard let definition = getZeroArityBody(expression.name!, environment),
    !visited.has(definition)
  else { return nil }
  visited.add(definition)
  return getStaticVariableIndex(definition.body, environment, isPrimed, visited)
}

// TLC's enabledUnchanged conses a tuple's other elements first to last, so it checks them last to first.
func toEnabledUnchangedOrder<Item>(_ items: [Item]) -> [Item] {
  items.count > 2 ? [items[0]] + Array(items.dropFirst().reversed()) : items
}

func getUnchangedVariables(
  _ expression: Expression, _ environment: Environment, _ isEnabled: Bool = false,
  _ visited: OrderedSet<String> = OrderedSet(), _ written: Expression? = nil
) -> [UnchangedVariable]? {
  if expression.kind == .tuple {
    let variables = expression.elements.map { element in
      getUnchangedVariables(element, environment, isEnabled, visited)
    }
    if !variables.allSatisfy({ $0 != nil }) { return nil }
    let lists = variables.compactMap { $0 }
    let ordered = isEnabled ? toEnabledUnchangedOrder(lists) : lists
    return Array(ordered.joined())
  }
  if expression.kind == .label {
    guard let index = getStaticVariableIndex(expression.body!, environment, false) else {
      return nil
    }
    return [UnchangedVariable(index: index, expression: written ?? expression)]
  }
  if expression.kind != .identifier || visited.has(expression.name!) { return nil }
  let index = environment.variableIndex.get(expression.name!)
  if let index { return [UnchangedVariable(index: index, expression: written ?? expression)] }
  guard let definition = getZeroArityBody(expression.name!, environment) else { return nil }
  visited.add(expression.name!)
  return getUnchangedVariables(
    definition.body, environment, isEnabled, visited, written ?? expression)
}

func isUnchangedState(_ indexes: [Int], _ state: State?, _ next: State?) throws -> Bool? {
  guard let state = state, let next = next else { return nil }
  for index in 0..<indexes.count {
    if state.getAssigned(indexes[index]) == nil || next.getAssigned(indexes[index]) == nil {
      return nil
    }
  }
  for index in 0..<indexes.count {
    guard let value = state.getAssigned(indexes[index]),
      let nextValue = next.getAssigned(indexes[index])
    else { return nil }
    if !(try isReceiverEqual(value, nextValue)) { return false }
  }
  return true
}

func getBoundExplanation(_ set: Value, _ text: String) -> String? {
  let quantified =
    "universally (\\A) or existentially (\\E) quantify over \(text), because this would require checking an\ninfinite number of cases."
  if case .object(let object) = set, object.kind == .sequenceSet {
    return
      "In TLA+, Seq(S) represents the set of all finite sequences whose elements come from the set S. Even when S\nis a finite set, the number of possible sequences in Seq(S) is unbounded because sequences can have any\nfinite length (e.g., length 0, 1, 2, and so on). As a result, TLC cannot evaluate expressions that\n\(quantified) Note that for a finite set of sequences s, TLC handles s \\subseteq Seq(S).\nSee https://explain.tlapl.us/seq-unenumerable for additional details."
  }
  if case .object(let object) = set, object.kind == .infiniteSet,
    object.asInfiniteSet.name != .string, object.asInfiniteSet.name != .any
  {
    return
      "The set \(object.asInfiniteSet.name.rawValue) contains infinitely many elements. As a result, TLC cannot evaluate expressions that\n\(quantified) Note that TLC handles set membership like T \\subseteq \(object.asInfiniteSet.name.rawValue) for any finite set T."
  }
  return nil
}

func checkEnumerable(_ set: Value, _ expression: Expression, _ version: TlcVersion) throws {
  if !isSetValue(set) || isOverriddenSet(set) {
    let text = prettyPrint(try formatValue(set))
    let explanation = version == .v174 ? nil : getBoundExplanation(set, text)
    if let explanation {
      throw TlaEvaluationError(
        "TLC encountered the non-enumerable quantifier bound\n\(text)\n\(describeNode(expression))\n\(explanation)"
      )
    }
    throw TlaEvaluationError(
      "TLC encountered a non-enumerable quantifier bound\n\(text).\n\(describeNode(expression))")
  }
}

func getEnumeratedElements(
  _ set: Value, _ expression: Expression, _ version: TlcVersion, _ isBounded: Bool = true
) throws -> ElementList {
  try checkEnumerable(set, expression, version)
  if case .object(let object) = set, object.kind == .interval {
    return .values(try getIntervalElements(object.asInterval))
  }
  let shared = try shareOrderedSubsetBase(set)
  if let subsets = try getLazySubsets(shared) { return .subsets(subsets) }
  return .values(try getNormalizedSetElements(shared, isBounded))
}

func getContextElements(_ set: Value, _ expression: Expression, _ version: TlcVersion) throws
  -> ElementList
{
  if version != .v174 { return try getEnumeratedElements(set, expression, version) }
  try checkEnumerable(set, expression, version)
  let shared = try shareSubsetBase(set)
  if let subsets = try getLazySubsets(shared) { return .subsets(subsets) }
  return .values(try getStreamedElements(shared))
}

// Deviation from TLC: Tool#contexts walks a bound through IntervalValue#toSetEnum and runs out of memory on a large interval.
func getKeptInterval(_ set: Value) throws -> IntervalValue? {
  guard case .object(let object) = set, object.kind == .interval else { return nil }
  _ = try getCardinality(set)
  return object.asInterval
}

func getQuantifierElements(_ set: Value, _ expression: Expression, _ version: TlcVersion) throws
  -> BoundElements
{
  if let interval = try getKeptInterval(set) { return .interval(interval) }
  return BoundElements(try getContextElements(set, expression, version))
}

func createBoundOrder(
  _ set: Value, _ expression: Expression, _ runtime: CheckerRuntime,
  _ charges: ChargeTable? = nil
) throws -> RandomOrder {
  try checkEnumerable(set, expression, runtime.version)
  return try createRandomOrder(set, try runtime.getRandom(), runtime.version, charges)
}

func getNormalizedElements(
  _ set: Value, _ expression: Expression, _ version: TlcVersion, _ isBounded: Bool = true
) throws -> BoundElements {
  if let interval = try getKeptInterval(set) { return .interval(interval) }
  return BoundElements(try getEnumeratedElements(set, expression, version, isBounded))
}

func someElement(_ elements: BoundElements, _ visit: (Value) throws -> Bool) throws -> Bool {
  switch elements {
  case .values(let values):
    let items = values.items
    let count = items.count
    var index = 0
    while index < count {
      if try visit(items[index]) { return true }
      index += 1
    }
    return false
  case .subsets(let subsets):
    return try someSubset(
      subsets.base, subsets.smallest, subsets.largest, { try visit(.object($0)) },
      subsets.costNode)
  case .interval(let interval):
    var element = interval.low
    while element <= interval.high {
      if try visit(.number(element)) { return true }
      element += 1
    }
    return false
  }
}

func getElementCount(_ elements: BoundElements) throws -> Int {
  switch elements {
  case .values(let values): return values.length
  case .subsets(let subsets): return getLazySubsetCount(subsets)
  case .interval(let interval): return try getIntervalSize(interval.low, interval.high)
  }
}

func getElementAt(_ elements: BoundElements, _ position: Int) -> Value {
  switch elements {
  case .values(let values): return values[position]
  case .subsets(let subsets): return .object(getLazySubsetAt(subsets, position))
  case .interval(let interval): return .number(interval.low + position)
  }
}

func mapBoundSets<Result>(_ bounds: [Bound], _ map: (Expression, Int) throws -> Result) throws
  -> [Result]
{
  var previous: Result?
  return try bounds.enumerated().map { index, bound in
    if !hasSameSetAsPrevious(bounds, index) { previous = try map(bound.set, index) }
    return previous!
  }
}

// TLC's Tool#contexts evaluates the set of `e, f \in S` once but asks it for its elements at each name.
func mapBoundValues<Result>(
  _ bounds: [Bound], _ evaluateSet: (Expression) throws -> Value,
  _ map: (Value, Expression) throws -> Result
) throws -> [Result] {
  var value: Value = .boolean(false)
  return try bounds.enumerated().map { index, bound in
    if !hasSameSetAsPrevious(bounds, index) { value = try evaluateSet(bound.set) }
    return try map(value, bound.set)
  }
}

func getBoundElements(_ bounds: [Bound], _ context: Context) throws -> [BoundElements] {
  try mapBoundValues(
    bounds,
    { set in try evaluate(set, context) },
    { value, set in try getQuantifierElements(value, set, context.environment.runtime.version) })
}

func forEachBoundElement(
  _ bounds: [Bound], _ sets: [BoundElements], _ scope: Scope?,
  _ visit: (Scope?) throws -> Bool
) throws -> Bool {
  func visitBound(_ index: Int, _ bound: Scope?) throws -> Bool {
    if index < 0 { return try visit(bound) }
    let pattern = bounds[index].pattern
    switch sets[index] {
    case .values(let values):
      let items = values.items
      let count = items.count
      var position = 0
      while position < count {
        let next = try bindPattern(bound, pattern, items[position])
        if try visitBound(index - 1, next) { return true }
        position += 1
      }
      return false
    case .interval(let interval):
      var element = interval.low
      while element <= interval.high {
        let next = try bindPattern(bound, pattern, .number(element))
        if try visitBound(index - 1, next) { return true }
        element += 1
      }
      return false
    case .subsets(let subsets):
      return try someSubset(
        subsets.base, subsets.smallest, subsets.largest,
        { element in
          let next = try bindPattern(bound, pattern, .object(element))
          return try visitBound(index - 1, next)
        },
        subsets.costNode)
    }
  }
  return try visitBound(bounds.count - 1, scope)
}

func advanceRandomElements(_ orders: [RandomOrder], _ elements: ValueArray) throws -> Bool {
  for index in 0..<orders.count {
    var element = try orders[index].next()
    let hasAdvanced = element != nil
    if !hasAdvanced && index < orders.count - 1 {
      orders[index].restart()
      element = try orders[index].next()
    }
    if element == nil { return false }
    elements[index] = element!
    if hasAdvanced { return true }
  }
  return false
}

// TLC's ContextEnumerator draws the next elements before the body of the current ones runs, which shows in the random numbers the body gets.
func forEachRandomBinding(
  _ bounds: [Bound], _ orders: [RandomOrder], _ scope: Scope?, _ random: JavaRandom,
  _ visit: (Scope?) throws -> Bool
) throws -> Bool {
  let elements = ValueArray()
  for order in orders {
    guard let element = try order.next() else { return false }
    elements.push(element)
  }
  var hasNext = true
  while hasNext {
    var bound = scope
    var index = bounds.count - 1
    while index >= 0 {
      bound = try bindPattern(bound, bounds[index].pattern, elements[index])
      index -= 1
    }
    hasNext = try advanceRandomElements(orders, elements)
    if try visitRandomDraw(orders, random, { try visit(bound) }) { return true }
  }
  return false
}

func checkTuple(_ pattern: BoundPattern, _ element: Value) throws {
  if try getSequenceLength(element) != pattern.names.count {
    throw TlaEvaluationError(describeArgumentMismatch(pattern))
  }
}

func getBoundScopes(
  _ bounds: [Bound], _ sets: [BoundElements], _ scope: Scope?,
  _ advance: (() throws -> Void)? = nil
) throws -> BoundScopes {
  let sizes = try sets.map { try getElementCount($0) }
  // How many positions pass before a bound advances; both stop at Int.max, where JavaScript's numbers go on.
  var strides: [Int] = []
  var count = 1
  for size in sizes {
    strides.append(count)
    count = multiplySizes(count, size)
  }
  // TLC's ContextEnumerator binds every tuple before the first body, advancing the leftmost bound first.
  if count > 0 {
    for index in 0..<bounds.count {
      let pattern = bounds[index].pattern
      if pattern.kind == .tuple { try checkTuple(pattern, getElementAt(sets[index], 0)) }
    }
    var position = 0
    for index in 0..<bounds.count {
      let pattern = bounds[index].pattern
      if pattern.kind == .tuple {
        var item = 1
        while item < sizes[index] {
          if let advance {
            while position < multiplySizes(item, strides[index]) {
              try advance()
              position += 1
            }
          }
          try checkTuple(pattern, getElementAt(sets[index], item))
          item += 1
        }
      }
    }
    if let advance {
      while position < count {
        try advance()
        position += 1
      }
    }
  }
  let getScopeAt: (Int) throws -> Scope? = { position in
    var boundScope = scope
    var index = sets.count - 1
    while index >= 0 {
      let element = getElementAt(sets[index], position / strides[index] % sizes[index])
      boundScope = try bindPattern(boundScope, bounds[index].pattern, element)
      index -= 1
    }
    return boundScope
  }
  return BoundScopes(count: count, getScopeAt: getScopeAt)
}

func forEachBinding(
  _ bounds: [Bound], _ context: Context, _ visit: (Scope?) throws -> Bool
) throws -> Bool {
  if bounds.count == 1 {
    let bound = bounds[0]
    let elements = try getQuantifierElements(
      try evaluate(bound.set, context), bound.set, context.environment.runtime.version)
    let pattern = bound.pattern
    switch elements {
    case .values(let values):
      let items = values.items
      let count = items.count
      var index = 0
      while index < count {
        if try visit(try bindPattern(context.scope, pattern, items[index])) { return true }
        index += 1
      }
      return false
    case .interval(let interval):
      var element = interval.low
      while element <= interval.high {
        if try visit(try bindPattern(context.scope, pattern, .number(element))) { return true }
        element += 1
      }
      return false
    case .subsets(let subsets):
      return try someSubset(
        subsets.base, subsets.smallest, subsets.largest,
        { element in try visit(try bindPattern(context.scope, pattern, .object(element))) },
        subsets.costNode)
    }
  }
  return try forEachBoundElement(
    bounds, try getBoundElements(bounds, context), context.scope, visit)
}

func getChargedBounds(_ bounds: [Bound], _ context: Context, _ coverage: Coverage) throws
  -> [ChargedBound]
{
  let version = context.environment.runtime.version
  return try mapBoundValues(
    bounds,
    { set in try evaluate(set, context) },
    { value, set in
      try getChargedBound(
        coverage, value, version == .v174 ? .streamed : .normalized,
        { bound in try getQuantifierElements(bound, set, version) })
    })
}

func forEachChargedBinding(
  _ bounds: [Bound], _ context: Context, _ coverage: Coverage,
  _ visit: (Scope?) throws -> Bool, _ node: Int? = nil
) throws -> Bool {
  let bounded: [ChargedBound]
  if let node {
    bounded = try runAtCoverageNode(coverage, node) {
      try getChargedBounds(bounds, context, coverage)
    }
  } else {
    bounded = try getChargedBounds(bounds, context, coverage)
  }
  let charge = try chargeContexts(coverage, bounded)
  let sets = bounded.map { $0.elements }
  return try forEachBoundElement(bounds, sets, context.scope) { scope in
    try charge()
    return try visit(scope)
  }
}

func getBoundsDomain(_ bounds: [Bound], _ context: Context) throws -> Value {
  let sets = try mapBoundSets(bounds, { set, _ in try evaluate(set, context) })
  return sets.count == 1 ? sets[0] : .object(try createProductSet(ValueArray(sets), nil))
}

func getParameterDomains(_ bounds: [Bound], _ domain: Value) -> ValueArray? {
  if bounds.count > 1, case .object(let object) = domain, object.kind == .productSet {
    return object.asProductSet.factors
  }
  return nil
}

func bindArgument(
  _ bounds: [Bound], _ scope: Scope?, _ argument: Value, _ functionValue: LazyFunctionValue
) throws -> Scope? {
  if bounds.count == 1 {
    let pattern = bounds[0].pattern
    // Deviation from TLC: FcnLambdaValue#apply returns null for a tuple of the wrong length, which TLC assigns to a variable or dereferences.
    if pattern.kind == .tuple {
      if try getSequenceLength(argument) != pattern.names.count {
        throw TlaEvaluationError(
          try
            "In applying the function\n\(prettyPrint(try formatLazyFunction(functionValue))),\nthe first argument is:\n\(prettyPrint(try formatValue(argument)))\nwhich does not match its formal parameter.\n"
        )
      }
    }
    return try bindPattern(scope, pattern, argument)
  }
  let components = try getSequenceElements(argument) ?? ValueArray()
  var current = scope
  for (index, bound) in bounds.enumerated() {
    current = try bindPattern(current, bound.pattern, components[index])
  }
  return current
}
