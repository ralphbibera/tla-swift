/// tla-ts src/values.ts, lines 7363 to 7553.

// TLC frames a set as its elements() opens the stream, but not as it streams it.
func someStreamedElement(_ value: Value, _ visit: (Value) throws -> Bool) throws -> Bool {
  try someOpenedElement(value, try openSetStream(value), visit)
}

func getStreamedElements(_ value: Value) throws -> ValueArray {
  let opened = try openSetStream(value)
  let elements = ValueArray()
  _ = try someOpenedElement(value, opened) { element in
    elements.push(element)
    return false
  }
  return elements
}

func isSettledValue(_ value: Value) -> Bool {
  guard case .object(let object) = value else { return true }
  switch object.kind {
  case .modelValue, .interval:
    return true
  case .set:
    return object.asSet.elements.every(isSettledValue)
  case .function:
    let function = object.asFunction
    return function.writtenKeys == nil && function.domain.every(isSettledValue)
      && function.range.every(isSettledValue)
  case .setOperation:
    let operation = object.asSetOperation
    return operation.`operator` != .cup && isSettledValue(operation.left)
      && isSettledValue(operation.right)
  case .filteredSet:
    return isSettledValue(object.asFilteredSet.base)
  case .productSet:
    return object.asProductSet.factors.every(isSettledValue)
  default:
    return false
  }
}

func canMixElements(_ value: Value) -> Bool {
  guard case .object(let object) = value else { return false }
  switch object.kind {
  case .mixedSet, .setOperation, .union:
    return true
  case .filteredSet:
    return canMixElements(object.asFilteredSet.base)
  case .subset:
    return canMixElements(object.asSubset.base)
  case .kSubset:
    return canMixElements(object.asKSubset.base)
  case .functionSet:
    let functionSet = object.asFunctionSet
    return canMixElements(functionSet.domain) || canMixElements(functionSet.range)
  case .recordSet:
    return object.asRecordSet.sets.some(canMixElements)
  case .productSet:
    return object.asProductSet.factors.some(canMixElements)
  default:
    return false
  }
}

func isProductStreamedApart(_ value: CartesianProduct) -> Bool {
  if value.kind == .functionSet { return isStreamedApart(value.asFunctionSet.range) }
  let sets = value.kind == .recordSet ? value.asRecordSet.sets : value.asProductSet.factors
  return sets.some(isStreamedApart)
}

func isStreamedApart(_ value: Value) -> Bool {
  guard case .object(let object) = value, !isCachedSet(object) else { return false }
  if object.kind == .union { return true }
  if object.kind == .mixedSet { return !isNormalizedSet(object) }
  if object.kind == .filteredSet { return isStreamedApart(object.asFilteredSet.base) }
  if isPowerSet(value) {
    return isStreamedApart(unsafeDowncast(object, to: PowerSetValue.self).base)
  }
  if object.kind == .setOperation {
    let operation = object.asSetOperation
    return operation.`operator` == .cup || isStreamedApart(operation.left)
      || isStreamedApart(operation.right)
  }
  return isCartesianProduct(object)
    && isProductStreamedApart(unsafeDowncast(object, to: CartesianProduct.self))
}

