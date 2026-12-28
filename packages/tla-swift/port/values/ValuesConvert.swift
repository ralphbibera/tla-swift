/// tla-ts src/values.ts, lines 5637 to 6012.

func describeNonSet(_ value: Value) throws -> String {
  "Expected a set but found \(try formatValue(value))"
}

func describeUnenumerableFilterBase(_ value: FilteredSetValue) throws -> String {
  "Attempted to enumerate { x \\in S : p(x) } when S:\n\(prettyPrint(try formatValue(value.base)))\nis not enumerable"
}

func describeUnenumerableSet(_ value: Value) throws -> String {
  "Attempted to enumerate the non-enumerable set \(try formatValue(value))"
}

func enumerateSet(
  _ value: Value, _ isBounded: Bool = true,
  _ getElements: ((Value) throws -> ElementList)? = nil, _ opened: OpenedStream? = nil
) throws
  -> ValueArray
{
  let getElements: (Value) throws -> ElementList =
    getElements
    ?? (isBounded
      ? getCollectedComponent
      : { value in .values(try getUnboundedElements(value)) })
  guard case .object(let object) = value else {
    throw try createAttemptError { try describeNonSet(value) }
  }
  let product = try getPredicatedProduct(object)
  if let product = product {
    // TLC's toSetEnum asks whether the parts are normalized before it draws from them, which sorts a set literal.
    let isApart = isStreamedApart(.object(product))
    let elements = try getPulledElements(try getProductStream(product, opened), isBounded)
    return isApart ? try sortLikeTlc(elements) : elements
  }
  switch object.kind {
  case .set:
    return object.asSet.elements
  case .mixedSet:
    if literalSort == .building {
      throw TlaEvaluationError("The set literal holds an unsorted set")
    }
    return try computeLikeTlcOnFailure(
      { (elements: ValueArray, _: Void) throws -> ValueArray in
        try sortConvertedLiteral(elements)
      },
      { (elements: ValueArray, _: Void) throws -> ValueArray in try sortLikeTlc(elements) },
      object.asMixedSet.elements, ())
  case .interval:
    if try getCardinality(value) > MAXIMUM_ARRAY_LENGTH {
      throw createAllocationError(try getCardinality(value))
    }
    return getDomainOfInterval(object.asInterval)
  case .subset:
    // TLC's SubsetValue#toSetEnum takes size() before it enumerates the base, so an overflow precedes the base's -maxSetSize failure.
    if try getSubsetBaseSize(object.asSubset) > MAXIMUM_ENUMERATED_SUBSET_BASE {
      throw try createAttemptError { try describeOverflow(value) }
    }
    let base = try getSubsetBase(object.asSubset)
    if BigInteger.powerOfTwo(base.length) > BigInteger(MAXIMUM_ARRAY_LENGTH) {
      throw TlaOutOfMemoryError()
    }
    let subsets = try getSortedSubsets(base, 0, base.length, object.asSubset.cost?.node)
    return ValueArray(subsets.map { .object($0) })
  case .kSubset:
    _ = try getCardinality(value)
    let set = object.asKSubset
    if let base = try getKSubsetBase(set) {
      let subsets = try getSortedSubsets(base, set.size, set.size, set.cost?.node)
      return ValueArray(subsets.map { .object($0) })
    }
    return ValueArray()
  case .functionSet:
    let set = object.asFunctionSet
    if shouldCheckProductEmptiness() {
      if try isEmptySet(value) { return ValueArray() }
    }
    if isOverriddenSet(set.domain) {
      throw try createAttemptError {
        try describeUnenumerableFunctionSet("domain D", set.domain)
      }
    }
    if set.domain.isObject && set.domain.kind == .interval {
      _ = try getEnumeratedDomainSize(set)
    }
    try markSortedSet(set.domain)
    let domain = try getFunctionDomain(set.domain)
    if (domain.length > 0 || isVersion174) && isOverriddenSet(set.range) {
      throw try createAttemptError {
        try describeUnenumerableFunctionSet("range R", set.range)
      }
    }
    if domain.length > 0 { try markSortedSet(set.range) }
    if isBounded && domain.length > 0 && isStreamedPastBound(set.range) {
      setTrace.sets?.pop()
      throw TlaSetBoundError(getSetBoundMessage())
    }
    let range: ElementList =
      domain.length == 0 ? .values(ValueArray()) : try getElements(set.range)
    let functions = try getCartesianProduct(
      domain.map { _ in range },
      isBounded,
      { combination in createSortedFunction(domain, combination) })
    let elements = setCostModels(functions, set.cost)
    return ValueArray(elements.map { .object($0) })
  case .recordSet:
    if shouldCheckProductEmptiness() {
      if try isEmptySet(value) { return ValueArray() }
    }
    let set = object.asRecordSet
    let fields = try getComponentElements(set, getElements, isBounded)
    let records: [FunctionValue] = try getCartesianProduct(
      fields,
      isBounded,
      { combination -> FunctionValue in
        createNormalizedRecord(ValueArray(set.names.map { .string($0) }), combination)
      })
    let elements = setCostModels(records, set.cost)
    return ValueArray(elements.map { .object($0) })
  case .productSet:
    if shouldCheckProductEmptiness() {
      if try isEmptySet(value) { return ValueArray() }
    }
    let set = object.asProductSet
    let factors = try getComponentElements(set, getElements, isBounded)
    let tuples = try getCartesianProduct(factors, isBounded, createTuple)
    let elements = setCostModels(tuples, set.cost)
    return ValueArray(elements.map { .object($0) })
  case .filteredSet:
    let set = object.asFilteredSet
    if !isSetValue(set.base) || isOverriddenSet(set.base) {
      throw try createAttemptError { try describeUnenumerableFilterBase(set) }
    }
    let isNormalized = try isConvertedNormalizedLikeTlc(value)
    let pass = try set.startPass?(true)
    let test: (Value) throws -> Bool
    if let testFromPass = pass?.test {
      test = testFromPass
    } else {
      test = try getPlainTest(set)
    }
    let kept = ValueArray()
    let setOpened: OpenedStream?
    if let opened = opened {
      setOpened = opened
    } else {
      setOpened = try openSetStream(set.base)
    }
    _ = try someOpenedElement(
      set.base, setOpened,
      { element in
        if !(try test(element)) { return false }
        if isBounded { try addBoundedElement(kept, element) } else { kept.push(element) }
        return false
      })
    _ = try pass?.end()
    return try sortUnlessNormalized(kept, isNormalized)
  case .union:
    return try enumerateUnion(object.asUnion, opened)
  case .setOperation:
    return try enumerateSetOperation(object.asSetOperation, opened)
  case .infiniteSet, .sequenceSet:
    throw try createAttemptError { try describeUnenumerableSet(value) }
  default:
    throw try createAttemptError { try describeNonSet(value) }
  }
}

