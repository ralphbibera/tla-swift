/// tla-ts src/community-sequences.ts

private let value = "tlc2.value.impl.Value"
private let operatorValue = "tlc2.value.impl.OpValue"
private let maximumJavaInsertionSortLength = 32

private struct SubSequenceBounds {
  let elements: ValueArray
  let first: Int
  let last: Int
}

/// The elements of a sequence, or the units of a string, each as a string.
private func getPrefixUnits(_ value: Value, _ isString: Bool) throws -> ValueArray? {
  if !isString { return try getSequenceElements(value) }
  guard case .string(let string) = value else { return nil }
  return ValueArray(string.units.map { .string(TlaString.get([$0])) })
}

private func findText(_ search: [UInt16], _ text: [UInt16], _ start: Int) -> Int? {
  var index = start
  while index + search.count <= text.count {
    if text[index..<(index + search.count)].elementsEqual(search) { return index }
    index += 1
  }
  return nil
}

/// `text.replace(search, () => replacement)`
private func replaceFirst(_ replacement: [UInt16], _ search: [UInt16], _ text: [UInt16])
  -> [UInt16]
{
  guard let index = findText(search, text, 0) else { return text }
  return Array(text[..<index]) + replacement + Array(text[(index + search.count)...])
}

private func replaceAll(_ replacement: [UInt16], _ search: [UInt16], _ text: [UInt16])
  -> [UInt16]
{
  if search.isEmpty { return text.isEmpty ? replacement : text.flatMap { replacement + [$0] } }
  var result: [UInt16] = []
  var position = 0
  while let index = findText(search, text, position) {
    result += text[position..<index]
    result += replacement
    position = index + search.count
  }
  return result + text[position...]
}

private func getSignature(_ method: String, _ parameters: [String], _ result: String = value)
  -> String
{
  "public static \(result) tlc2.overrides.\(method)(\(parameters.joined(separator: ",")))"
}

private func createArgumentError(_ name: String, _ expected: String, _ value: Value) throws
  -> TlaModuleError
{
  TlaModuleError(
    "The argument of \(name) should be a \(expected), but instead it is:\n\(prettyPrint(try formatValue(value)))"
  )
}

private func createDomainError(
  _ position: String, _ name: String, _ sequence: Value, _ value: Value
) throws -> TlaModuleError {
  TlaModuleError(
    "The \(position) argument of \(name) must be in the domain of its first argument:\n\(prettyPrint(try formatValue(sequence)))\n, but instead it is\n\(prettyPrint(try formatValue(value)))"
  )
}

private func getNormalizedElements(_ value: Value) throws -> ValueArray? {
  isTlcEnumerable(value)
    ? try getSortedFiniteElements(.object(try toSetEnumLikeTlc(value))) : nil
}

private func getSequence(
  _ args: ValueArray, _ index: Int, _ position: String, _ name: String
) throws -> ValueArray {
  let value = try getValue(args, index, name)
  let elements = try getSequenceElements(value)
  if elements == nil {
    throw try createModuleArgumentError(position, name, "sequence", value)
  }
  return elements!
}

private func getOnlySequence(_ value: Value, _ name: String) throws -> ValueArray {
  let elements = try getSequenceElements(value)
  if elements == nil { throw try createArgumentError(name, "sequence", value) }
  return elements!
}

// Java's Arrays.sort compares a short array's elements in another order than V8's sort, which decides the pair a failed comparison names.
private func sortLikeJava<Element>(
  _ elements: [Element], _ compare: (Element, Element) throws -> Int
) throws -> [Element] {
  if elements.count >= maximumJavaInsertionSortLength {
    return try ArraySort.sort(elements, compare)
  }
  if elements.count < 2 { return elements }
  var sortedLength = 2
  let isDescending = try compare(elements[1], elements[0]) < 0
  while try sortedLength < elements.count
    && (compare(elements[sortedLength], elements[sortedLength - 1]) < 0) == isDescending
  {
    sortedLength += 1
  }
  var sorted = Array(elements[0..<sortedLength])
  if isDescending { sorted.reverse() }
  var index = sortedLength
  while index < elements.count {
    var low = 0
    var high = index
    while low < high {
      let middle = (low + high) >> 1
      if try compare(elements[index], sorted[middle]) < 0 {
        high = middle
      } else {
        low = middle + 1
      }
    }
    sorted.insert(elements[index], at: low)
    index += 1
  }
  return sorted
}

