/// tla-ts src/values.ts, lines 4127 to 4509.

func isValueOrderKept(
  _ order: ValueOrder, _ getConstant: (TlaString) throws -> Value?
) throws -> Bool {
  for index in 0..<order.strings.count {
    if index == 0 { continue }
    if compareStrings(order.strings[index - 1], order.strings[index]) >= 0 { return false }
  }
  for modelValue in order.modelValues {
    guard let value = try getConstant(modelValue.name), isModelValue(value) else { return false }
    let model = value.object!.asModelValue
    if model.name !== modelValue.name || model.rank != modelValue.rank { return false }
  }
  return true
}

/// Sorts values that another string order sorted and gives each model value its constant's value, and keeps the parts they share.
func createValueSorter(_ getConstant: @escaping (TlaString) throws -> Value?) -> (Value) throws
  -> Value
{
  var sorted: [ValueIdentity: Value] = [:]
  func sortElements(_ elements: ValueArray) throws -> ValueArray {
    let parts = try elements.map(sortValue)
    for index in 0..<elements.length {
      if parts[index] !== elements[index] { return parts }
    }
    return elements
  }
  func sortOnce(_ value: ObjectValue) throws -> Value {
    if value.kind == .set {
      let set = value.asSet
      let elements = try sortElements(set.elements)
      if try elements === set.elements && isStrictlySorted(elements) {
        return .object(set)
      }
      return .object(try createSet(elements))
    }
    let function = value.asFunction
    let range = try sortElements(function.range)
    let domain =
      isIntervalDomain(function.domain) ? function.domain : try sortElements(function.domain)
    if try domain === function.domain && (isIntervalDomain(domain) || isStrictlySorted(domain)) {
      if range === function.range { return .object(function) }
      return .object(setFunctionClass(createSortedFunction(domain, range), function.functionClass))
    }
    return .object(
      setFunctionClass(
        try createFunction((0..<domain.length).map { (domain[$0], range[$0]) }),
        function.functionClass))
  }
  func sortValue(_ value: Value) throws -> Value {
    if isModelValue(value) {
      let constant = try getConstant(value.object!.asModelValue.name)
      return constant ?? value
    }
    guard case .object(let object) = value, object.kind == .set || object.kind == .function else {
      return value
    }
    let identity = ValueIdentity(value)
    if let known = sorted[identity] { return known }
    let result = try sortOnce(object)
    sorted[identity] = result
    return result
  }
  return { value in
    let result = try sortValue(value)
    try normalizeDeeply(result)
    return result
  }
}

func isOrderless(_ value: Value) -> Bool {
  guard case .object(let object) = value else { return true }
  if object.kind == .modelValue && object.asModelValue.type == nil { return true }
  if object.kind == .function {
    let function = object.asFunction
    return (function.flags & VALUE_SELF_COMPARED) != 0
      || (function.writtenKeys == nil
        && function.domain.every { isOrderlessKey($0) }
        && function.range.every { isOrderless($0) })
  }
  return false
}

func isOrderlessKey(_ key: Value) -> Bool {
  !isModelValue(key) && isOrderless(key)
}

func hasOrderlessKeys(_ functionValue: FunctionValue) -> Bool {
  if (functionValue.flags & VALUE_KEYS_ORDERLESS) != 0 { return true }
  if (functionValue.flags & VALUE_UNSORTED) != 0
    || !functionValue.domain.every({ isOrderless($0) })
  {
    return false
  }
  functionValue.flags |= VALUE_KEYS_ORDERLESS
  return true
}

