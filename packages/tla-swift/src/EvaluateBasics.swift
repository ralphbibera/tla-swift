/// tla-ts src/evaluate.ts, lines 542-608, 632-805, 836-965

func isSourced(_ expression: Expression) -> Bool {
  sourcedKinds.contains(expression.kind)
    || (expression.kind == .apply && sourcedOperators.contains(expression.operatorName!))
}

func setSource(_ callStack: CallStack, _ value: Value, _ expression: Expression) {
  // TLC's CallStackTool returns a copy of a SetPredValue or FcnLambdaValue, which has no source.
  if callStack.isSourcing,
    case .object(let object) = value,
    object.kind != .filteredSet,
    object.kind != .lazyFunction
  {
    callStack.sources.set(object, expression)
  }
}

func getChildValue(_ callStack: CallStack, _ child: Expression) -> Value? {
  var index = callStack.childExpressions.count - 1
  while index >= callStack.childStart {
    if callStack.childExpressions[index] === child { return callStack.childValues[index] }
    index -= 1
  }
  return nil
}

func getReceiver(
  _ expression: Expression, _ callStack: CallStack, _ scope: Scope?
) -> Expression? {
  if expression.kind == .functionApplication {
    let applied = getChildValue(callStack, expression.function!)
    return applied != nil && isFunctionValue(applied!) ? expression.function : nil
  }
  if expression.kind == .except { return expression.function }
  if expression.kind != .apply || expression.args.count != 2 { return nil }
  let binding = lookupScope(scope, expression.operatorName!)
  let operatorName: String
  if let binding, case .operator(.builtin(let builtin)) = binding {
    operatorName = builtin.name
  } else {
    operatorName = expression.operatorName!
  }
  if ["=", "#", "\\"].contains(operatorName) { return expression.args[0] }
  if operatorName == "\\subseteq" {
    if let left = getChildValue(callStack, expression.args[0]), isTlcEnumerable(left) {
      return expression.args[0]
    }
    return nil
  }
  if operatorName == "\\cap" || operatorName == "\\cup" {
    if let left = getChildValue(callStack, expression.args[0]), isReducibleSet(left) {
      return expression.args[0]
    }
    return expression.args[1]
  }
  return operatorName == "\\in" || operatorName == "\\notin" ? expression.args[1] : nil
}

func evaluateAll(_ evaluators: [Evaluator], _ context: Context) throws -> ValueArray {
  let values = ValueArray()
  for index in 0..<evaluators.count {
    values.push(try evaluators[index](context))
  }
  return values
}

func createTemporalFormulaError(_ form: String, _ expression: Expression) -> TlaEvaluationError {
  TlaEvaluationError(
    "TLC encountered a temporal formula (\(form)) when evaluating a predicate or action.\n\(describeRange(expression))"
  )
}

func createConditionError(_ expression: Expression, _ value: Value) -> TlaEvaluationError {
  TlaEvaluationError(
    "A non-boolean expression (\(getKindString(value))) was used as the condition of an IF.\n\(describeRange(expression))"
  )
}

func createJunctionError(
  _ expression: Expression, _ index: Int, _ value: Value
) -> TlaEvaluationError {
  let range = expression.location.range
  let isBulleted =
    range?.start.line == expression.location.line
    && range!.start.column == expression.location.column
  if isBulleted || range == nil {
    return TlaEvaluationError(
      "A non-boolean expression (\(getKindString(value))) was used as a formula in a \(expression.kind == .and ? "conjunction" : "disjunction").\n\(describeNode(getSubstitutedOccurrence(expression.operands[index]) ?? expression.operands[index]))"
    )
  }
  let end = getItem(expression.prefixEnds, max(index, 1) - 1) ?? range!.end
  return TlaEvaluationError(
    "Attempted to evaluate an expression of form P \(expression.kind == .and ? "/\\" : "\\/") Q when \(index == 0 ? "P" : "Q") was\n\(getKindString(value)).\n\(describeRange(expression.copy(location: Point(line: expression.location.line, column: expression.location.column, range: withRangeEnd(range!, end)))))"
  )
}

