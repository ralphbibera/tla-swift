/// tla-ts src/standard-modules.ts, lines 100-704

private func getBalancedUnion(_ sets: [SetValue], _ start: Int, _ end: Int) throws -> SetValue {
  if end - start == 1 { return sets[start] }
  let middle = (start + end) >> 1
  return try getSortedUnion(
    getBalancedUnion(sets, start, middle), getBalancedUnion(sets, middle, end))
}

private let setOperators: [SetOperator] = [.cup, .cap, .minus]

private func defineShortCircuit(
  _ name: String, _ compute: @escaping (Bool, () throws -> Bool) throws -> Bool
) -> Builtin {
  func getArgument(_ args: ValueArray, _ index: Int) throws -> Bool {
    try getBoolean(ValueArray([try getThunk(args, index, name)()]), 0, name)
  }
  let builtin = defineOperator(name, 2) { args in
    .boolean(try compute(try getArgument(args, 0), { try getArgument(args, 1) }))
  }
  let copy = builtin.copy()
  copy.evaluateBinary = nil
  copy.isLazy = true
  return copy
}

// TLC's SubsetValue#isSubsetEq reduces SUBSET A \subseteq SUBSET B to A \subseteq B.
private func isPowerSetSubset(_ left: SubsetValue, _ right: SubsetValue) throws -> Bool {
  try callTracedMethod(left.base) { try isSubset(left.base, right.base) }
}

private func isSubset(_ left: Value, _ right: Value) throws -> Bool {
  if case .object(let object) = left, object.kind == .interval {
    return try isIntervalSubset(object.asInterval, right, isElementOf)
  }
  if !isSetValue(left) {
    throw TlaEvaluationError("\\subseteq expects a set but received \(try formatValue(left))")
  }
  if case .object(let leftObject) = left, leftObject.kind == .subset,
    case .object(let rightObject) = right, rightObject.kind == .subset,
    isTlcEnumerable(leftObject.asSubset.base)
  {
    return try isPowerSetSubset(leftObject.asSubset, rightObject.asSubset)
  }
  return try !someStreamedElement(left) { element in try !isElementOf(element, right) }
}

// Single-threaded cache; getBooleanSet() returns a fresh SetValue when isEngineMultiThreaded() is true.
nonisolated(unsafe) private let booleanSet: SetValue = createBooleanSet()

private func getBooleanSet() -> SetValue {
  isEngineMultiThreaded() ? createBooleanSet() : booleanSet
}

private func createBooleanSet() -> SetValue {
  let set = createSortedSet(ValueArray([.boolean(false), .boolean(true)]))
  _ = try? markNormalized(.object(set))
  return set
}

private func createUnionOperator() -> Builtin {
  defineOperator("UNION", 1) { args in
    let outer = try getValue(args, 0, "UNION")
    let written: ValueArray
    if isEnumeratedSet(outer), case .object(let outerObject) = outer {
      written = getWrittenElements(outerObject)
    } else {
      written = ValueArray()
    }
    let sets = ValueArray(written.items.filter { isEnumeratedSet($0) })
    if !isEnumeratedSet(outer) || sets.length != written.length {
      return .object(markStreamedSet(createUnion(outer, nil)))
    }
    let added = ValueArray()
    for setIndex in 0..<sets.length {
      guard case .object(let setObject) = sets[setIndex] else { continue }
      let elements = getWrittenElements(setObject)
      for index in 0..<elements.length { added.push(elements[index]) }
    }
    let getUnionLikeTlc: () throws -> ObjectValue = {
      let union = MixedSetValue(ValueArray())
      for member in added {
        if try !isElementOf(member, .object(union)) {
          try addBoundedElement(union.elements, member)
        }
      }
      return try createEnumeratedSet(union.elements)
    }
    if isMixedSet(outer) || sets.some(isMixedSet) || hasTypedModelValues() {
      return .object(try getUnionLikeTlc())
    }
    if sets.length == 0 {
      return .object(isEngineMultiThreaded() ? createSortedSet(ValueArray()) : emptySet)
    }
    // eslint-disable-next-line unicorn/no-new-array
    var convertedSets = [SetValue]()
    for index in 0..<sets.length {
      convertedSets.append(try toFiniteSet(sets[index]))
    }
    return .object(
      try computeLikeTlcOnFailure(
        { (finiteSets: [SetValue], _: Void) throws -> ObjectValue in
          try createUnsortedCopy(
            try getBalancedUnion(finiteSets, 0, finiteSets.count), added)
        },
        { (_: [SetValue], _: Void) throws -> ObjectValue in try getUnionLikeTlc() },
        convertedSets,
        ()))
  }
}