func mergeSorted(
  _ domain: ValueArray, _ range: ValueArray, _ otherDomain: ValueArray, _ otherRange: ValueArray
) throws -> (ValueArray, ValueArray)? {
  let isOtherShorter = otherDomain.length <= domain.length
  let longKeys = isOtherShorter ? domain : otherDomain
  let longValues = isOtherShorter ? range : otherRange
  let shortKeys = isOtherShorter ? otherDomain : domain
  let shortValues = isOtherShorter ? otherRange : range
  let mergedKeys = ValueArray(repeating: .boolean(false), count: longKeys.length + shortKeys.length)
  let mergedValues = ValueArray(repeating: .boolean(false), count: mergedKeys.length)
  var taken = 0
  var written = 0
  for index in 0..<shortKeys.length {
    let key = shortKeys[index]
    var low = taken
    var high = longKeys.length
    while low < high {
      let middle = (low + high) >> 1
      let comparison = try compareValues(longKeys[middle], key)
      if comparison == 0 { return nil }
      if comparison < 0 { low = middle + 1 } else { high = middle }
    }
    while taken < low {
      mergedKeys[written] = longKeys[taken]
      mergedValues[written] = longValues[taken]
      taken += 1
      written += 1
    }
    mergedKeys[written] = key
    mergedValues[written] = shortValues[index]
    written += 1
  }
  while taken < longKeys.length {
    mergedKeys[written] = longKeys[taken]
    mergedValues[written] = longValues[taken]
    taken += 1
    written += 1
  }
  return (mergedKeys, mergedValues)
}

func combineFunctionsLikeTlc(_ left: FunctionValue, _ right: FunctionValue) throws -> FunctionValue
{
  let leftPairs = getWrittenPairs(left)
  var pairs: [ValuePair] = []
  for pair in leftPairs {
    try addBoundedElement(&pairs, pair)
  }
  for pair in getWrittenPairs(right) {
    let hasSameKey = try leftPairs.contains { try isEqualLikeTlc(pair.0, $0.0) }
    if !hasSameKey {
      try addBoundedElement(&pairs, pair)
    }
  }
  return try createWrittenFunction(pairs)
}

func combineFunctions(_ left: FunctionValue, _ right: FunctionValue) throws -> FunctionValue {
  if left.domain.length + right.domain.length > getMaximumSetSize() {
    return try combineFunctionsLikeTlc(left, right)
  }
  if hasCompoundKeys(left.domain) && hasCompoundKeys(right.domain) {
    return try computeLikeTlcOnFailure(
      combineSortedFunctions, combineFunctionsLikeTlc, left, right)
  }
  return try combineSortedFunctions(left, right)
}

