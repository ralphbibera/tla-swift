/// tla-ts src/values.ts, lines 3859 to 4092.

// TLC's ValueVec#sort binary-searches the elements before each one, and only typed model values compare with a neighbor but throw against an element further back.
func isStrictlySorted(_ elements: ValueArray) throws -> Bool {
  let isTyped = hasTypedModelValues()
  var index = 1
  while index < elements.length {
    var low = isTyped ? 0 : index - 1
    while low < index {
      let middle = (low + index) >> 1
      if try compareValues(elements[index], elements[middle]) <= 0 { return false }
      low = middle + 1
    }
    index += 1
  }
  return true
}

func isAscendingIntegers(_ elements: ValueArray) -> Bool {
  for index in 0..<elements.length {
    let element = elements[index]
    let previous: Value? = index > 0 ? elements[index - 1] : nil
    if !element.isNumber { return false }
    if let previous, case .number(let previousNumber) = previous,
      case .number(let elementNumber) = element, previousNumber >= elementNumber
    {
      return false
    }
  }
  return true
}

func createSet(_ elements: ValueArray) throws -> SetValue {
  if try elements.length < 2 || isStrictlySorted(elements) { return createSortedSet(elements) }
  if elements.length > MAXIMUM_INSERTION_SORT_LENGTH && !hasTypedModelValues() {
    let sorted = elements.slice()
    sorted.items = ContiguousArray(try ArraySort.sort(Array(sorted.items), compareValues))
    // TLC makes each element after the first a compareTo receiver, which keeps a set it converts.
    for index in 1..<elements.length { cacheSet(elements[index]) }
    let unique = ValueArray()
    unique.push(sorted[0])
    for index in 1..<sorted.length {
      if try compareValues(unique[unique.length - 1], sorted[index]) != 0 {
        unique.push(sorted[index])
      }
    }
    return createSortedSet(unique)
  }
  let sorted = ValueArray()
  sorted.push(elements[0])
  for index in 1..<elements.length {
    let element = elements[index]
    var low = 0
    var high = sorted.length
    var middle = 0
    var comparison = 0
    while low < high {
      middle = (low + high) >> 1
      comparison = try compareValues(element, sorted[middle])
      if comparison == 0 { break }
      if comparison < 0 { high = middle } else { low = middle + 1 }
    }
    if comparison == 0 { continue }
    let insertion = comparison < 0 ? middle : middle + 1
    sorted.push(element)
    var position = sorted.length - 1
    while position > insertion {
      sorted[position] = sorted[position - 1]
      position -= 1
    }
    sorted[insertion] = element
  }
  for index in 1..<elements.length { cacheSet(elements[index]) }
  return createSortedSet(sorted)
}

// TLC sorts a set literal only once an operation needs it sorted, so building one keeps it unsorted where the sort would evaluate a lazy function or a filter, convert a lazy set, or sort a function or set in place, and sorting it later compares in TLC's order only where it would evaluate a lazy function or a filter.
func createEnumeratedSet(_ elements: ValueArray) throws -> ObjectValue {
  if isAscendingIntegers(elements) { return createSortedSet(elements) }
  // A lazy set that TLC's sort converts sorts what is inside it, so a literal holding one stays unsorted until an operation sorts it.
  for index in 0..<elements.length {
    if isDeeplyNormalizedSet(elements[index]) { return MixedSetValue(elements) }
  }
  let outerSort = literalSort
  literalSort = .building
  defer { literalSort = outerSort }
  let set: ObjectValue = try computeLikeTlcOnFailure(
    { (elements: ValueArray, _: Void?) in try createSet(elements) },
    { (mixed: ValueArray, _: Void?) in MixedSetValue(mixed) },
    elements,
    nil
  )
  if set.kind == .set && set.asSet.elements !== elements { set.asSet.writtenElements = elements }
  return set
}

func sortConvertedLiteral(_ elements: ValueArray) throws -> ValueArray {
  let outerSort = literalSort
  literalSort = .converting
  defer { literalSort = outerSort }
  return try createSet(elements).elements
}

