/// tla-ts src/values.ts, lines 6091 to 6389.

func isPredicated(_ value: Value, _ matches: FilterPredicate? = nil) throws -> Bool {
  guard case .object(let object) = value else { return false }
  switch object.kind {
  case .filteredSet:
    let set = object.asFilteredSet
    return try !set.isCached
      && (matches == nil || matches!(set) || isPredicated(set.base, matches))
  case .setOperation:
    let set = object.asSetOperation
    return try set.hasFilter && !set.isCached
      && (isPredicated(set.left, matches) || isPredicated(set.right, matches))
  case .union:
    let set = object.asUnion
    let base = set.base
    return try !set.isCached
      && (isEnumeratedSet(base)
        ? hasPredicatedSet(base.object!.listedElements, matches)
        : isPredicated(base, matches))
  case .functionSet, .recordSet, .productSet:
    return try isPredicatedProduct(unsafeDowncast(object, to: CartesianProduct.self), matches)
  default:
    return false
  }
}

func isPredicatedProduct(_ value: CartesianProduct, _ matches: FilterPredicate? = nil) throws
  -> Bool
{
  return try value.hasFilter && !value.isCached && value.enumerated == nil
    && (value.kind == .functionSet
      ? isPredicated(value.asFunctionSet.domain, matches)
        || isPredicated(value.asFunctionSet.range, matches)
      : hasPredicatedSet(
        value.kind == .recordSet ? value.asRecordSet.sets : value.asProductSet.factors, matches))
}

func hasPredicatedSet(_ sets: ValueArray, _ matches: FilterPredicate? = nil) throws -> Bool {
  for index in 0..<sets.length {
    if try isPredicated(sets[index], matches) { return true }
  }
  return false
}

func isObservedFilter(_ value: FilteredSetValue) -> Bool {
  value.isPassObserved
}

func hasObservedPass(_ value: Value) throws -> Bool {
  try isPredicated(value, isObservedFilter)
}

func createFunctionSet(_ domain: Value, _ range: Value, _ cost: SetCost?) throws
  -> FunctionSetValue
{
  let hasFilter = try isPredicated(domain) || isPredicated(range)
  return FunctionSetValue(domain, range, hasFilter, cost)
}

func createRecordSet(_ names: [TlaString], _ sets: ValueArray, _ cost: SetCost?) throws
  -> RecordSetValue
{
  RecordSetValue(names, sets, try hasPredicatedSet(sets), cost)
}

func createProductSet(_ factors: ValueArray, _ cost: SetCost?) throws -> ProductSetValue {
  ProductSetValue(factors, try hasPredicatedSet(factors), cost)
}

func createSetOperation(
  _ `operator`: SetOperator, _ left: Value, _ right: Value, _ cost: SetCost?
) throws -> SetOperationValue {
  let hasFilter = try isPredicated(left) || isPredicated(right)
  return SetOperationValue(`operator`, left, right, hasFilter, cost)
}

func createUnion(_ base: Value, _ cost: SetCost?) -> UnionValue {
  UnionValue(base, cost)
}

func getPredicatedProduct(_ value: ObjectValue) throws -> CartesianProduct? {
  guard isCartesianProduct(value) else { return nil }
  let product = unsafeDowncast(value, to: CartesianProduct.self)
  return try isPredicatedProduct(product) ? product : nil
}

func getPlainTest(_ value: FilteredSetValue) throws -> (Value) throws -> Bool {
  { element in try value.test(element, false) }
}

func getEnumeratedDomain(_ domain: Value) throws -> ValueArray {
  var repeatedDomain: ConvertibleSetValue? = nil
  if case .object(let object) = domain, isLazySet(object), object.asLazySet.enumerated == nil,
    try hasObservedPass(domain)
  {
    repeatedDomain = object.asLazySet
  }
  let elements = try getFunctionDomain(domain)
  if let repeatedDomain { repeatedDomain.enumerated = nil }
  return elements
}

