/// tla-ts src/coverage.ts, the `isMember` of getCoverageEnvironment

// TLC enumerates until it decides membership, then once more to find the end.
func isCoverageMember(_ coverage: ChargeTable, _ element: Value, _ set: Value) throws -> Bool {
  let isMember: MemberTest = { element, set in try isCoverageMember(coverage, element, set) }
  guard case .object(let object) = set else { return try isElementOf(element, set) }
  if object.kind == .set
    && (isCostedSet(coverage, element) || (coverage.hasHashedSet && hasLazyPart(element)))
  {
    return try isElementOfSetLikeTlc(element, object.asSet)
  }
  if object.kind == .kSubset {
    let kSubset = object.asKSubset
    if try isChargedEmpty(coverage, set) { return false }
    if try chargeSize(coverage, element) != kSubset.size { return false }
    return isTlcEnumerable(element)
      ? try isMember(element, .object(SubsetValue(kSubset.base, kSubset.cost)))
      : try isElementOf(element, set)
  }
  if object.kind != .subset && object.kind != .union {
    return try isElementOfWith(element, set, isMember)
  }
  let convertible = unsafeDowncast(object, to: ConvertibleSetValue.self)
  if let isDrawnMember = try isChargedMember(coverage, element, convertible) {
    return isDrawnMember
  }
  let isSubset = object.kind == .subset
  let sets = setTrace.sets
  sets?.push(set)
  let base = isSubset ? object.asSubset.base : object.asUnion.base
  let drawn = try shareSubsetBase(isSubset ? element : base, coverage)
  var count = 0
  let visit: MemberTest = { item, inner in
    count += 1
    return try isMember(item, inner)
  }
  func chargeDraws(_ isElement: Bool?) throws {
    let depth = setTrace.sets?.length ?? 0
    defer {
      if let sets = setTrace.sets { sets.items.removeLast(max(0, sets.length - depth)) }
    }
    let enumerator = try createEnumerator(coverage, drawn, count, false)
    for _ in 0..<count { _ = try enumerator.next() }
    if isElement == isSubset { _ = try enumerator.next() }
  }
  let isElement: Bool
  do {
    if isSubset {
      isElement = try isElementOfWith(drawn, set, visit)
    } else if drawn === base {
      isElement = try isElementOfWith(element, set, visit)
    } else {
      let union = UnionValue(drawn, object.asUnion.cost)
      union.enumerated = object.asUnion.enumerated
      union.isCached = object.asUnion.isCached
      isElement = try isElementOfWith(element, .object(union), visit)
    }
    sets?.pop()
  } catch {
    try chargeDraws(nil)
    throw error
  }
  try chargeDraws(isElement)
  return isElement
}

func createChargeTable() -> ChargeTable {
  let coverage = ChargeTable(
    isMember: { _, _ in false }, convertCharged: { _, _, _, _ in SetValue(ValueArray()) },
    chargeIsEmpty: { _ in }, isFinite: { _ in false })
  coverage.isMember = { [weak coverage] element, set in
    guard let coverage else { throw TlaEvaluationError("ChargeTable was released") }
    return try isCoverageMember(coverage, element, set)
  }
  coverage.convertCharged = { [weak coverage] set, convert, isSortedRead, isCached in
    guard let coverage else { throw TlaEvaluationError("ChargeTable was released") }
    return try convertCharged(coverage, set, convert, isSortedRead, isCached)
  }
  coverage.chargeIsEmpty = { [weak coverage] set in
    guard let coverage else { throw TlaEvaluationError("ChargeTable was released") }
    try chargeIsEmpty(coverage, set)
  }
  coverage.isFinite = { [weak coverage] set in
    guard let coverage else { throw TlaEvaluationError("ChargeTable was released") }
    return try chargeIsFinite(coverage, set)
  }
  return coverage
}