private func areDistinct(_ values: ValueArray) throws -> Bool {
  var left = 0
  while left < values.length {
    var right = left + 1
    while right < values.length {
      if try isEqualLikeTlc(values[left], values[right]) { return false }
      right += 1
    }
    left += 1
  }
  return true
}

private func isInjective(_ value: Value) throws -> Bool {
  if case .object(let object) = value, object.kind == .function,
    getFunctionClass(value) == .tuple || getDomainInterval(object.asFunction.domain)?.low == 1
  {
    return try areDistinct(object.asFunction.range)
  }
  let elements = try getSequenceElements(value)
  if elements != nil {
    let sorted = try sortLikeJava(Array(elements!.items), compareValues)
    var index = 1
    while index < sorted.count {
      if try isEqualLikeTlc(sorted[index - 1], sorted[index]) { return false }
      index += 1
    }
    return true
  }
  if case .object(let object) = value, object.kind == .recordSet {
    return try areDistinct(object.asRecordSet.sets)
  }
  if isFunctionValue(value) {
    return try areDistinct(try toFunctionRecord(value.object!).range)
  }
  throw try createArgumentError("IsInjective", "function", value)
}

private func invertFunction(_ value: Value) throws -> FunctionValue {
  if !isFunctionValue(value) { throw try createArgumentError("AntiFunction", "functions", value) }
  let record = try toFunctionRecord(value.object!)
  let order = try sortLikeJava(Array(0..<record.range.length)) { left, right in
    try compareValues(record.range[left], record.range[right])
  }
  let domain = ValueArray()
  let range = ValueArray()
  for index in order {
    let result = record.range[index]
    if try domain.length > 0 && isEqualLikeTlc(result, domain[domain.length - 1]) {
      continue
    }
    domain.push(result)
    range.push(record.domain[index])
  }
  return createSortedFunction(domain, range)
}

private func foldOnSet(
  _ operatorFunction: OperatorValue, _ base: Value, _ set: Value,
  _ getOperand: @escaping (Value) throws -> Value, _ coverage: ChargeTable?
) throws -> Value {
  var result = base
  let visit: (Value) throws -> Bool = { element in
    result = try operatorFunction.call(ValueArray([try getOperand(element), result]))
    return false
  }
  if coverage == nil {
    _ = try someStreamedElement(set, visit)
    return result
  }
  if try forEachChargedElement(coverage!, set, { _ = try visit($0) }) { return result }
  let drawn = try shareSubsetBase(set, coverage)
  let elements = try getChargedElements(coverage!, drawn) { try getStreamedElements(drawn) }
  let draws = try createChargedEnumerator(coverage!, drawn, .values(elements), false)
  for element in elements {
    _ = try draws.next()
    _ = try visit(element)
  }
  _ = try draws.next()
  return result
}

private func applyIndex(_ value: Value, _ index: Value, _ coverage: ChargeTable?) throws -> Value {
  if let coverage { return try applyFunctionWith(value, index, nil, coverage.isMember, nil) }
  return try applyFunction(value, index)
}

private func foldFunction(
  _ args: ValueArray, _ name: String, _ coverage: ChargeTable?
) throws -> Value {
  let value = try getValue(args, 2, name)
  if !isFunctionValue(value) {
    throw try createModuleArgumentError("third", "FoldFunction", "function", value)
  }
  return try foldOnSet(
    try getOperator(args, 0, name),
    try getValue(args, 1, name),
    try getDomainLikeTlc(value.object!),
    { index in try applyIndex(value, index, coverage) },
    coverage
  )
}

private func foldFunctionOnSet(_ args: ValueArray, _ context: Context?) throws -> Value {
  let value = try getValue(args, 2, "FoldFunctionOnSet")
  if !isFunctionValue(value) {
    throw try createModuleArgumentError("third", "FoldFunctionOnSet", "function", value)
  }
  let indices = try getValue(args, 3, "FoldFunctionOnSet")
  if !isTlcEnumerable(indices) {
    throw try createModuleArgumentError("fourth", "FoldFunctionOnSet", "set", indices)
  }
  let coverage = context?.environment.coverage
  return try foldOnSet(
    try getOperator(args, 0, "FoldFunctionOnSet"),
    try getValue(args, 1, "FoldFunctionOnSet"),
    indices,
    { index in try applyIndex(value, index, coverage) },
    coverage
  )
}

