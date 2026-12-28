/// tla-ts src/values.ts, lines 5294 to 5635.

func describeUnenumerableFunctionSet(_ part: String, _ set: Value) throws -> String {
  "Attempted to enumerate a set of the form [D -> R],but the \(part):\n\(prettyPrint(try formatValue(set)))\ncannot be enumerated."
}

func describeUnenumerableComponent(_ value: CartesianProduct, _ index: Int) throws -> String {
  value.kind == .recordSet
    ? "Attempted to enumerate a set of the form [l1 : v1, ..., ln : vn],\nbut can't enumerate the value of the `\(value.asRecordSet.names[index].text)' field:\n\(prettyPrint(try formatValue(value.asRecordSet.sets[index])))"
    : "Attempted to enumerate a set of the form s1 \\X s2 ... \\X sn,\nbut can't enumerate s\(index):\n\(prettyPrint(try formatValue(value.asProductSet.factors[index])))"
}

func getProductComponent(_ value: CartesianProduct, _ index: Int) -> Value {
  value.kind == .functionSet
    ? value.asFunctionSet.range
    : value.kind == .recordSet
      ? value.asRecordSet.sets[index]
      : value.asProductSet.factors[index]
}

func getEnumerableComponent(_ value: CartesianProduct, _ index: Int) throws -> Value {
  let set = getProductComponent(value, index)
  if value.kind != .functionSet && isOverriddenSet(set) {
    throw try createAttemptError { try describeUnenumerableComponent(value, index) }
  }
  return set
}

func getComponentElements(
  _ value: CartesianProduct, _ getElements: (Value) throws -> ElementList, _ isBounded: Bool
) throws -> [ElementList] {
  let sets = value.kind == .recordSet ? value.asRecordSet.sets : value.asProductSet.factors
  var lists: [ElementList] = []
  var isPastBound = false
  for index in 0..<sets.length {
    let set = try getEnumerableComponent(value, index)
    try markSortedSet(set)
    if isBounded && isStreamedPastBound(set) {
      isPastBound = true
      continue
    }
    let elements = try getElements(set)
    if getListLength(elements) == 0 { return [.values(ValueArray())] }
    lists.append(elements)
  }
  if isPastBound {
    setTrace.sets?.pop()
    throw TlaSetBoundError(getSetBoundMessage())
  }
  return lists
}

func describeUnenumerableIntersection(_ value: SetOperationValue) throws -> String {
  "Attempted to enumerate S \\cap T when neither S:\n\(prettyPrint(try formatValue(value.left)))\nnor T:\n\(prettyPrint(try formatValue(value.right)))\nis enumerable"
}

func describeUnenumerableDifference(_ value: SetOperationValue) throws -> String {
  "Attempted to enumerate S \\ T when S:\n\(prettyPrint(try formatValue(value.left)))\nis not enumerable."
}

// TLC's toSetEnum marks a filter, an intersection or a difference as normalized when the sets it reads are, and then never sorts it.
func sortUnlessNormalized(_ elements: ValueArray, _ isNormalized: Bool) throws -> ValueArray {
  try isNormalized ? elements : toFiniteSet(.object(createEnumeratedSet(elements))).elements
}

func enumerateSetOperation(_ value: SetOperationValue, _ opened: OpenedStream?) throws -> ValueArray
{
  if value.`operator` == .cap && !isTlcEnumerable(value.left) && !isTlcEnumerable(value.right) {
    throw try createAttemptError { try describeUnenumerableIntersection(value) }
  }
  if value.`operator` == .minus && !isTlcEnumerable(value.left) {
    throw try createAttemptError { try describeUnenumerableDifference(value) }
  }
  if value.`operator` == .cup { return try enumerateUnion(value, opened) }
  let isLeftEnumerated = value.`operator` == .minus || isTlcEnumerable(value.left)
  let enumerated = isLeftEnumerated ? value.left : value.right
  let other = isLeftEnumerated ? value.right : value.left
  let isNormalized = try isConvertedNormalizedLikeTlc(.object(value))
  let kept = ValueArray()
  let keep: (Value) throws -> Bool = { element in
    if try isElementOf(element, other) == (value.`operator` == .cap) {
      try addBoundedElement(kept, element)
    }
    return false
  }
  if enumerated.kind == .interval {
    try forEachElement(enumerated.object!.asInterval) { _ = try keep($0) }
  } else {
    _ = try someOpenedElement(enumerated, try opened ?? openSetStream(enumerated), keep)
  }
  return try sortUnlessNormalized(kept, isNormalized)
}

