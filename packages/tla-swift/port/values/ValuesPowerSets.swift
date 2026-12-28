/// tla-ts src/values.ts, lines 5036 to 5292.

func getSortedSubsets(
  _ base: ValueArray, _ smallest: Int, _ largest: Int, _ costNode: Int?
) throws -> [SetValue] {
  var subsets: [SetValue] = []
  _ = try someSubset(
    base,
    smallest,
    largest,
    { subset in
      subsets.append(subset)
      return false
    },
    costNode)
  return subsets
}

func describeUnenumerableSubsetBase(_ value: SubsetValue) throws -> String {
  "Attempted to compute the value of an expression of form\nSUBSET S, but S is a non-enumerable value:\n\(prettyPrint(try formatValue(value.base)))"
}

func getSubsetBaseSize(
  _ value: SubsetValue,
  _ version: TlcVersion = isVersion174 ? TlcVersion.v174 : TlcVersion.master,
  _ charges: ChargeTable? = nil
) throws -> Int {
  let base = value.base
  // TLC's FcnRcdValue#size sorts the function in place, where RecordValue#size keeps a record's field order.
  if case .object(let baseObject) = base, baseObject.kind == .function,
    baseObject.asFunction.functionClass != .record
  {
    try forgetWrittenOrder(baseObject.asFunction)
  }
  let sets = setTrace.sets
  sets?.push(.object(value))
  let size = try getCardinality(base, version, charges)
  sets?.pop()
  return size
}

// TLC's SubsetValue#elements sizes S before it converts it.
func convertSubsetBase(_ value: PowerSetValue, _ charges: ChargeTable?) throws -> PowerSetValue {
  if value.kind == .kSubset {
    let kSubset = value.asKSubset
    let opened = try openKSubsetBase(kSubset, charges)
    let kBase: Value
    if opened == nil {
      kBase = .object(createSortedSet(ValueArray()))
    } else {
      kBase = .object(try toSetEnumLikeTlc(opened!))
    }
    let copy = KSubsetValue(kBase, kSubset.size, kSubset.cost)
    copy.flags = kSubset.flags
    copy.isCached = kSubset.isCached
    copy.enumerated = nil
    return copy
  }
  let subset = value.asSubset
  let size = try getSubsetBaseSize(
    subset, isVersion174 ? TlcVersion.v174 : TlcVersion.master, charges)
  if !isSetValue(subset.base) { return subset }
  let base: Value
  if size == 0 {
    base = .object(createSortedSet(ValueArray()))
  } else {
    base = .object(try toSetEnumLikeTlc(subset.base))
  }
  let copy = SubsetValue(base, subset.cost)
  copy.flags = subset.flags
  copy.isCached = subset.isCached
  copy.enumerated = nil
  return copy
}

// TLC's UnionValue#isFinite enumerates the sets it unites even after convertAndCache keeps their elements.
func hasObservedFiniteCheck(_ value: Value) throws -> Bool {
  guard case .object(let object) = value else { return false }
  switch object.kind {
  case .union:
    return try hasObservedPass(object.asUnion.base)
  case .setOperation:
    return try hasObservedFiniteCheck(object.asSetOperation.left)
      || hasObservedFiniteCheck(object.asSetOperation.right)
  case .subset:
    return try hasObservedFiniteCheck(object.asSubset.base)
  case .kSubset:
    return try hasObservedFiniteCheck(object.asKSubset.base)
  default:
    return false
  }
}

func isBaseEnumerated(_ value: PowerSetValue, _ charges: ChargeTable?) throws -> Bool {
  // TLC's KSubsetValue#elements enumerates S even after convertAndCache keeps the subsets.
  if value.kind == .kSubset {
    return try charges != nil || hasObservedPass(value.base)
      || hasObservedFiniteCheck(value.base)
  }
  // TLC's SubsetValue#elements enumerates S until convertAndCache keeps the subsets.
  if charges != nil { return value.cost?.isConverted == false }
  if value.enumerated == nil { return try hasObservedPass(value.base) }
  return false
}

func shareSubsetBase(_ value: Value, _ charges: ChargeTable? = nil) throws -> Value {
  if isPowerSet(value) {
    let powerSet = unsafeDowncast(value.object!, to: PowerSetValue.self)
    if try isBaseEnumerated(powerSet, charges) {
      return .object(try convertTracedSubsetBase(powerSet, charges))
    }
  }
  return value
}

