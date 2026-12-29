/// tla-ts src/values.ts, lines 7555 to 7731.

func isEmptySet(_ value: Value) throws -> Bool {
  guard case .object(let object) = value, isSetValue(value) else {
    setTrace.sets?.push(value)
    throw try createAttemptError { try describeNonSetEmptiness(value) }
  }
  switch object.kind {
  case .set:
    return object.asSet.elements.length == 0
  case .mixedSet:
    return object.asMixedSet.elements.length == 0
  case .interval:
    return try getIntervalSize(object.asInterval.low, object.asInterval.high) == 0
  case .infiniteSet:
    if object.asInfiniteSet.name == .any {
      throw TlaEvaluationError("Shouldn't call isEmpty() on value ANY")
    }
    return false
  case .subset, .sequenceSet:
    return false
  default:
    break
  }
  guard let sets = setTrace.sets else { return try isEmptyComposite(object.asLazySet) }
  sets.push(value)
  let isEmpty = try isEmptyComposite(object.asLazySet)
  sets.pop()
  return isEmpty
}

func isEmptyComposite(_ value: ConvertibleSetValue) throws -> Bool {
  switch value.kind {
  case .kSubset:
    return try hasNoKSubsets(value.asKSubset)
  case .productSet:
    return try value.asProductSet.factors.some(isEmptySet)
  case .recordSet:
    return try value.asRecordSet.sets.some(isEmptySet)
  case .functionSet:
    return try !isEmptySet(value.asFunctionSet.domain) && isEmptySet(value.asFunctionSet.range)
  default:
    return try !someStreamedElement(.object(value), { _ in isAnyElement() })
  }
}

func getProductCardinality(
  _ sets: ValueArray, _ version: TlcVersion?, _ charges: ChargeTable?,
  _ describe: () throws -> String
) throws -> Int {
  var product = 1
  for index in 0..<sets.length {
    let size = try product * getCardinality(sets[index], version, charges)
    if size > maximumInteger {
      let text = try describe()
      throw try createAttemptError { text }
    }
    product = size
  }
  return product
}

func describeOverflow(_ value: Value) throws -> String {
  "Overflow when computing the number of elements in:\n\(prettyPrint(try formatValue(value)))"
}

func describeScalarCardinality(_ value: Value) throws -> String {
  "Attempted to compute the number of elements in the \(describeKind(value)) \(prettyPrint(try formatValue(value)))."
}

func describeModelValueCardinality(_ value: Value) throws -> String {
  "Attempted to compute the number of elements in the model value \(prettyPrint(try formatValue(value)))."
}

func describeOverriddenCardinality(_ value: Value) throws -> String {
  "Attempted to compute the number of elements in the overridden value \(prettyPrint(try formatValue(value)))."
}

func getIntervalSize(_ low: Int, _ high: Int) throws -> Int {
  let size = max(0, high - low + 1)
  if size > maximumInteger {
    throw TlaEvaluationError(
      "Size of interval value exceeds the maximum representable size (32bits): \(low)..\(high).")
  }
  return size
}

func getCardinality(
  _ value: Value, _ version: TlcVersion? = nil, _ charges: ChargeTable? = nil
) throws -> Int {
  guard case .object(let object) = value else {
    throw try createAttemptError { try describeScalarCardinality(value) }
  }
  switch object.kind {
  case .modelValue:
    throw try createAttemptError { try describeModelValueCardinality(value) }
  case .operator:
    throw try createAttemptError { try describeScalarCardinality(value) }
  case .function:
    return object.asFunction.domain.length
  case .lazyFunction:
    return try getLazyDomainSize(object.asLazyFunction, version)
  case .interval:
    return try getIntervalSize(object.asInterval.low, object.asInterval.high)
  case .infiniteSet, .sequenceSet:
    throw try createAttemptError { try describeOverriddenCardinality(value) }
  case .subset, .kSubset, .functionSet, .recordSet, .productSet:
    let sets = setTrace.sets
    sets?.push(value)
    let size = try getCombinedCardinality(object.asLazySet, version, charges)
    sets?.pop()
    return size
  case .setOperation, .union:
    let sets = setTrace.sets
    sets?.push(value)
    let set: SetValue
    if charges != nil {
      set = try toChargedSet(object.asLazySet, true, { try toCachedSet($0, $1) })
    } else {
      set = try toCachedSet(value)
    }
    sets?.pop()
    return set.elements.length
  default:
    try markSortedSet(value)
    return try toCachedSet(value).elements.length
  }
}

// TLC's FcnParams#size sizes each bound set in turn and never asks whether their product is empty.
func getParametersSize(
  _ sets: ValueArray, _ version: TlcVersion? = nil, _ charges: ChargeTable? = nil
) throws -> Int? {
  var size = 1
  for index in 0..<sets.length {
    size = try size * getCardinality(sets[index], version, charges)
    if size > maximumInteger { return nil }
  }
  return size
}

// TLC's FcnParams$Enumerator checks each bound set in turn and stops at the first empty one.
func checkParametersEnumerable(_ sets: ValueArray) throws {
  for index in 0..<sets.length {
    if !isSetValue(sets[index]) {
      throw TlaEvaluationError("The domains of the parameters must be enumerable.")
    }
    if try isEmptySet(sets[index]) { return }
  }
}

func describeParametersOverflow(
  _ sets: ValueArray, _ source: LazyFunctionSource?
) throws -> String {
  let description: String
  if source == nil {
    description = try formatValue(.object(try createProductSet(sets, nil)))
  } else {
    description = try formatLazyParameters(source!)
  }
  return "Overflow when computing the number of elements in:\n\(description)"
}

func createParametersOverflowError(
  _ sets: ValueArray, _ source: LazyFunctionSource?
) throws -> TlaEvaluationError {
  try createAttemptError { try describeParametersOverflow(sets, source) }
}

func getLazyParameterDomains(_ value: LazyFunctionValue) -> ValueArray? {
  value.boundTupleLengths != nil && value.domain.kind == .productSet
    ? value.domain.object!.asProductSet.factors : nil
}

func getLazyDomainSize(
  _ value: LazyFunctionValue, _ version: TlcVersion? = nil, _ charges: ChargeTable? = nil
) throws -> Int {
  let domains = getLazyParameterDomains(value)
  guard let domains else {
    return try getCardinality(value.domain, version, charges)
  }
  guard let size = try getParametersSize(domains, version, charges) else {
    throw try createParametersOverflowError(domains, value.source)
  }
  return size
}