private func createDomainOperator() -> Builtin {
  defineOperator("DOMAIN", 1) { args in
    let value = try getValue(args, 0, "DOMAIN")
    guard isFunctionValue(value), case .object(let object) = value else {
      throw TlaEvaluationError("DOMAIN expects a function but received \(try formatValue(value))")
    }
    return try getDomainLikeTlc(object)
  }
}

// The operator table is fixed after initialization. Mutable set results are isolated for workers.
nonisolated(unsafe) let coreOperators: [Builtin] =
  [
    defineConstant("TRUE", .boolean(true)),
    defineConstant("FALSE", .boolean(false)),
    defineOperator("BOOLEAN", 0) { _ in .object(getBooleanSet()) },
    overrideWithJava(
      defineConstant("STRING", .object(InfiniteSetValue(.string))),
      "public static tlc2.value.impl.Value tlc2.module.Strings.STRING()"
    ),
    defineBinary("=") { left, right in .boolean(try isEqualLikeTlc(left, right)) },
    defineBinary("#") { left, right in .boolean(try !isEqualLikeTlc(left, right)) },
    defineOperator("~", 1) { args in .boolean(try !getBoolean(args, 0, "~")) },
    defineOperator("<=>", 2) { args in
      let left = try getBoolean(args, 0, "<=>")
      let right = try getBoolean(args, 1, "<=>")
      return .boolean(left == right)
    },
    defineShortCircuit("/\\") { left, right in
      if !left { return false }
      return try right()
    },
    defineShortCircuit("\\/") { left, right in
      if left { return true }
      return try right()
    },
    defineShortCircuit("=>") { left, right in
      if !left { return true }
      return try right()
    },
    defineOperator("\\in", 2) { args in
      let left = try getValue(args, 0, "\\in")
      let right = try getValue(args, 1, "\\in")
      return .boolean(try isElementOf(left, right))
    },
    defineOperator("\\notin", 2) { args in
      let left = try getValue(args, 0, "\\notin")
      let right = try getValue(args, 1, "\\notin")
      return .boolean(try !isElementOf(left, right))
    },
    defineBinary("\\subseteq") { left, right in .boolean(try isSubset(left, right)) },
  ]
  + setOperators.map { `operator` in
    defineOperator(`operator`.rawValue, 2) { args in
      try combineSets(
        `operator`,
        try getValue(args, 0, `operator`.rawValue),
        try getValue(args, 1, `operator`.rawValue),
        isElementOf,
        nil,
        true)
    }
  }
  + [
    // Deviation from TLC: a LET INSTANCE can substitute SANY's built-in \X, which has no definition for TLC to evaluate, so TLC throws a NullPointerException.
    defineBinary("\\X") { left, right in
      .object(try createProductSet(ValueArray([left, right]), nil))
    },
    defineOperator("SUBSET", 1) { args in
      .object(SubsetValue(try getValue(args, 0, "SUBSET"), nil))
    },
    createUnionOperator(),
    createDomainOperator(),
  ]

private let negSignature = getJavaSignature("Integers", "Neg", "IntValue", 1)

