/// tla-ts src/values.ts, lines 6696 to 6996.

func openChargedPart(_ charges: ChargeTable, _ value: Value) throws -> ChargedStream {
  let node =
    value.kind == nil || value.kind == .filteredSet || isPowerSet(value)
    ? nil : getValueNode(charges, value)
  let sets = setTrace.sets
  if case .object(let object) = value,
    object.kind == .setOperation || object.kind == .union,
    isKeptLikeTlc(object.asLazySet)
  {
    let part = try openPart(value)
    return node == nil ? PlainStream(part) : ChargedLeafStream(node: node!, part: part)
  }
  if case .object(let object) = value, object.kind == .filteredSet {
    let filterNode = try getChargedFilterNode(charges, object.asFilteredSet)
    if filterNode == nil {
      let keptNode = object.asFilteredSet.isCached ? getValueNode(charges, value) : nil
      return keptNode == nil
        ? PlainStream(try openPart(value))
        : ChargedLeafStream(node: keptNode!, part: try openPart(value))
    }
    sets?.push(value)
    if !isTlcEnumerable(object.asFilteredSet.base) { _ = try toFiniteSet(value) }
    let stream = ChargedFilterStream(
      node: filterNode!,
      set: object.asFilteredSet,
      base: try openChargedPart(charges, object.asFilteredSet.base))
    sets?.pop()
    return stream
  }
  if case .object(let object) = value, object.kind == .setOperation,
    object.asSetOperation.`operator` != .cup
  {
    sets?.push(value)
    let setOperation = object.asSetOperation
    let drawn = getDrawnSet(setOperation)
    let stream = ChargedSelectedStream(
      base: try openChargedPart(charges, drawn),
      other: drawn === setOperation.left ? setOperation.right : setOperation.left,
      isIntersection: setOperation.`operator` == .cap)
    sets?.pop()
    return stream
  }
  if case .object(let object) = value, object.kind == .setOperation,
    node != nil || isChargedOperation(charges, object.asSetOperation)
  {
    sets?.push(value)
    let setOperation = object.asSetOperation
    let stream = ChargedUnionStream(
      node: node,
      left: try openChargedPart(charges, setOperation.left),
      right: try openChargedPart(charges, setOperation.right))
    sets?.pop()
    return stream
  }
  if case .object(let object) = value, object.kind == .union,
    isChargedUnion(charges, object.asUnion)
  {
    sets?.push(value)
    let union = object.asUnion
    let base = try openChargedPart(charges, union.base)
    let part = try openNextChargedUnionPart(charges, union, base, 0)
    sets?.pop()
    return ChargedUnionedStream(node: node, union: union, base: base, part: part)
  }
  if case .object(let object) = value, isCartesianProduct(object),
    isUnkeptProduct(unsafeDowncast(object, to: CartesianProduct.self)),
    isCostedSet(charges, value)
  {
    sets?.push(value)
    let stream = try openChargedProduct(
      charges, unsafeDowncast(object, to: CartesianProduct.self), node)
    sets?.pop()
    return stream
  }
  let isSubset = isPowerSet(value)
  if isSubset, case .object(let object) = value, object.kind == .subset,
    let cost = object.asSubset.cost, cost.node != nil, cost.isConverted
  {
    return ChargedLeafStream(node: cost.node!, part: try openPart(value))
  }
  let part = try openPart(
    isSubset && value.object!.asLazySet.cost != nil
      ? .object(
        try convertTracedSubsetBase(
          unsafeDowncast(value.object!, to: PowerSetValue.self), charges))
      : value)
  return node == nil ? PlainStream(part) : ChargedLeafStream(node: node!, part: part)
}

