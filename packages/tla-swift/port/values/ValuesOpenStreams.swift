/// tla-ts src/values.ts, lines 7159 to 7361.

func getPulledElements(_ stream: ElementStream, _ isBounded: Bool) throws -> ValueArray {
  let elements = ValueArray()
  _ = try somePulledElement(stream) { element in
    if isBounded {
      try addBoundedElement(elements, element)
    } else {
      elements.push(element)
    }
    return false
  }
  return elements
}

func openStream(_ value: Value, _ isEager: Bool) throws -> OpenedStream? {
  guard case .object(let object) = value, !isCachedSet(object) else { return nil }
  switch object.kind {
  case .mixedSet:
    _ = try toFiniteSet(value)
    return nil
  case .filteredSet:
    let set = object.asFilteredSet
    if !isTlcEnumerable(set.base) { _ = try toFiniteSet(value) }
    return try openOperandStream(set.base, isEager)
  case .union:
    let union = object.asUnion
    if !isEnumeratedSet(union.base) { return try openUnionPart(union) }
    let unionSets = try toFiniteSet(union.base).elements
    if unionSets.length > 0 {
      return try openOperandStream(try getUnionSet(unionSets[0], 0, union), isEager)
    }
    return nil
  case .setOperation:
    let operation = object.asSetOperation
    if operation.`operator` == .minus && !isTlcEnumerable(operation.left) {
      _ = try toFiniteSet(value)
    }
    if operation.`operator` == .cap
      && !isTlcEnumerable(operation.left) && !isTlcEnumerable(operation.right)
    {
      _ = try toFiniteSet(value)
    }
    if operation.`operator` == .cup {
      if !isTlcEnumerable(operation.left) || !isTlcEnumerable(operation.right) {
        _ = try toFiniteSet(value)
      }
      let left = try openOperandStream(operation.left, true)
      let right = try openOperandStream(operation.right, true)
      return left != nil || right != nil ? CupStream(left: left, right: right) : nil
    }
    return try openOperandStream(
      operation.`operator` == .cap && !isTlcEnumerable(operation.left)
        ? operation.right : operation.left,
      isEager)
  case .functionSet, .recordSet, .productSet:
    let product = unsafeDowncast(object, to: CartesianProduct.self)
    if try isPredicatedProduct(product) { return try openProductStream(product) }
    if isEager { try openCombinedStream(product) }
    return nil
  case .subset:
    if isEager { try openCombinedStream(object.asSubset) }
    return nil
  case .kSubset:
    if !isEager { return nil }
    let set = object.asKSubset
    let shared = try shareSubsetBase(value)
    if shared !== value { return try openPart(shared) }
    if set.enumerated == nil { _ = try getKSubsetBase(set) }
    return nil
  default:
    return nil
  }
}

// TLC's elements() does this work up front, which shows only in frames or before S \cup T streams its other operand.
func openCombinedStream(_ value: ConvertibleSetValue) throws {
  switch value.kind {
  case .subset:
    let set = value.asSubset
    let base = set.base
    if set.enumerated != nil || base.kind == .set { return }
    if base.kind == .interval {
      _ = try getCardinality(base)
      return
    }
    _ = try getSubsetBase(set)
    return
  case .functionSet:
    let set = value.asFunctionSet
    if set.enumerated != nil { return }
    if try shouldCheckProductEmptiness() && isEmptySet(.object(set)) { return }
    let domain = set.domain
    _ = try openOperandStream(domain, true)
    if isOverriddenSet(domain) {
      throw try createAttemptError { try describeUnenumerableFunctionSet("domain D", domain) }
    }
    if case .object(let domainObject) = domain, isLazySet(domainObject) {
      _ = try convertArgumentSet(domain)
    }
    let isEmpty = try isEmptySet(domain)
    if (!isEmpty || isVersion174) && isOverriddenSet(set.range) {
      throw try createAttemptError { try describeUnenumerableFunctionSet("range R", set.range) }
    }
    if isEmpty { return }
    // TLC allocates per element of an interval domain that its enumerator never lists.
    if domain.kind == .interval { _ = try getEnumeratedDomainSize(set) }
    _ = try openOperandStream(set.range, true)
    return
  case .recordSet, .productSet:
    let set = unsafeDowncast(value, to: CartesianProduct.self)
    if set.enumerated != nil { return }
    if try shouldCheckProductEmptiness() && isEmptySet(.object(set)) { return }
    let sets = value.kind == .recordSet ? value.asRecordSet.sets : value.asProductSet.factors
    for index in 0..<sets.length {
      let component = try getEnumerableComponent(set, index)
      _ = try openOperandStream(component, true)
      if try !shouldCheckProductEmptiness() && isEmptySet(component) { return }
    }
  default:
    return
  }
}

