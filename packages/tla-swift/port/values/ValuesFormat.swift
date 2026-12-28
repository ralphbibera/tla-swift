/// tla-ts src/values.ts, lines 10967 to 11197.

func writeLazyParameters(_ writer: ValueWriter, _ source: LazyFunctionSource) throws {
  for index in 0..<source.parameters.count {
    let parameter = source.parameters[index]
    writeText(writer, "\(index > 0 ? ", " : "")\(parameter.name) \\in ")
    try writeInner(writer, parameter.domain, false, false)
  }
}

func writeLazyFunction(_ writer: ValueWriter, _ source: LazyFunctionSource?) throws {
  guard let source else {
    writeText(writer, "<function>")
    return
  }
  writeText(writer, "[")
  try writeLazyParameters(writer, source)
  writeText(writer, " |-> <expression \(source.body)>]")
}

func formatLazyFunction(_ value: LazyFunctionValue) throws -> String {
  let writer = ValueWriter(isSortingSets: false)
  try writeLazyFunction(writer, value.source)
  return writer.parts.joined()
}

func formatLazyParameters(_ source: LazyFunctionSource) throws -> String {
  let writer = ValueWriter(isSortingSets: false)
  try writeLazyParameters(writer, source)
  return writer.parts.joined()
}

func writeFunction(
  _ writer: ValueWriter, _ value: ObjectValue, _ functionValue: FunctionValue, _ isStrict: Bool,
  _ isNormalized: Bool
) throws {
  if functionValue.domain.length == 0 && isVersion174
    && getFunctionClass(.object(value)) != .tuple
  {
    writeText(writer, "<< >>")
    return
  }
  if functionValue.domain.length == 0 && getFunctionClass(.object(value)) == .record {
    writeText(writer, "[]")
    return
  }
  let isRangeNormalized = isNormalized && getFunctionClass(.object(value)) != .lambda
  if isSequenceDomain(functionValue.domain) {
    if functionValue.range.every({ $0.isNumber }) {
      writeText(
        writer,
        "<<"
          + functionValue.range.items.map { item -> String in
            if case .number(let number) = item { return String(number) }
            return ""
          }.joined(separator: ", ") + ">>")
      return
    }
    writeText(writer, "<<")
    try writeItems(writer, functionValue.range, ", ", isStrict, isRangeNormalized)
    writeText(writer, ">>")
    return
  }
  let pairs =
    isNormalized
    ? (0..<functionValue.domain.length).map { (functionValue.domain[$0], functionValue.range[$0]) }
    : getPrintedPairs(functionValue)
  if getFunctionClass(.object(value)) == .record
    || functionValue.domain.every({ key in
      if case .string(let name) = key { return isFieldName(name) }
      return false
    })
  {
    writeText(writer, "[")
    for index in 0..<pairs.count {
      let key = pairs[index].0
      let keyText: String
      if case .string(let name) = key {
        keyText = name.text
      } else if case .number(let number) = key {
        keyText = String(number)
      } else {
        keyText = ""
      }
      writeText(writer, "\(index > 0 ? ", " : "")\(keyText) |-> ")
      try writeInner(writer, pairs[index].1, isStrict, isRangeNormalized)
    }
    writeText(writer, "]")
    return
  }
  writeText(writer, "(")
  for index in 0..<pairs.count {
    if index > 0 { writeText(writer, " @@ ") }
    // TLC's FcnRcdValue#deepNormalize normalizes a function's values but not its keys.
    try writeInner(writer, pairs[index].0, isStrict, false)
    writeText(writer, " :> ")
    try writeInner(writer, pairs[index].1, isStrict, isRangeNormalized)
  }
  writeText(writer, ")")
}

func writeExpandedOrLazyForm<Lazy, Expanded>(
  _ writer: ValueWriter, _ value: Lazy, _ expanded: Expanded,
  _ writeExpanded: (ValueWriter, Lazy, Expanded, Bool, Bool) throws -> Void,
  _ writeLazyForm: (ValueWriter, Lazy, Bool) throws -> Void, _ isStrict: Bool, _ isNormalized: Bool
) throws {
  let length = writer.parts.count
  let depth = writer.depth
  let pendingCount = writer.pending?.count
  let mark = markTrace()
  do {
    try writeExpanded(writer, value, expanded, isStrict, isNormalized)
  } catch {
    if !(error is TlaEvaluationError) { throw error }
    dropFingerprint(mark)
    // Deviation from TLC: toString keeps what it printed before the failure, so the lazy form of a function starts as <<[e \in S |-> ...].
    writer.parts.removeSubrange(length...)
    writer.depth = depth
    if pendingCount == nil { writer.pending = nil }
    try writeLazyForm(writer, value, isStrict)
  }
}

func writeLazyFunctionForm(_ writer: ValueWriter, _ value: LazyFunctionValue) throws {
  try writeLazyFunction(writer, value.source)
}

