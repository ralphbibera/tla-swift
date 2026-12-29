/// tla-ts src/values.ts, lines 8210 to 8400.

func isElementOfSet(_ element: Value, _ set: Value, _ isMember: @escaping MemberTest) throws -> Bool
{
  if case .number(let number) = element, case .object(let object) = set {
    if object.kind == .set && !isTypedModelValueCreated {
      if let isMemberOfSet = isIntegerInSortedSet(number, object.asSet) {
        return isMemberOfSet
      }
      return try isElementOfAnySet(element, set, isMember)
    }
    if object.kind == .interval {
      return number >= object.asInterval.low && number <= object.asInterval.high
    }
  }
  return try isElementOfAnySet(element, set, isMember)
}

func describeUnenumerableSubsetMember(_ element: Value, _ set: PowerSetValue) throws -> String {
  "Attempted to check if the non-enumerable value\n\(prettyPrint(try formatValue(element)))\nis element of\n\(prettyPrint(try formatValue(.object(set))))"
}

func isIntervalInSortedSet(_ interval: IntervalValue, _ set: SetValue) -> Bool? {
  let elements = set.elements
  var low = 0
  var high = elements.length
  while low < high {
    let middle = (low + high) >> 1
    let probe = elements[middle]
    if !probe.isNumber { return nil }
    if case .number(let number) = probe, number < interval.low {
      low = middle + 1
    } else {
      high = middle
    }
  }
  var element = interval.low
  while element <= interval.high {
    if low == elements.length { return false }
    let probe = elements[low]
    if probe !== .number(element) { return probe.isNumber ? false : nil }
    element += 1
    low += 1
  }
  return true
}

func isIntervalSubset(_ interval: IntervalValue, _ set: Value, _ isMember: @escaping MemberTest)
  throws
  -> Bool
{
  let isWithin: Bool
  if case .object(let setObject) = set {
    if setObject.kind == .interval {
      isWithin =
        setObject.asInterval.low <= interval.low
        && setObject.asInterval.high >= interval.high
    } else {
      isWithin =
        setObject.kind == .infiniteSet
        && (setObject.asInfiniteSet.name == .int
          || (setObject.asInfiniteSet.name == .nat && interval.low >= 0))
    }
  } else {
    isWithin = false
  }
  if isWithin { return true }
  let isContained: Bool?
  if case .object(let setObject) = set, setObject.kind == .set {
    isContained = isIntervalInSortedSet(interval, setObject.asSet)
  } else {
    isContained = nil
  }
  if let isContained { return isContained }
  var element = interval.low
  while element <= interval.high {
    if try !isMember(.number(element), set) { return false }
    element += 1
  }
  return true
}

func isStreamedSubsetMember(
  _ element: Value, _ set: PowerSetValue, _ isMember: @escaping MemberTest
) throws
  -> Bool
{
  if !isSetValue(element) || isOverriddenSet(element) {
    throw try createAttemptError { try describeUnenumerableSubsetMember(element, set) }
  }
  return try !someStreamedElement(element, { item in try !isMember(item, set.base) })
}

func isPowerSetMember(_ element: Value, _ set: PowerSetValue, _ isMember: @escaping MemberTest)
  throws -> Bool
{
  if case .object(let object) = element, object.kind == .interval {
    return try isIntervalSubset(object.asInterval, set.base, isMember)
  }
  try markSortedSet(element)
  return isReducibleSet(element)
    ? try areElementsOf(try toFiniteSet(element).elements, set.base, isMember)
    : try isStreamedSubsetMember(element, set, isMember)
}

func describeNonFunctionMember(_ element: Value, _ set: FunctionSetValue) throws -> String {
  "Attempted to check if \n\(try formatValue(element))\nwhich is not a TLC function value, is in the set of functions:\n\(prettyPrint(try formatValue(.object(set))))"
}

func describeNonRecordMember(_ element: Value, _ set: RecordSetValue) throws -> String {
  "Attempted to check if non-record\n\(try formatValue(element))\nis in the set of records:\n\(prettyPrint(try formatValue(.object(set))))"
}

func describeNonTupleMember(_ element: Value, _ set: ProductSetValue) throws -> String {
  "Attempted to check if non-tuple\n\(prettyPrint(try formatValue(element)))\nis in the set of tuples:\n\(prettyPrint(try formatValue(.object(set))))"
}

func getFunctionSetMemberRange(_ element: Value, _ set: FunctionSetValue) throws -> ValueArray? {
  if !isFunctionValue(element) {
    if isModelValue(element) {
      _ = try isModelValueMember(element.object!.asModelValue, .object(set))
      return nil
    }
    throw try createAttemptError { try describeNonFunctionMember(element, set) }
  }
  try forgetOwnWrittenOrder(element)
  let functionValue = try toFunctionRecord(element.object!)
  let low = getIntervalLow(element, functionValue.domain)
  let isDomain =
    low == nil
    ? try isReceiverEqual(set.domain, .object(createSortedSet(functionValue.domain)))
    : try isEqualLikeTlc(
      .object(IntervalValue(low!, low! + functionValue.domain.length - 1)), set.domain)
  return isDomain ? functionValue.range : nil
}

