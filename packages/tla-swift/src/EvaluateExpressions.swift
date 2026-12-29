/// tla-ts src/evaluate.ts, lines 5485-5970

func getSortedFields(_ fields: [RecordField]) throws -> [RecordField] {
  try ArraySort.sort(Array(fields)) { left, right in
    try compareValues(.string(TlaString.get(left.name)), .string(TlaString.get(right.name)))
  }
}

func hasDuplicateFields(_ sortedFields: [RecordField]) -> Bool {
  sortedFields.enumerated().contains { index, field in
    index > 0 && sortedFields[index - 1].name == field.name
  }
}

func compileRecord(_ recordFields: [RecordField], _ environment: Environment) throws -> Evaluator {
  let fields = try getSortedFields(recordFields)
  let values = try recordFields.map { field in try getEvaluator(field.value, environment) }
  if hasDuplicateFields(fields) {
    return { context in
      .object(
        try createRecord(
          recordFields.enumerated().map { index, field -> (TlaString, Value) in
            (TlaString.get(field.name), try values[index](context))
          }))
    }
  }
  let names = ValueArray(fields.map { .string(TlaString.get($0.name)) })
  let shape = getRecordShape(names)
  let writtenNames = ValueArray(recordFields.map { .string(TlaString.get($0.name)) })
  if writtenNames.items.enumerated().contains(where: { index, name in
    name !== names[index]
  }) {
    let writtenIndexes = try ArraySort.sort(Array(recordFields.enumerated())) { left, right in
      try compareValues(
        .string(TlaString.get(left.element.name)), .string(TlaString.get(right.element.name)))
    }.map(\.offset)
    return { context in
      .object(
        createWrittenRecord(
          names,
          writtenIndexes,
          ValueArray(try values.map { try $0(context) }),
          writtenNames,
          shape))
    }
  }
  return { context in
    .object(
      createSortedRecord(
        names,
        ValueArray(try values.map { try $0(context) }),
        shape))
  }
}

func getBoundTest(
  _ expression: Expression, _ environment: Environment
) -> (subject: Expression, bound: Int, consequent: Expression, alternative: Expression)? {
  if expression.kind != .ifThenElse || environment.bodyValues.has(expression) { return nil }
  let condition = expression.condition!
  if condition.kind != .apply || condition.operatorName != "<=" || condition.args.count != 2
    || isLocallyResolved(condition)
  {
    return nil
  }
  let subject = condition.args[0]
  let bound = condition.args[1]
  if subject.kind == .identifier && isLocallyResolved(subject)
    && subject.resolution?.isSelf != true
    && environment.boundSubstitutions.references.get(subject) == nil
    && bound.kind == .number
  {
    if let boundValue = Int(exactly: bound.value), isTlcInteger(boundValue) {
      return (
        subject: subject, bound: boundValue, consequent: expression.consequent!,
        alternative: expression.alternative!
      )
    }
  }
  return nil
}

func compileBoundDispatch(_ expression: Expression, _ environment: Environment) throws
  -> Evaluator?
{
  if environment.coverage != nil || environment.callStack != nil { return nil }
  let test = getBoundTest(expression, environment)
  let lessOrEqual = resolveGlobalOperator("<=", environment)
  guard let test, let lessOrEqual, case .builtin(let builtin) = lessOrEqual,
    builtin.name == "<=", !builtin.isLazy, let evaluateLessOrEqual = builtin.evaluateBinary
  else {
    return nil
  }
  let name = test.subject.name!
  var uppers: [Double] = []
  var leaves: [Evaluator] = []
  var pending: [BoundRange] = [
    BoundRange(expression: expression, low: -Double.infinity, high: Double.infinity)
  ]
  while let range = pending.popLast() {
    let inner = getBoundTest(range.expression, environment)
    if let inner, inner.subject.name == name {
      pending.append(
        BoundRange(
          expression: inner.alternative,
          low: max(range.low, Double(inner.bound + 1)),
          high: range.high))
      pending.append(
        BoundRange(
          expression: inner.consequent, low: range.low,
          high: min(range.high, Double(inner.bound))))
    } else if range.low <= range.high {
      uppers.append(range.high)
      leaves.append(try getEvaluator(range.expression, environment))
    }
  }
  let subject = try getEvaluator(test.subject, environment)
  let bound = test.bound
  var consequent: Evaluator? = nil
  var alternative: Evaluator? = nil
  return { context in
    let value = try subject(context)
    if case .number(let number) = value,
      isReadCached(lookupScope(context.scope, name), value, context)
    {
      var low = 0
      var high = uppers.count - 1
      while low < high {
        let middle = (low + high) >> 1
        if uppers[middle] < Double(number) { low = middle + 1 } else { high = middle }
      }
      return try leaves[low](context)
    }
    let condition = try evaluateLessOrEqual(value, .number(bound))
    if case .boolean(let truth) = condition {
      if truth {
        if consequent == nil { consequent = try getEvaluator(expression.consequent!, environment) }
        return try consequent!(context)
      }
      if alternative == nil { alternative = try getEvaluator(expression.alternative!, environment) }
      return try alternative!(context)
    }
    throw createConditionError(expression, condition)
  }
}