private func createArithmeticOperators(_ module: String) -> [Builtin] {
  let dotDotSignature = getJavaSignature(module, "DotDot", "IntervalValue", 2)
  return [
    defineArithmetic(module, "+", "Plus") { left, right in
      let (result, isOverflow) = left.addingReportingOverflow(right)
      if isOverflow { throw createOverflowError("\(left)+\(right)") }
      return result
    },
    defineArithmetic(module, "-", "Minus") { left, right in
      let (result, isOverflow) = left.subtractingReportingOverflow(right)
      if isOverflow { throw createOverflowError("\(left)-\(right)") }
      return result
    },
    defineArithmetic(module, "*", "Times") { left, right in
      let (result, isOverflow) = left.multipliedReportingOverflow(by: right)
      if isOverflow { throw createOverflowError("\(left)*\(right)") }
      return result
    },
    defineArithmetic(module, "^", "Expt") { base, exponent in
      if exponent < 0 {
        throw TlaModuleError(
          "The second argument of ^ should be a natural number, but instead it is:\n\(exponent)")
      }
      if base == 0 && exponent == 0 { throw TlaModuleError("0^0 is undefined.") }
      var result = 1
      if base == 0 {
        result = 0
      } else if base == 1 {
        result = 1
      } else if base == -1 {
        result = exponent % 2 == 0 ? 1 : -1
      } else {
        var index = 0
        while index < exponent {
          let (product, isOverflow) = result.multipliedReportingOverflow(by: base)
          if isOverflow || isOutOfRange(product) {
            throw createOverflowError("\(base)^\(exponent)")
          }
          result = product
          index += 1
        }
      }
      return result
    },
    defineArithmetic(module, "\\div", "Divide") { left, right in
      if right == 0 { throw TlaModuleError("The second argument of \\div is 0.") }
      if left == Int.min && right == -1 { throw createOverflowError("\(left) \\div \(right)") }
      var quotient = left / right
      if (left < 0) != (right < 0) && left % right != 0 { quotient -= 1 }
      if isOutOfRange(quotient) { throw createOverflowError("\(left) \\div \(right)") }
      return quotient
    },
    defineArithmetic(module, "%", "Mod") { left, right in
      if right <= 0 {
        throw TlaModuleError(
          "The second argument of % should be a positive number, but instead it is:\n\(right)")
      }
      let rest = left % right
      return rest < 0 ? rest + right : rest
    },
    checkJavaArity(
      defineBinary("..") { low, high in
        // TLC's MethodHandle casts the last argument first.
        let highNumber = try getJavaInteger(high, dotDotSignature)
        return .object(IntervalValue(try getJavaInteger(low, dotDotSignature), highNumber))
      },
      dotDotSignature
    ),
  ]
}

// All builtin tables below are read-only after initialization. Overrides modify copies.
nonisolated(unsafe) private let naturalsArithmetic = createArithmeticOperators("Naturals")

nonisolated(unsafe) private let integersArithmetic = createArithmeticOperators("Integers")

func getIntegersArithmetic(_ builtin: Builtin) -> Builtin? {
  let index = naturalsArithmetic.firstIndex { $0 === builtin } ?? -1
  return index == -1 ? nil : integersArithmetic[index]
}

// TLC's Naturals#GEQ names itself > in its errors.
private func createComparisonOperators(_ module: String) -> [Builtin] {
  func getSignature(_ method: String, _ result: String = "tlc2.value.IBoolValue") -> String {
    "public static \(result) tlc2.module.\(module).\(method)(tlc2.value.impl.Value,tlc2.value.impl.Value)"
  }
  let isIntegers = module == "Integers"
  return [
    overrideWithJava(
      defineComparison("<") { left, right in left < right },
      getSignature("LT")
    ),
    overrideWithJava(
      defineComparison(">") { left, right in left > right },
      isIntegers ? getSignature("GT", "tlc2.value.impl.BoolValue") : getSignature("GT")
    ),
    overrideWithJava(
      defineComparison("<=") { left, right in left <= right },
      getSignature("LE")
    ),
    overrideWithJava(
      defineComparison(">=", { left, right in left >= right }, isIntegers ? ">=" : ">"),
      getSignature("GEQ")
    ),
  ]
}

