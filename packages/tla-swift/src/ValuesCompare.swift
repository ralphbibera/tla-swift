/// tla-ts src/values.ts, lines 1736 to 2115.

func isOverriddenSet(_ value: Value) -> Bool {
  value.kind == .infiniteSet || value.kind == .sequenceSet
}

func isOverriddenComparison(_ left: Value, _ right: Value) -> Bool {
  (isOverriddenSet(left) || isOverriddenSet(right))
    && !(left.kind == .sequenceSet && right.kind == .sequenceSet)
}

func markSorted(_ set: SetValue) throws {
  if (set.flags & valueNormalized) != 0 { return }
  set.flags |= valueNormalized
  if attempt == .stopping {
    if attemptSortedCount == attemptSortedSets.count {
      attemptSortedSets.append(set)
    } else {
      attemptSortedSets[attemptSortedCount] = set
    }
    attemptSortedCount += 1
  }
  let elements = set.writtenElements ?? set.elements
  if elements.length > 1 && (hasTypedModelValues() || hasUnsortedPart(elements)) {
    try sortComparedElements(elements)
  }
}

func hasUnsortedPart(_ elements: ValueArray) -> Bool {
  for index in 0..<elements.length {
    guard case .object(let element) = elements[index],
      element.kind == .set || element.kind == .function
    else { continue }
    if (element.flags & sortedWithin) != 0 || isHashed(element) { continue }
    if element.kind == .set {
      if (element.flags & valueNormalized) == 0 || hasUnsortedPart(element.asSet.elements) {
        return true
      }
    } else {
      let element = element.asFunction
      if element.writtenKeys != nil
        || (hasCompoundKeys(element.domain) && hasUnsortedPart(element.domain))
        || ((element.flags & valueScalarRange) == 0 && hasUnsortedPart(element.range))
      {
        return true
      }
    }
  }
  return false
}

// TLC's ValueVec#sort compares the elements it sorts, and a comparison sorts each set it reaches in place, which decides the order a symmetry permutes a set in.
func sortComparedElements(_ elements: ValueArray) throws {
  for index in 0..<elements.length {
    if case .object(let element) = elements[index], element.kind != .modelValue {
      _ = try sortConvertedLiteral(elements)
      return
    }
  }
}

func forgetAttemptSortedSets(_ sortedMark: Int) {
  var index = sortedMark
  while index < attemptSortedCount {
    attemptSortedSets[index] = nil
    index += 1
  }
  attemptSortedCount = sortedMark
}

func unmarkAttemptSortedSets(_ sortedMark: Int) {
  var index = sortedMark
  while index < attemptSortedCount {
    if let set = attemptSortedSets[index] { set.flags &= ~valueNormalized }
    index += 1
  }
  forgetAttemptSortedSets(sortedMark)
}

func stopFirstAttempt() throws {
  if attempt == .stopping { throw TlaStoppedAttemptError() }
}

/// getAttemptMessage and createAttemptError of tla-ts: a first attempt defers the message.
func createAttemptError(_ describe: @escaping () throws -> String) throws -> TlaEvaluationError {
  attempt == .none ? TlaEvaluationError(try describe()) : TlaEvaluationError(deferred: describe)
}

func createAttemptModuleError(_ describe: @escaping () throws -> String) throws -> TlaModuleError {
  attempt == .none ? TlaModuleError(try describe()) : TlaModuleError(deferred: describe)
}

func describeSetAgainstOverridden(_ verb: String, _ left: Value, _ right: Value) throws -> String {
  "Attempted to \(verb) the set \(prettyPrint(try formatValue(.object(toFiniteSet(left))))) with the value:\n\(prettyPrint(try formatValue(right)))"
}