func getSortedDifference(_ left: SetValue, _ right: SetValue) throws -> SetValue {
  if left.elements.length == 0 || right.elements.length == 0 { return left }
  let leftElements = left.elements
  let rightElements = right.elements
  let kept = ValueArray()
  var rightIndex = 0
  for leftIndex in 0..<leftElements.length {
    let element = leftElements[leftIndex]
    while try rightIndex < rightElements.length
      && compareValues(rightElements[rightIndex], element) < 0
    {
      rightIndex += 1
    }
    if try rightIndex < rightElements.length
      && compareValues(rightElements[rightIndex], element) == 0
    {
      continue
    }
    kept.push(element)
  }
  return kept.length == leftElements.length ? left : createSortedSet(kept)
}

func getSortedIntersection(_ left: SetValue, _ right: SetValue) throws -> SetValue {
  let leftElements = left.elements
  let rightElements = right.elements
  let kept = ValueArray()
  var rightIndex = 0
  for leftIndex in 0..<leftElements.length {
    let element = leftElements[leftIndex]
    while try rightIndex < rightElements.length
      && compareValues(rightElements[rightIndex], element) < 0
    {
      rightIndex += 1
    }
    if try rightIndex < rightElements.length
      && compareValues(rightElements[rightIndex], element) == 0
    {
      kept.push(element)
    }
  }
  return kept.length == leftElements.length ? left : createSortedSet(kept)
}

func getSortedUnion(_ left: SetValue, _ right: SetValue) throws -> SetValue {
  if left.elements.length == 0 { return right }
  if right.elements.length == 0 { return left }
  let leftElements = left.elements
  let rightElements = right.elements
  let merged = ValueArray()
  let added = ValueArray()
  var leftIndex = 0
  var rightIndex = 0
  while leftIndex < leftElements.length && rightIndex < rightElements.length {
    let comparison = try compareValues(leftElements[leftIndex], rightElements[rightIndex])
    if comparison < 0 {
      merged.push(leftElements[leftIndex])
      leftIndex += 1
    } else if comparison > 0 {
      added.push(rightElements[rightIndex])
      merged.push(rightElements[rightIndex])
      rightIndex += 1
    } else {
      merged.push(leftElements[leftIndex])
      leftIndex += 1
      rightIndex += 1
    }
  }
  while leftIndex < leftElements.length {
    merged.push(leftElements[leftIndex])
    leftIndex += 1
  }
  while rightIndex < rightElements.length {
    added.push(rightElements[rightIndex])
    merged.push(rightElements[rightIndex])
    rightIndex += 1
  }
  if added.length == 0 { return left }
  let union = createSortedSet(merged)
  if left.hash != 0 && left.hash != UNFINGERPRINTABLE_HASH {
    var hash = left.hash
    var index = 0
    while index < added.length {
      let elementHash = try getValueHash(added[index])
      if elementHash == UNFINGERPRINTABLE_HASH { break }
      hash = hash &+ getElementContribution(elementHash)
      index += 1
    }
    if index == added.length { union.hash = hash }
  }
  if left.fingerprint != 0 {
    var fingerprint = left.fingerprint
    for index in 0..<added.length {
      fingerprint = fingerprint &+ (try getElementFingerprint(added[index]))
    }
    union.fingerprint = fingerprint
  }
  return union
}

// TLC insertion-sorts the keys and reports a repeated one at the position where it finds it.
func getRepeatedKey(_ written: ValueArray) throws -> Value? {
  let keys = written.slice()
  var index = 1
  while index < keys.length {
    let comparison = try compareValues(keys[0], keys[index])
    if comparison == 0 { return keys[index] }
    if comparison > 0 {
      let first = keys[0]
      keys[0] = keys[index]
      keys[index] = first
    }
    index += 1
  }
  index = 2
  while index < keys.length {
    let key = keys[index]
    var position = index
    var comparison = -1
    while position > 0 {
      comparison = try compareValues(key, keys[position - 1])
      if comparison >= 0 { break }
      keys[position] = keys[position - 1]
      position -= 1
    }
    if comparison == 0 { return keys[index] }
    keys[position] = key
    index += 1
  }
  return nil
}

func createFunction(_ pairs: [ValuePair]) throws -> FunctionValue {
  let sorted =
    pairs.count < 2 ? pairs : try ArraySort.sort(pairs) { try compareValues($0.0, $1.0) }
  let domain = ValueArray()
  let range = ValueArray()
  for pair in sorted {
    if try domain.length > 0 && compareValues(domain[domain.length - 1], pair.0) == 0 { continue }
    domain.push(pair.0)
    range.push(pair.1)
  }
  return createSortedFunction(domain, range)
}