func isRecordSetMember(_ element: Value, _ set: RecordSetValue, _ isMember: @escaping MemberTest)
  throws
  -> Bool
{
  try forgetOwnWrittenOrder(element)
  let functionValue: FunctionValue?
  if isFunctionValue(element) {
    functionValue = try toFiniteFunction(element)
  } else {
    functionValue = nil
  }
  // Deviation from TLC: FcnLambdaValue#toRcd and FcnRcdValue#toRcd return null for a function on an interval, so SetOfRcdsValue#member fails on [i \in 1..0 |-> i] but not on the equal <<>>.
  guard let functionValue, isRecordDomain(functionValue.domain) else {
    if isModelValue(element) {
      return try isModelValueMember(element.object!.asModelValue, .object(set))
    }
    throw try createAttemptError { try describeNonRecordMember(element, set) }
  }
  try chargeConversionFromFunction(functionValue)
  if functionValue.domain.length != set.names.count { return false }
  for index in 0..<set.names.count {
    if try .string(set.names[index]) !== functionValue.domain[index]
      || !isMember(functionValue.range[index], set.sets[index])
    {
      return false
    }
  }
  return true
}

func getProductSetMemberElements(_ element: Value, _ set: ProductSetValue) throws -> ValueArray? {
  let elements = isFunctionValue(element) ? try getSequenceElements(element) : nil
  if elements == nil {
    let isFunction =
      try isFunctionValue(element)
      && toFunctionRecord(element.object!).domain.every { $0.isNumber }
    if isModelValue(element) {
      _ = try isModelValueMember(element.object!.asModelValue, .object(set))
      return nil
    }
    if isFunction { return nil }
    throw try createAttemptError { try describeNonTupleMember(element, set) }
  }
  return elements!.length == set.factors.length ? elements : nil
}

// TLC's SetPredValue#member catches an EvalException, but not the FingerprintException a base with a source turns it into.
func isCaughtFilterError(_ error: any Error, _ depth: Int) throws -> Bool {
  guard let error = error as? TlaEvaluationError else { return false }
  return try isEvalException(error) && !isFingerprintedSince(depth)
}

func describeUndecidedFilterMember(_ element: Value, _ set: FilteredSetValue) throws -> String {
  "Cannot decide if element:\n\(prettyPrint(try formatValue(element)))\n is element of:\n\(prettyPrint(try formatValue(set.base)))\nand satisfies the predicate \(set.source?.predicate ?? "undefined")"
}

func getUnionMemberSets(_ base: ObjectValue) throws -> ValueArray {
  let sets = try toFiniteSet(.object(base)).elements
  if sets.length > 1 {
    for inner in sets {
      if case .object(let innerObject) = inner, innerObject.kind == .set {
        innerObject.flags |= valueNormalized
      }
    }
  }
  return sets
}

func describeUnenumerableUnionMember(_ element: Value, _ set: UnionValue) throws -> String {
  "Attempted to check if:\n \(prettyPrint(try formatValue(element)))\nis an element of the non-enumerable set:\n \(prettyPrint(try formatUnion(set)))"
}

func isStreamedUnionMember(_ element: Value, _ set: UnionValue, _ isMember: @escaping MemberTest)
  throws
  -> Bool
{
  if !isTlcEnumerable(set.base) {
    throw try createAttemptError { try describeUnenumerableUnionMember(element, set) }
  }
  return try someStreamedElement(set.base, { inner in try isMember(element, inner) })
}

func describeNonSequenceMember(_ element: Value, _ set: SequenceSetValue) throws -> String {
  "Attempted to check if the value:\n\(prettyPrint(try formatValue(element)))\nis an element of \(prettyPrint(try formatValue(.object(set))))."
}

func getSequenceSetMemberElements(_ element: Value, _ set: SequenceSetValue) throws -> ValueArray? {
  let elements = try getSequenceElements(element)
  if elements == nil {
    if isModelValue(element) {
      _ = try isModelValueMember(element.object!.asModelValue, .object(set))
      return nil
    }
    throw try createAttemptModuleError { try describeNonSequenceMember(element, set) }
  }
  return elements
}

func describeIntervalMember(_ element: Value, _ set: IntervalValue) throws -> String {
  "Attempted to check if the value:\n\(prettyPrint(try formatValue(element)))\nis in the integer interval \(prettyPrint(try formatValue(.object(set))))"
}

func describeInfiniteSetMember(_ element: Value, _ set: InfiniteSetValue) throws -> String {
  "Attempted to check if the value:\n\(prettyPrint(try formatValue(element)))\nis an element of \(set.name.rawValue)."
}

func areElementsOf(_ elements: ValueArray, _ set: Value, _ isMember: @escaping MemberTest) throws
  -> Bool
{
  let n = elements.length
  for index in 0..<n {
    if try !isMember(elements[index], set) { return false }
  }
  return true
}