// Infinite sets carry no mutable enumeration or hash cache.
nonisolated(unsafe) private let nat = InfiniteSetValue(.nat)

nonisolated(unsafe) private let naturalsOperators: [Builtin] =
  [
    overrideWithJava(
      defineConstant("Nat", .object(nat)),
      getJavaSignature("Naturals", "Nat", "Value", 0))
  ] + naturalsArithmetic + createComparisonOperators("Naturals")

nonisolated(unsafe) private let integersNegBuiltin = checkJavaArity(
  defineOperator("-.", 1) { args in
    let value = try getJavaInteger(try getValue(args, 0, "-"), negSignature)
    if value == Int.min || isOutOfRange(-value) { throw createOverflowError("-\(value)") }
    return .number(-value)
  },
  negSignature
)

func isStandardIntegerArithmeticBuiltin(_ builtin: Builtin) -> Bool {
  if builtin === integersNegBuiltin { return true }
  for index in [0, 1, 2, 4, 5] {
    if naturalsArithmetic[index] === builtin || integersArithmetic[index] === builtin {
      return true
    }
  }
  return false
}

nonisolated(unsafe) private let integersOperators: [Builtin] =
  [
    overrideWithJava(
      defineConstant("Nat", .object(nat)),
      getJavaSignature("Integers", "Nat", "Value", 0)),
    overrideWithJava(
      defineConstant("Int", .object(InfiniteSetValue(.int))),
      getJavaSignature("Integers", "Int", "Value", 0)),
  ]
  + integersArithmetic + createComparisonOperators("Integers") + [integersNegBuiltin]

private func getSequenceArgument(_ args: ValueArray, _ index: Int, _ message: String) throws
  -> ValueArray
{
  let value = try getValue(args, index, message)
  guard let elements = try getSequenceElements(value) else {
    throw TlaModuleError("\(message)\n\(prettyPrint(try formatValue(value)))")
  }
  return elements
}

private enum SequenceView {
  case string(TlaString)
  case elements(ValueArray)
  case units(TextUnits)

  func getLength() throws -> Int {
    switch self {
    case .string(let string):
      if swiftTextMode != .units, !SwiftText.isPlain(string.units) {
        return try SwiftText.ends(string).count
      }
      return string.length
    case .elements(let elements): return elements.length
    case .units(let units): return units.length
    }
  }
}

private func getSequenceOrString(_ args: ValueArray, _ index: Int, _ message: String) throws
  -> SequenceView
{
  let value = try getValue(args, index, message)
  if case .string(let string) = value { return .string(string) }
  return .elements(try getSequenceArgument(args, index, message))
}

private func getSequenceView(_ args: ValueArray, _ `operator`: String) throws -> SequenceView {
  let value = getItem(Array(args.items), 0)
  if let value {
    if case .object(let object) = value, let units = object as? TextUnits {
      return .units(units)
    }
    if case .string(let string) = value { return .string(string) }
    if case .object(let object) = value, object.kind == .function,
      object.asFunction.functionClass == .tuple
    {
      return .elements(object.asFunction.range)
    }
  }
  let position = `operator` == "SubSeq" ? "first " : ""
  return .elements(try getSequenceArgument(args, 0, getSequenceMessage(position, `operator`)))
}

private func getSubSeqIndex(_ args: ValueArray, _ index: Int, _ position: String) throws -> Int {
  let value = try getValue(args, index, "SubSeq")
  guard case .number(let number) = value else {
    throw try createModuleArgumentError(position, "SubSeq", "natural number", value)
  }
  return number
}

