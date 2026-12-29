/// tla-ts src/coverage.ts

enum BoundKind { case normalized, streamed, drained }

/// ListedBound | DrainedBound
struct ChargedBound {
  let kind: BoundKind
  let value: Value
  let elements: BoundElements
}

func createIntersectionEnumerator(_ coverage: ChargeTable, _ set: SetOperationValue) throws
  -> ChargedEnumerator?
{
  if set.cost?.isConverted != false || isReducibleSet(set.left) { return nil }
  let isDifference = set.`operator` == .minus
  if !isDifference && isReducibleSet(set.right) { return nil }
  let drawn = getDrawnSet(set)
  let other = drawn === set.left ? set.right : set.left
  if !hasKnownSize(other) { return nil }
  guard let enumerator = try getSetEnumerator(coverage, drawn) else { return nil }
  let subsets = try getLazySubsets(drawn)
  let elements = subsets == nil ? try getStreamedElements(drawn) : nil
  var position = 0
  return ChargedEnumerator(
    next: {
      while try enumerator.next() {
        let element =
          subsets == nil ? elements![position] : Value.object(getLazySubsetAt(subsets!, position))
        position += 1
        if try coverage.isMember(element, other) != isDifference { return true }
      }
      return false
    },
    reset: {
      try enumerator.reset()
      position = 0
    })
}

func createOperationEnumerator(_ coverage: ChargeTable, _ set: ConvertibleSetValue, _ size: Int?)
  throws -> ChargedEnumerator?
{
  if set.kind == .union { return try createUnionOfSetsEnumerator(coverage, set.asUnion) }
  let operation = set.asSetOperation
  return operation.`operator` == .cup
    ? try createUnionEnumerator(coverage, operation, size)
    : try createIntersectionEnumerator(coverage, operation)
}

func createEnumerator(_ coverage: ChargeTable, _ set: Value, _ size: Int, _ isNormalized: Bool)
  throws -> ChargedEnumerator
{
  let node = getValueNode(coverage, set)
  if isPowerSet(set), case .object(let object) = set {
    let powerSet = unsafeDowncast(object, to: PowerSetValue.self)
    if object.kind == .subset, let cost = powerSet.cost, cost.isConverted {
      return createListEnumerator(coverage, cost.node, size)
    }
    _ = try convertSubsetBase(powerSet, coverage)
    return createListEnumerator(coverage, nil, size)
  }
  if case .object(let object) = set, !isNormalized && object.kind == .filteredSet {
    return createListEnumerator(
      coverage, object.asFilteredSet.isCached ? node : nil, size)
  }
  let operation: ChargedEnumerator?
  if case .object(let object) = set,
    object.kind == .setOperation || object.kind == .union
  {
    operation = try createOperationEnumerator(
      coverage, object.asLazySet, isNormalized ? nil : size)
  } else {
    operation = nil
  }
  let elements: ChargedEnumerator?
  if let operation = operation {
    elements = operation
  } else {
    elements = try createProductSetEnumerator(coverage, set, size)
  }
  guard let elements = elements else { return createListEnumerator(coverage, node, size) }
  if !isNormalized { return elements }
  var count = 0
  while try elements.next() { count += 1 }
  if let node = node { coverage.secondary[node] += count }
  return createListEnumerator(coverage, node, size)
}

// TLC's isSubsetEq draws elements until one isn't a member, or once past the end.
func isChargedSubset(_ coverage: ChargeTable, _ set: Value, _ superset: Value) throws -> Bool {
  if let result = try isStreamedSubset(coverage, set, superset) { return result }
  let drawn = try shareSubsetBase(set, coverage)
  let draws: ChargedEnumerator?
  if drawn === set {
    draws = try openEnumerator(coverage, drawn, try getKnownSize(drawn))
  } else {
    draws = nil
  }
  let hasMissing = try someStreamedElement(drawn) { element in
    if let draws = draws { _ = try draws.next() }
    return !(try coverage.isMember(element, superset))
  }
  if !hasMissing {
    if let draws = draws { _ = try draws.next() }
  }
  return !hasMissing
}

