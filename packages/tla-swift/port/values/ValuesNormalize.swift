/// tla-ts src/values.ts, lines 3572 to 3856.

func normalizeDeeplyWithin(
  _ value: Value, _ depth: Int, _ deeper: ValueArray?, _ walked: WalkedValues
) throws -> ValueArray? {
  guard case .object(let object) = value else { return deeper }
  if depth == MAXIMUM_MARK_DEPTH {
    let pending = deeper ?? ValueArray()
    pending.push(value)
    return pending
  }
  // TLC's deepNormalize adds the source of each value it walks to the fingerprint trace of an error under it.
  let sets = setTrace.sets
  guard let sets else {
    return try normalizeChildrenWithin(object, depth, deeper, walked)
  }
  sets.push(value)
  let pending = try normalizeChildrenWithin(object, depth, deeper, walked)
  sets.pop()
  return pending
}

func normalizeChildrenWithin(
  _ value: ObjectValue, _ depth: Int, _ deeper: ValueArray?, _ walked: WalkedValues
) throws -> ValueArray? {
  var pending = deeper
  switch value.kind {
  case .set:
    if (value.flags & VALUE_ENUMERATED_WITHIN) != 0 { return pending }
    value.flags |= VALUE_NORMALIZED | VALUE_ENUMERATED_WITHIN
    walked.values.append(value)
    let elements = value.asSet.elements
    let isDirect = setTrace.sets == nil && depth + 1 < MAXIMUM_MARK_DEPTH
    for index in 0..<elements.length {
      let element = elements[index]
      guard case .object(let elementObject) = element, elementObject.kind != .modelValue else {
        continue
      }
      if (elementObject.kind == .function || elementObject.kind == .set)
        && (elementObject.flags & VALUE_ENUMERATED_WITHIN) != 0
      {
        continue
      }
      pending =
        isDirect
        ? try normalizeChildrenWithin(elementObject, depth + 1, pending, walked)
        : try normalizeDeeplyWithin(element, depth + 1, pending, walked)
    }
    return pending
  case .mixedSet:
    let elements = value.asMixedSet.elements
    for index in 0..<elements.length {
      let element = elements[index]
      if !isScalarValue(element) {
        pending = try normalizeDeeplyWithin(element, depth + 1, pending, walked)
      }
    }
    _ = try toFiniteSet(.object(value))
    return pending
  case .function:
    let function = value.asFunction
    if (value.flags & VALUE_ENUMERATED_WITHIN) != 0 { return pending }
    value.flags |= VALUE_NORMALIZED | VALUE_ENUMERATED_WITHIN
    walked.values.append(value)
    // TLC normalizes a function's values here, but only sorts its domain, and FcnRcdValue#sort compares its keys only when it holds two unsorted ones.
    let isKeyCompared = function.writtenKeys != nil && function.domain.length > 1
    try forgetWrittenOrder(function)
    let flags = value.flags
    if isKeyCompared {
      let domain = function.domain
      for index in 0..<domain.length {
        let key = domain[index]
        if !isScalarValue(key) { try markNormalized(key) }
      }
    }
    if (flags & VALUE_SCALAR_RANGE) != 0 { return pending }
    let range = function.range
    let isDirect = setTrace.sets == nil && depth + 1 < MAXIMUM_MARK_DEPTH
    for index in 0..<range.length {
      let item = range[index]
      guard case .object(let itemObject) = item, itemObject.kind != .modelValue else { continue }
      if (itemObject.kind == .function || itemObject.kind == .set)
        && (itemObject.flags & VALUE_ENUMERATED_WITHIN) != 0
      {
        continue
      }
      pending =
        isDirect
        ? try normalizeChildrenWithin(itemObject, depth + 1, pending, walked)
        : try normalizeDeeplyWithin(item, depth + 1, pending, walked)
    }
    return pending
  case .lazyFunction:
    let function = value.asLazyFunction
    if let enumerated = function.enumerated {
      return try normalizeDeeplyWithin(.object(enumerated), depth + 1, pending, walked)
    }
    let copies = getLazyFunctionCopies(function)
    var index = copies.count - 1
    while index >= 0 {
      let copy = copies[index]
      pending = try normalizeDeeplyWithin(copy.newValue, depth + 1, pending, walked)
      for step in 0..<copy.path.length {
        pending = try normalizeDeeplyWithin(copy.path[step], depth + 1, pending, walked)
      }
      index -= 1
    }
    return try normalizeDeeplyWithin(function.domain, depth + 1, pending, walked)
  case .filteredSet:
    return try normalizeDeeplyWithin(value.asFilteredSet.base, depth + 1, pending, walked)
  case .subset:
    return try normalizeDeeplyWithin(value.asSubset.base, depth + 1, pending, walked)
  case .kSubset:
    return try normalizeDeeplyWithin(value.asKSubset.base, depth + 1, pending, walked)
  case .union:
    return try normalizeDeeplyWithin(value.asUnion.base, depth + 1, pending, walked)
  case .setOperation:
    pending = try normalizeDeeplyWithin(value.asSetOperation.left, depth + 1, pending, walked)
    return try normalizeDeeplyWithin(value.asSetOperation.right, depth + 1, pending, walked)
  case .functionSet:
    pending = try normalizeDeeplyWithin(value.asFunctionSet.domain, depth + 1, pending, walked)
    return try normalizeDeeplyWithin(value.asFunctionSet.range, depth + 1, pending, walked)
  case .recordSet, .productSet:
    let sets = value.kind == .recordSet ? value.asRecordSet.sets : value.asProductSet.factors
    for index in 0..<sets.length {
      pending = try normalizeDeeplyWithin(sets[index], depth + 1, pending, walked)
    }
    return pending
  default:
    return pending
  }
}

