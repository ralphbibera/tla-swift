/// tla-ts src/values.ts, lines 4759 to 5034.

// Deviation from TLC: UnionValue$Enumerator prints itself, a Java object identity, where tla-ts prints the union it enumerates.
func formatUnion(_ value: UnionValue) throws -> String {
  "UNION(\(try formatValue(value.base)))"
}

func describeUnenumerableUnion(_ value: UnionValue) throws -> String {
  "Attempted to enumerate the nonenumerable set:\n\(try formatUnion(value))"
}

func describeUnenumerableUnionSet(_ set: Value, _ index: Int, _ union: UnionValue) throws -> String
{
  index == 0
    ? "Attempted to enumerate UNION(s), but some element of s is nonenumerable."
    : "Attempted to enumerate the nonenumerable set:\n\(prettyPrint(try formatValue(set)))\nwhen enumerating:\n\(prettyPrint(try formatUnion(union)))"
}

func getUnionSet(_ set: Value, _ index: Int, _ union: UnionValue) throws -> Value {
  if isTlcEnumerable(set) { return set }
  // TLC's UnionValue.Enumerator checks the first set as elements() opens it, so the failure names the union as its source.
  if index == 0 { setTrace.sets?.push(.object(union)) }
  throw try createAttemptError { try describeUnenumerableUnionSet(set, index, union) }
}

// TLC converts UNION without a pass over its base first, so a filter's predicate must not run here.
func hasEnumerableElements(_ value: Value) throws -> Bool {
  if isEnumeratedSet(value) {
    return try getWrittenElements(value.object!).every(isEnumerable)
  }
  guard case .object(let object) = value else { return false }
  switch object.kind {
  case .subset, .kSubset:
    return true
  case .filteredSet:
    return try hasEnumerableElements(object.asFilteredSet.base)
  case .setOperation:
    let set = object.asSetOperation
    if set.`operator` != .cup { return try hasEnumerableElements(getDrawnSet(set)) }
    return try hasEnumerableElements(set.left) && hasEnumerableElements(set.right)
  case .union:
    let set = object.asUnion
    if isEnumeratedSet(set.base) {
      return try getWrittenElements(set.base.object!).every(hasEnumerableElements)
    }
    return try set.base.isObject && set.base.kind == .subset
      && hasEnumerableElements(set.base.object!.asSubset.base)
  default:
    return false
  }
}

func isEnumerable(_ value: Value) throws -> Bool {
  guard case .object(let object) = value else { return false }
  switch object.kind {
  case .set, .mixedSet, .interval:
    return true
  case .infiniteSet, .sequenceSet:
    return false
  case .subset:
    let set = object.asSubset
    if try isEnumerable(set.base) { return true }
    return try hasEmptyFunctionBase(set)
  case .kSubset:
    let set = object.asKSubset
    if set.size <= 0 { return true }
    return try isEnumerable(set.base)
  case .filteredSet:
    return try isEnumerable(object.asFilteredSet.base)
  case .functionSet:
    let set = object.asFunctionSet
    if try isEnumerable(set.domain), try isEnumerable(set.range) { return true }
    if (try getEmptiness(set.domain)) == true { return true }
    return (try getEmptiness(value)) == true
  case .recordSet:
    let set = object.asRecordSet
    if try set.sets.every(isEnumerable) { return true }
    return (try getEmptiness(value)) == true
  case .productSet:
    let set = object.asProductSet
    if try set.factors.every(isEnumerable) { return true }
    return (try getEmptiness(value)) == true
  case .union:
    let set = object.asUnion
    if !(try isEnumerable(set.base)) { return false }
    if try hasEnumerableElements(set.base) { return true }
    if isEnumeratedSet(set.base) { return false }
    let found = try someOpenedElement(
      set.base,
      openSetStream(set.base),
      { element in !(try isEnumerable(element)) })
    return !found
  case .setOperation:
    let set = object.asSetOperation
    if set.`operator` == .cup {
      if !(try isEnumerable(set.left)) { return false }
      return try isEnumerable(set.right)
    }
    if set.`operator` == .cap {
      if try isEnumerable(set.left) { return true }
      return try isEnumerable(set.right)
    }
    return try isEnumerable(set.left)
  default:
    return false
  }
}

