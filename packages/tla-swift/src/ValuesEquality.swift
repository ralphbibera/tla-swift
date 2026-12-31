/// tla-ts src/values.ts, lines 2451 to 2750.

func valuesEqual(_ left: Value, _ right: Value) throws -> Bool {
  if left === right {
    if case .object(let object) = left, object.kind != .modelValue,
      !((object.kind == .function || object.kind == .set)
        && (object.flags & valueSelfCompared) != 0)
    {
      _ = try compareWithItself(left, true)
    }
    return true
  }
  if !left.isObject || !right.isObject {
    if left.hasSameType(as: right) { return false }
    if left.isObject || right.isObject {
      try checkModelValueTypes(left, right, true)
    }
    return try compareValues(left, right) == 0
  }
  let leftObject = left.object!
  let rightObject = right.object!
  if leftObject.kind == .function && rightObject.kind == .function {
    return try compareFunctions(leftObject.asFunction, rightObject.asFunction, true) == 0
  }
  if leftObject.kind == .set && rightObject.kind == .set {
    return try areSetsEqual(leftObject.asSet, rightObject.asSet)
  }
  if isEnumeratedSet(left) && isEnumeratedSet(right) {
    return try areSetsEqual(toFiniteSet(left), toFiniteSet(right))
  }
  // TLC's IntervalValue#equals sizes the argument only when the receiver is empty.
  if leftObject.kind == .interval && rightObject.kind == .interval {
    let leftInterval = leftObject.asInterval
    let rightInterval = rightObject.asInterval
    return try getIntervalSize(leftInterval.low, leftInterval.high) == 0
      ? getIntervalSize(rightInterval.low, rightInterval.high) == 0
      : leftInterval.low == rightInterval.low && leftInterval.high == rightInterval.high
  }
  // TLC's IntervalValue#equals converts the interval and calls SetEnumValue#equals, which sorts the set even when the sizes differ, as compareTo does.
  if leftObject.kind == .interval && rightObject.kind == .set {
    if literalSort != .building { try markSorted(rightObject.asSet) }
    if try getCardinality(left) != rightObject.asSet.elements.length { return false }
  }
  if leftObject.kind == .set && rightObject.kind == .interval {
    if literalSort != .building { try markSorted(leftObject.asSet) }
    if leftObject.asSet.elements.length != (try getCardinality(right)) { return false }
  }
  if isModelValue(left) || isModelValue(right) {
    if leftObject.kind == .lazyFunction { _ = try toFiniteFunction(left) }
    if leftObject.kind != .mixedSet && leftObject.kind != .operator && isLazySet(leftObject) {
      _ = try convertAndCacheReceiver(left)
    }
    if leftObject.kind == .function && leftObject.asFunction.functionClass == .tuple {
      _ = try toFunctionRecord(leftObject)
    }
    try checkModelValueTypes(left, right, true)
    return isModelValue(left) && isModelValue(right)
      && leftObject.asModelValue.name === rightObject.asModelValue.name
  }
  if isPowerSet(left) && isPowerSet(right) {
    if let isEqual = try arePowerSetsEqual(
      unsafeDowncast(leftObject, to: PowerSetValue.self),
      unsafeDowncast(rightObject, to: PowerSetValue.self))
    {
      return isEqual
    }
  }
  if leftObject.kind == .functionSet && rightObject.kind == .functionSet {
    let leftSet = leftObject.asFunctionSet
    let rightSet = rightObject.asFunctionSet
    let charges = leftSet.cost?.charges ?? rightSet.cost?.charges
    let isUnit = try isChargedEmpty(charges, leftSet.domain)
    let isOtherUnit = try isChargedEmpty(charges, rightSet.domain)
    if isUnit || isOtherUnit { return isUnit == isOtherUnit }
    let isEmpty = try isChargedEmpty(charges, leftSet.range)
    let isOtherEmpty = try isChargedEmpty(charges, rightSet.range)
    if isEmpty || isOtherEmpty { return isEmpty == isOtherEmpty }
    return try isReceiverEqual(leftSet.domain, rightSet.domain)
      && isReceiverEqual(leftSet.range, rightSet.range)
  }
  if leftObject.kind == .recordSet && rightObject.kind == .recordSet {
    let leftSet = leftObject.asRecordSet
    let rightSet = rightObject.asRecordSet
    let charges = leftSet.cost?.charges ?? rightSet.cost?.charges
    if try isChargedEmpty(charges, left) { return try isChargedEmpty(charges, right) }
    if try isChargedEmpty(charges, right) { return false }
    if leftSet.names.count != rightSet.names.count { return false }
    for index in 0..<leftSet.names.count {
      if leftSet.names[index] !== rightSet.names[index] {
        return false
      }
      if try !isReceiverEqual(leftSet.sets[index], rightSet.sets[index]) { return false }
    }
    return true
  }
  if leftObject.kind == .productSet && rightObject.kind == .productSet {
    let leftSet = leftObject.asProductSet
    let rightSet = rightObject.asProductSet
    let charges = leftSet.cost?.charges ?? rightSet.cost?.charges
    if try isChargedEmpty(charges, left) { return try isChargedEmpty(charges, right) }
    if try isChargedEmpty(charges, right) { return false }
    if leftSet.factors.length != rightSet.factors.length { return false }
    for index in 0..<leftSet.factors.length {
      if try !isReceiverEqual(leftSet.factors[index], rightSet.factors[index]) { return false }
    }
    return true
  }
  if isOverriddenComparison(left, right) && isSetValue(left) && isSetValue(right) {
    return try compareOverriddenSets(left, right, "check equality of") == 0
  }
  if leftObject.kind == .function && isTupleAgainstConvertedLambda(leftObject.asFunction, right) {
    return try compareFunctionLikeTlc(leftObject, right, true) == 0
  }
  return try compareValues(left, right) == 0
}