func getSetEnumerator(_ coverage: ChargeTable, _ set: Value) throws -> ChargedEnumerator? {
  let sets = setTrace.sets
  sets?.push(set)
  var isOperation = false
  if case .object(let object) = set,
    object.kind == .setOperation || object.kind == .union,
    object.asLazySet.cost?.isConverted == false
  {
    isOperation = true
  }
  let size: Int?
  if isOperation {
    size = nil
  } else {
    size = try getKnownSize(set)
  }
  let enumerator: ChargedEnumerator?
  if isOperation {
    enumerator = try createOperationEnumerator(coverage, set.object!.asLazySet, nil)
  } else if size == nil {
    enumerator = nil
  } else {
    enumerator = try createEnumerator(coverage, set, size!, false)
  }
  sets?.pop()
  return enumerator
}

func chargeSetEnumeration(_ coverage: ChargeTable, _ set: ConvertibleSetValue) throws -> Bool {
  if try drainChargedSet(coverage, .object(set), true) != nil { return true }
  if set.kind == .subset {
    if (try getKnownSize(set.asSubset.base)) != nil {
      _ = try getCardinality(.object(set))
    }
  }
  let productSize = isCartesianProduct(set) ? getStreamedSize(.object(set)) : nil
  let enumerator: ChargedEnumerator?
  if productSize == nil {
    enumerator = try getSetEnumerator(coverage, .object(set))
  } else {
    enumerator = try createProductSetEnumerator(coverage, .object(set), productSize)
  }
  guard let enumerator = enumerator else { return false }
  let limit = isPowerSet(.object(set)) ? Int.max : getMaximumSetSize()
  var size = 0
  while try enumerator.next() {
    if size == limit { return true }
    size += 1
  }
  let node = getValueNode(coverage, .object(set))
  if let node = node { coverage.secondary[node] += size }
  return true
}

func getUnenumerableComponents(_ set: Value) -> ValueArray? {
  guard case .object(let object) = set,
    object.kind == .recordSet || object.kind == .productSet
  else { return nil }
  let components = object.kind == .recordSet ? object.asRecordSet.sets : object.asProductSet.factors
  return components.some { !isTlcEnumerable($0) || getUnenumerableComponents($0) != nil }
    ? components : nil
}

// TLC's SetOfRcdsValue and SetOfTuplesValue enumerators draw the first element of each component until one isn't Enumerable.
func isChargedUnenumerable(_ coverage: ChargeTable, _ set: Value) throws -> Bool {
  guard let components = getUnenumerableComponents(set) else { return false }
  if try computeOnFailure(
    { charges, value in try isChargedEmpty(charges, value) },
    { _, _ in true }, coverage, set)
  {
    return true
  }
  for component in components {
    if !isTlcEnumerable(component) { break }
    if try isChargedUnenumerable(coverage, component) { break }
    let size: Int
    if let drawn = try getComponentDrawCount(component) {
      size = drawn
    } else {
      size = try getCardinality(component)
    }
    _ = try createEnumerator(coverage, component, size, false).next()
  }
  return true
}

func getDrawSize(_ component: Value) throws -> Int {
  if let drawn = try getComponentDrawCount(component) { return drawn }
  return try getCardinality(component)
}

// TLC's SetOfRcdsValue and SetOfTuplesValue enumerators draw the first element of each component until one fails to normalize.
func chargeNormalizingDraws(_ coverage: ChargeTable, _ set: Value) throws {
  guard case .object(let object) = set,
    object.kind == .recordSet || object.kind == .productSet
  else { return }
  let components = object.kind == .recordSet ? object.asRecordSet.sets : object.asProductSet.factors
  for component in components {
    let size: Int? = try computeOnFailure(
      { component, _ in try getDrawSize(component) },
      { _, _ in nil },
      component,
      ())
    if size == nil { return try chargeNormalizingDraws(coverage, component) }
    _ = try createEnumerator(coverage, component, size!, false).next()
  }
}

