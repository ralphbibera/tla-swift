/// tla-ts src/values.ts, lines 8402 to 8587.

func isElementOfAnySet(_ element: Value, _ set: Value, _ isMember: @escaping MemberTest) throws
  -> Bool
{
  guard case .object(let object) = set else {
    throw try createAttemptError { try describeNonSetMembership(element, set) }
  }
  switch object.kind {
  case .set:
    // TLC's ValueVec#search makes the element the receiver of a sorted set's comparisons, and each member the receiver of an unsorted one's.
    if isTypedModelValueCreated || isObservedLambda(element) || isCacheableSet(element) {
      return try isInSortedSetLikeTlc(element, object.asSet)
    }
    return try computeLikeTlcOnFailure(
      isInSortedSet, isInSortedSetLikeTlc, element, object.asSet)
  case .mixedSet:
    let mixed = object.asMixedSet
    if let enumerated = mixed.enumerated {
      return try searchLikeTlc(element, enumerated.elements).isFound
    }
    if isTypedModelValueCreated || isObservedLambda(element) || isCacheableSet(element) {
      return try isElementOfLikeTlc(element, mixed.elements)
    }
    return try computeLikeTlcOnFailure(
      isInWrittenElements, isElementOfLikeTlc, element, mixed.elements)
  case .interval:
    let interval = object.asInterval
    if case .number(let elementNumber) = element {
      return elementNumber >= interval.low && elementNumber <= interval.high
    }
    if interval.low <= interval.high
      && (!isModelValue(element) || element.object!.asModelValue.type != nil)
    {
      throw try createAttemptError { try describeIntervalMember(element, interval) }
    }
    return false
  case .infiniteSet:
    let infinite = object.asInfiniteSet
    if infinite.name == .any { return true }
    if isModelValue(element) { return try isModelValueMember(element.object!.asModelValue, set) }
    let isMemberType = infinite.name == .string ? element.isString : element.isNumber
    if !isMemberType {
      throw try createAttemptModuleError { try describeInfiniteSetMember(element, infinite) }
    }
    if infinite.name != .nat { return true }
    if case .number(let number) = element { return number >= 0 }
    return false
  case .subset:
    return try isPowerSetMember(element, object.asSubset, isMember)
  case .kSubset:
    let kSubset = object.asKSubset
    return try !hasNoKSubsets(kSubset) && getCardinality(element) == kSubset.size
      && isPowerSetMember(element, kSubset, isMember)
  case .functionSet:
    let functionSet = object.asFunctionSet
    guard let range = try getFunctionSetMemberRange(element, functionSet) else { return false }
    return try areElementsOf(range, functionSet.range, isMember)
  case .recordSet:
    return try isRecordSetMember(element, object.asRecordSet, isMember)
  case .productSet:
    let productSet = object.asProductSet
    guard let elements = try getProductSetMemberElements(element, productSet) else {
      return false
    }
    for index in 0..<elements.length {
      if !(try isMember(elements[index], productSet.factors[index])) { return false }
    }
    return true
  case .filteredSet:
    let filter = object.asFilteredSet
    if filter.isCached { return try isMember(element, .object(try toFiniteSet(set))) }
    let depth = setTrace.sets?.length ?? 0
    do {
      return try isMember(element, filter.base) && filter.test(element, true)
    } catch {
      if !(try isCaughtFilterError(error, depth)) { throw error }
      throw try createAttemptError { try describeUndecidedFilterMember(element, filter) }
    }
  case .union:
    let union = object.asUnion
    if !isReducibleSet(union.base) || union.base.kind == .interval {
      return try isStreamedUnionMember(element, union, isMember)
    }
    let sets = try getUnionMemberSets(union.base.object!)
    for index in 0..<sets.length {
      if try isMember(element, sets[index]) { return true }
    }
    return false
  case .setOperation:
    let operation = object.asSetOperation
    if operation.`operator` == .cup {
      return try isMember(element, operation.left) || isMember(element, operation.right)
    }
    return try isMember(element, operation.left)
      && ((try isMember(element, operation.right)) == (operation.`operator` == .cap))
  case .sequenceSet:
    let sequence = object.asSequenceSet
    guard let elements = try getSequenceSetMemberElements(element, sequence) else {
      return false
    }
    return try areElementsOf(elements, sequence.base, isMember)
  default:
    throw try createAttemptError { try describeNonSetMembership(element, set) }
  }
}