func getChargedDomain(_ domain: Value) throws -> ValueArray {
  if let charged = getChargedSet(domain) {
    return try getFunctionDomain(.object(try toArgumentSet(domain, charged)))
  }
  return try getEnumeratedDomain(domain)
}

func openProductParts(_ stream: ProductParts) throws -> Int {
  let value = stream.set
  if value.kind == .recordSet { return value.asRecordSet.sets.length }
  if value.kind == .productSet { return value.asProductSet.factors.length }
  let set = value.asFunctionSet
  if isOverriddenSet(set.domain) {
    throw try createAttemptError { try describeUnenumerableFunctionSet("domain D", set.domain) }
  }
  if stream.isCharged {
    stream.domain = try getChargedDomain(set.domain)
  } else {
    stream.domain = try getEnumeratedDomain(set.domain)
  }
  if (stream.domain.length > 0 || isVersion174) && isOverriddenSet(set.range) {
    throw try createAttemptError { try describeUnenumerableFunctionSet("range R", set.range) }
  }
  return stream.domain.length
}

// TLC's elements() checks that the set has an element and reads the first element of each component, which nextElement continues.
func openProductStream(_ value: CartesianProduct) throws -> ElementStream {
  if try shouldCheckProductEmptiness() && isEmptySet(.object(value)) { return emptyStream }
  let stream = ProductStream(
    set: value, costModel: getElementCostModel(value.cost), domain: ValueArray(), parts: [],
    current: ValueArray(), isDone: false)
  let count = try openProductParts(stream)
  for index in 0..<count {
    let part = try openPart(try getEnumerableComponent(value, index))
    guard let element = try getNextElement(part) else { return emptyStream }
    stream.parts.append(part)
    stream.current.push(element)
  }
  return stream
}

func openPart(_ value: Value) throws -> ElementStream {
  guard case .object(let object) = value else { return try openListPart(value) }
  if object.kind == .interval {
    return IntervalStream(low: object.asInterval.low, high: object.asInterval.high)
  }
  let sets = setTrace.sets
  if object.kind == .filteredSet && !isCachedSet(object) {
    let set = object.asFilteredSet
    sets?.push(value)
    if !isTlcEnumerable(set.base) { _ = try toFiniteSet(.object(set)) }
    let base = try openPart(set.base)
    let pass = try set.startPass?(false)
    let test: (Value) throws -> Bool
    if let pass {
      test = pass.test
    } else {
      test = try getPlainTest(set)
    }
    let stream = FilterStream(set: set, base: base, test: test, end: pass?.end)
    sets?.pop()
    return stream
  }
  if object.kind == .union && !isCachedSet(object) {
    return try openStreamedPart(object.asUnion)
  }
  if object.kind == .setOperation, try isPredicated(value) {
    if try hasObservedPass(value) || setTrace.sets != nil {
      return try openStreamedPart(object.asSetOperation)
    }
    return try computeLikeTlcOnFailure(
      { (value: Value, _: Void) in try openListPart(value) },
      { (value: Value, _: Void) in try openStreamedPart(value.object!.asSetOperation) },
      value, ())
  }
  if isCartesianProduct(object) {
    let product = unsafeDowncast(object, to: CartesianProduct.self)
    if try isPredicatedProduct(product)
      || (product.enumerated == nil && isStreamedPastBound(value))
    {
      sets?.push(value)
      let stream = try openProductStream(product)
      sets?.pop()
      return stream
    }
  }
  let shared = try shareSubsetBase(value)
  if shared === value && isPowerSet(value) && value.object!.asLazySet.enumerated != nil {
    return ListStream(value.object!.asLazySet.enumerated!.elements)
  }
  if isPowerSet(value) && isStreamedPastBound(shared) {
    if let subsets = try getLazySubsets(shared, getMaximumSetSize()) {
      return SubsetStream(subsets)
    }
  }
  return try openListPart(shared)
}