func compile(_ expression: Expression, _ environment: Environment) throws -> Evaluator {
  let bodyValue = environment.bodyValues.get(expression)
  if let bodyValue { return { _ in bodyValue } }
  func getChildEvaluator(_ node: Expression) throws -> Evaluator {
    try getEvaluator(node, environment)
  }
  switch expression.kind {
  case .number:
    if let value = Int(exactly: expression.value), isTlcInteger(value) {
      return { _ in .number(value) }
    }
    return { _ in
      throw createBigNumberError(expression)
    }
  case .decimal:
    return { _ in
      throw createRealNumberError(expression)
    }
  case .string:
    let value = TlaString.get(expression.stringValue!)
    return { _ in .string(value) }
  case .identifier:
    return try compileIdentifier(expression, environment)
  case .apply:
    return try compileApply(expression, environment)
  case .bracket:
    return { _ in
      throw TlaEvaluationError(
        "A bracket without a function or subscript is not an expression at \(describeLocation(expression))"
      )
    }
  case .operatorReference, .lambda:
    return { _ in
      throw TlaEvaluationError(
        "An operator cannot be used as a value at \(describeLocation(expression))")
    }
  case .and:
    return try compileJunctionAnd(expression, environment)
  case .or:
    return try compileJunctionOr(expression, environment)
  case .prime:
    let inner = try getChildEvaluator(expression.expression!)
    return { context in try inner(toNextContext(context)) }
  case .unchanged:
    return compileUnchanged(
      try getChildEvaluator(expression.expression!),
      expression.expression!,
      environment)
  case .ifThenElse:
    return try compileIf(expression, environment)
  case .caseOf:
    return try compileCase(expression, environment)
  case .letIn:
    return try compileLet(expression, environment)
  case .forall, .exists:
    return try compileQuantifier(expression, environment)
  case .unboundedQuantifier:
    return compileUnboundedQuantifier(expression, environment)
  case .choose, .setFilter, .setMap:
    return try compileSetComprehension(expression, environment)
  case .setEnumeration:
    let elements = try expression.elements.map(getChildEvaluator)
    return { context in
      .object(try createEnumeratedSet(try evaluateAll(elements, context)))
    }
  case .tuple:
    let elements = try expression.elements.map(getChildEvaluator)
    return { context in
      .object(createTuple(try evaluateAll(elements, context)))
    }
  case .functionConstruction:
    return try compileFunctionConstruction(expression, environment)
  case .functionSet:
    return try compileFunctionSet(expression, environment)
  case .record:
    return try compileRecord(expression.fields, environment)
  case .recordSet:
    return try compileRecordSet(expression, environment)
  case .except:
    return try compileExcept(expression, environment)
  case .exceptAt:
    return compileExceptAt(expression, environment)
  case .enabledVariable:
    return try compileEnabledVariable(expression, environment)
  case .functionApplication:
    return try compileApplication(expression, environment)
  case .fieldAccess:
    let record = try getChildEvaluator(expression.record!)
    let select = getFieldSelector(expression)
    return { context in try select(try record(context)) }
  case .product:
    return try compileProduct(expression, environment)
  case .boxAction, .angleAction:
    return try compileActionFormula(expression, environment)
  case .enabled:
    return try environment.compiler.compileEnabled(expression.expression!)
  case .label:
    return try getChildEvaluator(expression.body!)
  case .selection:
    return try getChildEvaluator(expression.expression!)
  case .subexpression:
    return { _ in
      throw TlaEvaluationError(
        "The subexpression reference at \(describeLocation(expression)) does not name a subexpression"
      )
    }
  case .always, .eventually, .weakFairness, .strongFairness:
    return { _ in
      throw createTemporalFormulaError(temporalForms[expression.kind]!, expression)
    }
  }
}