func getEmptiness(_ value: Value) throws -> Bool? {
  guard case .object(let object) = value else { return nil }
  switch object.kind {
  case .set:
    return object.asSet.elements.length == 0
  case .mixedSet:
    return object.asMixedSet.elements.length == 0
  case .interval:
    let interval = object.asInterval
    return interval.low > interval.high
  case .infiniteSet:
    return object.asInfiniteSet.name == .any ? nil : false
  case .subset, .sequenceSet:
    return false
  case .kSubset:
    let set = object.asKSubset
    return set.size > 0 ? nil : set.size < 0
  case .functionSet:
    let set = object.asFunctionSet
    let isUnit = try getEmptiness(set.domain)
    if isUnit == nil { return nil }
    return isUnit! ? false : try getEmptiness(set.range)
  case .recordSet, .productSet:
    let parts = object.kind == .recordSet ? object.asRecordSet.sets : object.asProductSet.factors
    for part in parts {
      let isEmpty = try getEmptiness(part)
      if isEmpty != false { return isEmpty }
    }
    return false
  case .setOperation, .filteredSet, .union:
    return try isEnumerable(value) ? try toFiniteSet(value).elements.length == 0 : nil
  default:
    return nil
  }
}

func getListLength(_ list: ElementList) -> Int {
  switch list {
  case .values(let values): return values.length
  case .subsets(let subsets): return getLazySubsetCount(subsets)
  }
}

func getCartesianProduct<Element>(
  _ lists: [ElementList], _ isBounded: Bool,
  _ createElement: (ValueArray) throws -> Element
) throws -> [Element] {
  var total = 1
  for list in lists {
    let (product, overflow) = total.multipliedReportingOverflow(by: getListLength(list))
    total = overflow ? Int.max : product
  }
  if isBounded && total > getMaximumSetSize() {
    // TLC's toSetEnum doesn't catch the -maxSetSize failure, so the set it enumerates adds no frame.
    setTrace.sets?.pop()
    throw TlaSetBoundError(getSetBoundMessage())
  }
  if total > MAXIMUM_ARRAY_LENGTH { throw TlaOutOfMemoryError() }
  var elements: [Element] = []
  if total == 0 { return elements }
  let lengths = lists.map(getListLength)
  var positions = [Int](repeating: 0, count: lists.count)
  var combination = ValueArray(
    lists.map { list -> Value in
      switch list {
      case .values(let values): return values[0]
      case .subsets(let subsets): return .object(getLazySubsetAt(subsets, 0))
      }
    })
  var count = 0
  while true {
    elements.append(try createElement(combination))
    if count + 1 == total { return elements }
    combination = combination.slice()
    var index = lists.count - 1
    while index >= 0 {
      let list = lists[index]
      let position = positions[index] + 1 == lengths[index] ? 0 : positions[index] + 1
      positions[index] = position
      switch list {
      case .values(let values): combination[index] = values[position]
      case .subsets(let subsets): combination[index] = .object(getLazySubsetAt(subsets, position))
      }
      if position != 0 { break }
      index -= 1
    }
    count += 1
  }
}

func advanceCombination(_ indices: inout [Int], _ length: Int) -> Bool {
  var position = indices.count - 1
  while position >= 0 {
    if indices[position] < length - indices.count + position {
      indices[position] += 1
      var next = position + 1
      while next < indices.count {
        indices[next] = indices[next - 1] + 1
        next += 1
      }
      return true
    }
    position -= 1
  }
  return false
}