private func sliceSequence(_ sequence: SequenceView, _ start: Int, _ end: Int? = nil) throws
  -> Value
{
  func sliceUnits(_ units: [UInt16]) -> [UInt16] {
    let length = units.count
    let from = start < 0 ? max(length + start, 0) : min(start, length)
    let rawEnd = end ?? length
    let to = rawEnd < 0 ? max(length + rawEnd, 0) : min(rawEnd, length)
    return from < to ? Array(units[from..<to]) : []
  }
  switch sequence {
  case .units(let units):
    return .object(try stringToUnits(TlaString.get(sliceUnits(units.text.units))))
  case .string(let string):
    if swiftTextMode != .units, !SwiftText.isPlain(string.units) {
      let ends = try SwiftText.ends(string)
      let units = string.units[
        (start == 0 ? 0 : ends[start - 1])..<(end.map { $0 == 0 ? 0 : ends[$0 - 1] }
          ?? string.length)]
      return .string(rankString(TlaString.get(Array(units))))
    }
    return .string(rankString(TlaString.get(sliceUnits(string.units))))
  case .elements(let elements):
    if let end {
      return .object(createTuple(elements.slice(start, end)))
    }
    return .object(createTuple(elements.slice(start)))
  }
}

private func getSequenceMessage(_ position: String, _ name: String) -> String {
  "The \(position)argument of \(name) should be a sequence, but instead it is:"
}

private func getEvaluatingMessage(_ form: String, _ kind: String) -> String {
  "Evaluating an expression of the form \(form) when s is not a \(kind):"
}

private func withJavaMethods(_ module: String, _ operators: [Builtin]) -> [Builtin] {
  guard let methods = tlcJavaMethods.get(module) else { return operators }
  return operators.map { builtin in
    let signature = methods.get(builtin.name)
    return signature.map { overrideWithJava(builtin, $0) } ?? builtin
  }
}

private let concatLeftSequenceMessage = getEvaluatingMessage("s \\o t", "sequence")
private let concatRightSequenceMessage = getEvaluatingMessage("t \\o s", "sequence")
private let concatRightStringMessage = getEvaluatingMessage("t \\o s", "string")
private let append174Message = getEvaluatingMessage("Append(v, s)", "sequence")
private let append18Message = getEvaluatingMessage("Append(s, v)", "sequence")
private let headMessage = getSequenceMessage("", "Head")

private func createConcatOperator() -> Builtin {
  defineOperator("\\o", 2) { args in
    let first = getItem(Array(args.items), 0)
    let second = getItem(Array(args.items), 1)
    if let first, let second, case .object(let firstObject) = first,
      let firstUnits = firstObject as? TextUnits,
      case .object(let secondObject) = second, let secondUnits = secondObject as? TextUnits
    {
      return .object(
        try stringToUnits(TlaString.get(firstUnits.text.units + secondUnits.text.units)))
    }
    if let first, let second, case .object(let firstObject) = first,
      firstObject.kind == .function, firstObject.asFunction.functionClass == .tuple,
      case .object(let secondObject) = second,
      secondObject.kind == .function, secondObject.asFunction.functionClass == .tuple
    {
      if firstObject is TextUnits {
        if secondObject.asFunction.range.length == 0 { return first }
      } else if secondObject is TextUnits {
        if firstObject.asFunction.range.length == 0 { return second }
      } else {
        let leftRange = firstObject.asFunction.range
        let rightRange = secondObject.asFunction.range
        let leftLength = leftRange.length
        let rightLength = rightRange.length
        if leftLength == 0 { return second }
        if rightLength == 0 { return first }
        // eslint-disable-next-line unicorn/no-new-array
        let combined = ValueArray(repeating: .boolean(false), count: leftLength + rightLength)
        for index in 0..<leftLength { combined[index] = leftRange[index] }
        for index in 0..<rightLength { combined[leftLength + index] = rightRange[index] }
        return .object(createTuple(combined))
      }
    }
    let left = try getSequenceOrString(args, 0, concatLeftSequenceMessage)
    let getConcatResult = { (leftElements: ValueArray) throws -> Value in
      let right = try getSequenceArgument(args, 1, concatRightSequenceMessage)
      var kept: Value? = nil
      if leftElements.length == 0 {
        kept = try getValue(args, 1, "\\o")
      } else if right.length == 0 {
        kept = try getValue(args, 0, "\\o")
      }
      if let kept, getFunctionClass(kept) == .tuple { return kept }
      return .object(
        setCostModel(createTuple(leftElements.concat(right)), getTupleCostModel(kept)))
    }
    switch left {
    case .string(let leftString):
      let right = try getValue(args, 1, "\\o")
      guard case .string(let rightString) = right else {
        throw TlaModuleError(
          "\(concatRightStringMessage)\n\(prettyPrint(try formatValue(right)))")
      }
      if swiftTextMode != .units {
        return .string(rankString(try SwiftText.join(leftString, rightString)))
      }
      return .string(rankString(TlaString.get(leftString.units + rightString.units)))
    case .elements(let elements):
      return try getConcatResult(elements)
    case .units(let units):
      return try getConcatResult(units.range)
    }
  }
}

