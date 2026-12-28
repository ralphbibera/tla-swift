/// tla-ts src/values.ts, lines 3040 to 3312.

func getIntervalLow(_ value: Value, _ domain: ValueArray) -> Int? {
  getFunctionClass(value) == .tuple ? 1 : getDomainInterval(domain)?.low
}

func toFunctionRecord(_ value: ObjectValue) throws -> FunctionValue {
  if value.kind == .function {
    let function = value.asFunction
    if let costModel = function.costModel, function.functionClass != nil {
      try stopFirstAttempt()
      costModel.charge(function.range.length)
    }
  }
  // TLC's RecordValue#toFcnRcd normalizes the record in place.
  if value.kind == .function && value.asFunction.functionClass == .record {
    value.asFunction.writtenKeys = nil
  }
  return try toFiniteFunction(.object(value))
}

func getConvertedCostModel(_ value: FunctionValue) -> ValueCostModel? {
  value.costModel != nil && value.functionClass == nil && getDomainInterval(value.domain) == nil
    ? value.costModel : nil
}

func chargeConversionFromFunction(_ value: ObjectValue) throws {
  if value.kind != .function { return }
  let function = value.asFunction
  guard let costModel = getConvertedCostModel(function) else { return }
  try stopFirstAttempt()
  costModel.charge(function.range.length)
}

func getTupleCostModel(_ value: Value?) -> ValueCostModel? {
  guard let value, case .object(let object) = value else { return nil }
  if object.kind == .lazyFunction {
    let function = object.asLazyFunction
    guard isCountedLazyFunction(function), let costModel = function.costModel,
      costModel.node >= 0
    else { return nil }
    return costModel.charges.getCostModel(costModel.node)
  }
  return object.kind == .function ? getConvertedCostModel(object.asFunction) : nil
}

func toTlcFunction(_ value: Value) throws -> TlcFunction? {
  guard isFunctionValue(value), case .object(let object) = value else { return nil }
  let functionValue = try toFunctionRecord(object)
  return TlcFunction(
    domain: functionValue.domain,
    range: functionValue.range,
    low: getIntervalLow(value, functionValue.domain))
}

func toTlcRecord(_ value: Value) throws -> FunctionValue? {
  if !isFunctionValue(value) { return nil }
  try forgetOwnWrittenOrder(value)
  let functionValue = try toFiniteFunction(value)
  // Deviation from TLC: FcnLambdaValue#toRcd and FcnRcdValue#toRcd return null for a function on an interval, so RecordValue#equals fails on [i \in 1..0 |-> i] but not on the equal <<>>.
  if !isRecordDomain(functionValue.domain) { return nil }
  try chargeConversionFromFunction(functionValue)
  return functionValue
}

func compareModelValueWith(_ modelValue: ModelValue, _ other: Value, _ isEquality: Bool) throws
  -> Int
{
  try checkModelValueTypes(other, .object(modelValue), isEquality)
  return 1
}

private struct ScalarKind {
  let name: String
  let other: String
  let equality: String
}

private let SCALAR_KINDS: [String: ScalarKind] = [
  "number": ScalarKind(name: "integer", other: "non-integer", equality: "check equality of"),
  "string": ScalarKind(name: "string", other: "non-string", equality: "check equality of"),
  "boolean": ScalarKind(name: "boolean", other: "non-boolean", equality: "compare equality of"),
]

func describeScalarMismatch(_ left: Value, _ right: Value, _ isEquality: Bool) throws -> String {
  let kind = SCALAR_KINDS[left.isNumber ? "number" : (left.isString ? "string" : "boolean")]!
  return
    "Attempted to \(isEquality ? kind.equality : "compare") \(kind.name) \(prettyPrint(try formatValue(left))) with \(kind.other):\n\(prettyPrint(try formatValue(right)))"
}

func getComparisonVerb(_ isEquality: Bool) -> String {
  isEquality ? "check equality of" : "compare"
}

// Deviation from TLC: a string precedence bug in MethodValue#compareTo and #equals leaves only the other value in the message.
func describeOperatorComparison(_ isEquality: Bool, _ left: Value, _ right: Value) throws -> String
{
  "Attempted to \(getComparisonVerb(isEquality)) operator \(prettyPrint(try formatValue(left))) with value:\n\(prettyPrint(try formatValue(right)))"
}