func chargeFailedConversion(_ coverage: ChargeTable, _ set: ConvertibleSetValue) throws -> Bool {
  if set.kind == .functionSet {
    let domain = getChargedSet(set.asFunctionSet.domain)
    if let domain = domain {
      let sets = setTrace.sets
      sets?.push(.object(set))
      _ = try isChargedEmpty(coverage, .object(set))
      _ = try chargeSetEnumeration(coverage, domain)
      sets?.pop()
    }
  }
  try chargeNormalizingDraws(coverage, .object(set))
  return true
}

func convertCharged(
  _ coverage: ChargeTable, _ set: ConvertibleSetValue, _ convert: SetConverter,
  _ isSortedRead: Bool, _ isCached: Bool
) throws -> SetValue {
  if isPowerSet(.object(set)) {
    let powerSet = unsafeDowncast(set, to: PowerSetValue.self)
    if set.kind == .kSubset { _ = try chargeSize(coverage, .object(set)) }
    // TLC's SubsetValue#toSetEnum sizes SUBSET S before its elements() sizes S again.
    let isSmall: Bool
    if set.kind == .kSubset {
      isSmall = true
    } else {
      isSmall =
        try getSubsetBaseSize(
          powerSet.asSubset, isVersion174 ? .v174 : .master, coverage)
        <= maximumEnumeratedSubsetBase
    }
    if isSmall {
      set.enumerated = try toFiniteSet(try shareSubsetBase(.object(set), coverage))
    }
    let node = set.cost?.node
    // TLC charges the subsets before it normalizes them, which can fail.
    if let node = node {
      coverage.secondary[node] += try toFiniteSet(.object(set)).elements.length
    }
    return try convert(.object(set), isSortedRead)
  }
  var isEnumerated = try drainChargedSet(coverage, .object(set), true, isCached) != nil
  if !isEnumerated {
    if isCartesianProduct(set) {
      isEnumerated = try computeOnFailure(
        chargeSetEnumeration, chargeFailedConversion, coverage, set)
    } else {
      isEnumerated = try chargeSetEnumeration(coverage, set)
    }
  }
  if isEnumerated { return try convert(.object(set), isSortedRead) }
  _ = try isChargedUnenumerable(coverage, .object(set))
  let converted = try convert(.object(set), isSortedRead)
  let size = converted.elements.length
  let node = getValueNode(coverage, .object(set))
  var hasUnknownDomain = false
  if set.kind == .functionSet {
    hasUnknownDomain = (try getKnownSize(set.asFunctionSet.domain)) == nil
  }
  let draws: ChargedEnumerator?
  if hasUnknownDomain {
    draws = nil
  } else {
    draws = try createProductSetEnumerator(coverage, .object(set), size)
  }
  guard let draws = draws else { return converted }
  for _ in 0...size { _ = try draws.next() }
  if let node = node { coverage.secondary[node] += size }
  return converted
}

func chargeIsEmpty(_ coverage: ChargeTable, _ set: Value) throws {
  let size = try getKnownSize(set)
  if let size = size {
    _ = try createEnumerator(coverage, set, size, false).next()
  }
}

// TLC's UnionValue#isFinite enumerates the sets it unites, and the set of functions, records, tuples or sequences asks isEmpty of each component it finds finite.
func chargeIsFinite(_ coverage: ChargeTable, _ set: Value) throws -> Bool {
  let sets = setTrace.sets
  sets?.push(set)
  let isFinite = try chargeFiniteCheck(coverage, set)
  sets?.pop()
  return isFinite
}