// TLC's toSetEnum leaves [S -> T], [l : S] or S \X T unsorted when its sets read as normalized before it enumerates them, as Value#isNormalized reads them.
func isNormalizedLikeTlc(_ value: Value) throws -> Bool {
  guard case .object(let object) = value, !isCachedSet(object) else { return true }
  switch object.kind {
  case .set, .mixedSet:
    return isNormalizedSet(object)
  case .interval:
    return true
  case .filteredSet:
    return try isNormalizedLikeTlc(object.asFilteredSet.base)
  case .setOperation:
    let value = object.asSetOperation
    return try value.`operator` != .cup && isNormalizedLikeTlc(value.left)
      && (value.`operator` == .minus || isNormalizedLikeTlc(value.right))
  case .functionSet:
    let value = object.asFunctionSet
    return try isNormalizedLikeTlc(value.domain) && isNormalizedLikeTlc(value.range)
  case .recordSet:
    return try object.asRecordSet.sets.every(isNormalizedLikeTlc)
  case .productSet:
    return try object.asProductSet.factors.every(isNormalizedLikeTlc)
  case .operator:
    throw TlaEvaluationError(
      object.asOperator.javaClass == .methodValue
        ? "It is a TLC bug: Attempted to normalize an operator."
        : "Should not normalize an operator.")
  default:
    return false
  }
}

func findSortedPart(_ value: Value, _ isAnyLazy: Bool, _ isUnsortedFound: Bool) -> Bool {
  guard case .object(let value) = value, value.kind != .modelValue else { return false }
  let pending = ValueArray()
  pending.push(.object(value))
  var inner = pending.pop()
  while inner != nil {
    if case .object(let innerObject) = inner! {
      switch innerObject.kind {
      case .set:
        let set = innerObject.asSet
        if isUnsortedFound && set.elements.length > 1 && !isNormalizedSet(innerObject) {
          return true
        }
        if isAnyLazy && (innerObject.flags & VALUE_SELF_COMPARED) != 0 { break }
        for index in 0..<set.elements.length {
          pending.push(set.elements[index])
        }
      case .function:
        let function = innerObject.asFunction
        if isUnsortedFound && function.writtenKeys != nil { return true }
        if isAnyLazy && (innerObject.flags & VALUE_SELF_COMPARED) != 0 { break }
        for index in 0..<function.domain.length {
          pending.push(function.domain[index])
          pending.push(function.range[index])
        }
      case .infiniteSet:
        if isAnyLazy && innerObject === ANY_SET { return true }
      case .modelValue, .interval:
        break
      default:
        return true
      }
    }
    inner = pending.pop()
  }
  return false
}

func hasLazyPart(_ value: Value) -> Bool {
  findSortedPart(value, false, false)
}

func hasSortedPart(_ values: ValueArray, _ isConverted: Bool) -> Bool {
  for index in 0..<values.length {
    if findSortedPart(values[index], true, isConverted) { return true }
  }
  return false
}

func showsComponentSort(_ sets: ValueArray, _ isConverted: Bool) -> Bool {
  for index in 0..<sets.length {
    if showsSort(sets[index], isConverted) { return true }
  }
  return false
}

func showsSort(_ value: Value, _ isConverted: Bool) -> Bool {
  guard case .object(let object) = value else { return false }
  switch object.kind {
  case .set:
    return hasSortedPart(object.asSet.elements, isConverted)
  case .mixedSet:
    return true
  case .filteredSet:
    return showsSort(object.asFilteredSet.base, isConverted)
  case .subset:
    return showsSort(object.asSubset.base, isConverted)
  case .kSubset:
    return showsSort(object.asKSubset.base, isConverted)
  case .union:
    return showsSort(object.asUnion.base, isConverted)
  case .setOperation:
    return showsSort(object.asSetOperation.left, isConverted)
      || showsSort(object.asSetOperation.right, isConverted)
  case .functionSet:
    return showsSort(object.asFunctionSet.domain, isConverted)
      || showsSort(object.asFunctionSet.range, isConverted)
  case .recordSet:
    return showsComponentSort(object.asRecordSet.sets, isConverted)
  case .productSet:
    return showsComponentSort(object.asProductSet.factors, isConverted)
  case .operator:
    // TLC's toSetEnum reads OpLambdaValue#isNormalized, which throws, where its elements() doesn't.
    return isConverted
  default:
    return false
  }
}

// TLC sorts the sets it enumerates unless their parts were normalized, which sorts the records inside in place, and a typed model value makes that sort throw.
func isSortedLikeTlc(_ value: Value, _ isConverted: Bool) throws -> Bool {
  try !(isTypedModelValueCreated || showsSort(value, isConverted))
    || isNormalizedLikeTlc(value)
}

// TLC's toSetEnum reads whether the sets it combines are normalized before it enumerates them.
func isConvertedSortedLikeTlc(_ value: Value) throws -> Bool {
  guard case .object(let object) = value else { return false }
  switch object.kind {
  case .productSet, .functionSet, .recordSet:
    return try isSortedLikeTlc(value, true)
  case .filteredSet, .setOperation:
    _ = try isNormalizedLikeTlc(value)
    return true
  case .mixedSet, .union, .subset, .kSubset:
    return true
  default:
    return false
  }
}