func someOpenedElement(
  _ value: Value, _ opened: OpenedStream?, _ visit: (Value) throws -> Bool,
  _ collected: ValueArray? = nil
) throws -> Bool {
  if collected != nil && isBeyondSetBound(value) {
    throw TlaSetBoundError(getSetBoundMessage())
  }
  guard case .object(let object) = value, !isCachedSet(object) else {
    return try toFiniteSet(value).elements.some(visit)
  }
  try markSortedSet(value)
  if object.kind == .union {
    let union = object.asUnion
    if !isEnumeratedSet(union.base) {
      let stream = opened?.kind == .unioned ? opened! : try openUnionPart(union)
      return try somePulledElement(stream, visit)
    }
    let sets = try toFiniteSet(union.base).elements
    for index in 0..<sets.length {
      let set = try getUnionSet(sets[index], index, union)
      let part: OpenedStream?
      if index == 0 {
        part = opened
      } else {
        part = try openSetStream(set)
      }
      if try someOpenedElement(set, part, visit, collected) { return true }
    }
    return false
  }
  if object.kind == .filteredSet, isTlcEnumerable(object.asFilteredSet.base) {
    let filter = object.asFilteredSet
    if let pass = try filter.startPass?(false) {
      if try someOpenedElement(
        filter.base, opened,
        { element in
          try pass.test(element) && visit(element)
        })
      {
        return true
      }
      try pass.end()
      return false
    }
    return try someOpenedElement(
      filter.base, opened,
      { element in
        try filter.test(element, false) && visit(element)
      })
  }
  if isCartesianProduct(object) {
    let product = unsafeDowncast(object, to: CartesianProduct.self)
    if opened != nil { return try somePulledElement(try getProductStream(product, opened), visit) }
    if isProductStreamedApart(product) {
      return try enumerateSet(value, false, { set in .values(try getStreamedElements(set)) })
        .some(visit)
    }
    if product.enumerated == nil {
      if try !isSortedLikeTlc(value, false) || isStreamedPastBound(value) {
        return try somePulledElement(try openProductStream(product), visit)
      }
      let stream = try setTrace.sets != nil ? openOperandStream(value, false) : nil
      let set = try collectUnboundedSet(product, stream, true)
      setNormalized(set, try isNormalizedLikeTlc(value))
      return try set.elements.some(visit)
    }
  }
  if object.kind == .subset, object.asSubset.enumerated == nil {
    let shared = try shareSubsetBase(value)
    if shared !== value { return try someOpenedElement(shared, nil, visit, collected) }
    let size = try getSubsetBaseSize(object.asSubset)
    if size > maximumBuiltSubsetBase
      || (collected != nil
        && BigInteger.powerOfTwo(size) > BigInteger(getMaximumSetSize() - collected!.length))
    {
      let base = try getSubsetBase(object.asSubset)
      return try someSubset(
        base, 0, base.length, { subset in try visit(.object(subset)) },
        object.asSubset.cost?.node)
    }
  }
  if object.kind == .kSubset {
    let set = object.asKSubset
    if opened != nil && opened!.kind != .cup { return try somePulledElement(opened!, visit) }
    let shared = try shareSubsetBase(value)
    if shared !== value { return try someOpenedElement(shared, nil, visit, collected) }
    if set.enumerated == nil {
      guard let base = try getKSubsetBase(set) else { return false }
      return try someSubset(
        base, set.size, set.size, { subset in try visit(.object(subset)) }, set.cost?.node)
    }
  }
  if object.kind == .interval {
    let interval = object.asInterval
    var element = interval.low
    while element <= interval.high {
      if try visit(.number(element)) { return true }
      element += 1
    }
    return false
  }
  if object.kind != .setOperation {
    return try getUnboundedElements(value).some(visit)
  }
  let operation = object.asSetOperation
  if operation.`operator` == .cup {
    if !isTlcEnumerable(operation.left) || !isTlcEnumerable(operation.right) {
      return try toFiniteSet(value).elements.some(visit)
    }
    let cup = opened?.kind == .cup ? unsafeDowncast(opened!, to: CupStream.self) : nil
    return try someOpenedElement(operation.left, cup?.left, visit)
      || someOpenedElement(operation.right, cup?.right, visit)
  }
  let isLeftEnumerated = operation.`operator` == .minus || isTlcEnumerable(operation.left)
  let enumerated = isLeftEnumerated ? operation.left : operation.right
  let other = isLeftEnumerated ? operation.right : operation.left
  if !isTlcEnumerable(enumerated) {
    return try toFiniteSet(value).elements.some(visit)
  }
  return try someOpenedElement(
    enumerated, opened,
    { element in
      try isElementOf(element, other) == (operation.`operator` == .cap) && visit(element)
    })
}

func isAnyElement() -> Bool {
  true
}

func describeNonSetEmptiness(_ value: Value) throws -> String {
  "Shouldn't call isEmpty() on value \(prettyPrint(try formatValue(value)))"
}
