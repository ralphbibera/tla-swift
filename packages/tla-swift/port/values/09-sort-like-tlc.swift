/// tla-ts src/values.ts, lines 3314 to 3570.

func sortLikeTlc(_ elements: ValueArray) throws -> ValueArray {
  let sorted = ValueArray()
  for element in elements {
    let found = try searchLikeTlc(element, sorted)
    if !found.isFound { sorted.insert(element, at: found.index) }
  }
  return sorted
}

func createConvertedSet(_ elements: ValueArray, _ isSorted: Bool) throws -> SetValue {
  createSortedSet(isSorted ? elements : try sortLikeTlc(elements))
}

func callTracedMethod<Result>(_ receiver: Value, _ method: () throws -> Result) throws -> Result {
  let sets = setTrace.sets
  if sets == nil { return try method() }
  sets?.push(receiver)
  let result = try method()
  sets?.pop()
  return result
}

// TLC compares the first key with each other key, then insertion-sorts the rest.
func sortPairsLikeFcnRcdValue(_ domain: ValueArray, _ range: ValueArray) throws {
  var index = 1
  while index < domain.length {
    let first = domain[0]
    let key = domain[index]
    if try callTracedMethod(first, { try compareLikeTlc(first, key) }) > 0 {
      domain[0] = key
      domain[index] = first
      let firstValue = range[0]
      range[0] = range[index]
      range[index] = firstValue
    }
    index += 1
  }
  index = 2
  while index < domain.length {
    let key = domain[index]
    let value = range[index]
    var position = index
    while try position > 0
      && callTracedMethod(key, { try compareLikeTlc(key, domain[position - 1]) }) < 0
    {
      domain[position] = domain[position - 1]
      range[position] = range[position - 1]
      position -= 1
    }
    domain[position] = key
    range[position] = value
    index += 1
  }
}

func sortLikeFcnRcdValue(_ domain: ValueArray, _ range: ValueArray) throws -> FunctionValue {
  try sortPairsLikeFcnRcdValue(domain, range)
  return createSortedFunction(domain, range)
}

func isMixedSet(_ value: Value) -> Bool {
  value.kind == .mixedSet
}

func hasLazyKeys(_ domain: Value) -> Bool {
  isMixedSet(domain)
    || (domain.kind == .productSet && domain.object!.asProductSet.factors.some(isMixedSet))
}

func compareSharedParts(_ left: Value, _ right: Value) throws {
  guard case .object(let left) = left, case .object(let right) = right else { return }
  if left.kind == .function && right.kind == .function {
    if (left.flags & right.flags & VALUE_SELF_COMPARED) != 0 { return }
    if left.asFunction.functionClass == nil {
      try compareSharedPrefix(left.asFunction.domain, right.asFunction.domain)
    }
    try compareSharedPrefix(left.asFunction.range, right.asFunction.range)
  } else if left.kind == .set && right.kind == .set {
    try compareSharedPrefix(left.asSet.elements, right.asSet.elements)
  }
}

func compareSharedPrefix(_ left: ValueArray, _ right: ValueArray) throws {
  if left.length != right.length { return }
  for index in 0..<left.length {
    let part = left[index]
    if part !== right[index] {
      try compareSharedParts(part, right[index])
      return
    }
    guard case .object(let partObject) = part else { continue }
    if (partObject.kind == .function || partObject.kind == .set)
      && (partObject.flags & VALUE_SELF_COMPARED) != 0
    {
      continue
    }
    _ = try compareWithItself(part, false)
  }
}

func createDrawnFunction(_ keys: ValueArray, _ range: ValueArray) throws -> FunctionValue {
  var index = 1
  while index < keys.length {
    try compareSharedParts(keys[index - 1], keys[index])
    index += 1
  }
  return createSortedFunction(keys, range)
}

func sortDrawnFunction(_ keys: ValueArray, _ range: ValueArray) throws -> FunctionValue {
  try sortLikeFcnRcdValue(keys.slice(), range)
}