func getFieldSelector(_ expression: Expression) -> (Value) throws -> Value {
  let field = TlaString.get(expression.field!)
  let slots = getFieldSlots(field)
  let describeMissing: (FunctionValue, Value) throws -> String = { record, _ in
    "Attempted to select nonexistent field \"\(field.text)\" from the record\n\(prettyPrint(try formatValue(.object(record))))\n\(describeRange(expression))"
  }
  let describeNotInDomain: (FunctionValue, Value) throws -> String = { functionValue, _ in
    "Attempted to apply function:\n\(prettyPrint(try formatValue(.object(functionValue))))\nto argument \"\(field.text)\", which is not in the domain of the function."
  }
  return { value in
    if case .object(let object) = value, object.kind == .function,
      object.asFunction.functionClass == .record
    {
      let functionValue = object.asFunction
      let slot = getItem(slots, getShape(functionValue))
      if let slot, slot >= 0 { return functionValue.range[slot] }
      let domain = functionValue.domain
      for index in 0..<domain.length {
        if case .string(let text) = domain[index], text === field {
          return functionValue.range[index]
        }
      }
    }
    if !isFunctionValue(value) {
      throw TlaEvaluationError(
        "Attempted to select field \"\(field.text)\" from a non-record value \(prettyPrint(try formatValue(value)))\n\(describeRange(expression))"
      )
    }
    let functionClass = getFunctionClass(value)
    if functionClass == .tuple {
      _ = try toFunctionRecord(value.object!)
      throw try createNonIntegerKeyError(.string(field))
    }
    return try applyFunction(
      value.kind == .lazyFunction ? .object(try toFiniteFunction(value)) : value,
      .string(field),
      functionClass == .record ? describeMissing : describeNotInDomain)
  }
}

func getMissingArgumentDescriber(_ version: TlcVersion?) -> ((Value, Value) throws -> String)? {
  version == .v174
    ? { functionValue, argument in
      try describeMissingArgument(functionValue, argument, version)
    }
    : nil
}

func getDomainOperator(_ expression: Expression) -> (Value) throws -> Value {
  { value in
    guard isFunctionValue(value), case .object(let object) = value else {
      throw TlaEvaluationError(
        "Attempted to apply the operator DOMAIN to a non-function\n(\(getKindString(value)))\n\(describeRange(expression))"
      )
    }
    return try getDomainLikeTlc(object)
  }
}

func getCoveredSubset(
  _ coverage: Coverage, _ subset: (Value, Value) throws -> Value, _ leftValue: Value,
  _ rightValue: Value
) throws -> Value {
  // TLC's SubsetValue#isSubsetEq reduces SUBSET A \subseteq SUBSET B to A \subseteq B.
  if case .object(let leftObject) = leftValue, case .object(let rightObject) = rightValue,
    leftObject.kind == .subset, rightObject.kind == .subset,
    isTlcEnumerable(leftObject.asSubset.base)
  {
    return try callTracedMethod(leftObject.asSubset.base) {
      try getCoveredSubset(
        coverage, subset, leftObject.asSubset.base, rightObject.asSubset.base)
    }
  }
  if case .object(let leftObject) = leftValue, leftObject.kind == .interval {
    return .boolean(try isIntervalSubset(leftObject.asInterval, rightValue, coverage.isMember))
  }
  guard case .object(let leftObject) = leftValue,
    leftObject.kind == .set || leftObject.kind == .mixedSet || leftObject.kind == .recordSet
      || leftObject.kind == .productSet || leftObject.kind == .functionSet
      || leftObject.kind == .setOperation || leftObject.kind == .union
      || leftObject.kind == .subset || leftObject.kind == .kSubset
      || leftObject.kind == .filteredSet
  else {
    return try subset(leftValue, rightValue)
  }
  if leftObject.kind != .set {
    return .boolean(try isChargedSubset(coverage, leftValue, rightValue))
  }
  try markSortedSet(leftValue)
  let elements = leftObject.asSet.elements
  var drawn = 0
  // TLC's SetEnumValue enumerator charges each element it draws, also one whose membership test fails.
  do {
    defer { costCoverage(coverage, leftValue, drawn + 1) }
    while try drawn < elements.length && coverage.isMember(elements[drawn], rightValue) {
      drawn += 1
    }
  }
  return .boolean(drawn == elements.length)
}

func getSubsetOperator(
  _ expression: Expression, _ subset: @escaping (Value, Value) throws -> Value
) -> (Value, Value) throws -> Value {
  { left, right in
    if !isTlcEnumerable(left) {
      throw TlaEvaluationError(
        "Attempted to evaluate an expression of form S \\subseteq T, but S was not enumerable.\n\(describeRange(expression))"
      )
    }
    return try subset(left, right)
  }
}

func createRealNumberError(_ expression: Expression) -> TlaEvaluationError {
  setExitCode(
    TlaEvaluationError("TLC can't handle real numbers.\n\(expression.text!)"),
    ExitStatus.configParseError)
}

func createBigNumberError(_ expression: Expression) -> TlaEvaluationError {
  setExitCode(
    TlaEvaluationError(
      "TLC can't handle a number this big.\n\(expression.text ?? getNumberText(expression.value))"),
    ExitStatus.error)
}

func createUndefinedError(_ name: String, _ expression: Expression) -> TlaEvaluationError {
  TlaEvaluationError(
    "In evaluation, the identifier \(getKeyName(name)) is either undefined or not an operator.\n\(describeRange(expression))"
  )
}

func createUnassignedError(_ name: String, _ expression: Expression) -> TlaUnassignedError {
  TlaUnassignedError(
    "In evaluation, the identifier \(getKeyName(name)) is either undefined or not an operator.\n\(describeRange(expression))",
    name)
}