func isUpdatedElementOf(_ element: Value, _ member: Value, _ set: Value) throws -> Bool {
  guard case .object(let elementObject) = element,
    case .object(let memberObject) = member,
    case .object(let setObject) = set,
    elementObject.kind == .function,
    memberObject.kind == .function,
    setObject.kind == .functionSet,
    elementObject.asFunction.domain === memberObject.asFunction.domain
  else { return try isElementOf(element, set) }
  let functionSet = setObject.asFunctionSet
  let range = elementObject.asFunction.range
  for index in 0..<range.length {
    let item = range[index]
    let previous = memberObject.asFunction.range[index]
    if try item !== previous && !isUpdatedElementOf(item, previous, functionSet.range) {
      return false
    }
  }
  return true
}

func isCountedLazyFunction(_ value: LazyFunctionValue) -> Bool {
  value.costModel != nil
}

func getLazyFunctionNode(_ value: LazyFunctionValue) -> Int {
  value.costModel?.node ?? -1
}

func isLazyFunctionCopy(_ value: LazyFunctionValue) -> Bool {
  value is LazyFunctionCopy
}

func getLazyFunctionCopies(_ value: LazyFunctionValue) -> [LazyFunctionCopy] {
  var copies: [LazyFunctionCopy] = []
  var current = value
  while let copy = current as? LazyFunctionCopy {
    copies.append(copy)
    current = copy.original
  }
  return copies
}

func rebaseLazyFunction(
  _ value: LazyFunctionValue, _ rebind: (LazyFunctionValue) throws -> LazyFunctionValue?
) throws -> LazyFunctionValue? {
  let copies = getLazyFunctionCopies(value)
  guard
    let rebound = try rebind(copies.isEmpty ? value : copies[copies.count - 1].original)
  else { return nil }
  var current: LazyFunctionValue = rebound
  for copy in copies.reversed() {
    current = try copyLazyFunction(current, copy.path, copy.depth, copy.newValue)
    current.enumerated = copy.enumerated
  }
  return current
}

// TLC evaluates the body at every key of an EXCEPT copy, then applies its EXCEPTs.
func getCopiedValue(_ copy: LazyFunctionCopy, _ copies: [LazyFunctionCopy], _ key: Value)
  throws -> Value
{
  var value = try copy.applyBody(key)
  for older in copies.reversed() {
    if try isEqualLikeTlc(older.path[older.depth], key) {
      value = try takeExcept(value, older.path, older.depth + 1, older.newValue)
    }
  }
  return value
}

func describeNonFunction(_ value: Value) throws -> String {
  "Expected a function but found \(try formatValue(value))"
}

// TLC's FcnParams$Enumerator moves the first parameter fastest.
func advanceParameters(_ parts: [ElementStream], _ current: ValueArray) throws -> Bool {
  for index in 0..<parts.count {
    let element = try getNextElement(parts[index])
    if let element = element {
      current[index] = element
      return true
    }
    if index == parts.count - 1 { return false }
    try resetStream(parts[index])
    current[index] = try getNextElement(parts[index]) ?? current[index]
  }
  return false
}

func forEachParameterKey(_ domains: ValueArray, _ visit: (Value) throws -> Void) throws {
  var parts: [ElementStream] = []
  let current = ValueArray()
  for index in 0..<domains.length {
    let part = try openPart(domains[index])
    guard let element = try getNextElement(part) else { return }
    parts.append(part)
    current.push(element)
  }
  var hasNext = true
  while hasNext {
    let key = createTuple(current.slice())
    hasNext = try advanceParameters(parts, current)
    try visit(.object(key))
  }
}