func describeFunctionComparison(_ isEquality: Bool, _ left: Value, _ right: Value) throws -> String
{
  "Attempted to \(getComparisonVerb(isEquality)) the function \(prettyPrint(try formatValue(left))) with the value:\n\(prettyPrint(try formatValue(right)))"
}

func describeNonIntegerKey(_ isEquality: Bool, _ hasLow: Bool, _ key: Value) throws -> String {
  "Attempted to compare \(isEquality ? "an " : "")integer with non-integer\(isEquality || hasLow ? ":" : "")\n\(prettyPrint(try formatValue(key)))."
}

func describeRecordComparison(_ isEquality: Bool, _ left: Value, _ right: Value) throws -> String {
  "Attempted to \(getComparisonVerb(isEquality)) record:\n\(prettyPrint(try formatValue(left)))\nwith non-record\n\(prettyPrint(try formatValue(right)))"
}

func describeSetComparison(_ isEquality: Bool, _ left: Value, _ right: Value) throws -> String {
  "Attempted to \(getComparisonVerb(isEquality)) the set \(prettyPrint(try formatValue(left))) with the value:\n\(prettyPrint(try formatValue(right)))"
}

func compareTlcFunctions(
  _ functionValue: TlcFunction, _ left: Value, _ right: Value,
  _ isEquality: Bool
) throws -> Int {
  guard let other = try toTlcFunction(right) else {
    if isModelValue(right) {
      return try compareModelValueWith(right.object!.asModelValue, left, isEquality)
    }
    throw try createAttemptError { try describeFunctionComparison(isEquality, left, right) }
  }
  try forgetOwnWrittenOrder(left)
  try forgetOwnWrittenOrder(right)
  if functionValue.range.length != other.range.length {
    return functionValue.range.length - other.range.length
  }
  let compareRanges: () throws -> Int = {
    try compareElementsLikeTlc(functionValue.range, other.range, isEquality)
  }
  if functionValue.low != nil && functionValue.range.length == 0 { return 0 }
  if functionValue.low != nil && other.low != nil {
    return functionValue.low == other.low ? try compareRanges() : functionValue.low! - other.low!
  }
  let intervalLow = functionValue.low ?? other.low
  if intervalLow == nil {
    let comparison = try compareElementsLikeTlc(functionValue.domain, other.domain, isEquality)
    return comparison != 0 ? comparison : try compareRanges()
  }
  let keys = functionValue.low == nil ? functionValue.domain : other.domain
  for index in 0..<keys.length {
    let key = keys[index]
    guard case .number(let number) = key else {
      throw try createAttemptError {
        try describeNonIntegerKey(isEquality, functionValue.low != nil, key)
      }
    }
    let difference =
      functionValue.low == nil ? number - (intervalLow! + index) : intervalLow! + index - number
    if difference != 0 { return difference }
  }
  return try compareRanges()
}

func compareElementsLikeTlc(_ left: ValueArray, _ right: ValueArray, _ isEquality: Bool) throws
  -> Int
{
  let sets = setTrace.sets
  for index in 0..<left.length {
    sets?.push(left[index])
    let comparison = try compareOrEqualLikeTlc(left[index], right[index], isEquality)
    sets?.pop()
    if comparison != 0 { return comparison }
  }
  return 0
}

func compareFunctionLikeTlc(_ left: ObjectValue, _ right: Value, _ isEquality: Bool) throws -> Int {
  let functionValue = try toFiniteFunction(.object(left))
  if getFunctionClass(.object(left)) == .tuple {
    let tuple = isFunctionValue(right) ? try getSequenceElements(right) : nil
    if tuple == nil {
      let record = try toFunctionRecord(left)
      return try compareTlcFunctions(
        TlcFunction(domain: record.domain, range: record.range, low: 1), .object(left), right,
        isEquality)
    }
    let lengthDifference = functionValue.range.length - tuple!.length
    return lengthDifference != 0
      ? lengthDifference : try compareElementsLikeTlc(functionValue.range, tuple!, isEquality)
  }
  if getFunctionClass(.object(left)) == .record {
    guard let record = try toTlcRecord(right) else {
      if isModelValue(right) {
        return try compareModelValueWith(right.object!.asModelValue, .object(left), isEquality)
      }
      throw try createAttemptError {
        try describeRecordComparison(isEquality, .object(left), right)
      }
    }
    try forgetOwnWrittenOrder(.object(left))
    let domainDifference = functionValue.domain.length - record.domain.length
    if domainDifference != 0 { return domainDifference }
    let domainComparison = try compareElementsLikeTlc(
      functionValue.domain, record.domain, isEquality)
    if domainComparison != 0 { return domainComparison }
    return try compareElementsLikeTlc(functionValue.range, record.range, isEquality)
  }
  return try compareTlcFunctions(
    TlcFunction(
      domain: functionValue.domain, range: functionValue.range,
      low: getIntervalLow(.object(left), functionValue.domain)),
    .object(functionValue),
    right,
    isEquality)
}