private func compileJunctionAnd(_ expression: Expression, _ environment: Environment) throws
  -> Evaluator
{
  func getChildEvaluator(_ node: Expression) throws -> Evaluator {
    try getEvaluator(node, environment)
  }
  let operands = try expression.operands.map(getChildEvaluator)
  if let traced = compileTracedJunction(expression, operands, environment.callStack) {
    return traced
  }
  return { context in
    for index in 0..<operands.count {
      let value = try operands[index](context)
      if case .boolean(let truth) = value {
        if !truth { return .boolean(false) }
      } else if !(try decideJunction(context, expression, index, value)) {
        return .boolean(false)
      }
    }
    return .boolean(true)
  }
}

private func compileJunctionOr(_ expression: Expression, _ environment: Environment) throws
  -> Evaluator
{
  func getChildEvaluator(_ node: Expression) throws -> Evaluator {
    try getEvaluator(node, environment)
  }
  let operands = try expression.operands.map(getChildEvaluator)
  if let traced = compileTracedJunction(expression, operands, environment.callStack) {
    return traced
  }
  return { context in
    for index in 0..<operands.count {
      let value = try operands[index](context)
      if case .boolean(let truth) = value {
        if truth { return .boolean(true) }
      } else if try decideJunction(context, expression, index, value) {
        return .boolean(true)
      }
    }
    return .boolean(false)
  }
}

private func compileIf(_ expression: Expression, _ environment: Environment) throws -> Evaluator {
  if let dispatch = try compileBoundDispatch(expression, environment) { return dispatch }
  func getChildEvaluator(_ node: Expression) throws -> Evaluator {
    try getEvaluator(node, environment)
  }
  let condition = try getChildEvaluator(expression.condition!)
  let consequent = try getChildEvaluator(expression.consequent!)
  let alternative = try getChildEvaluator(expression.alternative!)
  return { context in
    let value = try condition(context)
    if case .boolean(let truth) = value {
      if truth { return try consequent(context) }
      return try alternative(context)
    }
    if try decideCondition(context, expression, value) { return try consequent(context) }
    return try alternative(context)
  }
}

private func compileCase(_ expression: Expression, _ environment: Environment) throws -> Evaluator {
  func getChildEvaluator(_ node: Expression) throws -> Evaluator {
    try getEvaluator(node, environment)
  }
  let count = expression.arms.count
  var sources: [Expression] = []
  var conditions: [Evaluator] = []
  var bodies: [Evaluator] = []
  for index in 0..<count {
    let arm = expression.arms[index]
    sources.append(arm.condition)
    conditions.append(try getChildEvaluator(arm.condition))
    bodies.append(try getChildEvaluator(arm.body))
  }
  var other: Evaluator? = nil
  if let otherExpression = expression.other {
    other = try getChildEvaluator(otherExpression)
  }
  return { context in
    for index in 0..<count {
      let value = try conditions[index](context)
      if case .boolean(let truth) = value {
        if truth { return try bodies[index](context) }
      } else if try decideCaseCondition(context, sources[index], value) {
        return try bodies[index](context)
      }
    }
    if let other { return try other(context) }
    throw createCaseExhaustedError(expression)
  }
}

