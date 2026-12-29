/// tla-ts src/coverage.ts

import Foundation

typealias CombineSets = (Value, Value, (() -> Void)?) throws -> Value

struct ChargedEnumerator {
  let next: () throws -> Bool
  let reset: () throws -> Void
}

/// The result of getComponentSizes: an array, `undefined`, or `null` after a failure.
enum ComponentSizes {
  case known([Int])
  case unknown
  case failed
}

/// JavaScript's `left * right` for sizes, which grows past every Int without a trap.
func multiplySizes(_ left: Int, _ right: Int) -> Int {
  let (product, isOverflow) = left.multipliedReportingOverflow(by: right)
  return isOverflow ? Int.max : product
}

/// JavaScript's `base ** exponent` for sizes.
func raiseSize(_ base: Int, _ exponent: Int) -> Int {
  if exponent == 0 || base == 1 { return 1 }
  if base == 0 { return 0 }
  var power = 1
  for _ in 0..<exponent {
    power = multiplySizes(power, base)
    if power == Int.max { break }
  }
  return power
}

/// JavaScript's `left + right` for sizes.
func addSizes(_ left: Int, _ right: Int) -> Int {
  let (sum, isOverflow) = left.addingReportingOverflow(right)
  return isOverflow ? Int.max : sum
}

var emptyChargedEnumerator: ChargedEnumerator { ChargedEnumerator(next: { false }, reset: {}) }

/// `{ ...result, costNode: undefined }`
func copyWithoutCostNode(_ value: Value) -> Value {
  guard case .object(let object) = value else { return value }
  switch object.kind {
  case .set:
    let set = object.asSet
    let copy = SetValue(set.elements)
    copy.writtenElements = set.writtenElements
    copy.hash = set.hash
    copy.fingerprint = set.fingerprint
    copy.flags = set.flags
    copy.fpCache = set.fpCache
    return .object(copy)
  case .mixedSet:
    let set = object.asMixedSet
    let copy = MixedSetValue(set.elements)
    copy.enumerated = set.enumerated
    copy.isCached = set.isCached
    return .object(copy)
  case .interval:
    return .object(IntervalValue(object.asInterval.low, object.asInterval.high))
  default:
    return value
  }
}

func costCoverage(_ coverage: ChargeTable, _ value: Value, _ cost: Int) {
  let node = getValueNode(coverage, value)
  if let node { coverage.secondary[node] += cost }
}

// TLC's SetEnumValue#cup and IntervalValue#cup charge each element of the other set they draw, also one whose membership test fails.
func combineDrawing(
  _ coverage: ChargeTable, _ combine: CombineSets, _ left: Value, _ right: Value, _ other: Value,
  _ node: Int
) throws -> Value {
  var drawn = 0
  do {
    let result = try combine(left, right, { drawn += 1 })
    coverage.secondary[node] += addSizes(try getCardinality(other), 1)
    return result
  } catch {
    coverage.secondary[node] += drawn
    throw error
  }
}

func chargeSetOperation(
  _ coverage: ChargeTable, _ `operator`: SetOperator, _ left: Value, _ right: Value,
  _ combine: CombineSets, _ node: Int?
) throws -> Value {
  let receiver: Value? =
    isReducibleSet(left)
    ? left
    : `operator` != .minus && isReducibleSet(right)
      ? right
      : nil
  let isLeft = isReducibleSet(left)
  let other = isLeft ? right : left
  var otherNode: Int?
  if `operator` == .cup, let receiver, isReducibleSet(other), try !isEmptySet(receiver) {
    otherNode = getValueNode(coverage, other)
  }
  let result =
    try otherNode == nil
    ? combine(left, right, nil)
    : combineDrawing(coverage, combine, left, right, other, otherNode!)
  guard case .object(let object) = result else { return result }
  if receiver == nil {
    // TLC builds S \cap T and S \ T without a cost model, though their enumerators charge S's and T's.
    let costNode = `operator` == .cup ? node : nil
    return try object.kind == .setOperation
      ? .object(
        markStreamedSet(
          createSetOperation(
            object.asSetOperation.operator,
            object.asSetOperation.left,
            object.asSetOperation.right,
            SetCost(node: costNode, charges: coverage, isConverted: false)
          )))
      : result
  }
  if `operator` == .cup {
    if try isEmptySet(receiver!) { return result }
    if !isReducibleSet(other) {
      let unionNode = getValueNode(coverage, receiver!)
      return try object.kind == .setOperation && (unionNode != nil || hasSetCost(coverage, other))
        ? .object(
          markStreamedSet(
            createSetOperation(
              object.asSetOperation.operator,
              object.asSetOperation.left,
              object.asSetOperation.right,
              SetCost(node: unionNode, charges: coverage, isConverted: false)
            )))
        : result
    }
  }
  let receiverNode: Int? = `operator` == .cup ? nil : getValueNode(coverage, receiver!)
  if getValueNode(coverage, result) == receiverNode { return result }
  let isShared = result === left || result === right || getValueNode(coverage, result) != nil
  let charged = isShared ? copyWithoutCostNode(result) : result
  if let receiverNode { coverage.values.set(charged.object!, receiverNode) }
  return charged
}