// All builtin tables below are read-only after initialization. Overrides modify copies.
nonisolated(unsafe) let functionsOperators: [Builtin] = [
  overrideWithJava(
    defineOperator("IsInjective", 1) { args in
      .boolean(try isInjective(try getValue(args, 0, "IsInjective")))
    },
    getSignature("Functions.IsInjective", [value], "tlc2.value.impl.BoolValue")
  ),
  overrideWithJava(
    defineOperator("AntiFunction", 1) { args in
      .object(try invertFunction(try getValue(args, 0, "AntiFunction")))
    },
    getSignature("Functions.antiFunction", [value])
  ),
  overrideWithJava(
    defineHigherOrderOperator("FoldFunction", 3) { args, context in
      try foldFunction(args, "FoldFunction", context?.environment.coverage)
    },
    getSignature("Functions.foldFunction", [operatorValue, value, value])
  ),
  overrideWithJava(
    defineHigherOrderOperator("FoldFunctionOnSet", 4) { args, context in
      try foldFunctionOnSet(args, context)
    },
    getSignature("Functions.foldFunctionOnSet", [operatorValue, value, value, value])
  ),
]

private func getSetElements(_ set: Value) throws -> ValueArray {
  try getSortedFiniteElements(.object(try toSetEnumLikeTlc(set)))
}

private func countAccepted(
  _ test: OperatorValue, _ set: Value, _ coverage: ChargeTable?
) throws -> Int {
  let elements =
    coverage == nil
    ? try getSetElements(set)
    : try getChargedElements(coverage!, set) { try getSetElements(set) }
  let draws = try coverage.map {
    try createBoundEnumerator(
      $0, ChargedBound(kind: .drained, value: set, elements: .values(elements)))
  }
  var count = 0
  for element in elements {
    _ = try draws?.next()
    if try isAccepted(test, element, "second", "Quantify", "boolean-valued operator") {
      count += 1
    }
  }
  _ = try draws?.next()
  return count
}

private func foldSet(_ args: ValueArray, _ context: Context?) throws -> Value {
  let set = try getValue(args, 2, "FoldSet")
  if !isTlcEnumerable(set) {
    throw TlaEvaluationError(
      "Cannot cast tlc2.value.impl.\(getJavaClassName(set)) to tlc2.value.impl.Enumerable")
  }
  return try foldOnSet(
    try getOperator(args, 0, "FoldSet"),
    try getValue(args, 1, "FoldSet"),
    set,
    { element in element },
    context?.environment.coverage
  )
}

private func quantify(_ args: ValueArray, _ context: Context?) throws -> Value {
  let set = try getValue(args, 0, "Quantify")
  if !isTlcEnumerable(set) {
    throw try createModuleArgumentError("first", "Quantify", "set", set)
  }
  return .number(
    try countAccepted(
      try getOperator(args, 1, "Quantify"), set, context?.environment.coverage))
}

private func kSubset(_ args: ValueArray, _ context: Context?) throws -> Value {
  let sizeValue = try getValue(args, 0, "kSubset")
  guard case .number(let size) = sizeValue else {
    throw try createModuleArgumentError("first", "kSubset", "natural number", sizeValue)
  }
  let base = try getValue(args, 1, "kSubset")
  if !isSetValue(base) {
    throw try createModuleArgumentError("second", "kSubset", "set", base)
  }
  let coverage = context?.environment.coverage
  return .object(
    KSubsetValue(
      base, size,
      coverage.map { SetCost(node: getValueNode($0, base), charges: $0, isConverted: false) }))
}

nonisolated(unsafe) let finiteSetsOperators: [Builtin] = [
  overrideWithJava(
    defineHigherOrderOperator("FoldSet", 3) { args, context in try foldSet(args, context) },
    getSignature("FiniteSetsExt.foldSet", [operatorValue, value, "tlc2.value.impl.Enumerable"])
  ),
  overrideWithJava(
    defineHigherOrderOperator("Quantify", 2) { args, context in try quantify(args, context) },
    getSignature("FiniteSetsExt.quantify", [value, operatorValue])
  ),
  overrideWithJava(
    defineContextOperator("kSubset", 2) { args, context in try kSubset(args, context) },
    getSignature("FiniteSetsExt.kSubset", [value, value])
  ),
]