func convertTracedSubsetBase(
  _ value: PowerSetValue, _ charges: ChargeTable?
) throws -> PowerSetValue {
  let sets = setTrace.sets
  sets?.push(.object(value))
  let shared = try convertSubsetBase(value, charges)
  sets?.pop()
  return shared
}

// TLC's KSubsetValue#elements(Ordering) checks for subsets before it calls elements(), which checks again.
func shareOrderedSubsetBase(_ value: Value, _ charges: ChargeTable? = nil) throws -> Value {
  if case .object(let object) = value, object.kind == .kSubset {
    let kSubset = object.asKSubset
    if try isBaseEnumerated(kSubset, charges) {
      if try hasNoKSubsets(kSubset, charges) {
        return .object(createSortedSet(ValueArray()))
      }
      return .object(try convertTracedSubsetBase(kSubset, charges))
    }
  }
  return try shareSubsetBase(value, charges)
}

func shareSubsetBases(_ values: ValueArray, _ charges: ChargeTable) throws -> ValueArray {
  try values.map { try shareSubsetBase($0, charges) }
}

func getSubsetBase(_ value: SubsetValue) throws -> ValueArray {
  if try getSubsetBaseSize(value) == 0 { return ValueArray() }
  if !isSetValue(value.base) {
    throw try createAttemptError { try describeUnenumerableSubsetBase(value) }
  }
  return try toFiniteSet(value.base).elements
}

func getBinomialCoefficient(_ size: Int, _ chosen: Int) -> BigInteger {
  var result = chosen < 0 || chosen > size ? BigInteger(0) : BigInteger(1)
  let limit = min(chosen, size - chosen)
  var index = 1
  while index <= limit {
    result = result.multiplied(by: size - index + 1).divided(by: index)
    index += 1
  }
  return result
}

func getKSubsetCount(
  _ value: KSubsetValue, _ version: TlcVersion? = nil, _ charges: ChargeTable? = nil
) throws -> BigInteger {
  if value.size <= 0 { return BigInteger(value.size == 0 ? 1 : 0) }
  return getBinomialCoefficient(
    try getCardinality(value.base, version, charges), value.size)
}

func isKSubsetBaseFinite(_ value: KSubsetValue, _ charges: ChargeTable?) throws -> Bool {
  if let charges { return try charges.isFinite(value.base) }
  let isBaseCharged: Bool
  if value.cost != nil, case .object(let base) = value.base {
    isBaseCharged = isCachedSet(base)
  } else {
    isBaseCharged = false
  }
  if isBaseCharged { return true }
  return try isFiniteSet(value.base)
}

func hasNoKSubsets(_ value: KSubsetValue, _ charges: ChargeTable? = nil) throws -> Bool {
  if value.size < 0 { return true }
  if try !isKSubsetBaseFinite(value, charges) { return false }
  return try getCardinality(value.base, nil, charges) < value.size
}

func isEitherEmpty(
  _ left: KSubsetValue, _ right: KSubsetValue, _ charges: ChargeTable?
) throws -> Bool {
  if try hasNoKSubsets(left, charges) { return true }
  return try hasNoKSubsets(right, charges)
}

func areBothEmpty(
  _ left: KSubsetValue, _ right: KSubsetValue, _ charges: ChargeTable?
) throws -> Bool {
  if try !hasNoKSubsets(left, charges) { return false }
  return try hasNoKSubsets(right, charges)
}

func describeKSubsetOverflow(_ value: KSubsetValue) throws -> String {
  let n = try getCardinality(value.base)
  return "k=\(value.size) and n=\(n)"
}

// TLC's KSubsetValue#elements sizes S as it looks for a subset, as it opens the enumerator and as it counts the subsets.
func openKSubsetBase(_ value: KSubsetValue, _ charges: ChargeTable?) throws -> Value? {
  if try hasNoKSubsets(value, charges) { return nil }
  if value.size == 0 { return .object(createSortedSet(ValueArray())) }
  _ = try getCardinality(value.base, nil, charges)
  let count = try getKSubsetCount(value, nil, charges)
  if count > BigInteger(MAXIMUM_LONG) {
    throw try createAttemptError { try describeKSubsetOverflow(value) }
  }
  if count > BigInteger(MAXIMUM_INTEGER) { throw TlaEvaluationError("Subset too large.") }
  return value.base
}

