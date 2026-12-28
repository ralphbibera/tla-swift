/// tla-ts src/values.ts, lines 6998 to 7157.

func drainChargedFilter(_ charges: ChargeTable, _ value: FilteredSetValue, _ isKept: Bool) throws
  -> ValueArray?
{
  guard let node = try getChargedFilterNode(charges, value) else { return nil }
  if value.enumerated != nil || !isTlcEnumerable(value.base) || literalSort != .none {
    return nil
  }
  try stopFirstAttempt()
  let isNormalized = try isConvertedNormalizedLikeTlc(.object(value))
  let sets = setTrace.sets
  sets?.push(.object(value))
  let elements = try drainChargedStream(
    charges,
    ChargedFilterStream(node: node, set: value, base: try openChargedPart(charges, value.base)))
  sets?.pop()
  charges.secondary[node] += elements.length
  let set = createSortedSet(try sortUnlessNormalized(elements, isNormalized))
  setNormalized(set, isNormalized)
  if isKept { value.enumerated = set }
  return set.elements
}

func openChargedStream(_ charges: ChargeTable, _ value: Value) throws -> ChargedStream? {
  guard case .object(let object) = value else { return nil }
  let hasStream: Bool
  if object.kind == .filteredSet {
    let set = object.asFilteredSet
    if set.enumerated == nil && isTlcEnumerable(set.base) {
      hasStream = try getChargedFilterNode(charges, set) != nil
    } else {
      hasStream = false
    }
  } else if object.kind == .setOperation {
    hasStream = isChargedOperation(charges, object.asSetOperation)
  } else if object.kind == .union {
    hasStream = isChargedUnion(charges, object.asUnion)
  } else if isCartesianProduct(object) && isCostedSet(charges, value) {
    hasStream = try getChargedProduct(charges, value) != nil
  } else {
    hasStream = false
  }
  if hasStream { return try openChargedPart(charges, value) }
  return nil
}

// TLC's x' \in S draws S through its enumerator, which charges its draws, and keeps nothing.
func forEachChargedElement(_ charges: ChargeTable, _ value: Value, _ visit: (Value) throws -> Void)
  throws -> Bool
{
  guard let stream = try openChargedStream(charges, value) else { return false }
  while true {
    guard let element = try getNextChargedElement(charges, stream) else { return true }
    try visit(element)
  }
}

func everyChargedElement(_ charges: ChargeTable, _ value: Value, _ test: (Value) throws -> Bool)
  throws -> Bool?
{
  guard let stream = try openChargedStream(charges, value) else { return nil }
  while true {
    guard let element = try getNextChargedElement(charges, stream) else { return true }
    if !(try test(element)) { return false }
  }
}

func isStreamedSubset(_ charges: ChargeTable, _ subset: Value, _ superset: Value) throws -> Bool? {
  guard let stream = try openChargedStream(charges, subset) else { return nil }
  while true {
    guard let item = try getNextChargedElement(charges, stream) else { return true }
    if !(try charges.isMember(item, superset)) { return false }
  }
}

func isChargedUnionMember(_ charges: ChargeTable, _ element: Value, _ base: Value) throws -> Bool? {
  guard let stream = try openChargedStream(charges, base) else { return nil }
  while true {
    guard let set = try getNextChargedElement(charges, stream) else { return false }
    if try charges.isMember(element, set) { return true }
  }
}

func isChargedMember(_ charges: ChargeTable, _ element: Value, _ set: ConvertibleSetValue) throws
  -> Bool?
{
  let sets = setTrace.sets
  sets?.push(.object(set))
  let member: Bool?
  if set.kind == .subset {
    member = try isStreamedSubset(charges, element, set.asSubset.base)
  } else {
    member = try isChargedUnionMember(charges, element, set.asUnion.base)
  }
  sets?.pop()
  return member
}

// TLC's toSetEnum drains the enumerator of [S -> T], [a : S], S \X T, S \cup T, S \cap T, S \ T or { x \in S : p(x) }, which charges its draws, then charges the set its size. It keeps nothing, but convertAndCache keeps what it drains.
func drainChargedSet(
  _ charges: ChargeTable, _ value: Value, _ isKept: Bool, _ isCached: Bool = false
) throws -> ValueArray? {
  guard case .object(let object) = value else { return nil }
  if object.kind == .filteredSet {
    return try drainChargedFilter(charges, object.asFilteredSet, isKept)
  }
  let node = getValueNode(charges, value)
  let drained: ConvertibleSetValue?
  if object.kind == .setOperation {
    let set = object.asSetOperation
    drained = isChargedOperation(charges, set) ? set : nil
  } else if object.kind == .union {
    let set = object.asUnion
    drained = isChargedUnion(charges, set) ? set : nil
  } else if isCartesianProduct(object) && isCostedSet(charges, value) {
    drained = try getChargedProduct(charges, value)
  } else {
    drained = nil
  }
  guard let drained = drained else { return nil }
  let isApart = isCartesianProduct(drained) && isStreamedApart(.object(drained))
  let isNormalized = try isConvertedNormalizedLikeTlc(.object(drained))
  let sets = setTrace.sets
  sets?.push(value)
  let stream = try openChargedPart(charges, .object(drained))
  sets?.pop()
  let elements = try drainChargedStream(charges, stream)
  if let node = node { charges.secondary[node] += elements.length }
  if isCached { try normalizeElements(elements) }
  let set: SetValue
  if drained.kind == .setOperation || drained.kind == .union {
    set = createSortedSet(try sortUnlessNormalized(elements, isNormalized))
  } else if drained.kind == .recordSet && !isApart {
    set = try createSet(elements)
  } else {
    set = try createConvertedSet(elements, !isApart)
  }
  setNormalized(set, isNormalized)
  if isKept { drained.enumerated = set }
  return set.elements
}

// TLC's FcnLambdaValue#toFcnRcd streams its domain once, so a filter inside runs only once more.
func drainObservedDomain(_ charges: ChargeTable, _ domain: Value) throws -> ValueArray? {
  guard let product = try getChargedProduct(charges, domain) else { return nil }
  return try drainChargedStream(charges, try openChargedPart(charges, .object(product)))
}

func getProductStream(_ value: CartesianProduct, _ opened: OpenedStream?) throws -> ElementStream {
  guard let opened = opened, opened.kind != .cup else {
    return try openProductStream(value)
  }
  return opened
}