func combineSortedFunctions(_ left: FunctionValue, _ right: FunctionValue) throws -> FunctionValue {
  if left.domain.length == 1 && right.domain.length > 0 && hasOrderlessKeys(left)
    && hasOrderlessKeys(right)
  {
    let singleKey = left.domain[0]
    let singleValue = left.range[0]
    let rightDomain = right.domain
    let rightLength = rightDomain.length
    var low = 0
    var high = rightLength
    var found = -1
    var isComparable = true
    do {
      while low < high {
        let middle = (low + high) >> 1
        let comparison = try compareValues(rightDomain[middle], singleKey)
        if comparison == 0 {
          found = middle
          break
        }
        if comparison < 0 { low = middle + 1 } else { high = middle }
      }
    } catch is TlaEvaluationError {
      isComparable = false
    }
    if isComparable {
      if found == -1 {
        if let inserted = insertSortedEntry(right, low, singleKey, singleValue) {
          return inserted
        }
      } else {
        let rightKeys = getWrittenKeys(right)
        let replacedKey = rightDomain[found]
        let nextDomain =
          isIntervalDomain(rightDomain) || replacedKey !== singleKey
          ? rightDomain.slice() : rightDomain
        if replacedKey !== singleKey { nextDomain[found] = singleKey }
        let replacedRange = right.range.slice()
        replacedRange[found] = singleValue
        let replaced = createSortedFunction(nextDomain, replacedRange)
        replaced.flags |= VALUE_KEYS_ORDERLESS
        if rightKeys === rightDomain && found == 0 { return replaced }
        let nextKeys = ValueArray(repeating: .boolean(false), count: rightLength)
        nextKeys[0] = singleKey
        var out = 1
        for index in 0..<rightLength {
          let item = rightKeys[index]
          if item !== replacedKey {
            nextKeys[out] = item
            out += 1
          }
        }
        var isSortedOrder = true
        for index in 0..<rightLength {
          if nextKeys[index] !== nextDomain[index] {
            isSortedOrder = false
            break
          }
        }
        return isSortedOrder ? replaced : setWrittenOrder(replaced, nextKeys)
      }
    }
  }
  let leftKeys = getWrittenKeys(left)
  let rightKeys = getWrittenKeys(right)
  var dropped: Set<ValueIdentity>
  if let foundDropped = try findDroppedKeys(left, right) {
    dropped = foundDropped
  } else {
    dropped = []
    for key in rightKeys {
      for leftKey in leftKeys {
        if try isEqualLikeTlc(key, leftKey) {
          dropped.insert(ValueIdentity(key))
          break
        }
      }
    }
  }
  let addedKeys: ValueArray
  if dropped.isEmpty {
    addedKeys = rightKeys
  } else {
    let filtered = ValueArray()
    for key in rightKeys {
      if !dropped.contains(ValueIdentity(key)) { filtered.push(key) }
    }
    addedKeys = filtered
  }
  let keys = leftKeys.concat(addedKeys)
  guard let merged = try mergeCombined(left, right, dropped) else {
    let leftPairs = getWrittenPairs(left)
    let addedPairs = getWrittenPairs(right).filter { !dropped.contains(ValueIdentity($0.0)) }
    return try createWrittenFunction(leftPairs + addedPairs)
  }
  let combined = createSortedFunction(merged.0, merged.1)
  combined.flags |= VALUE_KEYS_ORDERLESS
  for index in 0..<keys.length {
    if keys[index] !== combined.domain[index] {
      return setWrittenOrder(combined, keys)
    }
  }
  return combined
}

func insertSortedEntry(
  _ functionValue: FunctionValue, _ position: Int, _ key: Value, _ value: Value
) -> FunctionValue? {
  let domain = functionValue.domain
  let range = functionValue.range
  let length = domain.length
  if length + 1 > getMaximumSetSize() || !isOrderless(key) || !hasOrderlessKeys(functionValue) {
    return nil
  }
  let keys = getWrittenKeys(functionValue)
  let insertedDomain = ValueArray(repeating: .boolean(false), count: length + 1)
  let insertedRange = ValueArray(repeating: .boolean(false), count: length + 1)
  for index in 0..<position {
    insertedDomain[index] = domain[index]
    insertedRange[index] = range[index]
  }
  insertedDomain[position] = key
  insertedRange[position] = value
  for index in position..<length {
    insertedDomain[index + 1] = domain[index]
    insertedRange[index + 1] = range[index]
  }
  let inserted = createSortedFunction(insertedDomain, insertedRange)
  inserted.flags |= VALUE_KEYS_ORDERLESS
  for index in 0...length {
    if (index == 0 ? key : keys[index - 1]) !== insertedDomain[index] {
      return setWrittenOrder(inserted, ValueArray([key]).concat(keys))
    }
  }
  return inserted
}

func findDroppedKeys(_ left: FunctionValue, _ right: FunctionValue) throws -> Set<ValueIdentity>? {
  if !hasOrderlessKeys(left) || !hasOrderlessKeys(right) { return nil }
  var dropped: Set<ValueIdentity> = []
  do {
    for key in left.domain {
      let index = try findSortedIndex(right.domain, key)
      if index != -1 { dropped.insert(ValueIdentity(right.domain[index])) }
    }
  } catch is TlaEvaluationError {
    // TLC's loop reports whatever equality fails as it always has.
    return nil
  }
  return dropped
}