func toFiniteSet(_ value: Value, _ isSortedRead: Bool? = nil) throws -> SetValue {
  if let object = value.object {
    if object.kind == .set { return object.asSet }
    if object.kind == .interval { return createSortedSet(try enumerateSet(value)) }
  }
  let lazy = value.object.flatMap { isLazySet($0) ? $0.asLazySet : nil }
  if let enumerated = lazy?.enumerated { return enumerated }
  return try convertSet(value, lazy, false, isSortedRead)
}

func sortConvertedSet(_ value: Value, _ elements: ValueArray) throws -> SetValue {
  do {
    return createSortedSet(try sortLikeTlc(elements))
  } catch let error as TlaEvaluationError {
    if value.isObject {
      if error.unsortedSet == nil { error.unsortedSet = value.object! }
    }
    throw error
  }
}

func convertSet(
  _ value: Value, _ lazy: ConvertibleSetValue?, _ isFramedAsOpened: Bool,
  _ isSortedRead: Bool? = nil
) throws -> SetValue {
  if literalSort != .none, let lazySet = lazy, try hasObservedPass(.object(lazySet)) {
    throw TlaEvaluationError("The set literal holds a filter")
  }
  if let lazySet = lazy, lazySet.kind == .filteredSet,
    lazySet.asFilteredSet.enumerateCompiled != nil
  {
    let compiled = try lazySet.asFilteredSet.enumerateCompiled!()
    lazySet.asFilteredSet.enumerateCompiled = nil
    if let compiled = compiled {
      lazySet.enumerated = compiled
      return compiled
    }
  }
  let sets = setTrace.sets
  if !isFramedAsOpened { sets?.push(value) }
  let isSorted: Bool
  if let isSortedRead = isSortedRead {
    isSorted = isSortedRead
  } else {
    isSorted = try isConvertedSortedLikeTlc(value)
  }
  let isNormalized = try isConvertedNormalizedLikeTlc(value)
  let getElements: ((Value) throws -> ElementList)? = isSorted ? nil : getUnsortedComponent
  let outerSort = literalSort
  literalSort = lazy?.kind == .mixedSet ? outerSort : .none
  let elements: ValueArray
  do {
    defer { literalSort = outerSort }
    elements =
      isFramedAsOpened
      ? try enumerateSet(value, true, getElements, try openOperandStream(value, false))
      : try enumerateSet(value, true, getElements)
  }
  if !isFramedAsOpened { sets?.pop() }
  let set = isSorted ? createSortedSet(elements) : try sortConvertedSet(value, elements)
  setNormalized(set, isNormalized)
  if let lazy = lazy { lazy.enumerated = set }
  return set
}