func toUnspecifiedSubscriptError(_ error: any Error, _ version: TlcVersion?) -> any Error {
  if let unassigned = error as? TlaUnassignedError, version != .v174 {
    return TlaEvaluationError(
      "The action formula A appearing in a WF_v(A) or SF_v(A) operator does not specify the primed value of the variable \(getKeyName(unassigned.variable)) occurring in the state formula v.\n"
    )
  }
  return error
}

func describeArgumentMismatch(_ pattern: BoundPattern) -> String {
  let range = getItem(pattern.ranges, 0)
  return "Argument mismatch in operator application.\(range != nil ? formatRange(range!) : "")"
}

func describeNonTupleFilterElement(_ pattern: BoundPattern, _ element: Value) throws -> String {
  "Attempted to check if the value:\n\(prettyPrint(try formatValue(element)))\nis an element of a set of \(pattern.names.count)-tuples."
}

// Deviation from TLC: ContextEnumerator#nextElement rejects a function on 1..n bound to a tuple pattern, and Tool's {<<a, b>> \in S : P} and FcnLambdaValue#toFcnRcd fail to cast it to TupleValue.
// Deviation from TLC: Tool's {<<a, b>> \in S : P} and FcnLambdaValue#toFcnRcd cast an element to TupleValue without checking its length, so TLC leaks a ClassCastException or an index error, or binds part of a longer tuple.
func bindPattern(
  _ scope: Scope?, _ pattern: BoundPattern, _ value: Value,
  _ describeMismatch: (BoundPattern, Value) throws -> String = { pattern, _ in
    describeArgumentMismatch(pattern)
  }
) throws -> Scope? {
  if pattern.kind == .name { return bindValue(scope, pattern.name!, value) }
  let elements = try getSequenceElements(value)
  if elements == nil || elements!.length != pattern.names.count {
    throw TlaEvaluationError(try describeMismatch(pattern, value))
  }
  var current: Scope? = scope
  for (index, name) in pattern.names.enumerated() {
    current = bindValue(current, name, elements![index])
  }
  return current
}

func expectFunction(_ value: Value, _ application: Expression) throws -> ObjectValue {
  if isFunctionValue(value) { return value.object! }
  throw TlaEvaluationError(
    "A non-function (\(getKindString(value))) was applied as a function.\n\(describeRange(application))"
  )
}

func toKeepLazyContext(_ context: Context) -> Context {
  context.isKeepLazy
    ? context
    : Context(
      environment: context.environment, scope: context.scope, state: context.state,
      next: context.next, isKeepLazy: true, isPrimed: context.isPrimed)
}

func withScope(_ context: Context, _ scope: Scope?) -> Context {
  Context(
    environment: context.environment, scope: scope, state: context.state, next: context.next,
    isKeepLazy: context.isKeepLazy, isPrimed: context.isPrimed)
}

func expectBoolean(_ value: Value, _ description: String) throws -> Bool {
  guard case .boolean(let truth) = value else {
    throw TlaEvaluationError(
      "Expected \(description) to be a boolean but found \(try formatValue(value))")
  }
  return truth
}

func createOperandError(
  _ `operator`: String, _ side: OperandSide, _ value: Value, _ expression: Expression
) -> TlaEvaluationError {
  TlaEvaluationError(
    "Attempted to evaluate an expression of form P \(`operator`) Q when \(side.rawValue) was\n\(getKindString(value)).\n\(describeRange(expression))"
  )
}

func expectImplication(
  _ value: Value, _ expression: Expression, _ side: OperandSide, _ environment: Environment? = nil
) throws -> Bool {
  guard case .boolean(let truth) = value else {
    throw createOperandError("=>", side, value, expression)
  }
  return truth
}

func negate(_ value: Value, _ expression: Expression, _ environment: Environment? = nil) throws
  -> Bool
{
  guard case .boolean(let truth) = value else {
    throw TlaEvaluationError(
      "Attempted to apply the operator ~ to a non-boolean\n(\(getKindString(value)))\n\(describeRange(expression))"
    )
  }
  return !truth
}

func isEquivalent(
  _ left: Value, _ right: Value, _ expression: Expression, _ environment: Environment? = nil
) throws -> Bool {
  guard case .boolean(let leftTruth) = left, case .boolean(let rightTruth) = right else {
    throw TlaEvaluationError(
      "Attempted to evaluate an expression of form P <=> Q when P or Q was not a boolean.\n\(describeRange(expression))"
    )
  }
  return leftTruth == rightTruth
}

func expectBooleanBody(
  _ value: Value, _ expression: Expression, _ environment: Environment? = nil
) throws -> Bool {
  guard case .boolean(let truth) = value else {
    throw TlaEvaluationError(
      "TLC expected a boolean value, but did not find one. \(describeNode(expression))")
  }
  return truth
}

func isActionCompositionEnabled(_ runtime: CheckerRuntime) -> Bool {
  runtime.properties.get("tlc2.tool.impl.Tool.cdot")?.lowercased() == "true"
}