func retreatCombination(_ indices: inout [Int], _ length: Int) -> Bool {
  var position = indices.count - 1
  while position >= 0 {
    if indices[position] > (position == 0 ? 0 : indices[position - 1] + 1) {
      indices[position] -= 1
      var next = position + 1
      while next < indices.count {
        indices[next] = length - indices.count + next
        next += 1
      }
      return true
    }
    position -= 1
  }
  return false
}

func getLazySubsets(_ value: Value, _ maximum: Int = 1_048_576) throws -> LazySubsets? {
  if !isPowerSet(value) { return nil }
  let object = value.object!
  let baseValue = object.kind == .subset ? object.asSubset.base : object.asKSubset.base
  if isOverriddenSet(baseValue) { return nil }
  let sets = setTrace.sets
  sets?.push(value)
  let base: ValueArray?
  if object.kind == .subset {
    base = try getSubsetBase(object.asSubset)
  } else {
    base = try getKSubsetBase(object.asKSubset)
  }
  sets?.pop()
  guard let base = base else { return nil }
  let isPower = object.kind == .subset
  let count =
    isPower
    ? BigInteger.powerOfTwo(base.length).clamped
    : getBinomialCoefficient(base.length, object.asKSubset.size).clamped
  if count <= maximum { return nil }
  return LazySubsets(
    base: base,
    smallest: isPower ? 0 : object.asKSubset.size,
    largest: isPower ? base.length : object.asKSubset.size,
    count: count,
    costNode: object.asLazySet.cost?.node,
    cursor: -1,
    indices: [])
}

func getLazySubsetCount(_ subsets: LazySubsets) -> Int {
  subsets.count
}

private func copyWithCostNode(_ set: SetValue, _ costNode: Int?) -> SetValue {
  let copy = SetValue(set.elements)
  copy.writtenElements = set.writtenElements
  copy.hash = set.hash
  copy.fingerprint = set.fingerprint
  copy.fpCache = set.fpCache
  copy.flags = set.flags
  copy.costNode = costNode
  return copy
}

func getLazySubsetAt(_ subsets: LazySubsets, _ index: Int) -> SetValue {
  if index == subsets.cursor - 1 {
    if !retreatCombination(&subsets.indices, subsets.base.length) {
      let size = subsets.indices.count - 1
      var indices: [Int] = []
      var position = 0
      while position < size {
        indices.append(subsets.base.length - size + position)
        position += 1
      }
      subsets.indices = indices
    }
    subsets.cursor -= 1
  } else if index < subsets.cursor {
    subsets.cursor = -1
  }
  while subsets.cursor < index {
    if subsets.cursor == -1 {
      var indices: [Int] = []
      var position = 0
      while position < subsets.smallest {
        indices.append(position)
        position += 1
      }
      subsets.indices = indices
    } else if !advanceCombination(&subsets.indices, subsets.base.length) {
      var indices: [Int] = []
      var position = 0
      while position < subsets.indices.count + 1 {
        indices.append(position)
        position += 1
      }
      subsets.indices = indices
    }
    subsets.cursor += 1
  }
  let subset = createNormalizedSet(ValueArray(subsets.indices.map { subsets.base[$0] }))
  return subsets.costNode == nil ? subset : copyWithCostNode(subset, subsets.costNode)
}

func someSubset(
  _ base: ValueArray, _ smallest: Int, _ largest: Int,
  _ visit: (SetValue) throws -> Bool, _ costNode: Int?
) throws -> Bool {
  var size = smallest
  while size <= largest {
    var indices: [Int] = []
    var index = 0
    while index < size {
      indices.append(index)
      index += 1
    }
    while true {
      let elements = ValueArray()
      var position = 0
      while position < size {
        elements.push(base[indices[position]])
        position += 1
      }
      let subset = createNormalizedSet(elements)
      let visited = costNode == nil ? subset : copyWithCostNode(subset, costNode)
      if try visit(visited) { return true }
      if !advanceCombination(&indices, base.length) { break }
    }
    size += 1
  }
  return false
}