// TLC's toSetEnum frames a set only as its elements() opens it, which for [S -> T] sorts S.
func convertArgumentSet(_ value: Value, _ isSortedRead: Bool? = nil) throws -> SetValue {
  if let object = value.object,
    object.kind == .setOperation || object.kind == .union || object.kind == .recordSet
      || object.kind == .productSet
  {
    if setTrace.sets != nil && object.asLazySet.enumerated == nil {
      return try convertSet(value, object.asLazySet, true, isSortedRead)
    }
    return try toFiniteSet(value, isSortedRead)
  }
  return try toFiniteSet(value, isSortedRead)
}

// TLC's toSetEnum keeps nothing, so a filter inside runs again on the next conversion.
func toArgumentSet(_ value: Value, _ charged: ConvertibleSetValue?) throws -> SetValue {
  var isRepeated = false
  if let object = value.object, isLazySet(object), object.asLazySet.enumerated == nil {
    if try hasObservedPass(value) {
      isRepeated = true
    } else if try hasObservedFiniteCheck(value) {
      isRepeated = true
    }
  }
  if let object = value.object, object.kind == .filteredSet,
    let charges = object.asFilteredSet.charges
  {
    _ = try drainChargedSet(charges, value, true)
  }
  let set: SetValue
  if let charged = charged {
    set = try toChargedSet(charged, false, convertArgumentSet)
  } else {
    set = try convertArgumentSet(value)
  }
  if isRepeated { value.object!.asLazySet.enumerated = nil }
  return set
}

func getChargedSet(_ value: Value) -> ConvertibleSetValue? {
  guard case .object(let object) = value else { return nil }
  switch object.kind {
  case .subset, .kSubset, .functionSet, .recordSet, .productSet, .setOperation, .union:
    let set = object.asLazySet
    return set.cost?.isConverted == false ? set : nil
  default:
    return nil
  }
}

func getSetCharges(_ value: Value) -> ChargeTable? {
  guard case .object(let object) = value else { return nil }
  switch object.kind {
  case .subset, .kSubset, .functionSet, .recordSet, .productSet, .setOperation, .union:
    return object.asLazySet.cost?.charges
  default:
    return nil
  }
}

func isFiniteSetLikeTlc(_ value: Value) throws -> Bool {
  let isFinite = getChargedSet(value)?.cost?.charges.isFinite ?? isFiniteSet
  return try isFinite(value)
}

func hasSetCost(_ charges: ChargeTable, _ value: Value) -> Bool {
  getValueNode(charges, value) != nil || isCostedSet(charges, value)
}

func isCostedSet(_ charges: ChargeTable, _ value: Value) -> Bool {
  guard case .object(let object) = value else { return false }
  switch object.kind {
  case .subset, .kSubset, .functionSet, .recordSet, .productSet, .setOperation, .union:
    let cost = object.asLazySet.cost
    return cost != nil && (cost!.node != nil || !cost!.isConverted)
  case .filteredSet:
    return object.asFilteredSet.isCached && getValueNode(charges, value) != nil
  default:
    return false
  }
}

func normalizeElements(_ elements: ValueArray) throws {
  for index in 0..<elements.length { try normalizeDeeply(elements[index]) }
}

func listElements(_ value: ConvertibleSetValue) throws -> ValueArray {
  if isCartesianProduct(value) {
    return try getPulledElements(
      openProductStream(unsafeDowncast(value, to: CartesianProduct.self)), true)
  }
  let elements = ValueArray()
  let add: (Value) throws -> Bool = { element in
    try addBoundedElement(elements, element)
    return false
  }
  _ = try someOpenedElement(.object(value), try openSetStream(.object(value)), add, elements)
  return elements
}

func convertDeeplyNormalizedSet(_ value: ConvertibleSetValue, _ isSortedRead: Bool) throws
  -> SetValue
{
  let set = try toFiniteSet(.object(value), isSortedRead)
  try normalizeDeeply(.object(set))
  return set
}