private func createAppendOperator(_ appendMessage: String) -> Builtin {
  defineOperator("Append", 2) { args in
    let first = getItem(Array(args.items), 0)
    let item = getItem(Array(args.items), 1)
    if let first, let item, case .object(let firstObject) = first,
      firstObject.kind == .function, firstObject.asFunction.functionClass == .tuple,
      firstObject.asFunction.costModel == nil
    {
      let range = firstObject.asFunction.range
      let length = range.length
      // eslint-disable-next-line unicorn/no-new-array
      let next = ValueArray(repeating: .boolean(false), count: length + 1)
      for index in 0..<length { next[index] = range[index] }
      next[length] = item
      return .object(createTuple(next))
    }
    _ = try getValue(args, 0, appendMessage)
    let value = try getValue(args, 1, "Append")
    let elements = try getSequenceArgument(args, 0, appendMessage)
    let next = elements.slice()
    next.push(value)
    return .object(createTuple(next))
  }
}

private func createHeadOperator() -> Builtin {
  defineOperator("Head", 1) { args in
    let first = getItem(Array(args.items), 0)
    if let first, case .object(let firstObject) = first, let units = firstObject as? TextUnits,
      units.length <= maximumArrayLength
    {
      if units.length == 0 {
        throw TlaModuleError("Attempted to apply Head to the empty sequence.")
      }
      return .number(Int(units.text.units[0]))
    }
    let elements = try getSequenceArgument(args, 0, headMessage)
    if elements.length == 0 {
      throw TlaModuleError("Attempted to apply Head to the empty sequence.")
    }
    return elements[0]
  }
}

private func createSubSeqOperator() -> Builtin {
  defineOperator("SubSeq", 3) { args in
    let first = getItem(Array(args.items), 0)
    let sequence = try getSequenceView(args, "SubSeq")
    let length = try sequence.getLength()
    let start = try getSubSeqIndex(args, 1, "second")
    let end = try getSubSeqIndex(args, 2, "third")
    if start > end { return try sliceSequence(sequence, 0, 0) }
    let outOfDomain: (position: String, value: Int)? =
      start < 1 || start > length
      ? (position: "second", value: start)
      : end > length
        ? (position: "third", value: end)
        : nil
    if let outOfDomain {
      let value = try getValue(args, 0, "SubSeq")
      throw TlaModuleError(
        "The \(outOfDomain.position) argument of SubSeq must be in the domain of its first argument:\n\(prettyPrint(try formatValue(value)))\n, but instead it is\n\(outOfDomain.value)"
      )
    }
    if start == 1 && end == length, let first,
      case .object(let firstObject) = first, firstObject.kind == .function
    {
      return .object(try copySequence(firstObject.asFunction))
    }
    return try sliceSequence(sequence, start - 1, end)
  }
}

private func createSelectSeqOperator() -> Builtin {
  defineHigherOrderOperator("SelectSeq", 2) { args, _ in
    let test = try getOperator(args, 1, "SelectSeq")
    let elements = try getSequenceArgument(
      args, 0, getSequenceMessage("first ", "SelectSeq"))
    let kept = ValueArray(
      try elements.items.filter { element in
        let result = try test.call(ValueArray([element]))
        guard case .boolean(let boolean) = result else {
          throw TlaModuleError(
            "The second argument of SelectSeq should be a boolean-valued operator, but instead it is:\n\(prettyPrint(try formatValue(.object(test))))"
          )
        }
        return boolean
      })
    return .object(createTuple(kept))
  }
}

