/// tla-ts src/values.ts, lines 768 to 1131.

/// `typeof value !== "object"`, a model value, or a set or function that was already compared with itself.
@inline(__always) private func isSelfCompared(_ value: Value) -> Bool {
  guard case .object(let value) = value else { return true }
  return value.kind == .modelValue
    || ((value.kind == .function || value.kind == .set) && (value.flags & valueSelfCompared) != 0)
}

// Deviation from TLC 1.7.4: compare domains before ranges to avoid false type errors on unequal domains (tlaplus/tlaplus#652).
func compareFunctions(_ left: FunctionValue, _ right: FunctionValue, _ isEquality: Bool) throws
  -> Int
{
  if left.functionClass == .record { left.flags |= valueNormalized }
  if right.functionClass == .record { right.flags |= valueNormalized }
  let sharedFlags = left.flags & right.flags
  if (sharedFlags & valueTextUnits) != 0 {
    let leftText = unsafeDowncast(left, to: TextUnits.self).text
    let rightText = unsafeDowncast(right, to: TextUnits.self).text
    let length = leftText.length
    if length != rightText.length { return length - rightText.length }
    if leftText === rightText { return 0 }
    if isEquality { return 1 }
    return leftText.units.lexicographicallyPrecedes(rightText.units) ? -1 : 1
  }
  if ((left.flags | right.flags) & valueTextUnits) != 0, left.functionClass == .tuple,
    right.functionClass == .tuple, left.writtenKeys == nil, right.writtenKeys == nil
  {
    let leftIsText = (left.flags & valueTextUnits) != 0
    let leftLen =
      leftIsText ? unsafeDowncast(left, to: TextUnits.self).length : left.domain.length
    let rightLen =
      !leftIsText ? unsafeDowncast(right, to: TextUnits.self).length : right.domain.length
    if leftLen != rightLen, leftLen <= maximumArrayLength, rightLen <= maximumArrayLength {
      return leftLen - rightLen
    }
  }
  let leftWrittenKeys = left.writtenKeys
  let rightWrittenKeys = right.writtenKeys
  let leftShape = left.shape
  if !(leftShape > 0 && leftShape == right.shape && leftWrittenKeys == nil
    && rightWrittenKeys == nil)
  {
    if leftWrittenKeys != nil || rightWrittenKeys != nil {
      if literalSort == .building {
        throw TlaEvaluationError("The set literal holds a function in written order")
      }
      try normalizeUnsortedFunction(left)
      try normalizeUnsortedFunction(right)
      if leftWrittenKeys != nil { left.writtenKeys = nil }
      if rightWrittenKeys != nil { right.writtenKeys = nil }
    }
    if left.costModel != nil || right.costModel != nil, left.functionClass != right.functionClass {
      return try compareWrittenLikeTlc(left, right, leftWrittenKeys, rightWrittenKeys, isEquality)
    }
    let leftDomain = left.domain
    let rightDomain = right.domain
    if leftDomain.length != rightDomain.length {
      return isRecordMismatch(leftDomain, rightDomain)
        ? try compareWrittenLikeTlc(left, right, leftWrittenKeys, rightWrittenKeys, isEquality)
        : leftDomain.length - rightDomain.length
    }
    let isBothTuples = left.functionClass == .tuple && right.functionClass == .tuple
    var isSameRecordShape = isBothTuples
    if !isBothTuples {
      let resolvedLeftShape =
        leftShape > 0 ? leftShape : left.functionClass == .record ? getShape(left) : 0
      isSameRecordShape =
        resolvedLeftShape > 0
        && resolvedLeftShape
          == (right.shape > 0 ? right.shape : right.functionClass == .record ? getShape(right) : 0)
    }
    if !isSameRecordShape && leftDomain !== rightDomain {
      for index in 0..<leftDomain.length {
        let leftKey = leftDomain[index]
        let rightKey = rightDomain[index]
        if !leftKey.hasSameType(as: rightKey) {
          return try compareWrittenLikeTlc(
            left, right, leftWrittenKeys, rightWrittenKeys, isEquality)
        }
        if leftKey === rightKey && !leftKey.isObject { continue }
        let keyComparison =
          isEquality
          ? !leftKey.isObject ? 1 : try valuesEqual(leftKey, rightKey) ? 0 : 1
          : try compareValues(leftKey, rightKey)
        if keyComparison == 0 { continue }
        // TLC compares a model value key with a tuple's or record's keys as an integer or a string, which fails.
        return isModelValue(leftKey) == isModelValue(rightKey)
          ? keyComparison
          : try compareWrittenLikeTlc(left, right, leftWrittenKeys, rightWrittenKeys, isEquality)
      }
    } else if !isSameRecordShape && hasCompoundKeys(leftDomain) {
      for index in 0..<leftDomain.length {
        guard case .object(let key) = leftDomain[index] else { continue }
        if (key.kind == .function || key.kind == .set) && (key.flags & valueSelfCompared) != 0 {
          continue
        }
        _ = try compareWithItself(.object(key), isEquality)
      }
    }
  }
  let leftRange = left.range
  let rightRange = right.range
  for index in 0..<leftRange.length {
    let leftValue = leftRange[index]
    let rightValue = rightRange[index]
    if leftValue === rightValue {
      if isSelfCompared(leftValue) { continue }
      _ = try compareWithItself(leftValue, isEquality)
      continue
    }
    switch (leftValue, rightValue) {
    case (.object(let leftObject), .object(let rightObject)):
      if leftObject.kind == .function && rightObject.kind == .function {
        let cmp = try compareFunctions(leftObject.asFunction, rightObject.asFunction, isEquality)
        if cmp != 0 { return cmp }
        continue
      }
    case (.number(let leftNumber), .number(let rightNumber)):
      let (difference, isOverflow) = leftNumber.subtractingReportingOverflow(rightNumber)
      return isEquality ? 1 : isOverflow ? (leftNumber < rightNumber ? -1 : 1) : difference
    case (.string(let leftText), .string(let rightText)):
      return isEquality ? 1 : compareStrings(leftText, rightText)
    case (.boolean(let leftBoolean), .boolean):
      return isEquality ? 1 : !leftBoolean ? -1 : 1
    default: break
    }
    let valueComparison =
      isEquality
      ? try valuesEqual(leftValue, rightValue) ? 0 : 1 : try compareValues(leftValue, rightValue)
    if valueComparison != 0 { return valueComparison }
  }
  return 0
}