// TLC's message comes from the compareTo of the left value's class, which converts a set to a SetEnumValue and a tuple to a FcnRcdValue.
func describeComparison(_ left: Value, _ right: Value) throws -> String {
  let receiver = prettyPrint(try formatValue(left))
  let other = prettyPrint(try formatValue(right))
  switch left {
  case .boolean: return "Attempted to compare boolean \(receiver) with non-boolean:\n\(other)"
  case .number: return "Attempted to compare integer \(receiver) with non-integer:\n\(other)"
  case .string: return "Attempted to compare string \(receiver) with non-string:\n\(other)"
  case .object: break
  }
  if isOverriddenSet(left) {
    return "Attempted to compare overridden value \(receiver) with non-overridden value:\n\(other)"
  }
  if isSetValue(left) { return try describeSetAgainstOverridden("compare", left, right) }
  if left.kind == .function && getFunctionClass(left) == .record {
    return "Attempted to compare record:\n\(receiver)\nwith non-record\n\(other)"
  }
  if left.kind == .function {
    return "Attempted to compare the function \(receiver) with the value:\n\(other)"
  }
  return
    "Attempted to compare \(describeKind(left)) \(try formatValue(left)) with \(describeKind(right)) \(try formatValue(right))"
}

func createComparisonError(_ left: Value, _ right: Value) throws -> TlaEvaluationError {
  try createAttemptError { try describeComparison(left, right) }
}

func describeOverriddenSets(_ left: Value, _ right: Value) throws -> String {
  "Attempted to compare \(prettyPrint(try formatValue(left))) with the value\n\(prettyPrint(try formatValue(right)))"
}

/// `verb` is "compare" or "check equality of".
func compareOverriddenSets(_ left: Value, _ right: Value, _ verb: String) throws -> Int {
  if !isOverriddenSet(left) {
    let set = isEnumeratedSet(left) ? left : .object(try convertAndCacheReceiver(left))
    throw try createAttemptError { try describeSetAgainstOverridden(verb, set, right) }
  }
  if !isOverriddenSet(right) { throw try createComparisonError(left, right) }
  let leftName = left.kind == .infiniteSet ? left.object!.asInfiniteSet.name : nil
  let rightName = right.kind == .infiniteSet ? right.object!.asInfiniteSet.name : nil
  if leftName != nil && leftName == rightName { return 0 }
  if (leftName == .nat && rightName == .int) || (leftName == .int && rightName == .nat) {
    return leftName == .nat ? -1 : 1
  }
  throw try createAttemptModuleError { try describeOverriddenSets(left, right) }
}

func describeAnyComparison(_ other: Value) throws -> String {
  "Attempted to compare ANY with the value\n\(prettyPrint(try formatValue(other)))"
}

func createAnyComparisonError(_ other: Value) throws -> TlaModuleError {
  try createAttemptModuleError { try describeAnyComparison(other) }
}

/// `value` is a SetValue or a FunctionValue.
func isHashed(_ value: ObjectValue) -> Bool {
  let hash: Int32
  let fingerprint: Int32
  if value.kind == .set {
    hash = value.asSet.hash
    fingerprint = value.asSet.fingerprint
  } else {
    hash = value.asFunction.hash
    fingerprint = value.asFunction.fingerprint
  }
  return fingerprint != 0 || (hash != 0 && hash != unfingerprintableHash)
}

// TLC's equals and compareTo walk a value compared with itself, sorting its sets and evaluating its lazy functions; equals stops at an empty set of functions, records or tuples, and compareTo enumerates such a set.
func compareWithItself(_ value: Value, _ isEquality: Bool) throws -> Bool {
  guard case .object(let object) = value else { return true }
  switch object.kind {
  case .modelValue: return true
  // TLC's IntervalValue#equals and compareTo size the interval, which fails past 32 bits.
  case .interval:
    _ = try getIntervalSize(object.asInterval.low, object.asInterval.high)
    return true
  case .sequenceSet: return try compareWithItself(object.asSequenceSet.base, false)
  case .infiniteSet:
    if object === anySet { throw try createAnyComparisonError(value) }
    return true
  case .lazyFunction:
    return try compareWithItself(.object(try toFiniteFunction(value)), isEquality)
  case .function:
    let function = object.asFunction
    if (function.flags & valueSelfCompared) != 0 || isHashed(function) { return true }
    if function.functionClass == .record { function.flags |= valueNormalized }
    if function.writtenKeys != nil {
      if literalSort == .building {
        throw TlaEvaluationError("The set literal holds a function in written order")
      }
      try forgetWrittenOrder(function)
    }
    let domain = function.domain
    let range = function.range
    let sets = setTrace.sets
    sets?.push(value)
    var isInnerSettled = true
    for index in 0..<domain.length {
      isInnerSettled = try compareWithItself(domain[index], isEquality) && isInnerSettled
    }
    for index in 0..<range.length {
      isInnerSettled = try compareWithItself(range[index], isEquality) && isInnerSettled
    }
    sets?.pop()
    if isInnerSettled { function.flags |= valueSelfCompared }
    return isInnerSettled
  case .set:
    let set = object.asSet
    if (set.flags & valueSelfCompared) != 0 || isHashed(set) { return true }
    if (set.flags & valueNormalized) == 0 && literalSort == .building {
      throw TlaEvaluationError("The set literal holds an unsorted set")
    }
    set.flags |= valueNormalized
    let elements = set.elements
    let sets = setTrace.sets
    sets?.push(value)
    var isInnerSettled = true
    for index in 0..<elements.length {
      isInnerSettled = try compareWithItself(elements[index], isEquality) && isInnerSettled
    }
    sets?.pop()
    if isInnerSettled { set.flags |= valueSelfCompared }
    return isInnerSettled
  default: break
  }
  let sets = setTrace.sets
  sets?.push(value)
  let isSettled = try compareLazySetWithItself(object, isEquality)
  sets?.pop()
  return isSettled
}