func createListEnumerator(_ coverage: ChargeTable, _ node: Int?, _ size: Int) -> ChargedEnumerator {
  var position = 0
  return ChargedEnumerator(
    next: {
      if let node { coverage.secondary[node] += 1 }
      position += 1
      return position - 1 < size
    },
    reset: {
      position = 0
    }
  )
}

func createProductEnumerator(
  _ coverage: ChargeTable, _ node: Int?, _ enumerators: [ChargedEnumerator]
) throws -> ChargedEnumerator {
  func advance() throws -> Bool {
    var index = enumerators.count - 1
    while index > 0 {
      if try enumerators[index].next() { return true }
      try enumerators[index].reset()
      _ = try enumerators[index].next()
      index -= 1
    }
    return try enumerators.count > 0 && enumerators[0].next()
  }
  var isDone = try !enumerators.allSatisfy { try $0.next() }
  return ChargedEnumerator(
    next: {
      if isDone { return false }
      if let node { coverage.secondary[node] += max(enumerators.count, 1) }
      isDone = try !advance()
      return true
    },
    reset: {
      for enumerator in enumerators {
        try enumerator.reset()
        _ = try enumerator.next()
      }
      isDone = false
    }
  )
}

func getComponentSizes(_ set: CartesianProduct, _ size: Int?) throws -> ComponentSizes {
  // TLC's function set enumerator stops at the first empty range, whatever the domain size.
  if set.kind == .functionSet && (size == 0 || getStreamedSize(.object(set)) == 0) {
    return .known([0])
  }
  let width: Int
  if set.kind == .functionSet {
    width = try getEnumeratedDomainSize(set.asFunctionSet)
  } else if set.kind == .recordSet {
    width = set.asRecordSet.sets.length
  } else {
    width = set.asProductSet.factors.length
  }
  var sizes = [Int](repeating: 0, count: width)
  var unknown: Value?
  var unknownCount = 0
  var isUnsized = false
  var knownProduct = 1
  for index in 0..<sizes.count {
    let component = getProductComponent(set, index)
    let known = try getComponentDrawCount(component)
    sizes[index] = known ?? -1
    if let known {
      knownProduct = multiplySizes(knownProduct, known)
      continue
    }
    if unknownCount > 0 && !(component === unknown!) { isUnsized = true }
    if unknownCount == 0 { unknown = component }
    unknownCount += 1
  }
  if unknownCount == 0 { return .known(sizes) }
  if isUnsized || size == nil { return .unknown }
  let derived =
    knownProduct == 0
    ? 0
    : Int(
      min(
        pow(Double(size!) / Double(knownProduct), 1 / Double(unknownCount)).rounded(), 9e18))
  for index in 0..<sizes.count {
    if sizes[index] < 0 { sizes[index] = derived }
  }
  return .known(sizes)
}

func createProductSetEnumerator(
  _ coverage: ChargeTable, _ set: Value, _ size: Int?
) throws -> ChargedEnumerator? {
  guard case .object(let object) = set, isCartesianProduct(object) else { return nil }
  let product = unsafeDowncast(object, to: CartesianProduct.self)
  guard let cost = product.cost, !cost.isConverted else { return nil }
  let computed = try computeOnFailure(
    getComponentSizes, { _, _ in ComponentSizes.failed }, product, size)
  let sizes: [Int]
  switch computed {
  case .failed:
    try chargeNormalizingDraws(coverage, set)
    return emptyChargedEnumerator
  case .unknown:
    return nil
  case .known(let known):
    sizes = known
  }
  let empty = sizes.firstIndex(of: 0)
  if shouldCheckProductEmptiness() {
    _ = try isChargedEmpty(coverage, set)
    if empty != nil { return emptyChargedEnumerator }
  }
  if product.kind == .functionSet {
    let domain = getChargedSet(product.asFunctionSet.domain)
    if let domain { _ = try chargeSetEnumeration(coverage, domain) }
  }
  if let empty {
    for index in 0...empty {
      _ = try createEnumerator(coverage, getProductComponent(product, index), sizes[index], false)
        .next()
    }
    return emptyChargedEnumerator
  }
  let enumerators = try sizes.enumerated().map { index, componentSize in
    try createEnumerator(coverage, getProductComponent(product, index), componentSize, false)
  }
  return try createProductEnumerator(coverage, cost.node, enumerators)
}