private func compileLet(_ expression: Expression, _ environment: Environment) throws -> Evaluator {
  func getChildEvaluator(_ node: Expression) throws -> Evaluator {
    try getEvaluator(node, environment)
  }
  let body = try getChildEvaluator(expression.body!)
  let definitions = getBoundDefinitions(expression, environment)
  if definitions.count == 0 { return body }
  let sites = getLetSites(definitions)
  let impure =
    environment.boundSubstitutions.lets.has(expression)
    ? OrderedSet<ObjectIdentifier>()
    : getUncachedDefinitions(definitions, environment)
  let reevaluated: ReevaluatedDefinitions? =
    impure.size == 0
    ? nil : ReevaluatedDefinitions(impure: impure, streamed: OrderedSet<ObjectIdentifier>())
  return { context in
    try body(withScope(context, bindDefinitions(definitions, context, reevaluated, sites)))
  }
}

private func compileUnboundedQuantifier(_ expression: Expression, _ environment: Environment)
  -> Evaluator
{
  return { _ in
    let `operator` = expression.quantifier == .forall ? "\\A" : "\\E"
    if expression.isTemporal == true {
      throw createTemporalFormulaError(
        expression.quantifier == .forall ? "\\AA" : "\\EE",
        expression)
    }
    throw TlaEvaluationError(
      "TLC attempted to evaluate an unbounded \(`operator`).\nMake sure that the expression is of form \(`operator`) x \\in S: P(x).\n\(describeRange(expression))"
    )
  }
}

private func compileFunctionSet(_ expression: Expression, _ environment: Environment) throws
  -> Evaluator
{
  func getChildEvaluator(_ node: Expression) throws -> Evaluator {
    try getEvaluator(node, environment)
  }
  let domain = try getChildEvaluator(expression.domain!)
  let range = try getChildEvaluator(expression.range!)
  let coverage = environment.coverage
  if coverage == nil {
    return { context in
      .object(try createFunctionSet(try domain(context), try range(context), nil))
    }
  }
  return { context in
    let keys = try domain(context)
    let values = try range(context)
    return .object(
      try createFunctionSet(
        keys, values, getSetCost(coverage!, expression, .value(values), keys)))
  }
}

private func compileRecordSet(_ expression: Expression, _ environment: Environment) throws
  -> Evaluator
{
  func getChildEvaluator(_ node: Expression) throws -> Evaluator {
    try getEvaluator(node, environment)
  }
  let fields = try getSortedFields(expression.fields)
  let names = fields.map { TlaString.get($0.name) }
  let writtenIndexes = try ArraySort.sort(Array(expression.fields.enumerated())) { left, right in
    try compareValues(
      .string(TlaString.get(left.element.name)), .string(TlaString.get(right.element.name)))
  }.map(\.offset)
  let sets = try expression.fields.map { field in try getChildEvaluator(field.value) }
  let coverage = environment.coverage
  let isWrittenSorted = writtenIndexes.enumerated().allSatisfy { index, writtenIndex in
    writtenIndex == index
  }
  if coverage == nil && isWrittenSorted {
    return { context in
      .object(try createRecordSet(names, try evaluateAll(sets, context), nil))
    }
  }
  return { context in
    let writtenSets = try evaluateAll(sets, context)
    return .object(
      try createRecordSet(
        names,
        isWrittenSorted ? writtenSets : ValueArray(writtenIndexes.map { writtenSets[$0] }),
        coverage == nil ? nil : getSetCost(coverage!, expression, .values(writtenSets))))
  }
}

private func compileExceptAt(_ expression: Expression, _ environment: Environment) -> Evaluator {
  return { context in
    let binding = lookupScope(context.scope, exceptAt)
    if case .value(let value) = binding { return value.value }
    if case .thunk(let thunk) = binding { return try readBinding(.thunk(thunk), context) }
    throw TlaEvaluationError(
      "@ appears outside an EXCEPT at \(describeLocation(expression))")
  }
}

private func compileEnabledVariable(_ expression: Expression, _ environment: Environment) throws
  -> Evaluator
{
  func getChildEvaluator(_ node: Expression) throws -> Evaluator {
    try getEvaluator(node, environment)
  }
  let name = expression.name!
  let index = environment.variableIndex.get(name) ?? -1
  let substitution = try getChildEvaluator(expression.substitution!)
  return { context in
    if context.next !== nullState && context.environment.runtime.evalControl != .primed {
      return try substitution(context)
    }
    let value = index < 0 ? nil : context.state?.getAssigned(index)
    if value == nil { throw createUnassignedError(name, expression) }
    return value!
  }
}