func compareSets(_ left: SetValue, _ right: SetValue) throws -> Int {
  if literalSort != .building {
    try markSorted(left)
    try markSorted(right)
  }
  let leftElements = left.elements
  let rightElements = right.elements
  if leftElements.length != rightElements.length {
    return leftElements.length - rightElements.length
  }
  for index in 0..<leftElements.length {
    let comparison = try compareValues(leftElements[index], rightElements[index])
    if comparison != 0 { return comparison }
  }
  return 0
}

func areSetsEqual(_ left: SetValue, _ right: SetValue) throws -> Bool {
  if literalSort != .building {
    try markSorted(left)
    try markSorted(right)
  }
  let leftElements = left.elements
  let rightElements = right.elements
  if leftElements.length != rightElements.length { return false }
  for index in 0..<leftElements.length {
    let leftElement = leftElements[index]
    let rightElement = rightElements[index]
    let isEqual =
      leftElement.isObject
      ? try valuesEqual(leftElement, rightElement)
      : try compareValues(leftElement, rightElement) == 0
    if !isEqual { return false }
  }
  return true
}

func getModelValueType(_ value: Value) -> UInt16? {
  guard case .object(let value) = value, value.kind == .modelValue else { return nil }
  return value.asModelValue.type
}

func describeModelValueTypes(_ left: Value, _ right: Value, _ isEquality: Bool) throws -> String {
  let action = getComparisonVerb(isEquality)
  if isModelValue(left) && isModelValue(right) {
    return
      "Attempted to \(action) the differently-typed model values \(prettyPrint(try formatValue(left))) and \(prettyPrint(try formatValue(right)))"
  }
  if getModelValueType(left) != nil {
    return
      "Attempted to \(action)\(isEquality ? "" : " the") typed model value \(prettyPrint(try formatValue(left))) and non-model value\n\(prettyPrint(try formatValue(right)))"
  }
  return
    "Attempted to \(action) the typed model value \(prettyPrint(try formatValue(right))) and the non-model value\n\(prettyPrint(try formatValue(left)))"
}

func checkModelValueTypes(_ left: Value, _ right: Value, _ isEquality: Bool) throws {
  let leftType = getModelValueType(left)
  let rightType = getModelValueType(right)
  if leftType == nil && rightType == nil { return }
  if isModelValue(left) && isModelValue(right)
    && (leftType == nil || rightType == nil || leftType == rightType)
  {
    return
  }
  throw try createAttemptError { try describeModelValueTypes(left, right, isEquality) }
}