private func createSequencesOperators(_ version: TlcVersion) throws -> [Builtin] {
  let appendMessage = version == .v174 ? append174Message : append18Message
  return withJavaMethods(
    "Sequences",
    [
      defineOperator("Seq", 1) { args in
        .object(SequenceSetValue(try getValue(args, 0, "Seq")))
      },
      defineOperator("Len", 1) { args in
        .number(try getSequenceView(args, "Len").getLength())
      },
      createConcatOperator(),
      createAppendOperator(appendMessage),
      createHeadOperator(),
      defineOperator("Tail", 1) { args in
        let sequence = try getSequenceView(args, "Tail")
        if try sequence.getLength() == 0 {
          throw TlaModuleError("Attempted to apply Tail to the empty sequence.")
        }
        return try sliceSequence(sequence, 1)
      },
      createSubSeqOperator(),
      createSelectSeqOperator(),
    ])
}

private func createCardinalityOperator(_ version: TlcVersion) -> Builtin {
  defineOperator("Cardinality", 1) { args in
    let set = try getValue(args, 0, "Cardinality")
    if !isSetValue(set)
      || (set.isObject && (set.kind == .infiniteSet || set.kind == .sequenceSet))
    {
      throw TlaModuleError(
        "Attempted to compute cardinality of the value\n\(prettyPrint(try formatValue(set)))")
    }
    return .number(try getCardinality(set, version, getSetCharges(set)))
  }
}

private func createFiniteSetsOperators(_ version: TlcVersion) throws -> [Builtin] {
  withJavaMethods(
    "FiniteSets",
    [
      defineOperator("IsFiniteSet", 1) { args in
        .boolean(try isFiniteSet(try getValue(args, 0, "IsFiniteSet")))
      },
      createCardinalityOperator(version),
    ])
}

private func createWarshallOperator() -> Builtin {
  defineOperator("Warshall", 1) { args in
    let relation = try getValue(args, 0, "Warshall")
    if !isSetValue(relation) || isOverriddenSet(relation) {
      throw TlaModuleError(
        "Applying TransitiveClosure to the following value,\nwhich is not an enumerable set:\n\(prettyPrint(try formatValue(relation)))"
      )
    }
    // TLC sizes the relation, which normalizes it.
    _ = try getCardinality(relation)
    var nodes: [Value] = []
    let nodeIndices = OrderedMap<String, Int>()
    func getNodeIndex(_ node: Value) throws -> Int {
      let key = try getValueKey(node)
      let index = nodeIndices.get(key) ?? nodes.count
      if index == nodes.count {
        nodeIndices.set(key, index)
        nodes.append(node)
      }
      return index
    }
    let edges = try toFiniteSet(relation).elements.items.map { edge -> [Int] in
      let ends = try getSequenceElements(edge)
      guard let ends, ends.length == 2 else {
        throw TlaModuleError(
          "Attempted to apply TransitiveClosure to a set containing\nthe following value:\n\(prettyPrint(try formatValue(edge)))"
        )
      }
      return [try getNodeIndex(ends[0]), try getNodeIndex(ends[1])]
    }
    var matrix = nodes.map { _ in nodes.map { _ in false } }
    for edge in edges {
      matrix[edge[0]][edge[1]] = true
    }
    for middle in 0..<nodes.count {
      for from in 0..<nodes.count {
        if !matrix[from][middle] { continue }
        for target in 0..<nodes.count {
          if matrix[middle][target] { matrix[from][target] = true }
        }
      }
    }
    let pairs = ValueArray()
    for fromIndex in 0..<nodes.count {
      for toIndex in 0..<nodes.count {
        if matrix[fromIndex][toIndex] {
          pairs.push(.object(createTuple(ValueArray([nodes[fromIndex], nodes[toIndex]]))))
        }
      }
    }
    return .object(try createEnumeratedSet(pairs))
  }
}