// TLC's isEmpty asks S \cup T, S \cap T, S \ T or { x \in S : p(x) } for its first element, which opens its enumerator.
func isChargedEmpty(_ charges: ChargeTable?, _ value: Value) throws -> Bool {
  guard let charges, case .object(let object) = value else { return try isEmptySet(value) }
  try stopFirstAttempt()
  switch object.kind {
  case .setOperation:
    if !isChargedOperation(charges, object.asSetOperation) {
      return try isEmptyLikeTlc(charges, value)
    }
  case .filteredSet:
    if try getChargedFilterNode(charges, object.asFilteredSet) == nil {
      return try isEmptyLikeTlc(charges, value)
    }
  case .recordSet, .productSet, .functionSet:
    break
  case .union:
    if !isChargedUnion(charges, object.asUnion) {
      return try isEmptyLikeTlc(charges, value)
    }
  case .kSubset:
    return try hasNoKSubsets(object.asKSubset, charges)
  default:
    return try isEmptySet(value)
  }
  let sets = setTrace.sets
  sets?.push(value)
  let isEmpty =
    try object.kind == .setOperation || object.kind == .filteredSet || object.kind == .union
    ? getNextChargedElement(charges, try openChargedPart(charges, value)) == nil
    : object.kind == .functionSet
      ? !isChargedEmpty(charges, object.asFunctionSet.domain)
        && isChargedEmpty(charges, object.asFunctionSet.range)
      : hasChargedEmptySet(
        charges,
        object.kind == .recordSet ? object.asRecordSet.sets : object.asProductSet.factors)
  sets?.pop()
  return isEmpty
}

func isEmptyLikeTlc(_ charges: ChargeTable, _ value: Value) throws -> Bool {
  let sets = setTrace.sets
  sets?.push(value)
  try charges.chargeIsEmpty(value)
  let isEmpty = try isEmptySet(value)
  sets?.pop()
  return isEmpty
}

func hasChargedEmptySet(_ charges: ChargeTable, _ sets: ValueArray) throws -> Bool {
  for index in 0..<sets.length {
    if try isChargedEmpty(charges, sets[index]) { return true }
  }
  return false
}

func openChargedProduct(_ charges: ChargeTable, _ value: CartesianProduct, _ node: Int?) throws
  -> ChargedStream
{
  if try shouldCheckProductEmptiness() && isChargedEmpty(charges, .object(value)) {
    return emptyChargedStream
  }
  let stream = ChargedProductStream(
    node: node,
    costModel: node == nil ? nil : charges.getCostModel(node!),
    set: value,
    domain: ValueArray(),
    parts: [],
    current: ValueArray(),
    isDone: false)
  let count = try openProductParts(stream)
  for index in 0..<count {
    let part = try openChargedPart(charges, try getEnumerableComponent(value, index))
    let element = try getNextChargedElement(charges, part)
    if element == nil { return emptyChargedStream }
    stream.parts.append(part)
    stream.current.push(element!)
  }
  return stream
}

func restartChargedPart(_ charges: ChargeTable, _ stream: ChargedProductStream, _ index: Int) throws
{
  try resetChargedStream(charges, stream.parts[index])
  let element = try getNextChargedElement(charges, stream.parts[index])
  if let element {
    stream.current[index] = element
  } else {
    stream.isDone = true
  }
}

func resetChargedStream(_ charges: ChargeTable, _ stream: ChargedStream) throws {
  switch stream.kind {
  case .plain:
    try resetStream(unsafeDowncast(stream, to: PlainStream.self).part)
    return
  case .chargedLeaf:
    try resetStream(unsafeDowncast(stream, to: ChargedLeafStream.self).part)
    return
  case .chargedProduct:
    let product = unsafeDowncast(stream, to: ChargedProductStream.self)
    product.isDone = false
    for index in 0..<product.parts.count {
      try restartChargedPart(charges, product, index)
    }
    return
  case .chargedUnion:
    let union = unsafeDowncast(stream, to: ChargedUnionStream.self)
    try resetChargedStream(charges, union.left)
    try resetChargedStream(charges, union.right)
    return
  case .chargedSelected:
    let selected = unsafeDowncast(stream, to: ChargedSelectedStream.self)
    try resetChargedStream(charges, selected.base)
    return
  case .chargedFilter:
    let filter = unsafeDowncast(stream, to: ChargedFilterStream.self)
    try resetChargedStream(charges, filter.base)
    return
  case .chargedUnioned:
    let unioned = unsafeDowncast(stream, to: ChargedUnionedStream.self)
    try resetChargedStream(charges, unioned.base)
    unioned.part = try openNextChargedUnionPart(charges, unioned.union, unioned.base, 0)
  }
}

