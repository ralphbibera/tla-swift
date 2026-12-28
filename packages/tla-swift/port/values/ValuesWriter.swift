/// tla-ts src/values.ts, lines 10510 to 10767.

func formatString(_ value: TlaString) -> String {
  var quoted = "\""
  for scalar in value.text.unicodeScalars {
    switch scalar {
    case "\"": quoted += "\\\""
    case "\\": quoted += "\\\\"
    case "\t": quoted += "\\t"
    case "\n": quoted += "\\n"
    case "\u{0C}": quoted += "\\f"
    case "\r": quoted += "\\r"
    default: quoted += String(scalar)
    }
  }
  quoted += "\""
  return quoted
}

func getProductSize(_ sets: ValueArray, _ charges: ChargeTable?) throws -> Int {
  var size = 1
  for index in 0..<sets.length {
    if size != 0 {
      let (product, isOverflow) = size.multipliedReportingOverflow(
        by: try getCardinality(sets[index], nil, charges))
      size = isOverflow ? Int.max : product
    }
  }
  return size
}

func expandLazySet(_ value: ConvertibleSetValue) throws -> SetValue? {
  if value.kind == .setOperation || value.kind == .filteredSet || value.kind == .union {
    return try toSetEnumLikeTlc(.object(value))
  }
  let charges = value.cost?.charges
  if value.kind == .subset {
    let set = value.asSubset
    if try getSubsetBaseSize(
      set, isVersion174 ? TlcVersion.v174 : TlcVersion.master, charges)
      > maximumExpandedSubsetBase
    {
      return nil
    }
    return try toSetEnumLikeTlc(.object(value))
  }
  if value.kind == .kSubset {
    if try getCardinality(.object(value), nil, charges) >= minimumUnexpandedKSubsets {
      return nil
    }
    return try getCardinality(.object(value), nil, charges) == 0
      ? createSortedSet(ValueArray()) : toSetEnumLikeTlc(.object(value))
  }
  if value.kind == .functionSet {
    let set = value.asFunctionSet
    let domainSize: Int
    if try isChargedEmpty(charges, set.domain) {
      domainSize = 0
    } else {
      domainSize = try getCardinality(set.domain, nil, charges)
    }
    var size = 1
    if domainSize != 0 {
      let rangeSize = try getCardinality(set.range, nil, charges)
      if rangeSize == 0 {
        size = 0
      } else if rangeSize == 1 {
        size = 1
      } else {
        for _ in 0..<domainSize {
          size *= rangeSize
          if size > maximumExpandedProduct { break }
        }
      }
    }
    if size <= maximumExpandedProduct { return try toSetEnumLikeTlc(.object(value)) }
    return nil
  }
  let sets = value.kind == .recordSet ? value.asRecordSet.sets : value.asProductSet.factors
  let size = try getProductSize(sets, charges)
  if size <= maximumExpandedProduct { return try toSetEnumLikeTlc(.object(value)) }
  return nil
}

func getExpandedLazySet(_ value: ConvertibleSetValue, _ isStrict: Bool) throws -> SetValue? {
  // Deviation from TLC: UnionValue#toString lets the failure of toSetEnum through where its swallow asks for the lazy form, so a UNION such as UNION {Nat}, or UNION {{{}}, 1..2} whose elements don't compare, fails the state, message or value TLC prints.
  if isStrict { return try expandLazySet(value) }
  if value.kind == .subset {
    let base = value.asSubset.base
    if isFunctionValue(base) {
      if try base.kind == .function
        || isEnumerable(base.object!.asLazyFunction.domain)
      {
        return try expandLazySet(value)
      }
    }
  }
  // TLC's toString tries toSetEnum and size even on a set it can't enumerate, and the failure's message formats the set's parts. TLC sorts the listed set outside that try, so a failed sort gets through.
  let mark = markTrace()
  do {
    return try expandLazySet(value)
  } catch {
    guard let evaluationError = error as? TlaEvaluationError,
      evaluationError.unsortedSet !== value
    else {
      throw error
    }
    dropFingerprint(mark)
    return nil
  }
}

func writeText(_ writer: ValueWriter, _ text: String) {
  if writer.pending == nil {
    writer.parts.append(text)
  } else {
    writer.pending!.append(.text(text))
  }
}

func writeSetEnd(_ writer: ValueWriter, _ sets: ValueArray?) {
  if writer.pending == nil {
    sets?.pop()
  } else {
    writer.pending!.append(.setEnd(sets))
  }
}

func writeDeepValue(
  _ writer: ValueWriter, _ value: Value, _ isStrict: Bool, _ isNormalized: Bool
) throws {
  writer.pending = [.value(value, isStrict: isStrict, isNormalized: isNormalized)]
  while let part = writer.pending!.popLast() {
    switch part {
    case .text(let text):
      writer.parts.append(text)
    case .setEnd(let sets):
      sets?.pop()
    case .value(let value, let isStrict, let isNormalized):
      let start = writer.pending!.count
      try writeValue(writer, value, isStrict, isNormalized)
      writer.pending![start...].reverse()
    }
  }
  writer.pending = nil
}