func getKSubsetBase(_ value: KSubsetValue) throws -> ValueArray? {
  let base = try openKSubsetBase(value, nil)
  guard let base else { return nil }
  return try toFiniteSet(base).elements
}

func getKSubsetDrawElements(_ value: KSubsetValue, _ charges: ChargeTable?) throws -> ValueArray? {
  if try hasNoKSubsets(value, charges) { return nil }
  // Deviation from TLC: RandomSubsetGenerator throws a NullPointerException on an infinite S, where kSubset(0, S) is {{}}.
  if value.size == 0, try !isFiniteSet(value.base) { return ValueArray() }
  let base: Value
  if charges != nil {
    base = .object(try toSetEnumLikeTlc(value.base))
  } else {
    base = value.base
  }
  return try getSortedFiniteElements(base)
}

func isPowerSet(_ value: Value) -> Bool {
  guard case .object(let object) = value else { return false }
  return object.kind == .subset || object.kind == .kSubset
}

func compareBigInts(_ left: BigInteger, _ right: BigInteger) -> Int {
  left < right ? -1 : left > right ? 1 : 0
}

func areBasesFinite(
  _ left: PowerSetValue, _ right: PowerSetValue, _ charges: ChargeTable?
) throws -> Bool {
  if let charges {
    return try charges.isFinite(left.base) && charges.isFinite(right.base)
  }
  return try isFiniteSet(left.base) && isFiniteSet(right.base)
}

func compareWithPowerSet(
  _ left: KSubsetValue, _ right: SubsetValue, _ charges: ChargeTable?
) throws -> Int? {
  if try hasNoKSubsets(left, charges) { return -1 }
  if try areBasesFinite(left, right, charges) {
    let difference = compareBigInts(
      try getKSubsetCount(left, nil, charges),
      BigInteger.powerOfTwo(try getCardinality(right.base, nil, charges)))
    if difference != 0 { return difference }
  }
  if left.size == 0, try isChargedEmpty(charges, right.base) { return 0 }
  return nil
}

func compareKSubsets(
  _ left: KSubsetValue, _ right: KSubsetValue, _ charges: ChargeTable?
) throws -> Int? {
  if try isEitherEmpty(left, right, charges) {
    if try areBothEmpty(left, right, charges) { return 0 }
    if try hasNoKSubsets(left, charges) { return -1 }
    return 1
  }
  if left.size == right.size {
    if left.size == 0 { return 0 }
    return try compareReceiver(left.base, right.base)
  }
  if try areBasesFinite(left, right, charges) {
    let difference = compareBigInts(
      try getKSubsetCount(left, nil, charges),
      try getKSubsetCount(right, nil, charges))
    if difference != 0 { return difference }
  }
  if try isReceiverEqual(left.base, right.base) { return left.size - right.size }
  return nil
}

func comparePowerSets(_ left: PowerSetValue, _ right: PowerSetValue) throws -> Int? {
  if left.kind == .subset {
    if right.kind == .subset {
      return try compareReceiver(left.asSubset.base, right.asSubset.base)
    }
    let comparison = try compareReceiver(.object(right), .object(left))
    return -comparison
  }
  let charges = left.cost?.charges ?? right.cost?.charges
  if right.kind == .kSubset {
    return try compareKSubsets(left.asKSubset, right.asKSubset, charges)
  }
  return try compareWithPowerSet(left.asKSubset, right.asSubset, charges)
}

func arePowerSetsEqual(_ left: PowerSetValue, _ right: PowerSetValue) throws -> Bool? {
  if left.kind == .subset {
    if right.kind == .subset {
      return try isReceiverEqual(left.asSubset.base, right.asSubset.base)
    }
    return try isReceiverEqual(.object(right), .object(left))
  }
  let leftKSubset = left.asKSubset
  if right.kind == .kSubset {
    let rightKSubset = right.asKSubset
    let charges = left.cost?.charges ?? right.cost?.charges
    if try isEitherEmpty(leftKSubset, rightKSubset, charges) {
      return try areBothEmpty(leftKSubset, rightKSubset, charges)
    }
    if leftKSubset.size != rightKSubset.size { return false }
    if leftKSubset.size == 0 { return true }
    return try isReceiverEqual(leftKSubset.base, rightKSubset.base)
  }
  let difference = try comparePowerSets(left, right)
  guard let difference else { return nil }
  return difference == 0
}