private func compileApplication(_ expression: Expression, _ environment: Environment) throws
  -> Evaluator
{
  keepLazy(expression.function!, environment)
  func getChildEvaluator(_ node: Expression) throws -> Evaluator {
    try getEvaluator(node, environment)
  }
  let evaluated = try getChildEvaluator(expression.function!)
  func evaluateFunction(_ context: Context) throws -> ObjectValue {
    try expectFunction(try evaluated(toKeepLazyContext(context)), expression)
  }
  let args = try expression.args.map(getChildEvaluator)
  let describeMissing: ((FunctionValue, Value) throws -> String)? =
    getMissingArgumentDescriber(environment.runtime.version).map { describe in
      { functionValue, value in try describe(.object(functionValue), value) }
    }
  let coverage = environment.coverage
  let callStack = environment.callStack
  func traceArguments(_ evaluator: @escaping Evaluator) -> Evaluator {
    if let callStack {
      return traceEvaluator(getArgumentTuple(expression), evaluator, environment, callStack)
    }
    return evaluator
  }
  if let coverage {
    let getArgument: Evaluator
    if args.count == 1 {
      getArgument = args[0]
    } else {
      getArgument = traceArguments { context in
        countArgumentTuple(coverage, coverage.current, expression)
        return .object(createTuple(ValueArray(try args.map { try $0(context) })))
      }
    }
    return { context in
      try applyFunctionWith(
        .object(try evaluateFunction(context)),
        try getArgument(context),
        describeMissing,
        coverage.isMember,
        context.isKeepLazy)
    }
  }
  if args.count == 1 {
    let argument = args[0]
    return { context in
      try applyFunction(
        .object(try evaluateFunction(context)),
        try argument(context),
        describeMissing,
        context.isKeepLazy)
    }
  }
  if callStack != nil {
    let getArgument = traceArguments { context in
      .object(createTuple(ValueArray(try args.map { try $0(context) })))
    }
    return { context in
      try applyFunction(
        .object(try evaluateFunction(context)),
        try getArgument(context),
        describeMissing,
        context.isKeepLazy)
    }
  }
  return { context in
    try applyFunction(
      .object(try evaluateFunction(context)),
      .object(createTuple(ValueArray(try args.map { try $0(context) }))),
      describeMissing,
      context.isKeepLazy)
  }
}

private func compileProduct(_ expression: Expression, _ environment: Environment) throws
  -> Evaluator
{
  func getChildEvaluator(_ node: Expression) throws -> Evaluator {
    try getEvaluator(node, environment)
  }
  let factors = try expression.factors.map(getChildEvaluator)
  let coverage = environment.coverage
  if coverage == nil {
    return { context in
      .object(
        try createProductSet(
          ValueArray(try factors.map { try $0(context) }),
          nil))
    }
  }
  return { context in
    let sets = ValueArray(try factors.map { try $0(context) })
    return .object(try createProductSet(sets, getSetCost(coverage!, expression, .values(sets))))
  }
}

private func compileActionFormula(_ expression: Expression, _ environment: Environment) throws
  -> Evaluator
{
  func getChildEvaluator(_ node: Expression) throws -> Evaluator {
    try getEvaluator(node, environment)
  }
  let action = try getChildEvaluator(expression.action!)
  let unchanged = compileUnchanged(
    try getChildEvaluator(expression.`subscript`!),
    expression.`subscript`!,
    environment)
  let isBox = expression.kind == .boxAction
  let form = isBox ? "[A]_e" : "<A>_e"
  return { context in
    let value = try action(context)
    guard case .boolean(let truth) = value else {
      throw TlaEvaluationError(
        "Attempted to evaluate an expression of form \(form), but A was not a boolean.\n\(describeRange(expression))"
      )
    }
    if isBox {
      if truth { return .boolean(true) }
      guard case .boolean(let isUnchanged) = try unchanged(context) else { return .boolean(false) }
      return .boolean(isUnchanged)
    }
    if !truth { return .boolean(false) }
    guard case .boolean(let isUnchanged) = try unchanged(context) else { return .boolean(false) }
    return .boolean(!isUnchanged)
  }
}