func mergeCombined(
  _ left: FunctionValue, _ right: FunctionValue, _ dropped: Set<ValueIdentity>
) throws -> (ValueArray, ValueArray)? {
  let addedDomain: ValueArray
  let addedRange: ValueArray
  if dropped.isEmpty {
    addedDomain = right.domain
    addedRange = right.range
  } else {
    let domain = ValueArray()
    for key in right.domain {
      if !dropped.contains(ValueIdentity(key)) { domain.push(key) }
    }
    addedDomain = domain
    let range = ValueArray()
    for index in 0..<right.range.length {
      if !dropped.contains(ValueIdentity(right.domain[index])) { range.push(right.range[index]) }
    }
    addedRange = range
  }
  if !hasOrderlessKeys(left)
    || !(dropped.isEmpty ? hasOrderlessKeys(right) : addedDomain.every { isOrderless($0) })
  {
    return nil
  }
  do {
    return try mergeSorted(left.domain, left.range, addedDomain, addedRange)
  } catch is TlaEvaluationError {
    return nil
  }
}

func getPairKeys(_ pairs: [ValuePair]) -> ValueArray {
  let keys = ValueArray(repeating: .boolean(false), count: pairs.count)
  for index in 0..<pairs.count { keys[index] = pairs[index].0 }
  return keys
}

func setWrittenPairsOrder(_ functionValue: FunctionValue, _ pairs: [ValuePair]) -> FunctionValue {
  let domain = functionValue.domain
  if domain.length != pairs.count { return functionValue }
  for index in 0..<pairs.count {
    if pairs[index].0 !== domain[index] {
      return setWrittenOrder(functionValue, getPairKeys(pairs))
    }
  }
  return functionValue
}

func createSortedWrittenFunction(_ pairs: [ValuePair]) throws -> FunctionValue {
  setWrittenPairsOrder(try createFunction(pairs), pairs)
}

func getPairRange(_ pairs: [ValuePair]) -> ValueArray {
  let range = ValueArray(repeating: .boolean(false), count: pairs.count)
  for index in 0..<pairs.count { range[index] = pairs[index].1 }
  return range
}

func createSortedPairsFunction(_ pairs: [ValuePair]) -> FunctionValue {
  createSortedFunction(getPairKeys(pairs), getPairRange(pairs))
}

func sortWrittenPairsLikeTlc(_ pairs: [ValuePair]) throws -> FunctionValue {
  setWrittenPairsOrder(
    try sortLikeFcnRcdValue(getPairKeys(pairs), getPairRange(pairs)), pairs)
}

func createUnsortedFunction(_ domain: ValueArray, _ range: ValueArray) -> FunctionValue {
  let functionValue = createSortedFunction(domain, range)
  functionValue.writtenKeys = domain
  functionValue.flags |= VALUE_UNSORTED
  return functionValue
}

func createUnsortedPairsFunction(_ pairs: [ValuePair]) -> FunctionValue {
  createUnsortedFunction(getPairKeys(pairs), getPairRange(pairs))
}

func sortWrittenPairsUnlessFailing(_ pairs: [ValuePair]) throws -> FunctionValue {
  try computeLikeTlcOnFailure(
    { (pairList: [ValuePair], _: Void) in try sortWrittenPairsLikeTlc(pairList) },
    { (pairList: [ValuePair], _: Void) in createUnsortedPairsFunction(pairList) },
    pairs, ())
}

// Array#sort can skip the pair of typed model values that TLC's FcnRcdValue#sort fails on.
func createWrittenFunction(_ pairs: [ValuePair]) throws -> FunctionValue {
  if pairs.contains(where: { hasLazyPart($0.0) }) || isTypedModelValueCreated {
    return try sortWrittenPairsUnlessFailing(pairs)
  }
  return try computeLikeTlcOnFailure(
    { (pairList: [ValuePair], _: Void) in try createSortedWrittenFunction(pairList) },
    { (pairList: [ValuePair], _: Void) in try sortWrittenPairsUnlessFailing(pairList) },
    pairs, ())
}
