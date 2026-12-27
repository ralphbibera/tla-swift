extension Value: CustomStringConvertible {
  private static let maximumExpandedSize = 2000

  var description: String {
    var text = ""
    write(to: &text)
    return text
  }

  private static func list(_ values: [Value], to text: inout String) {
    for (index, value) in values.enumerated() {
      if index > 0 { text += ", " }
      value.write(to: &text)
    }
  }

  private func writeSet(_ set: EnumeratedSet, to text: inout String) {
    try? set.normalize()
    text += "{"
    Self.list(set.elements, to: &text)
    text += "}"
  }

  /// Writes a lazy set by its elements when it can list them, else by its form.
  private func writeExpanded(
    isSmall: () throws -> Bool = { true }, to text: inout String, _ writeForm: (inout String) -> Void
  ) {
    if !CheckSession.current.expandValues {
      writeForm(&text)
      return
    }
    if let isSmall = try? isSmall(), isSmall, let set = try? toEnumeratedSet(),
      (try? set.normalize()) != nil
    {
      writeSet(set, to: &text)
    } else {
      writeForm(&text)
    }
  }

  private func writeOperand(to text: inout String) {
    switch self {
    case .set, .interval, .powerset, .functionSet, .recordSet, .tupleSet, .union, .intersection,
      .difference, .filtered, .bigUnion:
      text += "("
      write(to: &text)
      text += ")"
    default: write(to: &text)
    }
  }

  private func writeSubsetBase(to text: inout String) {
    switch self {
    case .interval, .union, .intersection, .difference:
      text += "("
      write(to: &text)
      text += ")"
    default: write(to: &text)
    }
  }

  private static func isSmallFunctionSet(domain: Value, range: Value) throws -> Bool {
    if try domain.isEmptySet() { return true }
    guard range.isEnumerable else { return false }
    let rangeSize = try range.size()
    if rangeSize <= 1 { return true }
    let domainSize = try domain.size()
    var total = 1
    for _ in 0..<min(domainSize, 64) {
      if total > maximumExpandedSize / rangeSize { return false }
      total *= rangeSize
    }
    return total < maximumExpandedSize
  }

  private static func isSmallProduct(_ sizes: [Int]) throws -> Bool {
    var total = 1
    for size in sizes {
      if size == 0 { return true }
      if total > maximumExpandedSize / size { return false }
      total *= size
    }
    return total < maximumExpandedSize
  }

  private func write(to text: inout String) {
    switch self {
    case .bool(let isTrue): text += isTrue ? "TRUE" : "FALSE"
    case .integer(let number): text += String(number)
    case .string(let string): text += "\"\(Self.escape(string.text))\""
    case .model(let model): text += model.name.text
    case .set(let set): writeSet(set, to: &text)
    case .interval(let interval):
      text += interval.isEmpty ? "{}" : "\(interval.low)..\(interval.high)"
    case .tuple(let tuple):
      text += "<<"
      Self.list(tuple.elements, to: &text)
      text += ">>"
    case .record(let record): Self.writeFields(record.names, record.values, to: &text)
    case .function(let function): Self.write(function, to: &text)
    case .lambda(let lambda):
      if let size = try? lambda.domain.size(), size <= Self.maximumExpandedSize,
        let function = try? lambda.convert()
      {
        Self.write(function, to: &text)
      } else {
        text += lambda.lambdaDescription
      }
    case .functionSet(let set):
      writeExpanded(
        isSmall: { try Self.isSmallFunctionSet(domain: set.domain, range: set.range) }, to: &text
      ) { $0 += "[\(set.domain) -> \(set.range)]" }
    case .recordSet(let set):
      writeExpanded(
        isSmall: {
        try Value.recordSet(set).printingProductSize(set.values) < Self.maximumExpandedSize
      }, to: &text
      ) {
        let fields = zip(set.names, set.values).map { "\($0.text): \($1)" }
        $0 += "[\(fields.joined(separator: ", "))]"
      }
    case .tupleSet(let set):
      writeExpanded(
        isSmall: {
        try Value.tupleSet(set).printingProductSize(set.sets) < Self.maximumExpandedSize
      }, to: &text
      ) {
        $0 += "(\(set.sets.map(\.description).joined(separator: " \\X ")))"
      }
    case .powerset(let set):
      writeExpanded(isSmall: { try set.base.size() < 7 }, to: &text) {
        $0 += "SUBSET "
        set.base.writeSubsetBase(to: &$0)
      }
    case .kSubset(let set):
      writeExpanded(isSmall: { try set.cardinality() < 64 }, to: &text) {
        $0 += "{s \\in SUBSET ("
        set.base.write(to: &$0)
        $0 += ") : Cardinality(s) = \(set.size)}"
      }
    case .filtered(let set):
      writeExpanded(to: &text) {
        let names = set.bound.symbols.map(\.name).joined(separator: ", ")
        $0 += "{\(names) \\in \(set.base) : <expression \(set.closure.body.location)> }"
      }
    case .union(let pair): writePair(pair, "\\cup", to: &text)
    case .intersection(let pair): writePair(pair, "\\cap", to: &text)
    case .difference(let pair): writePair(pair, "\\", to: &text)
    case .bigUnion(let set): writeExpanded(to: &text) { $0 += "UNION(\(set.base))" }
    case .infinite(let set): text += set.name
    case .operation(let operation): text += "<Operator \(operation.definition.name)>"
    }
  }

  private func writePair(_ pair: PairSet, _ symbol: String, to text: inout String) {
    writeExpanded(to: &text) {
      pair.left.writeOperand(to: &$0)
      $0 += " \(symbol) "
      pair.right.writeOperand(to: &$0)
    }
  }

  private static func writeFields(
    _ names: [InternedString], _ values: [Value], to text: inout String
  ) {
    text += "["
    for (index, name) in names.enumerated() {
      if index > 0 { text += ", " }
      text += name.text + " |-> "
      values[index].write(to: &text)
    }
    text += "]"
  }

  private static func write(_ function: FunctionValue, to text: inout String) {
    guard !function.values.isEmpty else {
      text += "<<>>"
      return
    }
    let names = function.domain.compactMap { key -> InternedString? in
      guard case .string(let name) = key, isFieldName(name.text) else { return nil }
      return name
    }
    if function.interval == nil, names.count == function.domain.count {
      writeFields(names, function.values, to: &text)
      return
    }
    if let tuple = try? Value.function(function).toTuple() {
      Value.tuple(tuple).write(to: &text)
      return
    }
    text += "("
    for (index, key) in function.domainElements.enumerated() {
      if index > 0 { text += " @@ " }
      key.write(to: &text)
      text += " :> "
      function.values[index].write(to: &text)
    }
    text += ")"
  }

  private static func isFieldName(_ name: String) -> Bool {
    var hasLetter = false
    for character in name where character != "_" {
      guard character.isLetter || character.isNumber else { return false }
      hasLetter = hasLetter || character.isLetter
    }
    return hasLetter && (name.count < 4 || !(name.hasPrefix("WF_") || name.hasPrefix("SF_")))
  }

  static func escape(_ string: String) -> String {
    var result = ""
    for scalar in string.unicodeScalars {
      switch scalar {
      case "\"": result += "\\\""
      case "\\": result += "\\\\"
      case "\t": result += "\\t"
      case "\n": result += "\\n"
      case "\u{c}": result += "\\f"
      case "\r": result += "\\r"
      default: result.unicodeScalars.append(scalar)
      }
    }
    return result
  }
}

extension InfiniteSet {
  var name: String {
    switch kind {
    case .naturals: return "Nat"
    case .integers: return "Int"
    case .reals: return "Real"
    case .strings: return "STRING"
    case .any: return "ANY"
    case .sequences(let base): return "Seq(\(base))"
    case .boundedSequences(let base, let limit): return "BSeq(\(base), \(limit))"
    }
  }
}