func isComparedByClass(_ left: ObjectValue, _ right: Value) -> Bool {
  isOverriddenSet(.object(left)) || isOverriddenSet(right)
    || (isPowerSet(.object(left)) && isPowerSet(right))
    || (right.isObject && left.kind == right.kind
      && (left.kind == .interval || left.kind == .functionSet || left.kind == .recordSet
        || left.kind == .productSet))
}

func toSetEnumLikeTlc(_ value: Value) throws -> SetValue {
  try toArgumentSet(value, getChargedSet(value))
}

func getSetElementsLikeTlc(_ left: ObjectValue, _ right: Value) throws -> (
  elements: ValueArray, otherElements: ValueArray
) {
  let other = isEnumeratedSet(right) ? right : .object(try toSetEnumLikeTlc(right))
  return (
    elements: try getSortedFiniteElements(.object(left)),
    otherElements: try getSortedFiniteElements(other)
  )
}

func compareSetLikeTlc(_ left: ObjectValue, _ right: Value, _ isEquality: Bool) throws -> Int {
  // TLC's UserValue#compareTo puts STRING, Nat, Int and Seq(S) after any model value, typed or not.
  if isOverriddenSet(.object(left)) && isModelValue(right) { return 1 }
  // TLC's SetOfFcnsValue, SetOfRcdsValue and SetOfTuplesValue compare their elements, though they test equality by component.
  if !isEquality
    && (left.kind == .functionSet || left.kind == .recordSet || left.kind == .productSet)
  {
    return try compareSetLikeTlc(try convertAndCacheReceiver(.object(left)), right, false)
  }
  if isComparedByClass(left, right) {
    if !isEquality { return try compareValues(.object(left), right) }
    return try valuesEqual(.object(left), right) ? 0 : 1
  }
  if !isEnumeratedSet(.object(left)) {
    return try compareSetLikeTlc(
      try convertAndCacheReceiver(.object(left)), right, isEquality)
  }
  if !isSetValue(right) {
    if isModelValue(right) {
      return try compareModelValueWith(right.object!.asModelValue, .object(left), isEquality)
    }
    throw try createAttemptError { try describeSetComparison(isEquality, .object(left), right) }
  }
  let sets = try getSetElementsLikeTlc(left, right)
  let difference = sets.elements.length - sets.otherElements.length
  if difference != 0 { return difference }
  return try compareElementsLikeTlc(sets.elements, sets.otherElements, isEquality)
}

func compareOrEqualLikeTlc(_ left: Value, _ right: Value, _ isEquality: Bool) throws -> Int {
  if !left.isObject {
    if right.hasSameType(as: left) {
      if !isEquality { return try compareValues(left, right) }
      return left === right ? 0 : 1
    }
    if isModelValue(right) {
      return try compareModelValueWith(right.object!.asModelValue, left, isEquality)
    }
    throw try createAttemptError { try describeScalarMismatch(left, right, isEquality) }
  }
  let object = left.object!
  if object.kind == .modelValue {
    let modelValue = object.asModelValue
    if modelValue.type != nil { try checkModelValueTypes(left, right, isEquality) }
    if !isModelValue(right) { return -1 }
    if !isEquality { return modelValue.rank - right.object!.asModelValue.rank }
    return modelValue.name === right.object!.asModelValue.name ? 0 : 1
  }
  if object.kind == .operator {
    throw try createAttemptError { try describeOperatorComparison(isEquality, left, right) }
  }
  if isFunctionValue(left) { return try compareFunctionLikeTlc(object, right, isEquality) }
  return try compareSetLikeTlc(object, right, isEquality)
}

func compareLikeTlc(_ left: Value, _ right: Value) throws -> Int {
  try compareOrEqualLikeTlc(left, right, false)
}

func equalsLikeTlc(_ left: Value, _ right: Value) throws -> Bool {
  try compareOrEqualLikeTlc(left, right, true) == 0
}
