/// tla-ts src/bags.ts

private let finiteFunction = "a function with a finite domain"

// Single-threaded cache; getEmptyBag() returns a fresh FunctionValue when isEngineMultiThreaded() is true.
nonisolated(unsafe) private let emptyBag: Value = .object(
  createSortedFunction(ValueArray(), ValueArray()))

private func getEmptyBag() -> Value {
  isEngineMultiThreaded() ? .object(createSortedFunction(ValueArray(), ValueArray())) : emptyBag
}

private func toFunction(_ value: Value) throws -> FunctionValue? {
  guard isFunctionValue(value), case .object(let object) = value else { return nil }
  return try toFunctionRecord(object)
}

private func getFunction(_ args: ValueArray, _ index: Int, _ name: String) throws -> FunctionValue {
  let value = try getValue(args, index, name)
  guard let functionValue = try toFunction(value) else {
    throw try createWrongValueError(name, finiteFunction, value)
  }
  return functionValue
}

// Deviation from TLC: Bags#BagIn and Bags#CopiesIn read the null that toFcnRcd gives for a value that isn't a function and leak a NullPointerException, where tla-ts reports the argument as not a bag.
private func getCount(_ args: ValueArray, _ name: String) throws -> Int? {
  let bag = try getValue(args, 1, name)
  let functionValue = try toFunction(bag)
  var count: Value?
  if let functionValue {
    count = try findCount(getWrittenPairs(functionValue), try getValue(args, 0, name))
  }
  if functionValue == nil {
    throw try createModuleArgumentError("second", name, "bag", bag)
  }
  guard let count else { return nil }
  guard case .number(let number) = count else {
    throw try createModuleArgumentError("second", name, "bag", bag)
  }
  return number
}

// Deviation from TLC: Bags#BagCup passes the null that toFcnRcd gives for a value that isn't a function to IsABag and leaks a NullPointerException, where tla-ts reports the argument as not a bag.
private func getAddedBag(
  _ args: ValueArray, _ functions: [FunctionValue?], _ index: Int
) throws -> FunctionValue {
  guard let functionValue = functions[index], isBag(functionValue) else {
    throw try createModuleArgumentError(
      index == 0 ? "first" : "second", "(+)", "bag", try getValue(args, index, "(+)"))
  }
  return functionValue
}

private func isBag(_ functionValue: FunctionValue) -> Bool {
  functionValue.range.every { count in
    guard case .number(let number) = count else { return false }
    return number > 0
  }
}

private func findCount(_ pairs: [ValuePair], _ element: Value) throws -> Value? {
  for pair in pairs {
    if try isEqualLikeTlc(element, pair.0) { return pair.1 }
  }
  return nil
}

// Deviation from TLC: Bags.java casts a count to IntValue and leaks the ClassCastException, where tla-ts reports the argument as not a bag.
private func toCount(_ value: Value, _ createError: () throws -> TlaModuleError) throws -> Int {
  if case .number(let number) = value { return number }
  throw try createError()
}

private func addCounts(
  _ left: Value, _ right: Value, _ createError: () throws -> TlaModuleError
) throws -> Value {
  let leftCount = try toCount(left, createError)
  let rightCount = try toCount(right, createError)
  let sum = leftCount + rightCount
  if isOutOfRange(sum) { throw createOverflowError("\(leftCount)+\(rightCount)") }
  return .number(sum)
}

// Deviation from TLC: Bags#BagDiff subtracts counts as Java ints that wrap, where tla-ts reports the overflow as - does.
private func subtractCounts(
  _ pair: ValuePair, _ otherPairs: [ValuePair],
  _ createLeftError: () throws -> TlaModuleError,
  _ createRightError: () throws -> TlaModuleError
) throws -> Int {
  let count = try toCount(pair.1, createLeftError)
  guard let removed = try findCount(otherPairs, pair.0) else { return count }
  let removedCount = try toCount(removed, createRightError)
  let difference = count - removedCount
  if isOutOfRange(difference) { throw createOverflowError("\(count)-\(removedCount)") }
  return difference
}