private func createMultiplicityError(_ element: Value, _ multiplicity: Value) throws
  -> TlaModuleError
{
  let count = prettyPrint(try formatValue(multiplicity))
  return TlaModuleError(
    "Applying FoldBag to the following value,\nwhich is not an element of Nat:\n\(count) (in: \(prettyPrint(try formatValue(element))):>\(count))"
  )
}

private func foldBag(_ args: ValueArray) throws -> Value {
  let operatorFunction = try getOperator(args, 0, "FoldBag")
  var result = try getValue(args, 1, "FoldBag")
  let bag = try getValue(args, 2, "FoldBag")
  if !isFunctionValue(bag) {
    throw try createModuleArgumentError("third", "FoldBag", "bag", bag)
  }
  for (element, count) in getWrittenPairs(try toFunctionRecord(bag.object!)) {
    guard case .number(let copies) = count, copies > 0 else {
      throw try createMultiplicityError(element, count)
    }
    for _ in 0..<copies {
      result = try operatorFunction.call(ValueArray([result, element]))
    }
  }
  return result
}

nonisolated(unsafe) let communityBagsOperators: [Builtin] = [
  overrideWithJava(
    defineHigherOrderOperator("FoldBag", 3) { args, _ in try foldBag(args) },
    getSignature("BagsExt.foldBag", [operatorValue, value, value])
  )
]

private func isAccepted(
  _ test: OperatorValue, _ element: Value, _ position: String, _ name: String, _ expected: String
) throws -> Bool {
  let result = try test.call(ValueArray([element]))
  guard case .boolean(let isTrue) = result else {
    throw try createModuleArgumentError(position, name, expected, .object(test))
  }
  return isTrue
}

private func getSubSequenceBounds(_ args: ValueArray, _ name: String) throws -> SubSequenceBounds {
  let elements = try getSequence(args, 0, "first", name)
  let firstValue = try getValue(args, 1, name)
  guard case .number(let first) = firstValue else {
    throw try createModuleArgumentError("second", name, "natural", firstValue)
  }
  let lastValue = try getValue(args, 2, name)
  guard case .number(let last) = lastValue else {
    throw try createModuleArgumentError("third", name, "natural", lastValue)
  }
  if first <= last {
    if first < 1 || first > elements.length {
      throw try createDomainError(
        "second", name, try getValue(args, 0, name), .number(first))
    }
    if last < 1 || last > elements.length {
      throw try createDomainError(
        "third", name, try getValue(args, 0, name), .number(last))
    }
  }
  return SubSequenceBounds(elements: elements, first: first, last: last)
}

private func getCommonLength(_ prefix: ValueArray, _ other: ValueArray, _ length: Int) throws
  -> Int
{
  var index = 0
  while try index < length && isEqualLikeTlc(prefix[index], other[index]) { index += 1 }
  return index
}

private func getLongestCommonPrefix(_ value: Value) throws -> Value {
  let elements = try getNormalizedElements(value)
  if elements == nil || elements!.length == 0 {
    throw try createArgumentError("LongestCommonPrefix", "non-empty set", value)
  }
  let first = elements![0]
  let isString: Bool
  if case .string = first { isString = true } else { isString = false }
  let prefix = try getPrefixUnits(first, isString)
  if prefix == nil {
    throw try createArgumentError("LongestCommonPrefix", "sequence", value)
  }
  var length = prefix!.length
  var index = 1
  while index < elements!.length {
    let element = elements![index]
    index += 1
    let other = try getPrefixUnits(element, isString)
    if other == nil {
      throw try createArgumentError("LongestCommonPrefix", "sequence", value)
    }
    if length == 0 { continue }
    // Deviation from TLC: it orders strings by when it first saw them, so longestCommonPrefix reads past the end of a string shorter than the first one.
    length = try getCommonLength(prefix!, other!, min(length, other!.length))
    if length == 0 { break }
  }
  if isString {
    var text: [UInt16] = []
    for unit in prefix!.slice(0, length) {
      if case .string(let string) = unit { text += string.units }
    }
    return .string(rankString(TlaString.get(text)))
  }
  return .object(createTuple(prefix!.slice(0, length)))
}