func reconvertNormalizedSet(_ value: ConvertibleSetValue, _ isSortedRead: Bool) throws
  -> SetValue
{
  value.enumerated = nil
  let elements = try computeOnFailure(
    { (value: ConvertibleSetValue, _: Void) throws -> ValueArray in try listElements(value) },
    { (_: ConvertibleSetValue, _: Void) throws -> ValueArray in ValueArray() },
    value,
    ())
  try normalizeElements(elements)
  return try toFiniteSet(.object(value), isSortedRead)
}

// TLC's convertAndCache normalizes the elements in the order it lists them before it sorts the set, so an element fails before a comparison does.
func convertNormalizedSet(_ value: Value, _ isSortedRead: Bool? = nil) throws -> SetValue {
  if isDeeplyNormalizedSet(value), value.kind != .subset,
    value.object!.asLazySet.enumerated == nil
  {
    if !(try hasObservedPass(value)) {
      let isSorted: Bool
      if let isSortedRead = isSortedRead {
        isSorted = isSortedRead
      } else {
        isSorted = try isConvertedSortedLikeTlc(value)
      }
      return try computeOnFailure(
        convertDeeplyNormalizedSet, reconvertNormalizedSet, value.object!.asLazySet, isSorted)
    }
  }
  return try toFiniteSet(value, isSortedRead)
}

func toCachedSet(_ value: Value, _ isSortedRead: Bool? = nil) throws -> SetValue {
  if let object = value.object, object.kind == .filteredSet {
    let set = object.asFilteredSet
    if let charges = set.charges {
      _ = try drainChargedSet(charges, value, true)
    }
    let converted = try toFiniteSet(value)
    try markSorted(converted)
    set.isCached = true
    return converted
  }
  let set = try convertNormalizedSet(value, isSortedRead)
  cacheSet(value)
  try normalizeCachedSet(value)
  return set
}

func convertAndCacheReceiver(_ value: Value) throws -> SetValue {
  let charged = getChargedSet(value)
  if let charged = charged {
    return try toFramedSet(charged, true) { try toCachedSet($0, $1) }
  }
  return try toCachedSet(value)
}

// TLC's lazy sets give the set that toSetEnum builds their cost model, so enumerating it again charges them.
func toChargedFiniteSet(_ value: Value) throws -> SetValue {
  let charged = getChargedSet(value)
  guard let charged = charged else { return try toFiniteSet(value) }
  let cost = charged.cost
  let set = try toFramedSet(charged, false) { try toFiniteSet($0, $1) }
  if let cost = cost, let node = cost.node {
    cost.charges.values.set(set, node)
  }
  return set
}

// TLC's lazy sets convert and cache themselves to fingerprint or permute, so only the first conversion charges.
func convertAndCacheSet(_ value: Value) throws -> SetValue {
  let charged = getChargedSet(value)
  if let object = value.object, object.kind == .filteredSet,
    let charges = object.asFilteredSet.charges
  {
    _ = try drainChargedSet(charges, value, true)
  }
  let set: SetValue
  if let charged = charged {
    set = try toFramedSet(charged, true) { try toFiniteSet($0, $1) }
  } else {
    set = try convertNormalizedSet(value)
  }
  cacheSet(value)
  return set
}

// TLC frames a set as it sizes, compares or fingerprints it, but not as toSetEnum converts it.
func toFramedSet(_ value: ConvertibleSetValue, _ isCached: Bool, _ convert: SetConverter) throws
  -> SetValue
{
  let sets = setTrace.sets
  sets?.push(.object(value))
  let set = try toChargedSet(value, isCached, convert)
  sets?.pop()
  return set
}

func toChargedSet(_ value: ConvertibleSetValue, _ isCached: Bool, _ convert: SetConverter) throws
  -> SetValue
{
  // TLC's SetEnumValue#member scans an unsorted literal, so a literal whose sort charges a set stays unsorted.
  if literalSort != .none {
    throw TlaEvaluationError("The set literal holds a charged set")
  }
  guard let cost = value.cost, cost.isConverted == false else {
    return try convert(.object(value), nil)
  }
  // TLC reads whether the sets are normalized before it normalizes them.
  let isSortedRead = try isConvertedSortedLikeTlc(.object(value))
  try stopFirstAttempt()
  let set = try cost.charges.convertCharged(value, convert, isSortedRead, isCached)
  if isCached { cost.isConverted = true }
  return set
}
