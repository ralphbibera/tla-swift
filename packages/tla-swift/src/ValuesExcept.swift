/// tla-ts src/values.ts, lines 9162 to 9341.

func getDomainInterval(_ domain: ValueArray) -> IntervalValue? {
  domain.interval
}

func isSortedRecord(_ record: FunctionValue) -> Bool {
  record.hash != 0 || record.fingerprint != 0
    || (record.flags & (valueNormalized | valueDeeplyNormalized)) != 0
}

func getDomain(_ functionValue: Value) throws -> Value {
  if case .object(let object) = functionValue, object.kind == .lazyFunction,
    object.asLazyFunction.enumerated == nil
  {
    return object.asLazyFunction.domain
  }
  let finite = try toFiniteFunction(functionValue)
  if let interval = getDomainInterval(finite.domain) { return .object(interval) }
  let set = createSortedSet(finite.domain)
  if finite.functionClass == .record && !isSortedRecord(finite) {
    if let writtenKeys = finite.writtenKeys { set.writtenElements = writtenKeys }
    return .object(set)
  }
  set.flags |= valueNormalized
  return .object(set)
}

// TLC's FcnRcdValue#getDomain normalizes the function in place, unlike RecordValue#getDomain and the snapshot Bags#BagToSet reads.
func getDomainLikeTlc(_ functionValue: ObjectValue) throws -> Value {
  if functionValue.kind == .function && functionValue.asFunction.functionClass == nil {
    try forgetWrittenOrder(functionValue.asFunction)
  }
  if functionValue.kind == .lazyFunction && functionValue.asLazyFunction.enumerated == nil
    && isCountedLazyFunction(functionValue.asLazyFunction)
  {
    let lazy = functionValue.asLazyFunction
    let domains = getLazyParameterDomains(lazy)
    // TLC's FcnLambdaValue#getDomain builds a product without a cost model, but its sets keep theirs.
    if let domains = domains {
      return .object(
        try createProductSet(
          domains, SetCost(node: nil, charges: lazy.costModel!.charges, isConverted: false)))
    }
  }
  return try getDomain(.object(functionValue))
}

func copyLazyFunction(
  _ functionValue: LazyFunctionValue, _ path: ValueArray, _ depth: Int, _ newValue: Value
) throws -> LazyFunctionCopy {
  // Deviation from TLC: FcnLambdaValue#takeExcept builds its copy with new FcnLambdaValue(this), which drops cm, so TLC counts none of the copy's evaluations of the body, not even the second one at a key whose EXCEPT goes deeper.
  weak var owner: LazyFunctionCopy?
  let applyBody: (Value) throws -> Value
  if let original = functionValue as? LazyFunctionCopy {
    applyBody = original.applyBody
  } else {
    let apply = functionValue.apply
    applyBody = { key in try apply(key, nil) }
  }
  let copy = LazyFunctionCopy(
    functionValue.domain, isApplicationObserved: functionValue.isApplicationObserved,
    original: functionValue, path: path, depth: depth, newValue: newValue, applyBody: applyBody,
    apply: { key, isKeepLazy in
      try applyExcepts(owner!, key, isElementOf, applyUncheckedBody, isKeepLazy)!
    })
  owner = copy
  copy.source = functionValue.source
  copy.boundTupleLengths = functionValue.boundTupleLengths
  if isCountedLazyFunction(functionValue) { copy.costModel = functionValue.costModel }
  return copy
}

func getExceptTarget(_ value: Value) throws -> FunctionValue {
  if !isFunctionValue(value) {
    throw TlaEvaluationError(
      "Attempted to apply EXCEPT construct to the value \(prettyPrint(try formatValue(value))).")
  }
  return try toFiniteFunction(value)
}

func selectPath(_ value: Value, _ path: ValueArray, _ depth: Int) throws -> Value? {
  var selected = value
  var index = depth
  while index < path.length {
    let argument = path[index]
    if case .object(let object) = selected, object.kind == .lazyFunction,
      object.asLazyFunction.enumerated == nil
    {
      let lazy = object.asLazyFunction
      guard
        let applied = try applyExcepts(
          lazy, argument, try getDomainTest(lazy),
          { functionValue, body, argument, isMember, _ in
            try selectLazyBody(functionValue, body, argument, isMember)
          }, nil)
      else { return nil }
      selected = applied
      index += 1
      continue
    }
    let finite = try getExceptTarget(selected)
    let position = try findKeyIndexLikeTlc(finite, argument, describeExceptKey)
    if position == -1 { return nil }
    selected = finite.range[position]
    index += 1
  }
  return selected
}

func takeExcept(_ value: Value, _ path: ValueArray, _ depth: Int, _ newValue: Value) throws -> Value
{
  if depth == path.length { return newValue }
  if case .object(let object) = value, object.kind == .lazyFunction,
    object.asLazyFunction.enumerated == nil
  {
    return .object(try copyLazyFunction(object.asLazyFunction, path, depth, newValue))
  }
  let finite = try getExceptTarget(value)
  let position = try findKeyIndexLikeTlc(finite, path[depth], describeExceptKey)
  if position == -1 { return .object(finite) }
  return .object(
    try setFunctionValue(
      finite, position, try takeExcept(finite.range[position], path, depth + 1, newValue)))
}

func findExceptPosition(_ finite: FunctionValue, _ key: Value) throws -> Int {
  if case .string(let field) = key {
    let shape = finite.shape > 0 ? finite.shape : getShape(finite)
    if shape > 0 { return getFieldSlots(field)[shape] }
  }
  if case .number(let number) = key, !isTypedModelValueCreated, (finite.flags & valueUnsorted) == 0,
    let interval = finite.domain.interval
  {
    return number >= interval.low && number <= interval.high ? number - interval.low : -1
  }
  return try findKeyIndexLikeTlc(finite, key, describeExceptKey)
}

// TLC's RecordValue#equals fails on a tuple or a function that the other values' equals convert, so a key comparison can fail with the key as receiver only where the key holds a record.
func holdsRecord(_ value: Value) -> Bool {
  guard case .object(let object) = value, object.kind != .modelValue else { return false }
  if object.kind == .set {
    let elements = object.asSet.elements
    for index in 0..<elements.length {
      if holdsRecord(elements[index]) { return true }
    }
    return false
  }
  if object.kind != .function { return true }
  let function = object.asFunction
  if (function.flags & valueTextUnits) != 0 { return false }
  if function.functionClass == .record { return true }
  let range = function.range
  for index in 0..<range.length {
    if holdsRecord(range[index]) { return true }
  }
  if function.functionClass == .tuple { return false }
  let domain = function.domain
  for index in 0..<domain.length {
    if holdsRecord(domain[index]) { return true }
  }
  return false
}