// TLC's BagCup looks up a key of its second bag only among the keys of its first.
private func addToBag(
  _ pairs: inout [ValuePair], _ key: Value, _ count: Value,
  _ createError: () throws -> TlaModuleError, _ end: Int? = nil
) throws {
  let end = end ?? pairs.count
  var existing: Int? = nil
  for index in 0..<end {
    if try isEqualLikeTlc(key, pairs[index].0) {
      existing = index
      break
    }
  }
  if let existing {
    pairs[existing].1 = try addCounts(pairs[existing].1, count, createError)
  } else {
    pairs.append((key, count))
  }
}

private func isABag(_ args: ValueArray) throws -> Value {
  let functionValue = try toFunction(try getValue(args, 0, "IsABag"))
  return .boolean(functionValue != nil && isBag(functionValue!))
}

private func bagCardinality(_ args: ValueArray) throws -> Value {
  let bag = try getValue(args, 0, "BagCardinality")
  let functionValue = try getFunction(args, 0, "BagCardinality")
  let createError: () throws -> TlaModuleError = {
    try createWrongValueError("BagCardinality", "a bag", bag)
  }
  var total: Value = .number(0)
  for count in functionValue.range {
    guard case .number(let number) = count, number > 0 else {
      throw try createError()
    }
    total = try addCounts(total, count, createError)
  }
  return total
}

private func bagIn(_ args: ValueArray) throws -> Value {
  let count = try getCount(args, "BagIn")
  return .boolean(count != nil && count! > 0)
}

private func copiesIn(_ args: ValueArray) throws -> Value {
  return .number(try getCount(args, "CopiesIn") ?? 0)
}

private func bagCup(_ args: ValueArray) throws -> Value {
  let functions: [FunctionValue?] = try [0, 1].map { index in
    try toFunction(try getValue(args, index, "(+)"))
  }
  let left = try getAddedBag(args, functions, 0)
  let right = try getAddedBag(args, functions, 1)
  var pairs = getWrittenPairs(left)
  let rightPairs = getWrittenPairs(right)
  let createError: () throws -> TlaModuleError = {
    try createModuleArgumentError("second", "(+)", "bag", try getValue(args, 1, "(+)"))
  }
  for index in 0..<rightPairs.count {
    try addToBag(
      &pairs, rightPairs[index].0, rightPairs[index].1, createError, left.domain.length)
  }
  return .object(try createWrittenFunction(pairs))
}

private func bagDiff(_ args: ValueArray) throws -> Value {
  let leftValue = try getValue(args, 0, "(-)")
  let rightValue = try getValue(args, 1, "(-)")
  let left = try toFunction(leftValue)
  let right = try toFunction(rightValue)
  if left == nil {
    throw try createModuleArgumentError("first", "(-)", "bag", leftValue)
  }
  if right == nil {
    throw try createModuleArgumentError("second", "(-)", "bag", rightValue)
  }
  let createLeftError: () throws -> TlaModuleError = {
    try createModuleArgumentError("first", "(-)", "bag", leftValue)
  }
  let createRightError: () throws -> TlaModuleError = {
    try createModuleArgumentError("second", "(-)", "bag", rightValue)
  }
  let leftPairs = getWrittenPairs(left!)
  let rightPairs = getWrittenPairs(right!)
  var pairs: [ValuePair] = []
  for index in 0..<leftPairs.count {
    let pair = leftPairs[index]
    let count = try subtractCounts(pair, rightPairs, createLeftError, createRightError)
    if count > 0 {
      pairs.append((pair.0, .number(count)))
    }
  }
  if left!.writtenKeys == nil {
    return .object(createSortedPairsFunction(pairs))
  }
  return .object(try createWrittenFunction(pairs))
}

private func bagUnion(_ args: ValueArray) throws -> Value {
  let set = try getValue(args, 0, "BagUnion")
  let elements = try getSetArgumentElements(set, "BagUnion", "a finite enumerable set")
  if elements.length < 2 {
    return elements.length == 0 ? getEmptyBag() : elements[0]
  }
  let createUnionError: () throws -> TlaModuleError = {
    TlaModuleError(
      "Attempted to apply BagUnion to the following set, whose\nelement is not a bag:\n\(prettyPrint(try formatValue(set)))"
    )
  }
  func getBag(_ element: Value) throws -> FunctionValue {
    guard let functionValue = try toFunction(element) else { throw try createUnionError() }
    return functionValue
  }
  var pairs = getWrittenPairs(try getBag(elements[0]))
  for index in 1..<elements.length {
    let bagPairs = getWrittenPairs(try getBag(elements[index]))
    for pairIndex in 0..<bagPairs.count {
      try addToBag(
        &pairs, bagPairs[pairIndex].0, bagPairs[pairIndex].1, createUnionError)
    }
  }
  return .object(try createWrittenFunction(pairs))
}