func getNextChargedElement(_ charges: ChargeTable, _ stream: ChargedStream) throws -> Value? {
  switch stream.kind {
  case .plain:
    return try getNextElement(unsafeDowncast(stream, to: PlainStream.self).part)
  case .chargedLeaf:
    let leaf = unsafeDowncast(stream, to: ChargedLeafStream.self)
    charges.secondary[leaf.node] += 1
    return try getNextElement(leaf.part)
  case .chargedProduct:
    let product = unsafeDowncast(stream, to: ChargedProductStream.self)
    if product.isDone { return nil }
    let elements = product.current.slice()
    if product.node != nil {
      charges.secondary[product.node!] += max(product.parts.count, 1)
    }
    product.isDone = product.parts.count == 0
    var index = product.parts.count - 1
    while index >= 0 && !product.isDone {
      let element = try getNextChargedElement(charges, product.parts[index])
      if element != nil {
        product.current[index] = element!
        break
      }
      if index == 0 {
        product.isDone = true
      } else {
        try restartChargedPart(charges, product, index)
      }
      index -= 1
    }
    let set = product.set
    return .object(
      setCostModel(
        set.kind == .functionSet
          ? createSortedFunction(product.domain, elements)
          : set.kind == .recordSet
            ? createNormalizedRecord(
              ValueArray(set.asRecordSet.names.map { .string($0) }), elements)
            : createTuple(elements),
        product.costModel))
  case .chargedUnion:
    let union = unsafeDowncast(stream, to: ChargedUnionStream.self)
    if union.node != nil { charges.secondary[union.node!] += 1 }
    return try getNextChargedElement(charges, union.left)
      ?? getNextChargedElement(charges, union.right)
  case .chargedSelected:
    return try getNextSelectedElement(
      charges, unsafeDowncast(stream, to: ChargedSelectedStream.self))
  case .chargedFilter:
    return try getNextFilteredElement(
      charges, unsafeDowncast(stream, to: ChargedFilterStream.self))
  case .chargedUnioned:
    return try getNextUnionedElement(
      charges, unsafeDowncast(stream, to: ChargedUnionedStream.self))
  }
}

func getNextSelectedElement(_ charges: ChargeTable, _ stream: ChargedSelectedStream) throws
  -> Value?
{
  while let element = try getNextChargedElement(charges, stream.base) {
    if try charges.isMember(element, stream.other) == stream.isIntersection { return element }
  }
  return nil
}

func getNextFilteredElement(_ charges: ChargeTable, _ stream: ChargedFilterStream) throws -> Value?
{
  while let element = try getNextChargedElement(charges, stream.base) {
    charges.secondary[stream.node] += 1
    if try stream.set.test(element, false) { return element }
  }
  return nil
}

// TLC's UnionValue enumerator recurses into the next set, and every frame charges as it returns.
func getNextUnionedElement(_ charges: ChargeTable, _ stream: ChargedUnionedStream) throws -> Value?
{
  var element: Value?
  var frames = 0
  while let part = stream.part, element == nil {
    element = try getNextChargedElement(charges, part)
    if element == nil {
      stream.part = try openNextChargedUnionPart(charges, stream.union, stream.base, 1)
    }
    if stream.part != nil { frames += 1 }
  }
  if stream.node != nil { charges.secondary[stream.node!] += frames }
  return element
}

func drainChargedStream(_ charges: ChargeTable, _ stream: ChargedStream) throws -> ValueArray {
  let elements = ValueArray()
  while let element = try getNextChargedElement(charges, stream) {
    try addBoundedElement(elements, element)
  }
  return elements
}