func writeInner(
  _ writer: ValueWriter, _ value: Value, _ isStrict: Bool, _ isNormalized: Bool
) throws {
  if writer.pending != nil {
    writer.pending!.append(.value(value, isStrict: isStrict, isNormalized: isNormalized))
    return
  }
  if writer.depth == maximumFormatDepth {
    try writeDeepValue(writer, value, isStrict, isNormalized)
    return
  }
  writer.depth += 1
  try writeValue(writer, value, isStrict, isNormalized)
  writer.depth -= 1
}

func writeItems(
  _ writer: ValueWriter, _ items: ValueArray, _ separator: String, _ isStrict: Bool,
  _ isNormalized: Bool
) throws {
  for index in 0..<items.length {
    if index > 0 { writeText(writer, separator) }
    try writeInner(writer, items[index], isStrict, isNormalized)
  }
}

// TLC parenthesizes an operand of \cup, \cap or \ that is an EnumerableValue, {1} too, but not Nat or Seq(S).
let enumerableSetKinds: Set<ValueKind> = [
  .set, .mixedSet, .interval, .subset, .kSubset, .functionSet, .recordSet, .productSet,
  .setOperation, .filteredSet, .union,
]

func isParenthesizedOperand(_ value: Value) -> Bool {
  !isVersion174 && value.kind != nil && enumerableSetKinds.contains(value.kind!)
}

func writeParenthesized(
  _ writer: ValueWriter, _ value: Value, _ isStrict: Bool, _ isParenthesized: Bool
) throws {
  if isParenthesized { writeText(writer, "(") }
  try writeInner(writer, value, isStrict, false)
  if isParenthesized { writeText(writer, ")") }
}

func writeLazySet(_ writer: ValueWriter, _ value: ConvertibleSetValue, _ isStrict: Bool) throws {
  switch value.kind {
  case .subset:
    let set = value.asSubset
    writeText(writer, "SUBSET ")
    // Deviation from TLC 1.7.4: it prints SUBSET (S \cup T) as SUBSET S \cup T, which means (SUBSET S) \cup T.
    try writeParenthesized(
      writer,
      set.base,
      isStrict,
      set.base.kind == .interval || set.base.kind == .setOperation)
    return
  case .kSubset:
    let set = value.asKSubset
    writeText(writer, "{s \\in SUBSET (")
    try writeInner(writer, set.base, isStrict, false)
    writeText(writer, ") : Cardinality(s) = \(set.size)}")
    return
  case .functionSet:
    let set = value.asFunctionSet
    writeText(writer, "[")
    try writeInner(writer, set.domain, isStrict, false)
    writeText(writer, " -> ")
    try writeInner(writer, set.range, isStrict, false)
    writeText(writer, "]")
    return
  case .recordSet:
    let set = value.asRecordSet
    writeText(writer, "[")
    for index in 0..<set.names.count {
      writeText(writer, "\(index > 0 ? ", " : "")\(set.names[index].text): ")
      try writeInner(writer, set.sets[index], isStrict, false)
    }
    writeText(writer, "]")
    return
  case .productSet:
    let set = value.asProductSet
    writeText(writer, "(")
    try writeItems(writer, set.factors, " \\X ", isStrict, false)
    writeText(writer, ")")
    return
  case .setOperation:
    let set = value.asSetOperation
    try writeParenthesized(writer, set.left, isStrict, isParenthesizedOperand(set.left))
    writeText(writer, " \(set.`operator`.rawValue) ")
    try writeParenthesized(writer, set.right, isStrict, isParenthesizedOperand(set.right))
    return
  case .filteredSet:
    let set = value.asFilteredSet
    if let source = set.source {
      writeText(writer, "{\(source.names) \\in ")
    } else {
      writeText(writer, "{x \\in ")
    }
    try writeInner(writer, getFilterInput(set), isStrict, false)
    if let source = set.source {
      writeText(writer, " : <expression \(source.predicate)> }")
    } else {
      writeText(writer, " : ...}")
    }
    return
  case .union:
    let set = value.asUnion
    writeText(writer, "UNION(")
    try writeInner(writer, set.base, isStrict, false)
    writeText(writer, ")")
    return
  default:
    return
  }
}

func isFieldName(_ name: TlaString) -> Bool {
  var hasLetter = false
  for scalar in name.text.unicodeScalars {
    switch scalar.properties.generalCategory {
    case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter:
      hasLetter = true
    case .decimalNumber:
      break
    default:
      if scalar != "_" { return false }
    }
  }
  if !hasLetter { return false }
  return !(name.length >= 4 && (name.text.hasPrefix("WF_") || name.text.hasPrefix("SF_")))
}

func toPrintedFunction(_ value: LazyFunctionValue) throws -> FunctionValue? {
  if try !isEnumerable(value.domain) { return nil }
  let mark = markTrace()
  do {
    return try toFiniteFunction(.object(value))
  } catch {
    // TLC catches any Throwable here, an OutOfMemoryError included, and prints the lazy form.
    if !(error is TlaEvaluationError) && !isVirtualMachineError(error) {
      throw error
    }
    dropFingerprint(mark)
    return nil
  }
}