private func isPrefix(_ left: Value, _ right: Value) throws -> Bool {
  if case .string(let leftText) = left, case .string(let rightText) = right {
    return rightText.units.starts(with: leftText.units)
  }
  let prefix = try getSequenceElements(left)
  let elements = try getSequenceElements(right)
  if prefix == nil || elements == nil {
    throw TlaNullPointerError(
      "Cannot invoke \"tlc2.value.impl.TupleValue.size()\" because \"<local\(prefix == nil ? 2 : 3)>\" is null"
    )
  }
  return try prefix!.length <= elements!.length
    && getCommonLength(prefix!, elements!, prefix!.length) == prefix!.length
}

private func getSubsequences(_ value: Value) throws -> Value {
  let elements = try getOnlySequence(value, "AllSubSeqs")
  let count = raiseSize(2, elements.length)
  if count > maximumArrayLength { throw TlaOutOfMemoryError() }
  let subsequences = ValueArray()
  for mask in 0..<count {
    let chosen = ValueArray()
    for index in 0..<elements.length where mask & (1 << index) != 0 {
      chosen.push(elements[index])
    }
    subsequences.push(.object(createTuple(chosen)))
  }
  return .object(try createEnumeratedSet(subsequences))
}

private func defineReplacement(
  _ name: String, _ method: String, _ evaluateReplaced: @escaping EvaluateReplaced,
  _ replace: @escaping ([UInt16], [UInt16], [UInt16]) -> [UInt16]
) -> Builtin {
  let builtin = defineLazyOperator(name, 3) { args, context in
    let replacement = try getThunk(args, 0, name)()
    let search = try getThunk(args, 1, name)()
    let text = try getThunk(args, 2, name)()
    if case .string(let replacementText) = replacement,
      case .string(let searchText) = search,
      case .string(let givenText) = text
    {
      return .string(
        rankString(
          TlaString.get(
            replace(replacementText.units, searchText.units, givenText.units))))
    }
    return try evaluateReplaced(name, args, context)
  }
  builtin.isStateLevel = false
  return overrideWithJava(
    builtin,
    getSignature(
      "SequencesExt.\(method)",
      [
        "tlc2.tool.impl.Tool",
        "tla2sany.semantic.ExprOrOpArgNode[]",
        "tlc2.util.Context",
        "tlc2.tool.TLCState",
        "tlc2.tool.TLCState",
        "int",
        "tlc2.tool.coverage.CostModel",
      ]))
}

private func setToSeq(_ args: ValueArray) throws -> Value {
  let elements = try getNormalizedElements(try getValue(args, 0, "SetToSeq"))
  if elements == nil {
    throw TlaNullPointerError(
      "Cannot invoke \"tlc2.value.impl.Value.normalize()\" because the return value of \"tlc2.value.impl.Value.toSetEnum()\" is null"
    )
  }
  return .object(createTuple(elements!.slice()))
}

private func setToSeqs(_ args: ValueArray) throws -> Value {
  try createPermutationSet(
    try getSetArgumentElements(
      try getValue(args, 0, "SetToSeqs"), "SetToSeqs", "a finite set")
  ) { _, range in .object(createTuple(range)) }
}

private func contains(_ args: ValueArray) throws -> Value {
  let elements = try getOnlySequence(try getValue(args, 0, "Contains"), "Contains")
  let searched = try getValue(args, 1, "Contains")
  return .boolean(
    try elements.some { element in try isEqualLikeTlc(element, searched) })
}

private func foldLeft(_ args: ValueArray) throws -> Value {
  let operatorFunction = try getOperator(args, 0, "FoldLeft")
  var result = try getValue(args, 1, "FoldLeft")
  for element in try getSequence(args, 2, "third", "FoldLeft") {
    result = try operatorFunction.call(ValueArray([result, element]))
  }
  return result
}

private func foldRight(_ args: ValueArray) throws -> Value {
  let operatorFunction = try getOperator(args, 0, "FoldRight")
  let elements = try getSequence(args, 1, "second", "FoldRight")
  var result = try getValue(args, 2, "FoldRight")
  var index = elements.length - 1
  while index >= 0 {
    result = try operatorFunction.call(ValueArray([elements[index], result]))
    index -= 1
  }
  return result
}