func getEnumeratedDomainSize(_ set: FunctionSetValue) throws -> Int {
  let size = try getCardinality(set.domain)
  if size > maximumArrayLength {
    setTrace.sets?.push(.object(set))
    throw createAllocationError(size)
  }
  return size
}

func openOperandStream(_ value: Value, _ isEager: Bool) throws -> OpenedStream? {
  let sets = setTrace.sets
  sets?.push(value)
  let opened = try openStream(value, isEager || sets != nil)
  sets?.pop()
  return opened
}

func openSetStream(_ value: Value) throws -> OpenedStream? {
  guard case .object(let object) = value, !isCachedSet(object) else { return nil }
  return try openOperandStream(value, false)
}

func describeUnenumerableCup(_ union: SetOperationValue) throws -> String {
  "Attempted to enumerate S \\cup T when S:\n\(prettyPrint(try formatValue(union.left)))\nand T:\n\(prettyPrint(try formatValue(union.right)))\nare not both enumerable"
}

func enumerateUnion(_ union: ConvertibleSetValue, _ opened: OpenedStream?) throws -> ValueArray {
  let elements = ValueArray()
  let add: (Value) throws -> Bool = { element in
    try addBoundedElement(elements, element)
    return false
  }
  if union.kind == .union {
    _ = try someOpenedElement(
      .object(union), try opened ?? openSetStream(.object(union)), add, elements)
  } else {
    let operation = union.asSetOperation
    if !isTlcEnumerable(operation.left) || !isTlcEnumerable(operation.right) {
      throw try createAttemptError { try describeUnenumerableCup(operation) }
    }
    let cup: CupStream?
    if opened?.kind == .cup {
      cup = unsafeDowncast(opened!, to: CupStream.self)
    } else {
      cup = nil
    }
    let left: OpenedStream?
    if cup != nil {
      left = cup!.left
    } else {
      left = try openOperandStream(operation.left, true)
    }
    let right: OpenedStream?
    if cup != nil {
      right = cup!.right
    } else {
      right = try openOperandStream(operation.right, true)
    }
    _ = try someOpenedElement(operation.left, left, add, elements)
    _ = try someOpenedElement(operation.right, right, add, elements)
  }
  return try toFiniteSet(.object(createEnumeratedSet(elements))).elements
}

// TLC's toSetEnum keeps nothing, so a filter whose pass observes something runs it again on the next pass.
func toBoundSet(_ value: Value) throws -> SetValue {
  guard case .object(let object) = value, object.kind == .filteredSet else {
    return try toFiniteSet(value)
  }
  let filter = object.asFilteredSet
  if !filter.isPassObserved || filter.isCached || filter.enumerated != nil {
    return try toFiniteSet(value)
  }
  let set = try toFiniteSet(value)
  filter.enumerated = nil
  return set
}

func getNormalizedSetElements(_ value: Value, _ isBounded: Bool) throws -> ValueArray {
  try markSortedSet(value)
  let object: ObjectValue
  if case .object(let valueObject) = value,
    valueObject.kind == .setOperation || valueObject.kind == .union
      || (isBounded
        && (valueObject.kind == .functionSet || valueObject.kind == .recordSet
          || valueObject.kind == .productSet)),
    valueObject.asLazySet.enumerated == nil
  {
    object = valueObject
  } else {
    if isBounded {
      return try toBoundSet(value).elements
    }
    return try getUnboundedElements(value)
  }
  let isRepeated: Bool
  if object.kind == .union {
    isRepeated = try hasObservedPass(value)
  } else if object.kind == .setOperation {
    isRepeated = try object.asSetOperation.hasFilter && hasObservedPass(value)
  } else {
    isRepeated =
      try unsafeDowncast(object, to: CartesianProduct.self).hasFilter && hasObservedPass(value)
  }
  let isSorted = try isConvertedSortedLikeTlc(value)
  let isNormalized = try isConvertedNormalizedLikeTlc(value)
  // TLC frames the set as its elements() opens the stream, but not as toSetEnum collects it.
  let getElements: ((Value) throws -> ElementList)?
  if isSorted {
    getElements = nil
  } else {
    getElements = getUnsortedComponent
  }
  let opened: OpenedStream?
  if setTrace.sets != nil {
    opened = try openOperandStream(value, false)
  } else {
    opened = nil
  }
  let elements = try enumerateSet(value, true, getElements, opened)
  let set = try createConvertedSet(elements, isSorted)
  setNormalized(set, isNormalized)
  if !isRepeated { object.asLazySet.enumerated = set }
  return set.elements
}
