/// tla-ts src/values.ts, lines 6391 to 6694.

func getNextElement(_ stream: ElementStream) throws -> Value? {
  switch stream.kind {
  case .interval:
    let interval = unsafeDowncast(stream, to: IntervalStream.self)
    if interval.next > interval.high { return nil }
    let next = interval.next
    interval.next += 1
    return .number(next)
  case .list:
    let list = unsafeDowncast(stream, to: ListStream.self)
    if list.position < list.elements.length {
      let element = list.elements[list.position]
      list.position += 1
      return element
    }
    return nil
  case .subsets:
    let subsets = unsafeDowncast(stream, to: SubsetStream.self)
    if subsets.position < getLazySubsetCount(subsets.subsets) {
      let element = getLazySubsetAt(subsets.subsets, subsets.position)
      subsets.position += 1
      return .object(element)
    }
    return nil
  case .filter:
    let filter = unsafeDowncast(stream, to: FilterStream.self)
    while let element = try getNextElement(filter.base) {
      if try filter.test(element) { return element }
    }
    _ = try filter.end?()
    return nil
  case .product:
    let product = unsafeDowncast(stream, to: ProductStream.self)
    if product.isDone { return nil }
    let elements = product.current.slice()
    product.isDone = product.parts.count == 0
    var index = product.parts.count - 1
    while index >= 0 && !product.isDone {
      let element = try getNextElement(product.parts[index])
      if let element = element {
        product.current[index] = element
        break
      }
      if index == 0 {
        product.isDone = true
      } else {
        try restartPart(product, index)
      }
      index -= 1
    }
    let set = product.set
    let function: FunctionValue
    if set.kind == .functionSet {
      function = createSortedFunction(product.domain, elements)
    } else if set.kind == .recordSet {
      function = createNormalizedRecord(
        ValueArray(set.asRecordSet.names.map { .string($0) }), elements)
    } else {
      function = createTuple(elements)
    }
    return .object(setCostModel(function, product.costModel))
  case .concatenated:
    let concatenated = unsafeDowncast(stream, to: ConcatenatedStream.self)
    if let element = try getNextElement(concatenated.left) { return element }
    return try getNextElement(concatenated.right)
  case .selected:
    let selected = unsafeDowncast(stream, to: SelectedStream.self)
    while let element = try getNextElement(selected.base) {
      if try isElementOf(element, selected.other) == selected.isIntersection { return element }
    }
    return nil
  case .unioned:
    let unioned = unsafeDowncast(stream, to: UnionedStream.self)
    while unioned.part != nil {
      let element = try getNextElement(unioned.part!)
      if let element = element { return element }
      unioned.part = try openNextUnionPart(unioned.union, unioned.base, 1)
    }
    return nil
  case .cup:
    preconditionFailure()
  }
}

func somePulledElement(_ stream: ElementStream, _ visit: (Value) throws -> Bool) throws -> Bool {
  while let element = try getNextElement(stream) {
    if try visit(element) { return true }
  }
  return false
}

func getValueNode(_ charges: ChargeTable, _ value: Value) -> Int? {
  guard case .object(let object) = value else { return nil }
  switch object.kind {
  case .subset, .kSubset, .functionSet, .recordSet, .productSet, .setOperation, .union:
    return object.asLazySet.cost?.node
  case .set:
    return charges.values.get(object) ?? object.asSet.costNode
  default:
    return charges.values.get(object)
  }
}

func hasUnsizedOperation(_ value: Value) throws -> Bool {
  if !isTlcEnumerable(value) { return true }
  guard case .object(let object) = value else { return false }
  switch object.kind {
  case .mixedSet:
    return !isNormalizedSet(object)
  case .setOperation, .union:
    return !isKeptLikeTlc(object.asLazySet)
  case .functionSet, .recordSet, .productSet:
    let product = unsafeDowncast(object, to: CartesianProduct.self)
    if !isUnkeptProduct(product) { return false }
    return try hasUnsizedComponent(product)
  case .subset:
    let set = object.asSubset
    if set.cost?.isConverted != false { return false }
    if try isPredicated(set.base) { return true }
    return try hasUnsizedOperation(set.base)
  case .kSubset:
    let set = object.asKSubset
    if try isPredicated(set.base) { return true }
    if try hasUnsizedOperation(set.base) { return true }
    return try hasObservedFiniteCheck(set.base)
  default:
    return false
  }
}

func isUnkeptProduct(_ value: CartesianProduct) -> Bool {
  !value.isCached && !isKeptLikeTlc(value)
}