private func foldLeftDomain(_ args: ValueArray) throws -> Value {
  let operatorFunction = try getOperator(args, 0, "FoldLeftDomain")
  var result = try getValue(args, 1, "FoldLeftDomain")
  let length = try getSequence(args, 2, "third", "FoldLeftDomain").length
  var index = 1
  while index <= length {
    result = try operatorFunction.call(ValueArray([result, .number(index)]))
    index += 1
  }
  return result
}

private func foldRightDomain(_ args: ValueArray) throws -> Value {
  let operatorFunction = try getOperator(args, 0, "FoldRightDomain")
  let length = try getSequence(args, 1, "second", "FoldRightDomain").length
  var result = try getValue(args, 2, "FoldRightDomain")
  var index = length
  while index > 0 {
    result = try operatorFunction.call(ValueArray([.number(index), result]))
    index -= 1
  }
  return result
}

private func selectInSeq(_ args: ValueArray) throws -> Value {
  let elements = try getSequence(args, 0, "first", "SelectInSeq")
  let test = try getOperator(args, 1, "SelectInSeq")
  var index = 0
  while index < elements.length {
    if try isAccepted(test, elements[index], "third", "SelectInSeq", "boolean-valued operator") {
      return .number(index + 1)
    }
    index += 1
  }
  return .number(0)
}

private func selectInSubSeq(_ args: ValueArray) throws -> Value {
  let bounds = try getSubSequenceBounds(args, "SelectInSubSeq")
  let test = try getOperator(args, 3, "SelectInSubSeq")
  var index = bounds.first
  while index <= bounds.last {
    let element = bounds.elements[index - 1]
    if try isAccepted(test, element, "fourth", "SelectInSubSeq", "boolean-valued operator") {
      return .number(index)
    }
    index += 1
  }
  return .number(0)
}

private func selectLastInSeq(_ args: ValueArray) throws -> Value {
  let elements = try getSequence(args, 0, "first", "SelectLastInSeq")
  let test = try getOperator(args, 1, "SelectLastInSeq")
  var index = elements.length
  while index > 0 {
    let element = elements[index - 1]
    if try isAccepted(test, element, "third", "SelectLastInSeq", "boolean-valued function") {
      return .number(index)
    }
    index -= 1
  }
  return .number(0)
}

private func selectLastInSubSeq(_ args: ValueArray) throws -> Value {
  let bounds = try getSubSequenceBounds(args, "SelectLastInSubSeq")
  let test = try getOperator(args, 3, "SelectLastInSubSeq")
  var index = bounds.last
  while index >= bounds.first {
    let element = bounds.elements[index - 1]
    if try isAccepted(test, element, "fourth", "SelectLastInSubSeq", "boolean-valued function") {
      return .number(index)
    }
    index -= 1
  }
  return .number(0)
}

private func removeFirst(_ args: ValueArray) throws -> Value {
  let elements = try getSequence(args, 0, "first", "RemoveFirst")
  let removed = try getValue(args, 1, "RemoveFirst")
  var position = -1
  var index = 0
  while index < elements.length {
    if try isEqualLikeTlc(elements[index], removed) {
      position = index
      break
    }
    index += 1
  }
  let kept = ValueArray()
  for index in 0..<elements.length where index != position {
    kept.push(elements[index])
  }
  return .object(createTuple(kept))
}

private func removeFirstMatch(_ args: ValueArray) throws -> Value {
  let elements = try getSequence(args, 0, "first", "RemoveFirstMatch")
  let test = try getOperator(args, 1, "RemoveFirstMatch")
  var position = -1
  var index = 0
  while index < elements.length {
    if try isAccepted(
      test, elements[index], "second", "RemoveFirstMatch", "boolean-valued function")
    {
      position = index
      break
    }
    index += 1
  }
  let kept = ValueArray()
  for index in 0..<elements.length where index != position {
    kept.push(elements[index])
  }
  return .object(createTuple(kept))
}

private func suffixes(_ args: ValueArray) throws -> Value {
  let elements = try getOnlySequence(try getValue(args, 0, "Suffixes"), "Suffixes")
  let suffixes = ValueArray()
  var start = elements.length
  while start >= 0 {
    suffixes.push(.object(createTuple(elements.slice(start))))
    start -= 1
  }
  return .object(createNormalizedSet(suffixes))
}