func stopSortOfLazySet(_ value: Value) throws {
  if (value.kind == .filteredSet && showsSort(value, true)) || isDeeplyNormalizedSet(value) {
    throw TlaEvaluationError("The set literal holds a lazy set")
  }
}

func compareLazySetWithItself(_ object: ObjectValue, _ isEquality: Bool) throws -> Bool {
  let value = Value.object(object)
  if literalSort == .building { try stopSortOfLazySet(value) }
  switch object.kind {
  case .subset: return try compareWithItself(object.asSubset.base, isEquality)
  case .kSubset:
    let set = object.asKSubset
    let charges = set.cost?.charges
    if try isEitherEmpty(set, set, charges) { return try areBothEmpty(set, set, charges) }
    return try set.size == 0 || compareWithItself(set.base, isEquality)
  case .functionSet:
    if !isEquality { break }
    let set = object.asFunctionSet
    let charges = set.cost?.charges
    // TLC asks both sides, here one set, about emptiness.
    let isUnit = try isChargedEmpty(charges, set.domain)
    let isOtherUnit = try isChargedEmpty(charges, set.domain)
    if isUnit || isOtherUnit { return false }
    let isEmpty = try isChargedEmpty(charges, set.range)
    let isOtherEmpty = try isChargedEmpty(charges, set.range)
    if isEmpty || isOtherEmpty { return false }
    _ = try compareWithItself(set.domain, isEquality)
    _ = try compareWithItself(set.range, isEquality)
    return false
  case .recordSet, .productSet:
    if !isEquality { break }
    let charges = object.asLazySet.cost?.charges
    let isEmpty = try isChargedEmpty(charges, value)
    let isOtherEmpty = try isChargedEmpty(charges, value)
    if isEmpty || isOtherEmpty { return false }
    let parts = object.kind == .recordSet ? object.asRecordSet.sets : object.asProductSet.factors
    for index in 0..<parts.length { _ = try compareWithItself(parts[index], isEquality) }
    return false
  default: break
  }
  let charged = getChargedSet(value)
  let converted: SetValue
  if let charged, literalSort != .none || charged.kind == .setOperation || charged.kind == .union {
    converted = try toFramedSet(charged, true) { try toCachedSet($0, $1) }
  } else {
    converted = try toCachedSet(value)
  }
  _ = try compareWithItself(.object(converted), isEquality)
  return false
}

// TLC compares sizes before elements, and listing a set of functions between integer intervals can't fail.
func getComparableSize(_ set: Value) -> Int? {
  guard case .object(let object) = set else { return nil }
  if object.kind == .set {
    let set = object.asSet
    return set.elements.length < 2 || (set.flags & valueNormalized) != 0
      ? set.elements.length : nil
  }
  if object.kind != .functionSet || object.asFunctionSet.domain.kind != .interval
    || object.asFunctionSet.range.kind != .interval || getChargedSet(set) != nil
  {
    return nil
  }
  guard let size = getStreamedSize(set), size <= getMaximumSetSize() else { return nil }
  return size
}