func hasUnsizedComponent(_ value: CartesianProduct) throws -> Bool {
  if value.kind == .functionSet {
    let set = value.asFunctionSet
    if try hasUnsizedOperation(set.domain) { return true }
    return try hasUnsizedOperation(set.range)
  }
  let sets = value.kind == .recordSet ? value.asRecordSet.sets : value.asProductSet.factors
  return try sets.some(hasUnsizedOperation)
}

func getStreamableProduct(_ value: ObjectValue) throws -> CartesianProduct? {
  guard isCartesianProduct(value) else { return nil }
  let product = unsafeDowncast(value, to: CartesianProduct.self)
  if try isPredicatedProduct(product) { return product }
  if try hasUnsizedOperation(.object(value)) { return product }
  return nil
}

func getChargedProduct(_ charges: ChargeTable, _ value: Value) throws -> CartesianProduct? {
  let product = value.isObject ? try getStreamableProduct(value.object!) : nil
  if let product = product, hasChargedParts(charges, product) { return product }
  return nil
}

func hasChargedParts(_ charges: ChargeTable, _ product: CartesianProduct) -> Bool {
  if product.kind == .functionSet {
    return isChargedPart(charges, product.asFunctionSet.range)
  }
  let sets = product.kind == .recordSet ? product.asRecordSet.sets : product.asProductSet.factors
  for index in 0..<sets.length {
    if !isChargedPart(charges, sets[index]) { return false }
  }
  return true
}

func getDrawnSet(_ value: SetOperationValue) -> Value {
  value.`operator` == .minus || isTlcEnumerable(value.left) ? value.left : value.right
}

func isKeptLikeTlc(_ value: ConvertibleSetValue) -> Bool {
  value.enumerated != nil && value.cost?.isConverted != false
}

func isChargedOperation(_ charges: ChargeTable, _ value: SetOperationValue) -> Bool {
  if isKeptLikeTlc(value) { return false }
  if value.`operator` != .cup {
    let drawn = getDrawnSet(value)
    return isTlcEnumerable(drawn) && isChargedPart(charges, drawn)
  }
  return isCostedSet(charges, .object(value))
    && isTlcEnumerable(value.left)
    && isTlcEnumerable(value.right)
    && !isBeyondSetBound(value.left)
    && !isBeyondSetBound(value.right)
    && isChargedPart(charges, value.left)
    && isChargedPart(charges, value.right)
}

func isChargedUnion(_ charges: ChargeTable, _ value: UnionValue) -> Bool {
  if isKeptLikeTlc(value) { return false }
  if !isCostedSet(charges, .object(value)) || !isTlcEnumerable(value.base) { return false }
  if !isEnumeratedSet(value.base) { return isChargedPart(charges, value.base) }
  let sets = value.base.object!.listedElements
  for index in 0..<sets.length {
    if !isTlcEnumerable(sets[index]) { return true }
    if !isChargedPart(charges, sets[index]) { return false }
  }
  return true
}

func isChargedPart(_ charges: ChargeTable, _ value: Value) -> Bool {
  guard case .object(let object) = value else { return true }
  if object.kind == .union {
    let set = object.asUnion
    return set.cost?.isConverted != false || isChargedUnion(charges, set)
  }
  if object.kind == .setOperation {
    let set = object.asSetOperation
    return isKeptLikeTlc(set) || isChargedOperation(charges, set)
  }
  if object.kind != .functionSet && object.kind != .recordSet && object.kind != .productSet {
    return true
  }
  let product = unsafeDowncast(object, to: CartesianProduct.self)
  return !isCostedSet(charges, value) || !isUnkeptProduct(product)
    || hasChargedParts(charges, product)
}

func isChargedBase(_ charges: ChargeTable, _ value: Value) throws -> Bool {
  guard case .object(let object) = value else { return false }
  if object.kind == .filteredSet || isPowerSet(value) { return true }
  if object.kind == .setOperation {
    return isChargedOperation(charges, object.asSetOperation)
  }
  if object.kind == .union {
    return isChargedUnion(charges, object.asUnion)
  }
  return try getChargedProduct(charges, value) != nil
}

func getChargedFilterNode(_ charges: ChargeTable, _ value: FilteredSetValue) throws -> Int? {
  if isCachedSet(value) { return nil }
  if !(try isChargedBase(charges, value.base)) { return nil }
  return getValueNode(charges, .object(value))
}

func openNextChargedUnionPart(
  _ charges: ChargeTable, _ union: UnionValue, _ base: ChargedStream,
  _ index: Int
) throws -> ChargedStream? {
  guard let set = try getNextChargedElement(charges, base) else { return nil }
  return try openChargedPart(charges, try getUnionSet(set, index, union))
}