// TLC's FcnLambdaValue#toFcnRcd sorts the keys even when they are drawn in order, which compares each part that two keys share with itself.
func createConstructedFunction(_ domain: Value, _ keys: ValueArray, _ range: ValueArray) throws
  -> FunctionValue
{
  let kind = domain.kind
  if kind == .mixedSet || (kind != .interval && hasTypedModelValues()) {
    return try sortDrawnFunction(keys, range)
  }
  if kind == .interval || kind == .set { return createSortedFunction(keys, range) }
  return try computeLikeTlcOnFailure(createDrawnFunction, sortDrawnFunction, keys, range)
}

func searchLikeTlc(_ element: Value, _ sorted: ValueArray) throws -> (index: Int, isFound: Bool) {
  var low = 0
  var high = sorted.length
  while low < high {
    let middle = low + ((high - low) >> 1)
    let comparison = try callTracedMethod(element, { try compareLikeTlc(element, sorted[middle]) })
    if comparison == 0 { return (index: middle, isFound: true) }
    if comparison < 0 { high = middle } else { low = middle + 1 }
  }
  return (index: low, isFound: false)
}

func isElementOfLikeTlc(_ element: Value, _ elements: ValueArray) throws -> Bool {
  try elements.some { member in try callTracedMethod(member) { try equalsLikeTlc(member, element) } }
}

func getWrittenElements(_ set: ObjectValue) -> ValueArray {
  set.kind == .mixedSet
    ? (set.asMixedSet.enumerated?.elements ?? set.asMixedSet.elements)
    : isNormalizedSet(set)
      ? set.asSet.elements
      : (set.asSet.writtenElements ?? set.asSet.elements)
}

func markNormalizedWithin(_ value: Value, _ depth: Int, _ deeper: ValueArray?) throws
  -> ValueArray?
{
  guard case .object(let value) = value else { return deeper }
  let kind = value.kind
  if kind != .function && kind != .set { return deeper }
  if (value.flags & VALUE_DEEPLY_NORMALIZED) != 0 { return deeper }
  if depth == MAXIMUM_MARK_DEPTH {
    let pending = deeper ?? ValueArray()
    pending.push(.object(value))
    return pending
  }
  var pending = deeper
  if kind == .set {
    value.flags |= VALUE_NORMALIZED | VALUE_DEEPLY_NORMALIZED
    let elements = value.asSet.elements
    for index in 0..<elements.length {
      let element = elements[index]
      if case .object(let elementObject) = element,
        (elementObject.kind == .function || elementObject.kind == .set),
        (elementObject.flags & VALUE_DEEPLY_NORMALIZED) == 0
      {
        pending = try markNormalizedWithin(element, depth + 1, pending)
      }
    }
    return pending
  }
  try forgetWrittenOrder(value.asFunction)
  value.flags |= VALUE_DEEPLY_NORMALIZED
  let flags = value.flags
  if value.asFunction.shape == 0 && value.asFunction.functionClass != .tuple {
    let domain = value.asFunction.domain
    for index in 0..<domain.length {
      let key = domain[index]
      if case .object(let keyObject) = key,
        (keyObject.kind == .function || keyObject.kind == .set),
        (keyObject.flags & VALUE_DEEPLY_NORMALIZED) == 0
      {
        pending = try markNormalizedWithin(key, depth + 1, pending)
      }
    }
  }
  if (flags & VALUE_SCALAR_RANGE) != 0 { return pending }
  let range = value.asFunction.range
  for index in 0..<range.length {
    let item = range[index]
    if case .object(let itemObject) = item,
      (itemObject.kind == .function || itemObject.kind == .set),
      (itemObject.flags & VALUE_DEEPLY_NORMALIZED) == 0
    {
      pending = try markNormalizedWithin(item, depth + 1, pending)
    }
  }
  return pending
}

func markNormalized(_ value: Value) throws {
  guard case .object(let object) = value, object.kind == .function || object.kind == .set,
    (object.flags & VALUE_DEEPLY_NORMALIZED) == 0
  else { return }
  let deeper = try markNormalizedWithin(value, 0, nil)
  var inner = deeper?.pop()
  while let current = inner {
    _ = try markNormalizedWithin(current, 0, deeper)
    inner = deeper?.pop()
  }
}
