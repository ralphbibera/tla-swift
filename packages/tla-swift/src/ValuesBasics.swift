/// tla-ts src/values.ts, lines 269 to 278 and 537 to 766.

func isCartesianProduct(_ value: ObjectValue) -> Bool {
  value.kind == .functionSet || value.kind == .recordSet || value.kind == .productSet
}

@inline(__always) func isLazySet(_ value: ObjectValue) -> Bool {
  value.kind != .modelValue && value.kind != .set && value.kind != .function
    && value.kind != .interval && value.kind != .infiniteSet && value.kind != .lazyFunction
}

/// `set` is a SetValue or a MixedSetValue.
func isNormalizedSet(_ set: ObjectValue) -> Bool {
  set.kind == .mixedSet
    ? set.asMixedSet.enumerated != nil : (set.flags & valueNormalized) != 0
}

func setNormalized(_ set: SetValue, _ isNormalized: Bool) {
  set.flags = isNormalized ? set.flags | valueNormalized : set.flags & ~valueNormalized
}

// TLC's SetEnumValue sorts itself as elements(), size(), compareTo or equals reads it, and member then searches it by halves.
func markSortedSet(_ value: Value) throws {
  if case .object(let value) = value, value.kind == .set { try markSorted(value.asSet) }
}

func getSortedFiniteElements(_ set: Value) throws -> ValueArray {
  try markSortedSet(set)
  return try toFiniteSet(set).elements
}

func getSetBound() -> Int { setBound }

func getMaximumSetSize() -> Int { max(setBound, valueVecCapacity) }

func getSetBoundMessage() -> String {
  "Attempted to construct a set with too many elements (>\(setBound))."
}

func addBoundedElement(_ elements: ValueArray, _ element: Value) throws {
  if elements.length == getMaximumSetSize() { throw TlaSetBoundError(getSetBoundMessage()) }
  elements.push(element)
}

func addBoundedElement<Element>(_ elements: inout [Element], _ element: Element) throws {
  if elements.count == getMaximumSetSize() { throw TlaSetBoundError(getSetBoundMessage()) }
  elements.append(element)
}

func isBeyondSetBound(_ value: Value) -> Bool {
  guard case .object(let value) = value, value.kind == .interval else { return false }
  return value.asInterval.high - value.asInterval.low >= getMaximumSetSize()
}

func forEachElement(_ elements: ValueArray, _ visit: (Value) throws -> Void) rethrows {
  var index = 0
  while index < elements.length {
    try visit(elements[index])
    index += 1
  }
}

func forEachElement(_ elements: IntervalValue, _ visit: (Value) throws -> Void) rethrows {
  var element = elements.low
  while element <= elements.high {
    try visit(.number(element))
    element += 1
  }
}

func createAllocationError(_ size: Int) -> TlaOutOfMemoryError {
  TlaOutOfMemoryError(
    size > maximumJavaArrayLength ? "Requested array size exceeds VM limit" : "Java heap space")
}

func isSetValue(_ value: Value) -> Bool {
  guard case .object(let value) = value else { return false }
  return value.kind != .modelValue && value.kind != .function && value.kind != .lazyFunction
    && value.kind != .operator
}

func isReducibleSet(_ value: Value) -> Bool {
  value.kind == .set || value.kind == .mixedSet || value.kind == .interval
}

func isFunctionValue(_ value: Value) -> Bool {
  value.kind == .function || value.kind == .lazyFunction
}

func isModelValue(_ value: Value) -> Bool { value.kind == .modelValue }

func isEnumeratedSet(_ value: Value) -> Bool { value.kind == .set || value.kind == .mixedSet }

func describeKind(_ value: Value) -> String {
  switch value {
  case .boolean: return "boolean"
  case .number: return "integer"
  case .string: return "string"
  case .object(let object):
    if object.kind == .modelValue { return "model value" }
    if object.kind == .operator { return "operator" }
    return isSetValue(value) ? "set" : "function"
  }
}

func isTlcInteger(_ value: Int) -> Bool {
  value <= maximumInteger && value >= minimumInteger || allowsWideIntegers
}

func normalizeUnsortedFunction(_ functionValue: FunctionValue) throws {
  if (functionValue.flags & valueUnsorted) == 0 { return }
  let domain = functionValue.domain.slice()
  let range = functionValue.range.slice()
  try sortPairsLikeFcnRcdValue(domain, range)
  for index in 0..<domain.length {
    functionValue.domain[index] = domain[index]
    functionValue.range[index] = range[index]
  }
  functionValue.flags &= ~valueUnsorted
}

func forgetWrittenOrder(_ functionValue: FunctionValue) throws {
  try normalizeUnsortedFunction(functionValue)
  functionValue.writtenKeys = nil
}

func setWrittenOrder(_ functionValue: FunctionValue, _ keys: ValueArray) -> FunctionValue {
  functionValue.writtenKeys = keys
  return functionValue
}

func getWrittenKeys(_ functionValue: FunctionValue) -> ValueArray {
  (functionValue.hash != 0 || functionValue.fingerprint != 0 ? nil : functionValue.writtenKeys)
    ?? functionValue.domain
}