func openListPart(_ value: Value) throws -> ElementStream {
  try markSortedSet(value)
  let elements: ValueArray
  if case .object(let object) = value, object.kind == .set {
    elements = object.asSet.elements
  } else {
    elements = try getStreamedElements(value)
  }
  return ListStream(elements)
}

func openStreamedPart(_ value: ConvertibleSetValue) throws -> ElementStream {
  let sets = setTrace.sets
  sets?.push(.object(value))
  let stream: ElementStream
  if value.kind == .union {
    stream = try openUnionPart(value.asUnion)
  } else {
    stream = try openOperationPart(value.asSetOperation)
  }
  sets?.pop()
  return stream
}

func openOperationPart(_ value: SetOperationValue) throws -> ElementStream {
  if value.`operator` == .cup {
    if !isTlcEnumerable(value.left) || !isTlcEnumerable(value.right) {
      _ = try toFiniteSet(.object(value))
    }
    return ConcatenatedStream(left: try openPart(value.left), right: try openPart(value.right))
  }
  let isLeftDrawn = value.`operator` == .minus || isTlcEnumerable(value.left)
  let drawn = isLeftDrawn ? value.left : value.right
  if !isTlcEnumerable(drawn) { _ = try toFiniteSet(.object(value)) }
  return SelectedStream(
    base: try openPart(drawn),
    other: isLeftDrawn ? value.right : value.left,
    isIntersection: value.`operator` == .cap)
}

func openNextUnionPart(
  _ value: UnionValue, _ base: ElementStream, _ index: Int
) throws -> ElementStream? {
  guard let set = try getNextElement(base) else { return nil }
  return try openPart(try getUnionSet(set, index, value))
}

func openUnionPart(_ value: UnionValue) throws -> UnionedStream {
  if !isTlcEnumerable(value.base) {
    throw try createAttemptError { try describeUnenumerableUnion(value) }
  }
  let base = try openPart(value.base)
  let part = try openNextUnionPart(value, base, 0)
  return UnionedStream(union: value, base: base, part: part)
}

func restartPart(_ stream: ProductStream, _ index: Int) throws {
  try resetStream(stream.parts[index])
  let element = try getNextElement(stream.parts[index])
  if let element {
    stream.current[index] = element
  } else {
    stream.isDone = true
  }
}

func resetStream(_ stream: ElementStream) throws {
  switch stream.kind {
  case .interval:
    let interval = unsafeDowncast(stream, to: IntervalStream.self)
    interval.next = interval.low
    return
  case .list:
    unsafeDowncast(stream, to: ListStream.self).position = 0
    return
  case .subsets:
    unsafeDowncast(stream, to: SubsetStream.self).position = 0
    return
  case .filter:
    let filter = unsafeDowncast(stream, to: FilterStream.self)
    try resetStream(filter.base)
    let pass = try filter.set.startPass?(false)
    let test: (Value) throws -> Bool
    if let pass {
      test = pass.test
    } else {
      test = try getPlainTest(filter.set)
    }
    filter.test = test
    filter.end = pass?.end
    return
  case .product:
    let product = unsafeDowncast(stream, to: ProductStream.self)
    product.isDone = false
    for index in 0..<product.parts.count {
      try restartPart(product, index)
    }
    return
  case .concatenated:
    let concatenated = unsafeDowncast(stream, to: ConcatenatedStream.self)
    try resetStream(concatenated.left)
    try resetStream(concatenated.right)
    return
  case .selected:
    try resetStream(unsafeDowncast(stream, to: SelectedStream.self).base)
    return
  case .unioned:
    let unioned = unsafeDowncast(stream, to: UnionedStream.self)
    try resetStream(unioned.base)
    unioned.part = try openNextUnionPart(unioned.union, unioned.base, 0)
  case .cup:
    return
  }
}