func createFilterBaseEnumerator(
  _ coverage: ChargeTable, _ set: Value, _ filterNode: Int
) throws -> ChargedEnumerator? {
  if case .object(let object) = set, coverage.values.get(object) == filterNode {
    return createListEnumerator(coverage, filterNode, try getCardinality(set))
  }
  if case .object(let object) = set, object.kind == .subset,
    object.asSubset.cost?.isConverted == false
  {
    if try getKnownSize(object.asSubset.base) != nil {
      _ = try convertSubsetBase(object.asSubset, coverage)
    }
    return nil
  }
  if case .object(let object) = set,
    object.kind == .setOperation || object.kind == .union || object.kind == .subset
      || object.kind == .kSubset || object.kind == .filteredSet
  {
    return try getSetEnumerator(coverage, set)
  }
  if try isChargedUnenumerable(coverage, set) { return nil }
  let node = getValueNode(coverage, set)
  let product: CartesianProduct? = set.object.flatMap {
    isCartesianProduct($0) ? unsafeDowncast($0, to: CartesianProduct.self) : nil
  }
  if node == nil || product == nil || product!.cost?.isConverted == false {
    if case .object(let object) = set, object.kind == .functionSet,
      try getKnownSize(object.asFunctionSet.domain) == nil
    {
      return nil
    }
    return try createProductSetEnumerator(coverage, set, nil)
  }
  let size: Int
  if let enumerated = product!.enumerated {
    size = enumerated.elements.length
  } else {
    size = try getCardinality(set)
  }
  return createListEnumerator(coverage, node, size)
}

func getKnownSize(_ set: Value) throws -> Int? {
  guard case .object(let object) = set else { return nil }
  if object.kind != .set && object.kind != .interval {
    switch object.kind {
    case .subset, .kSubset, .functionSet, .recordSet, .productSet, .setOperation, .union,
      .filteredSet, .mixedSet, .sequenceSet:
      let convertible = unsafeDowncast(object, to: ConvertibleSetValue.self)
      if convertible.isCached, let enumerated = convertible.enumerated {
        return enumerated.elements.length
      }
    default:
      break
    }
  }
  switch object.kind {
  case .set, .mixedSet, .interval:
    return try getCardinality(set)
  case .subset:
    // TLC's SubsetValue#elements sizes the base even when SubsetValue#size would overflow.
    return try getKnownSize(object.asSubset.base) == nil
      ? nil : raiseSize(2, getCardinality(object.asSubset.base))
  case .kSubset:
    return try getKnownSize(object.asKSubset.base) == nil ? nil : getCardinality(set)
  case .filteredSet:
    return try object.asFilteredSet.isCached ? getCardinality(set) : nil
  case .functionSet:
    let domainSize = try getKnownSize(object.asFunctionSet.domain)
    // TLC's SetOfFcnsValue#size and its enumerators never read the range when the domain is empty.
    if domainSize == 0 { return 1 }
    let draws = try domainSize == nil ? nil : getComponentDrawCount(object.asFunctionSet.range)
    return try draws == nil || draws == 0
      ? draws
      : raiseSize(draws!, convertArgumentSet(object.asFunctionSet.domain).elements.length)
  case .recordSet, .productSet:
    let components =
      object.kind == .recordSet ? object.asRecordSet.sets : object.asProductSet.factors
    var size = 1
    for index in 0..<components.length {
      let draws = try getComponentDrawCount(components[index])
      if draws == nil { return nil }
      size = multiplySizes(size, draws!)
    }
    return size
  case .setOperation:
    if object.asSetOperation.operator != .cup {
      return object.asSetOperation.enumerated?.elements.length
    }
    let leftSize = try getKnownSize(object.asSetOperation.left)
    let rightSize = try getKnownSize(object.asSetOperation.right)
    return leftSize == nil || rightSize == nil
      ? nil : addSizes(leftSize!, rightSize!)
  case .union:
    if try getKnownSize(object.asUnion.base) == nil { return nil }
    let sets = try getStreamedElements(object.asUnion.base)
    var size = 0
    for index in 0..<sets.length {
      let known = try getKnownSize(sets[index])
      if known == nil { return nil }
      size = addSizes(size, known!)
    }
    return size
  default:
    return nil
  }
}

