/// tla-ts src/values.ts, lines 7733 to 7868.

func getCombinedCardinality(
  _ value: ConvertibleSetValue, _ version: TlcVersion?, _ charges: ChargeTable?
) throws -> Int {
  switch value.kind {
  case .subset:
    let set = value.asSubset
    let size = try getSubsetBaseSize(
      set, version ?? (isVersion174 ? TlcVersion.v174 : TlcVersion.master), charges)
    if size >= 31 {
      throw try createAttemptError { try describeOverflow(.object(value)) }
    }
    return 1 << size
  case .kSubset:
    let set = value.asKSubset
    let count = try getKSubsetCount(set, version, charges)
    if count > BigInteger(maximumInteger) {
      throw try createAttemptError { try describeKSubsetOverflow(set) }
    }
    return count.clamped
  case .functionSet:
    let set = value.asFunctionSet
    if version != .v174 {
      if try isChargedEmpty(charges, set.domain) { return 1 }
      if try isChargedEmpty(charges, set.range) { return 0 }
      if try getCardinality(set.range, version, charges) == 1 { return 1 }
    }
    let domainSize = try getCardinality(set.domain, version, charges)
    let rangeSize = try getCardinality(set.range, version, charges)
    if rangeSize <= 1 { return domainSize == 0 ? 1 : rangeSize }
    var size = 1
    for _ in 0..<domainSize {
      size *= rangeSize
      if size > maximumInteger {
        throw try createAttemptError { try describeOverflow(.object(value)) }
      }
    }
    return size
  case .recordSet:
    let set = value.asRecordSet
    if version != .v174 {
      if try isChargedEmpty(charges, .object(value)) { return 0 }
    }
    return try getProductCardinality(set.sets, version, charges) {
      try describeOverflow(.object(value))
    }
  case .productSet:
    let set = value.asProductSet
    if version != .v174 {
      if try isChargedEmpty(charges, .object(value)) { return 0 }
    }
    return try getProductCardinality(set.factors, version, charges) {
      "Overflow when computing the number of elements in \(prettyPrint(try formatValue(.object(value))))"
    }
  default:
    preconditionFailure()
  }
}

func describeInfiniteCheck(_ value: Value) throws -> String {
  "Attempted to check if the set \(prettyPrint(try formatValue(value)))is finite."
}

func createInfiniteCheckError(_ value: SetOperationValue) throws -> TlaEvaluationError {
  TlaEvaluationError(try describeInfiniteCheck(.object(value)))
}

func createInfiniteFilterError(_ value: FilteredSetValue) throws -> TlaEvaluationError {
  TlaEvaluationError(
    "Attempted to check if expression of form {x \\in S : p(x)} is a finite set, but cannot check if S:\n\(prettyPrint(try formatValue(value.base)))\nis finite."
  )
}

func isFiniteSet(_ value: Value) throws -> Bool {
  let sets = setTrace.sets
  sets?.push(value)
  let isFinite = try checkFiniteSet(value)
  sets?.pop()
  return isFinite
}

func checkFiniteSet(_ value: Value) throws -> Bool {
  guard case .object(let object) = value, object.kind != .modelValue,
    object.kind != .operator
  else {
    throw TlaEvaluationError(
      "Attempted to check if the \(describeKind(value)) \(prettyPrint(try formatValue(value))) is a finite set."
    )
  }
  switch object.kind {
  case .set, .mixedSet, .interval, .function:
    return true
  case .lazyFunction:
    throw TlaEvaluationError(
      "Attempted to check if the function:\n\(prettyPrint(try formatValue(value)))\nis a finite set."
    )
  case .infiniteSet:
    return false
  case .sequenceSet:
    let set = object.asSequenceSet
    if !(try isFiniteSet(set.base)) { return false }
    return try isEmptySet(set.base)
  case .subset:
    return try isFiniteSet(object.asSubset.base)
  case .kSubset:
    let set = object.asKSubset
    if set.size <= 0 { return true }
    return try isFiniteSet(set.base)
  case .functionSet:
    let set = object.asFunctionSet
    let isFiniteDomain = try isFiniteSet(set.domain)
    if isFiniteDomain {
      if try isEmptySet(set.domain) { return true }
    }
    let isFiniteRange = try isFiniteSet(set.range)
    if isFiniteRange {
      if try isEmptySet(set.range) { return true }
    }
    if !isFiniteRange { return false }
    if isFiniteDomain { return true }
    return try getCardinality(set.range) == 1
  case .recordSet, .productSet:
    let parts = object.kind == .recordSet ? object.asRecordSet.sets : object.asProductSet.factors
    var isAllFinite = true
    for part in parts {
      if !(try isFiniteSet(part)) {
        isAllFinite = false
      } else if try isEmptySet(part) {
        return true
      }
    }
    return isAllFinite
  case .union:
    let set = object.asUnion
    if !isTlcEnumerable(set.base) {
      throw TlaEvaluationError(
        "Attempted to check if the nonenumerable set:\n\(try formatUnion(set))\nis a finite set.")
    }
    let opened = try openSetStream(set.base)
    let found = try someOpenedElement(
      set.base, opened, { element in !(try isFiniteSet(element)) })
    return !found
  case .setOperation:
    let set = object.asSetOperation
    if set.`operator` == .cup {
      if !(try isFiniteSet(set.left)) { return false }
      return try isFiniteSet(set.right)
    }
    if set.`operator` == .cap {
      if !(try isFiniteSet(set.left)) {
        if !(try isFiniteSet(set.right)) {
          throw try createInfiniteCheckError(set)
        }
      }
      return true
    }
    if try isFiniteSet(set.left) { return true }
    if !(try isFiniteSet(set.right)) { throw try createInfiniteCheckError(set) }
    return false
  case .filteredSet:
    let set = object.asFilteredSet
    if !(try isFiniteSet(getFilterInput(set))) {
      throw try createInfiniteFilterError(set)
    }
    return true
  case .modelValue, .operator:
    preconditionFailure()
  }
}