func writeFunctionOrLazyForm(
  _ writer: ValueWriter, _ value: LazyFunctionValue, _ isStrict: Bool, _ isNormalized: Bool
) throws {
  let functionValue: FunctionValue?
  if printing.isExpanded || value.source == nil {
    functionValue = try toPrintedFunction(value)
  } else {
    functionValue = nil
  }
  guard let functionValue else { return try writeLazyFunction(writer, value.source) }
  try writeExpandedOrLazyForm(
    writer,
    value,
    functionValue,
    { writer, value, expanded, isStrict, isNormalized in
      try writeFunction(writer, value, expanded, isStrict, isNormalized)
    },
    { writer, value, _ in try writeLazyFunctionForm(writer, value) },
    isStrict,
    isNormalized)
}

func writeExpandedSet(
  _ writer: ValueWriter, _ _value: ConvertibleSetValue, _ expanded: SetValue, _ isStrict: Bool,
  _ isNormalized: Bool
) throws {
  try writeInner(writer, .object(expanded), isStrict, isNormalized)
}

func writeValue(_ writer: ValueWriter, _ value: Value, _ isStrict: Bool, _ isNormalized: Bool)
  throws
{
  switch value {
  case .boolean(let boolean):
    writeText(writer, boolean ? "TRUE" : "FALSE")
    return
  case .number(let number):
    writeText(writer, String(number))
    return
  case .string(let text):
    writeText(writer, formatString(text))
    return
  case .object(let object):
    switch object.kind {
    case .modelValue:
      writeText(writer, object.asModelValue.name.text)
      return
    case .set:
      let sets = setTrace.sets
      sets?.push(value)
      if writer.isSortingSets { try markSorted(object.asSet) }
      writeText(writer, "{")
      try writeItems(writer, object.asSet.elements, ", ", isStrict, isNormalized)
      writeText(writer, "}")
      writeSetEnd(writer, sets)
      return
    case .mixedSet:
      let sets = setTrace.sets
      sets?.push(value)
      try writeInner(writer, .object(try toFiniteSet(value)), isStrict, isNormalized)
      writeSetEnd(writer, sets)
      return
    case .interval:
      let interval = object.asInterval
      writeText(
        writer, interval.low <= interval.high ? "\(interval.low)..\(interval.high)" : "{}")
      return
    case .infiniteSet:
      let infiniteSet = object.asInfiniteSet
      writeText(writer, infiniteSet.name == .any ? "ANY" : infiniteSet.name.rawValue)
      return
    case .subset, .kSubset, .functionSet, .recordSet, .productSet, .setOperation, .filteredSet,
      .union:
      let sets = setTrace.sets
      sets?.push(value)
      let set = object.asLazySet
      let expanded = printing.isExpanded ? try getExpandedLazySet(set, isStrict) : nil
      if expanded == nil {
        try writeLazySet(writer, set, isStrict)
      }
      // TLC's SetCupValue, SetCapValue, SetDiffValue and SetPredValue swallow a failure to print an element too.
      else if !isStrict && (object.kind == .setOperation || object.kind == .filteredSet) {
        try writeExpandedOrLazyForm(
          writer, set, expanded!, writeExpandedSet, writeLazySet, isStrict, isNormalized)
      } else {
        try writeInner(writer, .object(expanded!), isStrict, isNormalized)
      }
      writeSetEnd(writer, sets)
      return
    case .sequenceSet:
      writeText(writer, "Seq(")
      try writeInner(writer, object.asSequenceSet.base, isStrict, isNormalized)
      writeText(writer, ")")
      return
    case .function, .lazyFunction:
      let sets = setTrace.sets
      sets?.push(value)
      if object.kind == .lazyFunction {
        try writeFunctionOrLazyForm(writer, object.asLazyFunction, isStrict, isNormalized)
      } else {
        try writeFunction(writer, object, object.asFunction, isStrict, isNormalized)
      }
      writeSetEnd(writer, sets)
      return
    case .operator:
      let operation = object.asOperator
      writeText(
        writer,
        operation.javaClass == .methodValue
          ? "<Java Method: \(operation.signature)>" : "<Operator \(operation.name)>")
      return
    }
  }
}

func formatValue(_ value: Value, _ isStrict: Bool = false, _ isNormalized: Bool = false) throws
  -> String
{
  let writer = ValueWriter(isSortingSets: false)
  try writeValue(writer, value, isStrict, isNormalized)
  return writer.parts.joined()
}

// TLC's ToString prints the value itself, not a copy, and SetEnumValue#toString sorts each set it prints in place.
func formatSortingSets(_ value: Value) throws -> String {
  let writer = ValueWriter(isSortingSets: true)
  try writeValue(writer, value, true, false)
  return writer.parts.joined()
}