// TLC only tests membership in the other set of S \cap T or S \ T, so sizing it would normalize a set TLC leaves unsorted.
func hasKnownSize(_ set: Value) -> Bool {
  guard case .object(let object) = set else { return false }
  switch object.kind {
  case .set, .mixedSet, .interval:
    return true
  case .subset, .kSubset:
    return hasKnownSize(unsafeDowncast(object, to: PowerSetValue.self).base)
  case .filteredSet:
    return object.asFilteredSet.isCached
  case .functionSet:
    return hasKnownSize(object.asFunctionSet.domain) && hasKnownSize(object.asFunctionSet.range)
  case .recordSet, .productSet:
    let components =
      object.kind == .recordSet ? object.asRecordSet.sets : object.asProductSet.factors
    for index in 0..<components.length {
      if !hasKnownSize(components[index]) { return false }
    }
    return true
  case .setOperation:
    return object.asSetOperation.isCached
      || (hasKnownSize(object.asSetOperation.left) && hasKnownSize(object.asSetOperation.right))
  case .union:
    return object.asUnion.isCached
  default:
    return false
  }
}

func getComponentDrawCount(_ set: Value) throws -> Int? {
  guard case .object(let object) = set else { return nil }
  if isCartesianProduct(object), let size = getStreamedSize(set) { return size }
  return try getKnownSize(set)
}

func openEnumerator(
  _ coverage: ChargeTable, _ set: Value, _ size: Int?
) throws -> ChargedEnumerator? {
  return try size == nil
    ? getSetEnumerator(coverage, set)
    : createEnumerator(coverage, set, size!, false)
}

func createUnionEnumerator(
  _ coverage: ChargeTable, _ set: SetOperationValue, _ size: Int?
) throws -> ChargedEnumerator? {
  if set.cost?.isConverted != false { return nil }
  if !isTlcEnumerable(set.left) || !isTlcEnumerable(set.right) { return nil }
  let node = set.cost!.node
  let knownLeft = try getComponentDrawCount(set.left)
  let knownRight = try getComponentDrawCount(set.right)
  let leftSize =
    knownLeft
    ?? (size != nil && knownRight != nil ? size! - knownRight! : nil)
  let rightSize =
    knownRight
    ?? (size != nil && knownLeft != nil ? size! - knownLeft! : nil)
  if (leftSize == nil && !hasKnownSize(set.left))
    || (rightSize == nil && !hasKnownSize(set.right))
  {
    return nil
  }
  let left = try openEnumerator(coverage, set.left, leftSize)
  let right = try openEnumerator(coverage, set.right, rightSize)
  guard let left, let right else { return nil }
  return ChargedEnumerator(
    next: {
      if let node { coverage.secondary[node] += 1 }
      return try left.next() || right.next()
    },
    reset: {
      try left.reset()
      try right.reset()
    }
  )
}

func createUnionOfSetsEnumerator(
  _ coverage: ChargeTable, _ set: UnionValue
) throws -> ChargedEnumerator? {
  let node = set.cost?.node
  let baseSize = try getKnownSize(set.base)
  if set.cost?.isConverted != false || (baseSize == nil && !hasKnownSize(set.base)) {
    return nil
  }
  let sets = try getStreamedElements(set.base)
  var sizes = [Int](repeating: 0, count: sets.length)
  var index = 0
  while index < sets.length && isTlcEnumerable(sets[index]) {
    let known = try getComponentDrawCount(sets[index])
    if known == nil { return nil }
    sizes[index] = known!
    index += 1
  }
  // TLC's UnionValue enumerator draws a set from the base before it fails on a set that isn't Enumerable.
  func openSet(_ index: Int) throws -> ChargedEnumerator? {
    guard index < sets.length, isTlcEnumerable(sets[index]) else { return nil }
    return try createEnumerator(coverage, sets[index], sizes[index], false)
  }
  let outer = try openEnumerator(coverage, set.base, baseSize)
  guard let outer else { return nil }
  var position = 0
  var inner = try outer.next() ? openSet(0) : nil
  return ChargedEnumerator(
    next: {
      // TLC's UnionValue enumerator recurses into the next set and charges once per frame.
      var frames = 0
      var isDrawn = false
      while let current = inner, !isDrawn {
        isDrawn = try current.next()
        if isDrawn {
          frames += 1
        } else if try outer.next() {
          position += 1
          inner = try openSet(position)
          if inner == nil { return false }
          frames += 1
        } else {
          inner = nil
        }
      }
      if let node { coverage.secondary[node] += frames }
      return isDrawn
    },
    reset: {
      try outer.reset()
      position = 0
      inner = try outer.next() ? openSet(0) : nil
    }
  )
}