func rollbackNormalized(_ walked: WalkedValues) {
  for index in 0..<walked.values.count {
    walked.values[index].flags &= ~VALUE_ENUMERATED_WITHIN
  }
}

func normalizeDeeply(_ value: Value) throws {
  guard case .object(let object) = value else { return }
  if object.kind == .modelValue { return }
  if (object.kind == .function || object.kind == .set)
    && (object.flags & VALUE_ENUMERATED_WITHIN) != 0
  {
    return
  }
  let walked = WalkedValues()
  do {
    let deeper = try normalizeDeeplyWithin(value, 0, nil, walked)
    while let inner = deeper?.pop() {
      _ = try normalizeDeeplyWithin(inner, 0, deeper, walked)
    }
  } catch {
    rollbackNormalized(walked)
    throw error
  }
}

func normalizeShallowly(_ value: Value) throws {
  guard case .object(let object) = value else { return }
  if isCachedSet(object) { return }
  if object.kind == .set {
    try markSorted(object.asSet)
    return
  }
  if object.kind == .mixedSet {
    _ = try toFiniteSet(value)
    return
  }
  let sets = setTrace.sets
  sets?.push(value)
  switch object.kind {
  case .filteredSet:
    try normalizeShallowly(object.asFilteredSet.base)
  case .subset:
    try normalizeShallowly(object.asSubset.base)
  case .kSubset:
    try normalizeShallowly(object.asKSubset.base)
  case .setOperation:
    if object.asSetOperation.`operator` != .cup {
      try normalizeShallowly(object.asSetOperation.left)
      try normalizeShallowly(object.asSetOperation.right)
    }
  case .functionSet:
    try normalizeShallowly(object.asFunctionSet.domain)
    try normalizeShallowly(object.asFunctionSet.range)
  case .recordSet:
    for item in object.asRecordSet.sets { try normalizeShallowly(item) }
  case .productSet:
    for item in object.asProductSet.factors { try normalizeShallowly(item) }
  default:
    break
  }
  sets?.pop()
}

func isUnenumeratedSet(_ value: Value) -> Bool {
  guard case .object(let object) = value else { return false }
  return isLazySet(object) && object.asLazySet.enumerated == nil
}

// TLC's SetEnumValue#equals enumerates the right side before it sorts a set literal on the left.
func isFailingLikeTlc(_ left: Value, _ right: Value) -> Bool {
  guard case .object(let leftObject) = left else { return false }
  return
    (leftObject.kind == .function && isTupleAgainstConvertedLambda(leftObject.asFunction, right))
    || (isSetValue(left) && !isModelValue(right)
      && (isComparedByClass(leftObject, right)
        || (isSetValue(right)
          && (isUnenumeratedSet(left)
            ? leftObject.kind != .mixedSet : isUnenumeratedSet(right)))))
}

func isEqualLikeTlc(_ left: Value, _ right: Value) throws -> Bool {
  if !left.isObject && left.hasSameType(as: right) {
    return left === right
  }
  return try computeLikeTlcOnFailure(
    valuesEqual, equalsLikeTlc, left, right, isFailingLikeTlc)
}

func isChargedEqual(_ charges: ChargeTable, _ left: Value, _ right: Value) throws -> Bool {
  if charges.hasHashedSet && (hasLazyPart(left) || hasLazyPart(right)) {
    return try equalsLikeTlc(left, right)
  }
  return try isEqualLikeTlc(left, right)
}

func isReceiverEqual(_ left: Value, _ right: Value) throws -> Bool {
  let sets = setTrace.sets
  guard let sets else { return try isEqualLikeTlc(left, right) }
  sets.push(left)
  let isEqual = try isEqualLikeTlc(left, right)
  sets.pop()
  return isEqual
}

func compareReceiver(_ left: Value, _ right: Value) throws -> Int {
  let sets = setTrace.sets
  guard let sets else { return try compareLikeTlc(left, right) }
  sets.push(left)
  let comparison = try compareLikeTlc(left, right)
  sets.pop()
  return comparison
}