nonisolated(unsafe) private let transitiveClosureOperators: [Builtin] = [
  overrideWithJava(
    createWarshallOperator(),
    "public static tlc2.value.impl.Value tlc2.module.TransitiveClosure.Warshall(tlc2.value.impl.Value)"
  )
]

func getJavaOverrides(
  _ name: String,
  _ print: @escaping (String) throws -> Void,
  _ runtime: CheckerRuntime,
  _ files: FileSystem,
  _ evaluateReplaced: @escaping EvaluateReplaced,
  _ getVariableNames: @escaping () throws -> [String],
  _ overriddenModules: OrderedSet<String>?,
  _ environmentVariables: OrderedMap<String, String>
) throws -> [Builtin]? {
  let community: [Builtin]? =
    overriddenModules?.has(name) == true
    ? getCommunityOverrides(name, files, evaluateReplaced, environmentVariables)
    : nil
  if let community { return community }
  if name == "IOUtils" { return createIoUtilsOperators(files, evaluateReplaced) }
  if name == "TransitiveClosure" { return transitiveClosureOperators }
  if name == silLibraryModuleName, allowsWideIntegers {
    return silDoubleOperators + silFormatOperators + swiftTextOperators
  }
  if name == "AnySet" {
    return [
      overrideWithJava(
        defineConstant("ANY", .object(anySet)),
        "public static tlc2.value.impl.Value tlc2.module.AnySet.ANY()"
      )
    ]
  }
  if name == "_TLCTrace" {
    return createTlcTraceOperators(files, getVariableNames) + [createTraceStateOperator(runtime)]
  }
  if name == "_JsonTrace" { return [createTraceStateOperator(runtime)] }
  if !hasSanyStandardModule(name, runtime.version) { return nil }
  let operators = try getStandardOperators(name, print, runtime, files, overriddenModules)
  if name == "Randomization", let operators {
    return operators + [createRandomSubsetSet(runtime)]
  }
  return operators
}

let standardDependencies = FrozenMap<String, [String]>([
  (key: "Integers", value: ["Naturals"]),
  (key: "Sequences", value: ["Naturals"]),
  (key: "FiniteSets", value: ["Naturals", "Sequences"]),
  (key: "TLC", value: ["Naturals", "Sequences", "FiniteSets"]),
  (key: "_Possible", value: ["TLC", "TLCExt", "Naturals", "Sequences", "FiniteSets", "Integers"]),
  (key: "Json", value: ["Sequences", "FiniteSets", "TLC", "Naturals"]),
  (key: "TLCExt", value: ["TLC", "Integers", "Naturals", "Sequences", "FiniteSets"]),
])

let standardExtends = FrozenMap<String, [String]>([
  (key: "Integers", value: ["Naturals"])
])

func getStandardOperators(
  _ name: String,
  _ print: @escaping (String) throws -> Void,
  _ runtime: CheckerRuntime,
  _ files: FileSystem,
  _ overriddenModules: OrderedSet<String>? = nil
) throws -> [Builtin]? {
  switch name {
  case "Naturals":
    return naturalsOperators
  case "Integers":
    return integersOperators
  case "Sequences":
    return try createSequencesOperators(runtime.version)
  case "FiniteSets":
    return try createFiniteSetsOperators(runtime.version)
  case "TLC":
    return withJavaMethods("TLC", createTlcOperators(print, runtime))
  case "Randomization":
    return createRandomizationOperators(runtime)
  case "_Possible":
    return createPossibleOperators(print, runtime)
  case "Json":
    return createJsonOperators(
      files,
      overriddenModules?.has(name) == true ? "tlc2.overrides.Json" : "tlc2.module.Json")
  case "Bags":
    return withJavaMethods("Bags", bagsOperators)
  case "TLCExt":
    return withJavaMethods("TLCExt", createTlcExtOperators(runtime))
  default:
    return nil
  }
}