func getPrintedCopy(_ value: Value) -> Value {
  guard case .object(let object) = value else { return value }
  if object.kind == .set {
    let set = object.asSet
    let elements = set.elements.map(getPrintedCopy)
    if (0..<elements.length).allSatisfy({ elements[$0] === set.elements[$0] }) { return value }
    let copy = SetValue(elements)
    copy.writtenElements = set.writtenElements
    copy.hash = set.hash
    copy.fingerprint = set.fingerprint
    copy.flags = set.flags
    copy.fpCache = set.fpCache
    copy.costNode = set.costNode
    return .object(copy)
  }
  if object.kind != .function { return value }
  let functionValue = object.asFunction
  let range = functionValue.range.map(getPrintedCopy)
  let keys = getWrittenKeys(functionValue)
  if keys === functionValue.domain
    && (0..<range.length).allSatisfy({ range[$0] === functionValue.range[$0] })
  {
    return value
  }
  let copy = FunctionValue(functionValue.domain, range)
  copy.functionClass = functionValue.functionClass
  copy.shape = functionValue.shape
  copy.flags = functionValue.flags
  copy.costModel = functionValue.costModel
  copy.writtenKeys = keys === functionValue.domain ? nil : keys
  return .object(copy)
}

/// A JavaScript Map or Set key: equal scalars are one key, and an object is only itself.
struct ValueIdentity: Hashable {
  let value: Value

  init(_ value: Value) { self.value = value }

  static func == (left: ValueIdentity, right: ValueIdentity) -> Bool { left.value === right.value }

  func hash(into hasher: inout Hasher) {
    switch value {
    case .boolean(let value): hasher.combine(value)
    case .number(let value): hasher.combine(value)
    case .string(let value): hasher.combine(ObjectIdentifier(value))
    case .object(let value): hasher.combine(ObjectIdentifier(value))
    }
  }
}

func getKeyPositions(_ domain: ValueArray) -> [ValueIdentity: Int] {
  var positions: [ValueIdentity: Int] = [:]
  for index in 0..<domain.length {
    let key = ValueIdentity(domain[index])
    if positions[key] == nil { positions[key] = index }
  }
  return positions
}

typealias ValuePair = (Value, Value)

func getWrittenPairs(_ functionValue: FunctionValue) -> [ValuePair] {
  let keys = getWrittenKeys(functionValue)
  let domain = functionValue.domain
  let range = functionValue.range
  if keys === domain { return (0..<domain.length).map { (domain[$0], range[$0]) } }
  let positions = getKeyPositions(domain)
  return keys.items.map { ($0, range[positions[ValueIdentity($0)]!]) }
}

func getPrintedPairs(_ functionValue: FunctionValue) -> [ValuePair] {
  functionValue.domain.every { $0.isNumber }
    ? (0..<functionValue.domain.length).map { (functionValue.domain[$0], functionValue.range[$0]) }
    : getWrittenPairs(functionValue)
}

func createWrittenRecord(
  _ names: ValueArray, _ writtenIndexes: [Int], _ writtenRange: ValueArray,
  _ writtenNames: ValueArray, _ shape: Int = 0
) -> FunctionValue {
  let range = ValueArray(writtenIndexes.lazy.map { writtenRange[$0] })
  return setWrittenOrder(createSortedRecord(names, range, shape), writtenNames)
}

// TLC's SetOfRcdsValue#member, SetOfFcnsValue#member and FcnRcdValue#toRcd normalize the record or function they check in place, and compareTo and equals normalize both sides once they convert the other.
func forgetOwnWrittenOrder(_ value: Value) throws {
  guard case .object(let object) = value, object.kind == .function else { return }
  let value = object.asFunction
  try forgetWrittenOrder(value)
  if value.functionClass == .record { value.flags |= valueNormalized }
}

func isRecordDomain(_ domain: ValueArray) -> Bool {
  for index in 0..<domain.length {
    if !domain[index].isString { return false }
  }
  return true
}

@inline(__always) func isScalarValue(_ value: Value) -> Bool {
  guard case .object(let value) = value else { return true }
  return value.kind == .modelValue
}

func hasCompoundKeys(_ domain: ValueArray) -> Bool {
  if domain.length == 0 { return false }
  guard case .object(let last) = domain[domain.length - 1] else { return false }
  return last.kind != .modelValue
}

func isRecordMismatch(_ left: ValueArray, _ right: ValueArray) -> Bool {
  left.length > 0 && right.length > 0 && isRecordDomain(left) != isRecordDomain(right)
}

// TLC's RecordValue#equals and #compareTo fail on a value that doesn't convert to a record before they normalize the record.
func compareWrittenLikeTlc(
  _ left: FunctionValue, _ right: FunctionValue, _ leftWrittenKeys: ValueArray?,
  _ rightWrittenKeys: ValueArray?, _ isEquality: Bool
) throws -> Int {
  left.writtenKeys = leftWrittenKeys
  right.writtenKeys = rightWrittenKeys
  try stopFirstAttempt()
  return try compareOrEqualLikeTlc(.object(left), .object(right), isEquality)
}