private func sqsubseteq(_ args: ValueArray) throws -> Value {
  let leftValue = try getValue(args, 0, "\\sqsubseteq")
  let rightValue = try getValue(args, 1, "\\sqsubseteq")
  let left = try toFunction(leftValue)
  let right = try toFunction(rightValue)
  if left == nil {
    throw try createWrongValueError("\\sqsubseteq", finiteFunction, leftValue)
  }
  if right == nil {
    throw try createWrongValueError("\\sqsubseteq", finiteFunction, rightValue)
  }
  let createLeftError: () throws -> TlaModuleError = {
    try createWrongValueError("\\sqsubseteq", "a bag", leftValue)
  }
  let createRightError: () throws -> TlaModuleError = {
    try createWrongValueError("\\sqsubseteq", "a bag", rightValue)
  }
  let rightPairs = getWrittenPairs(right!)
  let isSubset = try getWrittenPairs(left!).allSatisfy { pair in
    let leftCount = try toCount(pair.1, createLeftError)
    let count = try findCount(rightPairs, pair.0)
    if count == nil { return leftCount <= 0 }
    return leftCount <= (try toCount(count!, createRightError))
  }
  return .boolean(isSubset)
}

private func bagOfAll(_ args: ValueArray) throws -> Value {
  let `operator` = try getOperator(args, 0, "BagOfAll")
  let value = try getValue(args, 1, "BagOfAll")
  guard let functionValue = try toFunction(value) else {
    throw try createModuleArgumentError(
      "second", "BagOfAll", "function with a finite domain", value)
  }
  var pairs: [ValuePair] = []
  let createError: () throws -> TlaModuleError = {
    try createModuleArgumentError("second", "BagOfAll", "bag", value)
  }
  let writtenPairs = getWrittenPairs(functionValue)
  for index in 0..<writtenPairs.count {
    let key = try `operator`.call(ValueArray([writtenPairs[index].0]))
    try addToBag(&pairs, key, writtenPairs[index].1, createError)
  }
  return .object(try createWrittenFunction(pairs))
}

private func bagToSet(_ args: ValueArray) throws -> Value {
  let functionValue = try getFunction(args, 0, "BagToSet")
  // TLC's Bags#BagToSet sorts a snapshot of an unsorted bag to take its domain.
  try normalizeUnsortedFunction(functionValue)
  let domain = try getDomain(.object(functionValue))
  // TLC's Bags#BagToSet reads the domain of the function RecordValue#toFcnRcd builds, which is normalized, unlike a record's DOMAIN.
  if case .object(let set) = domain, set.kind == .set { setNormalized(set.asSet, true) }
  return domain
}

private func setToBag(_ args: ValueArray) throws -> Value {
  let set = try getValue(args, 0, "SetToBag")
  // TLC's Bags#SetToBag reports a wrong argument under the name BagToSet.
  let elements = try getSetArgumentElements(set, "BagToSet", finiteFunction)
  return .object(
    createSortedFunction(ValueArray(elements.items), elements.map { _ in .number(1) }))
}

// Read-only operator table; EmptyBag calls getEmptyBag() per evaluation.
nonisolated(unsafe) let bagsOperators: [Builtin] = [
  defineOperator("EmptyBag", 0) { _ in getEmptyBag() },
  defineOperator("IsABag", 1, isABag),
  defineOperator("BagCardinality", 1, bagCardinality),
  defineOperator("BagIn", 2, bagIn),
  defineOperator("CopiesIn", 2, copiesIn),
  defineOperator("\\oplus", 2, bagCup),
  defineOperator("\\ominus", 2, bagDiff),
  defineOperator("BagUnion", 1, bagUnion),
  defineOperator("\\sqsubseteq", 2, sqsubseteq),
  defineHigherOrderOperator("BagOfAll", 2) { args, _ in try bagOfAll(args) },
  defineOperator("BagToSet", 1, bagToSet),
  defineOperator("SetToBag", 1, setToBag),
]
