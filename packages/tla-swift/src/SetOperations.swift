/// tla-ts src/set-operations.ts

private func isNormalizedReducible(_ set: ObjectValue) -> Bool {
  set.kind == .interval || isNormalizedSet(set)
}

private func combineReducible(
  _ `operator`: SetOperator, _ set: ObjectValue, _ other: Value,
  _ isMember: @escaping MemberTest, _ onDraw: (() -> Void)?,
  _ isPureMember: Bool
) throws -> Value {
  if set.kind == .interval { _ = try getCardinality(.object(set)) }
  if `operator` == .cap && isPureMember && set.kind == .interval,
    case .object(let otherSet) = other
  {
    let interval = set.asInterval
    if otherSet.kind == .interval {
      let otherInterval = otherSet.asInterval
      let low = max(interval.low, otherInterval.low)
      let high = min(interval.high, otherInterval.high)
      let kept = ValueArray()
      if low <= high {
        var number = low
        while true {
          try addBoundedElement(kept, .number(number))
          if number == high { break }
          number += 1
        }
      }
      return .object(createNormalizedSet(kept))
    }
    if otherSet.kind == .set && !isMixedSet(other) && !hasTypedModelValues()
      && !isBeyondSetBound(other)
    {
      let written = getWrittenElements(otherSet)
      var allNumbers = true
      for index in 0..<written.length {
        guard case .number = written[index] else {
          allNumbers = false
          break
        }
      }
      if allNumbers {
        let kept = ValueArray()
        for element in try toFiniteSet(other).elements.items {
          if case .number(let number) = element,
            number >= interval.low && number <= interval.high
          {
            try addBoundedElement(kept, element)
          }
        }
        return .object(createNormalizedSet(kept))
      }
    }
  }
  func visitElements(_ visit: (Value) throws -> Void) throws {
    if set.kind == .interval {
      try forEachElement(set.asInterval, visit)
    } else {
      try forEachElement(getWrittenElements(set), visit)
    }
  }
  if `operator` != .cup {
    let isKept = `operator` == .cap
    let kept = ValueArray()
    try visitElements { element in
      if (try isMember(element, other)) == isKept { try addBoundedElement(kept, element) }
    }
    if isNormalizedReducible(set) {
      return .object(createNormalizedSet(kept))
    }
    return .object(try createEnumeratedSet(kept))
  }
  if try isEmptySet(.object(set)) { return other }
  if !isReducibleSet(other) {
    return .object(
      markStreamedSet(try createSetOperation(`operator`, .object(set), other, nil)))
  }
  let union = ValueArray()
  try visitElements { element in try addBoundedElement(union, element) }
  try markSortedSet(other)
  guard case .object(let otherSet) = other else {
    throw TlaEvaluationError("Expected object set in combineReducible")
  }
  func visit(_ element: Value) throws {
    onDraw?()
    if try !isElementOf(element, .object(set)) {
      try addBoundedElement(union, element)
    }
  }
  if otherSet.kind == .interval {
    try forEachElement(otherSet.asInterval, visit)
  } else {
    try forEachElement(try toFiniteSet(other).elements, visit)
  }
  return .object(try createEnumeratedSet(union))
}

func combineSets(
  _ `operator`: SetOperator, _ left: Value, _ right: Value,
  _ isMember: @escaping MemberTest, _ onDraw: (() -> Void)?,
  _ isPureMember: Bool = false
) throws -> Value {
  let isFilteredByInterval: Bool = {
    guard `operator` != .cup, case .object(let rightSet) = right,
      rightSet.kind == .interval, case .object(let leftSet) = left
    else { return false }
    return leftSet.kind != .interval
  }()
  // TLC's SetEnumValue#diff and #cap ask only the right operand about each element of an unsorted set, in written order.
  let isFilteredInWrittenOrder: Bool = {
    guard `operator` != .cup, case .object(let leftSet) = left,
      leftSet.kind == .set, leftSet.asSet.writtenElements != nil,
      !isNormalizedSet(leftSet)
    else { return false }
    return true
  }()
  if isReducibleSet(left) && isReducibleSet(right) && !isMixedSet(left) && !isMixedSet(right)
    && !isFilteredByInterval && !isFilteredInWrittenOrder && !hasTypedModelValues()
    && !isBeyondSetBound(left) && !isBeyondSetBound(right)
  {
    if `operator` == .cup, try isEmptySet(left) { return right }
    let merge: (SetValue, SetValue) throws -> SetValue =
      `operator` == .cup
      ? getSortedUnion : `operator` == .cap ? getSortedIntersection : getSortedDifference
    return try computeLikeTlcOnFailure(
      { (finiteLeft: Value, finiteRight: Value) -> Value in
        let leftSet = try toFiniteSet(finiteLeft)
        let rightSet = try toFiniteSet(finiteRight)
        let merged = try merge(leftSet, rightSet)
        if `operator` == .cup {
          let written = getWrittenElements(leftSet)
          // TLC's SetEnumValue#cup and IntervalValue#cup enumerate the right operand, which sorts it in place.
          try markSortedSet(finiteRight)
          let added = try getSortedDifference(rightSet, leftSet).elements
          let isSorted =
            try written === leftSet.elements
            && (added.length == 0 || compareValues(written[written.length - 1], added[0]) < 0)
          if written.length + added.length > getMaximumSetSize() {
            throw TlaSetBoundError(getSetBoundMessage())
          }
          if isSorted && !isNormalizedSet(leftSet) { return .object(merged) }
          let union = merged === leftSet ? createSortedSet(merged.elements) : merged
          if !isSorted { union.writtenElements = ValueArray(written.items + added.items) }
          return .object(union)
        }
        if merged === leftSet && isNormalizedSet(leftSet) { return .object(merged) }
        let kept = merged === leftSet ? createSortedSet(merged.elements) : merged
        guard case .object(let leftObject) = finiteLeft else {
          throw TlaEvaluationError("Expected object set in combineSets")
        }
        setNormalized(kept, isNormalizedReducible(leftObject))
        return .object(kept)
      },
      { (reducibleLeft: Value, reducibleRight: Value) -> Value in
        try combineReducible(
          `operator`, reducibleLeft.object!, reducibleRight, isMember, onDraw, isPureMember)
      },
      left,
      right)
  }
  if isReducibleSet(left) {
    return try combineReducible(`operator`, left.object!, right, isMember, onDraw, isPureMember)
  }
  if `operator` != .minus && isReducibleSet(right) {
    return try combineReducible(`operator`, right.object!, left, isMember, onDraw, isPureMember)
  }
  return .object(markStreamedSet(try createSetOperation(`operator`, left, right, nil)))
}