// TLC's toSetEnum gives the set it builds the mark that its parts read before it enumerates them.
func isConvertedNormalizedLikeTlc(_ value: Value) throws -> Bool {
  guard case .object(let object) = value else { return false }
  switch object.kind {
  case .setOperation, .filteredSet, .functionSet, .recordSet, .productSet:
    return try isNormalizedLikeTlc(value)
  case .subset, .kSubset, .mixedSet:
    return true
  default:
    return false
  }
}

// TLC's elements() streams [S -> T], [l : S], S \X T and set filters past -maxSetSize, which bounds only toSetEnum.
func listUnboundedSet(_ value: Value, _ isStreamed: Bool) throws -> ValueArray {
  guard case .object(let object) = value,
    object.kind == .functionSet || object.kind == .recordSet || object.kind == .productSet
      || object.kind == .filteredSet,
    object.asLazySet.enumerated == nil
  else {
    return try convertArgumentSet(value).elements
  }
  let isSorted = try isConvertedSortedLikeTlc(value)
  if isStreamed && !isSorted && isCartesianProduct(object) {
    return try getStreamedElements(value)
  }
  let isNormalized = try isConvertedNormalizedLikeTlc(value)
  // TLC's toSetEnum frames the set only as its elements() opens it.
  let opened = try setTrace.sets != nil ? openOperandStream(value, false) : nil
  let set = try collectUnboundedSet(object.asLazySet, opened, isSorted)
  setNormalized(set, isNormalized)
  return set.elements
}

func getUnboundedElements(_ value: Value) throws -> ValueArray {
  try listUnboundedSet(value, false)
}

// TLC's toSetEnum lists a product inside a product with elements(), which sorts nothing, and sorts the outer set once.
func getUnsortedUnboundedComponent(_ value: Value) throws -> ValueArray {
  try listUnboundedSet(value, true)
}

func collectUnboundedSet(
  _ value: ConvertibleSetValue, _ opened: OpenedStream?, _ isSorted: Bool
) throws -> SetValue {
  let outerSort = literalSort
  literalSort = .none
  let elements: ValueArray
  do {
    defer { literalSort = outerSort }
    elements = try enumerateSet(
      .object(value), false,
      isSorted ? nil : { .values(try getUnsortedUnboundedComponent($0)) }, opened)
  }
  let set = try createConvertedSet(elements, isSorted)
  if elements.length <= getMaximumSetSize() { value.enumerated = set }
  return set
}

func getStreamedSize(_ set: Value) -> Int? {
  guard case .object(let object) = set else { return nil }
  switch object.kind {
  case .set:
    return object.asSet.elements.length
  case .interval:
    let interval = object.asInterval
    return max(0, interval.high - interval.low + 1)
  case .subset:
    let base = getStreamedSize(object.asSubset.base)
    if base == nil { return nil }
    var size = 1
    for _ in 0..<base! {
      let (product, isOverflow) = size.multipliedReportingOverflow(by: 2)
      if isOverflow { return Int.max }
      size = product
    }
    return size
  case .kSubset:
    let kSubset = object.asKSubset
    let base: Int? = kSubset.size <= 0 ? 0 : getStreamedSize(kSubset.base)
    return base == nil ? nil : getBinomialCoefficient(base!, kSubset.size).clamped
  case .functionSet:
    let functionSet = object.asFunctionSet
    let domain = getStreamedSize(functionSet.domain)
    if domain == nil { return nil }
    if domain == 0 { return 1 }
    let range = getStreamedSize(functionSet.range)
    if range == nil { return nil }
    if range == 0 { return 0 }
    if range == 1 { return 1 }
    var size = 1
    for _ in 0..<domain! {
      let (product, isOverflow) = size.multipliedReportingOverflow(by: range!)
      if isOverflow { return Int.max }
      size = product
    }
    return size
  case .recordSet, .productSet:
    let components =
      object.kind == .recordSet ? object.asRecordSet.sets : object.asProductSet.factors
    var size = 1
    for index in 0..<components.length {
      let componentSize = getStreamedSize(components[index])
      if componentSize == nil { return nil }
      if componentSize == 0 { return 0 }
      let (product, isOverflow) = size.multipliedReportingOverflow(by: componentSize!)
      size = isOverflow ? Int.max : product
    }
    return size
  default:
    return nil
  }
}

// TLC streams a component into the product it collects, so the product fails past -maxSetSize before the component is built.
func isStreamedPastBound(_ set: Value) -> Bool {
  (getStreamedSize(set) ?? 0) > getMaximumSetSize()
}

// TLC streams SUBSET S into a product it collects, so the product fails past -maxSetSize before SUBSET S overflows.
func getCollectedComponent(_ set: Value) throws -> ElementList {
  let shared = try shareSubsetBase(set)
  if let subsets = try getLazySubsets(shared, getMaximumSetSize()) { return .subsets(subsets) }
  return .values(try getUnboundedElements(shared))
}

func getUnsortedComponent(_ set: Value) throws -> ElementList {
  if case .object(let object) = set, isCartesianProduct(object) {
    return .values(try getUnsortedUnboundedComponent(set))
  }
  return try getCollectedComponent(set)
}