func compareValues(_ left: Value, _ right: Value) throws -> Int {
  if left === right {
    _ = try compareWithItself(left, false)
    return 0
  }
  switch (left, right) {
  case (.object(let leftObject), .object(let rightObject)):
    let leftKind = leftObject.kind
    let rightKind = rightObject.kind
    if leftKind == .function && rightKind == .function {
      return try compareFunctions(leftObject.asFunction, rightObject.asFunction, false)
    }
    if leftKind == .set && rightKind == .set {
      return try compareSets(leftObject.asSet, rightObject.asSet)
    }
    if leftKind == .interval && rightKind == .interval {
      let left = leftObject.asInterval
      let right = rightObject.asInterval
      let size = try getIntervalSize(left.low, left.high)
      let otherSize = try getIntervalSize(right.low, right.high)
      return size != otherSize || size == 0 ? size - otherSize : left.low - right.low
    }
    if leftKind == .modelValue && rightKind == .modelValue {
      let leftModel = leftObject.asModelValue
      let rightModel = rightObject.asModelValue
      if leftModel.type != nil && rightModel.type != nil {
        try checkModelValueTypes(left, right, false)
      }
      return leftModel.rank - rightModel.rank
    }
    if leftKind == .modelValue || rightKind == .modelValue {
      if leftKind == .function && leftObject.asFunction.functionClass == .tuple {
        _ = try toFunctionRecord(leftObject)
      }
      if rightKind == .function && rightObject.asFunction.functionClass == .tuple
        && rightObject.asFunction.costModel != nil
      {
        try stopFirstAttempt()
      }
      try checkModelValueTypes(left, right, false)
      return leftKind == .modelValue ? -1 : 1
    }
    if leftObject === anySet || rightObject === anySet {
      throw try createAnyComparisonError(leftObject === anySet ? right : left)
    }
    if leftKind == .sequenceSet && rightKind == .sequenceSet {
      return try compareReceiver(leftObject.asSequenceSet.base, rightObject.asSequenceSet.base)
    }
    if literalSort == .building {
      try stopSortOfLazySet(left)
      try stopSortOfLazySet(right)
    }
    if isPowerSet(left) && isPowerSet(right) {
      if let difference = try comparePowerSets(
        unsafeDowncast(leftObject, to: PowerSetValue.self),
        unsafeDowncast(rightObject, to: PowerSetValue.self))
      {
        return difference
      }
    }
    if isSetValue(left) && isSetValue(right) && isOverriddenComparison(left, right) {
      return try compareOverriddenSets(left, right, "compare")
    }
    let isLeftSet = isSetValue(left)
    if isLeftSet != isSetValue(right) { throw try createComparisonError(left, right) }
    if leftKind == .interval && rightKind == .set {
      if literalSort != .building { try markSorted(rightObject.asSet) }
      let difference = try getCardinality(left) - rightObject.asSet.elements.length
      if difference != 0 { return difference }
    }
    if leftKind == .set && rightKind == .interval {
      if literalSort != .building { try markSorted(leftObject.asSet) }
      let difference = leftObject.asSet.elements.length - (try getCardinality(right))
      if difference != 0 { return difference }
    }
    if isLeftSet {
      if let leftSize = getComparableSize(left), let rightSize = getComparableSize(right),
        leftSize != rightSize
      {
        cacheSet(left)
        return leftSize - rightSize
      }
      let leftCharged = leftKind == .set ? nil : getChargedSet(left)
      let rightCharged = rightKind == .set ? nil : getChargedSet(right)
      let leftSet =
        leftCharged != nil
        ? try toFramedSet(leftCharged!, true) { try toCachedSet($0, $1) } : try toCachedSet(left)
      return try compareSets(leftSet, try toArgumentSet(right, rightCharged))
    }
    if leftKind == .function && isTupleAgainstConvertedLambda(leftObject.asFunction, right) {
      return try compareFunctionLikeTlc(leftObject, right, false)
    }
    return try compareFunctions(try toFiniteFunction(left), try toFiniteFunction(right), false)
  case (.number(let left), .number(let right)):
    let (difference, isOverflow) = left.subtractingReportingOverflow(right)
    return isOverflow ? (left < right ? -1 : 1) : difference
  case (.string(let left), .string(let right)): return compareStrings(left, right)
  case (.boolean(let left), .boolean): return !left ? -1 : 1
  default: break
  }
  try checkModelValueTypes(left, right, false)
  if isModelValue(left) { return -1 }
  if isModelValue(right) { return 1 }
  throw try createComparisonError(left, right)
}