func chargeFiniteCheck(_ coverage: ChargeTable, _ set: Value) throws -> Bool {
  guard case .object(let object) = set else { return try isFiniteSet(set) }
  switch object.kind {
  case .union:
    let union = object.asUnion
    if !isTlcEnumerable(union.base) { return try isFiniteSet(set) }
    try stopFirstAttempt()
    let isEveryFinite = try everyChargedElement(coverage, union.base) {
      element in try chargeIsFinite(coverage, element)
    }
    if let isEveryFinite = isEveryFinite { return isEveryFinite }
    let elements = try getStreamedElements(union.base)
    let enumerator = try createEnumerator(coverage, union.base, elements.length, false)
    for index in 0..<elements.length {
      _ = try enumerator.next()
      if !(try chargeIsFinite(coverage, elements[index])) { return false }
    }
    _ = try enumerator.next()
    return true
  case .setOperation:
    let operation = object.asSetOperation
    if operation.`operator` == .cup {
      if !(try chargeIsFinite(coverage, operation.left)) { return false }
      return try chargeIsFinite(coverage, operation.right)
    }
    if try chargeIsFinite(coverage, operation.left) { return true }
    if !(try chargeIsFinite(coverage, operation.right)) {
      throw try createInfiniteCheckError(operation)
    }
    return operation.`operator` == .cap
  case .subset:
    return try chargeIsFinite(coverage, object.asSubset.base)
  case .kSubset:
    let subset = object.asKSubset
    if subset.size <= 0 { return true }
    return try chargeIsFinite(coverage, subset.base)
  case .filteredSet:
    let filtered = object.asFilteredSet
    if !(try chargeIsFinite(coverage, getFilterInput(filtered))) {
      throw try createInfiniteFilterError(filtered)
    }
    return true
  case .sequenceSet:
    let sequenceSet = object.asSequenceSet
    if !(try chargeIsFinite(coverage, sequenceSet.base)) { return false }
    return try isChargedEmpty(coverage, sequenceSet.base)
  case .functionSet:
    let functionSet = object.asFunctionSet
    let isDomainFinite = try chargeIsFinite(coverage, functionSet.domain)
    if isDomainFinite {
      if try isChargedEmpty(coverage, functionSet.domain) { return true }
    }
    let isRangeFinite = try chargeIsFinite(coverage, functionSet.range)
    if isRangeFinite {
      if try isChargedEmpty(coverage, functionSet.range) { return true }
    }
    if isDomainFinite && isRangeFinite { return true }
    if !isRangeFinite { return false }
    return try chargeSize(coverage, functionSet.range) == 1
  case .recordSet, .productSet:
    let components =
      object.kind == .recordSet ? object.asRecordSet.sets : object.asProductSet.factors
    var isFinite = true
    for index in 0..<components.length {
      if !(try chargeIsFinite(coverage, components[index])) {
        isFinite = false
      } else if try isChargedEmpty(coverage, components[index]) {
        return true
      }
    }
    return isFinite
  default:
    return try isFiniteSet(set)
  }
}

func chargeSize(_ coverage: ChargeTable, _ set: Value) throws -> Int {
  try getCardinality(set, nil, coverage)
}

func createChargedEnumerator(
  _ coverage: ChargeTable, _ set: Value, _ list: BoundElements,
  _ isNormalized: Bool
) throws -> ChargedEnumerator {
  let size: Int
  switch list {
  case .values(let values):
    size = values.length
  case .subsets(let subsets):
    size = getLazySubsetCount(subsets)
  case .interval(let interval):
    size = interval.high - interval.low + 1
  }
  return try createEnumerator(coverage, set, size, isNormalized)
}

func chargeBindings(_ enumerators: [ChargedEnumerator]) throws -> () throws -> Void {
  _ = try enumerators.allSatisfy { try $0.next() }
  return {
    for index in 0..<enumerators.count {
      if try enumerators[index].next() || index == enumerators.count - 1 { return }
      try enumerators[index].reset()
      _ = try enumerators[index].next()
    }
  }
}