func createSequencesOperators(_ evaluateReplaced: @escaping EvaluateReplaced) -> [Builtin] {
  [
    overrideWithJava(
      defineOperator("SetToSeq", 1) { args in try setToSeq(args) },
      getSignature("SequencesExt.SetToSeq", [value])
    ),
    overrideWithJava(
      defineOperator("SetToSeqs", 1) { args in try setToSeqs(args) },
      getSignature("SequencesExt.SetToSeqs", [value])
    ),
    overrideWithJava(
      defineOperator("Contains", 2) { args in try contains(args) },
      getSignature("SequencesExt.Contains", [value, value])
    ),
    overrideWithJava(
      defineOperator("LongestCommonPrefix", 1) { args in
        try getLongestCommonPrefix(try getValue(args, 0, "LongestCommonPrefix"))
      },
      getSignature("SequencesExt.longestCommonPrefix", [value])
    ),
    overrideWithJava(
      defineHigherOrderOperator("FoldSeq", 3) { args, context in
        try foldFunction(args, "FoldSeq", context?.environment.coverage)
      },
      getSignature("SequencesExt.foldSeq", [operatorValue, value, value])
    ),
    overrideWithJava(
      defineHigherOrderOperator("FoldLeft", 3) { args, _ in try foldLeft(args) },
      getSignature("SequencesExt.foldLeft", [operatorValue, value, value])
    ),
    overrideWithJava(
      defineHigherOrderOperator("FoldRight", 3) { args, _ in try foldRight(args) },
      getSignature("SequencesExt.foldRight", [operatorValue, value, value])
    ),
    overrideWithJava(
      defineHigherOrderOperator("FoldLeftDomain", 3) { args, _ in try foldLeftDomain(args) },
      getSignature("SequencesExt.foldLeftDomain", [operatorValue, value, value])
    ),
    overrideWithJava(
      defineHigherOrderOperator("FoldRightDomain", 3) { args, _ in try foldRightDomain(args) },
      getSignature("SequencesExt.foldRightDomain", [operatorValue, value, value])
    ),
    defineReplacement("ReplaceFirstSubSeq", "replaceFirstSubSeq", evaluateReplaced, replaceFirst),
    defineReplacement("ReplaceAllSubSeqs", "replaceAllSubSeq", evaluateReplaced, replaceAll),
    overrideWithJava(
      defineOperator("IsPrefix", 2) { args in
        .boolean(
          try isPrefix(
            try getValue(args, 0, "IsPrefix"), try getValue(args, 1, "IsPrefix")))
      },
      getSignature("SequencesExt.isPrefix", [value, value])
    ),
    overrideWithJava(
      defineHigherOrderOperator("SelectInSeq", 2) { args, _ in try selectInSeq(args) },
      getSignature("SequencesExt.selectInSeq", [value, operatorValue])
    ),
    overrideWithJava(
      defineHigherOrderOperator("SelectInSubSeq", 4) { args, _ in try selectInSubSeq(args) },
      getSignature("SequencesExt.SelectInSubSeq", [value, value, value, operatorValue])
    ),
    overrideWithJava(
      defineHigherOrderOperator("SelectLastInSeq", 2) { args, _ in try selectLastInSeq(args) },
      getSignature("SequencesExt.selectLastInSeq", [value, operatorValue])
    ),
    overrideWithJava(
      defineHigherOrderOperator("SelectLastInSubSeq", 4) { args, _ in
        try selectLastInSubSeq(args)
      },
      getSignature("SequencesExt.SelectLastInSubSeq", [value, value, value, operatorValue])
    ),
    overrideWithJava(
      defineOperator("RemoveFirst", 2) { args in try removeFirst(args) },
      getSignature("SequencesExt.removeFirst", [value, value])
    ),
    overrideWithJava(
      defineHigherOrderOperator("RemoveFirstMatch", 2) { args, _ in try removeFirstMatch(args) },
      getSignature("SequencesExt.removeFirstMatch", [value, operatorValue])
    ),
    overrideWithJava(
      defineOperator("Suffixes", 1) { args in try suffixes(args) },
      getSignature("SequencesExt.Suffixes", [value])
    ),
    overrideWithJava(
      defineOperator("AllSubSeqs", 1) { args in
        try getSubsequences(try getValue(args, 0, "AllSubSeqs"))
      },
      getSignature("SequencesExt.AllSubSeqs", [value])
    ),
  ]
}
