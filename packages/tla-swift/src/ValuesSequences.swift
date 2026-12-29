/// tla-ts src/values.ts, lines 7870 to 8027.

func findSortedIndex(
  _ sortedValues: ValueArray, _ target: Value,
  _ compare: (Value, Value) throws -> Int = compareValues
) throws -> Int {
  var low = 0
  var high = sortedValues.length - 1
  while low <= high {
    let middle = (low + high) >> 1
    let comparison = try compare(sortedValues[middle], target)
    if comparison == 0 { return middle }
    if comparison < 0 { low = middle + 1 } else { high = middle - 1 }
  }
  return -1
}

// TLC's UnionValue#union compares an element only with the ones added before it, never with itself.
func compareDistinct(_ left: Value, _ right: Value) throws -> Int {
  if left === right { return 0 }
  return try compareValues(left, right)
}

func createUnsortedCopy(_ set: SetValue, _ added: ValueArray) throws -> SetValue {
  let elements = set.elements
  if elements.length > getMaximumSetSize() { throw TlaSetBoundError(getSetBoundMessage()) }
  var isAdded = [Bool](repeating: false, count: elements.length)
  let written = ValueArray()
  for element in added {
    let index = try findSortedIndex(elements, element, compareDistinct)
    if index >= 0 {
      if isAdded[index] { continue }
      isAdded[index] = true
    }
    written.push(element)
  }
  let copy = createSortedSet(elements)
  for index in 0..<written.length {
    if index >= elements.length || written[index] !== elements[index] {
      copy.writtenElements = written
      break
    }
  }
  return copy
}

func isSequenceDomain(_ keys: ValueArray) -> Bool {
  if let interval = keys.interval, interval.low == 1 { return true }
  for index in 0..<keys.length {
    if keys[index] !== .number(index + 1) { return false }
  }
  return true
}

func getDomainTest(_ value: LazyFunctionValue) throws -> (Value, Value) throws -> Bool {
  let charges =
    isCountedLazyFunction(value)
    ? value.costModel!.charges
    : getChargedSet(value.domain)?.cost?.charges
  return charges?.isMember ?? isElementOf
}

// TLC's FcnLambdaValue#toTuple applies the function at 1, 2, ... until a key breaks the run, and caches nothing.
func getAppliedSequenceElements(_ value: LazyFunctionValue) throws -> ValueArray? {
  let isMember = try getDomainTest(value)
  if isCountedLazyFunction(value) || getChargedSet(value.domain)?.cost?.charges != nil {
    try stopFirstAttempt()
  }
  let keys = try toArgumentSet(value.domain, getChargedSet(value.domain)).elements
  let elements = ValueArray()
  for index in 0..<keys.length {
    if keys[index] !== .number(index + 1) { return nil }
    elements.push(try applyFunctionWith(.object(value), keys[index], nil, isMember, nil))
  }
  if let model = value.costModel, model.node >= 0 {
    model.charges.secondary[model.node] += keys.length
  }
  return elements
}

func checkTupleDomain(_ value: LazyFunctionValue) throws {
  if !isSetValue(value.domain) || isOverriddenSet(value.domain) {
    throw TlaEvaluationError(
      "To convert a function of form [x \\in S |-> f(x)] to a tuple, the set S must be enumerable."
    )
  }
}

func getSequenceDomainLength(_ value: LazyFunctionValue) throws -> Int? {
  let domain = value.domain
  if domain.kind == .interval {
    let interval = domain.object!.asInterval
    if interval.high < interval.low { return 0 }
    return interval.low == 1 ? interval.high : nil
  }
  let keys = try convertArgumentSet(domain).elements
  return isSequenceDomain(keys) ? keys.length : nil
}

func getSequenceLength(_ value: Value) throws -> Int? {
  guard isFunctionValue(value), case .object(let object) = value else { return nil }
  if let units = object as? TextUnits { return units.length }
  if object.kind == .lazyFunction {
    let lazy = object.asLazyFunction
    if lazy.boundTupleLengths != nil { return nil }
    try checkTupleDomain(lazy)
    if lazy.enumerated == nil { return try getSequenceDomainLength(lazy) }
  }
  let finite = try toFiniteFunction(value)
  return isSortedSequenceDomain(finite.domain) ? finite.range.length : nil
}

func getSequenceElements(_ value: Value) throws -> ValueArray? {
  guard case .object(let object) = value else { return nil }
  if object.kind == .function {
    let function = object.asFunction
    if function.functionClass == .tuple && function.costModel == nil { return function.range }
    if !isSortedSequenceDomain(function.domain) { return nil }
    try chargeConversionFromFunction(function)
    return function.range
  }
  if object.kind != .lazyFunction { return nil }
  let lazy = object.asLazyFunction
  if lazy.boundTupleLengths != nil { return nil }
  try checkTupleDomain(lazy)
  // Applying once and keeping the values is the same as TLC's toTuple when nothing observes an application.
  if try lazy.enumerated == nil
    && (lazy.isApplicationObserved || getSequenceDomainLength(lazy) == nil)
  {
    return try getAppliedSequenceElements(lazy)
  }
  let functionValue = try toFiniteFunction(value)
  if !isSortedSequenceDomain(functionValue.domain) { return nil }
  if let model = lazy.costModel, model.node >= 0 {
    model.charges.secondary[model.node] += functionValue.range.length
  }
  return functionValue.range
}

func isSortedSequenceDomain(_ domain: ValueArray) -> Bool {
  domain.length == 0
    || (domain[0] === .number(1) && domain[domain.length - 1] === .number(domain.length))
}

func describeNonSetMembership(_ element: Value, _ value: Value) throws -> String {
  let functionClass = isFunctionValue(value) ? getFunctionClass(value) : nil
  if functionClass == .tuple { return "Attempted to check set membership in a tuple value." }
  // Deviation from TLC: a string precedence bug in MethodValue#member drops the message's first line.
  if value.kind == .operator {
    return
      "Attempted to check if the value:\n\(prettyPrint(try formatValue(element)))\nis an element of operator \(prettyPrint(try formatValue(value)))"
  }
  let prefix =
    "Attempted to check if the value:\n\(prettyPrint(try formatValue(element)))\nis an element of the"
  if !isFunctionValue(value) {
    return "\(prefix) \(describeKind(value)) \(prettyPrint(try formatValue(value)))"
  }
  if functionClass == .record {
    return
      "Attempted to check if element:\n\(prettyPrint(try formatValue(element)))\nis in the record:\n\(prettyPrint(try formatValue(value)))"
  }
  return "\(prefix) function \(prettyPrint(try formatValue(value)))"
}