// TLC's enumerator charges each element it draws before the enumeration fails, where tla-ts lists the elements before it charges them.
func getChargedElements<Elements>(
  _ coverage: ChargeTable, _ set: Value,
  _ getElements: () throws -> Elements
) throws -> Elements {
  do {
    return try getElements()
  } catch {
    let original = error
    if try isChargedUnenumerable(coverage, set) { throw original }
    let depth = setTrace.sets?.length ?? 0
    let isBounded = original is TlaSetBoundError
    do {
      defer {
        if let sets = setTrace.sets {
          sets.items.removeLast(max(0, sets.length - depth))
        }
      }
      // TLC's toSetEnum charges every element it lists before the sort that fails here.
      if !isBounded, case .object(let object) = set, isCartesianProduct(object) {
        _ = try chargeSetEnumeration(coverage, object.asLazySet)
      }
      let enumerator: ChargedEnumerator?
      if case .object(let object) = set {
        if object.kind == .setOperation {
          enumerator = try createIntersectionEnumerator(coverage, object.asSetOperation)
        } else if isBounded {
          enumerator = try createProductSetEnumerator(coverage, set, nil)
        } else if object.kind == .union {
          enumerator = try createUnionOfSetsEnumerator(coverage, object.asUnion)
        } else {
          enumerator = nil
        }
      } else {
        enumerator = nil
      }
      let limit = isBounded ? getMaximumSetSize() : Int.max
      var kept = 0
      while kept <= limit, let enumerator = enumerator, try enumerator.next() {
        if kept == Int.max { break }
        kept += 1
      }
    }
    throw original
  }
}

func getChargedBound(
  _ coverage: ChargeTable, _ value: Value, _ kind: BoundKind,
  _ getElements: (Value) throws -> BoundElements
) throws -> ChargedBound {
  if kind == .normalized, let drained = try drainChargedSet(coverage, value, false) {
    return ChargedBound(kind: .drained, value: value, elements: .values(drained))
  }
  let drawn =
    kind == .normalized
    ? try shareOrderedSubsetBase(value, coverage)
    : try shareSubsetBase(value, coverage)
  return ChargedBound(
    kind: kind,
    value: drawn,
    elements: try getChargedElements(coverage, drawn) { try getElements(drawn) })
}

func createBoundEnumerator(_ coverage: ChargeTable, _ bound: ChargedBound) throws
  -> ChargedEnumerator
{
  if bound.kind == .drained, case .values(let elements) = bound.elements {
    return createListEnumerator(
      coverage, getValueNode(coverage, bound.value), elements.length)
  }
  return try createChargedEnumerator(
    coverage, bound.value, bound.elements, bound.kind == .normalized)
}

func chargeContexts(_ coverage: ChargeTable, _ bounds: [ChargedBound]) throws -> () throws -> Void {
  try chargeBindings(bounds.map { bound in try createBoundEnumerator(coverage, bound) })
}

func chargeFunctionConstruction(
  _ coverage: ChargeTable, _ node: Int, _ sets: ValueArray,
  _ knownSize: Int?, _ drawn: Int?
) throws {
  let sizes: [Int]
  if sets.length == 1 && knownSize != nil {
    sizes = [knownSize!]
  } else {
    sizes = try sets.items.map { try getCardinality($0) }
  }
  let advance = try chargeBindings(
    try sets.items.enumerated().map { index, set in
      if case .object(let object) = set,
        object.kind == .filteredSet || object.kind == .setOperation || object.kind == .union
      {
        return createListEnumerator(
          coverage, getValueNode(coverage, set), sizes[index])
      }
      return try createEnumerator(coverage, set, sizes[index], false)
    })
  let size = sizes.reduce(1, multiplySizes)
  // TLC's FcnParams enumerator draws the next element of several parameters before it returns the current one.
  let advances = drawn == nil ? size : sets.length > 1 ? drawn! : drawn! - 1
  var index = 0
  while index < advances {
    try advance()
    index += 1
  }
  if node >= 0 && drawn == nil { coverage.secondary[node] += size }
}
