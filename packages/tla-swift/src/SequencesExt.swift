import Foundation

/// Concrete implementations of the Community `SequencesExt` operators that are pure Swift
/// counterparts of the Java overrides and TLA+ definitions in `SequencesExt.tla`.
///
/// The entry points follow the TLA+ argument order and return TLA+ values directly so they
/// can be wired into a module's builtins without another translation layer.
enum SequencesExt {
  // MARK: - Queries

  static func contains(_ sequence: Value, _ element: Value) throws -> Value {
    let elements = try sequenceElements(
      sequence, name: "Contains", errorCode: Code.moduleOneArgumentError)
    for candidate in elements {
      if try candidate.isEqual(to: element) { return .bool(true) }
    }
    return .bool(false)
  }

  static func indexFirstSubSeq(_ search: Value, in sequence: Value) throws -> Value {
    let searchValues = try sequenceElements(search, name: "IndexFirstSubSeq", position: "first")
    let targetValues = try sequenceElements(
      sequence, name: "IndexFirstSubSeq", position: "second")
    guard let offset = try firstSubsequenceIndex(searchValues, in: targetValues) else {
      throw EvaluationError(
        "The sequence\n\(search.printed)\n isn't a subsequence of\n\(sequence.printed)")
    }
    return .integer(Int32(offset + 1))
  }

  static func isPrefix(_ left: Value, _ right: Value) throws -> Value {
    if case .string(let leftString) = left, case .string(let rightString) = right {
      return .bool(
        Array(rightString.text.utf16).starts(with: Array(leftString.text.utf16)))
    }
    let prefix = try sequenceElements(left, name: "IsPrefix", position: "first")
    let elements = try sequenceElements(right, name: "IsPrefix", position: "second")
    guard prefix.count <= elements.count else { return .bool(false) }
    for (candidate, element) in zip(prefix, elements) {
      let matches = try candidate.isEqual(to: element)
      if !matches { return .bool(false) }
    }
    return .bool(true)
  }

  static func isSuffix(_ left: Value, _ right: Value) throws -> Value {
    if case .string(let leftString) = left, case .string(let rightString) = right {
      let leftUnits = Array(leftString.text.utf16)
      let rightUnits = Array(rightString.text.utf16)
      guard leftUnits.count <= rightUnits.count else { return .bool(false) }
      return .bool(Array(rightUnits.suffix(leftUnits.count)) == leftUnits)
    }
    let suffix = try sequenceElements(left, name: "IsSuffix", position: "first")
    let elements = try sequenceElements(right, name: "IsSuffix", position: "second")
    guard suffix.count <= elements.count else { return .bool(false) }
    let start = elements.count - suffix.count
    for (offset, candidate) in suffix.enumerated() {
      let matches = try candidate.isEqual(to: elements[start + offset])
      if !matches { return .bool(false) }
    }
    return .bool(true)
  }

  static func setToSeq(_ set: Value) throws -> Value {
    guard set.isEnumerable else {
      throw EvaluationError(
        "Cannot invoke \"tlc2.value.impl.Value.normalize()\" because the return value of \"tlc2.value.impl.Value.toSetEnum()\" is null")
    }
    return .tuple(TupleValue(try set.enumerateNormalized()))
  }

  static func setToSeqs(_ set: Value) throws -> Value {
    guard set.isEnumerable else {
      throw EvaluationError.module(
        Code.moduleApplyingToWrongValue, "SetToSeqs", "a finite set", set.printed)
    }
    let elements = try set.enumerateNormalized()
    var sequences: [Value] = []
    func extend(_ chosen: [Value], _ rest: [Value]) {
      guard !rest.isEmpty else {
        sequences.append(.tuple(TupleValue(chosen)))
        return
      }
      for index in rest.indices {
        var remaining = rest
        extend(chosen + [remaining.remove(at: index)], remaining)
      }
    }
    extend([], elements)
    return .set(EnumeratedSet(sequences, isNormalized: elements.isEmpty))
  }

  static func longestCommonPrefix(_ set: Value) throws -> Value {
    guard set.isEnumerable else {
      throw EvaluationError.module(
        Code.moduleOneArgumentError, "LongestCommonPrefix", "non-empty set", set.printed)
    }
    let elements = try set.enumerateNormalized()
    guard let first = elements.first else {
      throw EvaluationError.module(
        Code.moduleOneArgumentError, "LongestCommonPrefix", "non-empty set", set.printed)
    }
    if case .string(let firstString) = first {
      var prefix = Array(firstString.text.utf16)
      for element in elements.dropFirst() {
        guard case .string(let string) = element else {
          throw EvaluationError.module(
            Code.moduleOneArgumentError, "LongestCommonPrefix", "sequence", set.printed)
        }
        let units = Array(string.text.utf16)
        var length = 0
        while length < prefix.count && length < units.count && prefix[length] == units[length] {
          length += 1
        }
        prefix.removeLast(prefix.count - length)
        if prefix.isEmpty { break }
      }
      return .string(String(decoding: prefix, as: UTF16.self))
    }
    guard let firstTuple = try first.toTuple() else {
      throw EvaluationError.module(
        Code.moduleOneArgumentError, "LongestCommonPrefix", "sequence", set.printed)
    }
    var prefix = firstTuple.elements
    for element in elements.dropFirst() {
      guard let tuple = try element.toTuple() else {
        throw EvaluationError.module(
          Code.moduleOneArgumentError, "LongestCommonPrefix", "sequence", set.printed)
      }
      var length = 0
      while length < prefix.count && length < tuple.elements.count {
        guard try prefix[length].isEqual(to: tuple.elements[length]) else { break }
        length += 1
      }
      prefix.removeLast(prefix.count - length)
      if prefix.isEmpty { break }
    }
    return .tuple(TupleValue(prefix))
  }

  // MARK: - Folding

  static func foldSeq(_ operation: Value, _ base: Value, _ sequence: Value) throws -> Value {
    let op = try operatorArgument(operation, name: "FoldSeq", position: "first")
    guard let function = try sequence.toFunction() else {
      throw EvaluationError.module(
        Code.moduleArgumentError, "third", "FoldSeq", "function", sequence.printed)
    }
    try function.normalize()
    var result = base
    for key in function.domainElements {
      guard let value = try function.select(key) else {
        throw EvaluationError("The value \(key) is not in the function's domain.")
      }
      result = try op.apply([value, result], control: [])
    }
    return result
  }

  static func foldLeft(_ operation: Value, _ base: Value, _ sequence: Value) throws -> Value {
    let op = try operatorArgument(operation, name: "FoldLeft", position: "first")
    let elements = try sequenceElements(sequence, name: "FoldLeft", position: "third")
    var result = base
    for element in elements {
      result = try op.apply([result, element], control: [])
    }
    return result
  }

  static func foldRight(_ operation: Value, _ sequence: Value, _ base: Value) throws -> Value {
    let op = try operatorArgument(operation, name: "FoldRight", position: "first")
    let elements = try sequenceElements(sequence, name: "FoldRight", position: "second")
    var result = base
    for element in elements.reversed() {
      result = try op.apply([element, result], control: [])
    }
    return result
  }

  static func foldLeftDomain(_ operation: Value, _ base: Value, _ sequence: Value) throws -> Value {
    let op = try operatorArgument(operation, name: "FoldLeftDomain", position: "first")
    let elements = try sequenceElements(sequence, name: "FoldLeftDomain", position: "third")
    var result = base
    if !elements.isEmpty {
      for index in 1...elements.count {
        result = try op.apply([result, .integer(Int32(index))], control: [])
      }
    }
    return result
  }

  static func foldRightDomain(_ operation: Value, _ sequence: Value, _ base: Value) throws -> Value {
    let op = try operatorArgument(operation, name: "FoldRightDomain", position: "first")
    let elements = try sequenceElements(sequence, name: "FoldRightDomain", position: "second")
    var result = base
    if !elements.isEmpty {
      for index in stride(from: elements.count, through: 1, by: -1) {
        result = try op.apply([.integer(Int32(index)), result], control: [])
      }
    }
    return result
  }

  // MARK: - Subsequences

  static func subSeqs(_ sequence: Value) throws -> Value {
    let elements = try sequenceElements(sequence, name: "SubSeqs", position: "first")
    var subsequences: [Value] = [.emptyTuple]
    if !elements.isEmpty {
      for start in 0..<elements.count {
        for end in start..<elements.count {
          subsequences.append(.tuple(TupleValue(Array(elements[start...end]))))
        }
      }
    }
    return .set(EnumeratedSet(subsequences, isNormalized: false))
  }

  static func allSubSeqs(_ sequence: Value) throws -> Value {
    let elements = try sequenceElements(
      sequence, name: "AllSubSeqs", errorCode: Code.moduleOneArgumentError)
    let count = elements.count
    guard count < 31 else {
      throw EvaluationError("AllSubSeqs cannot enumerate the subsequences of \(sequence.printed)")
    }
    var subsequences: [Value] = []
    subsequences.reserveCapacity(1 << count)
    for mask in 0..<(1 << count) {
      var selected: [Value] = []
      for index in 0..<count where mask & (1 << index) != 0 {
        selected.append(elements[index])
      }
      subsequences.append(.tuple(TupleValue(selected)))
    }
    return .set(EnumeratedSet(subsequences, isNormalized: false))
  }

  static func suffixes(_ sequence: Value) throws -> Value {
    let elements = try sequenceElements(
      sequence, name: "Suffixes", errorCode: Code.moduleOneArgumentError)
    var values: [Value] = [.emptyTuple]
    if !elements.isEmpty {
      for start in stride(from: elements.count - 1, through: 0, by: -1) {
        values.append(.tuple(TupleValue(Array(elements[start...]))))
      }
    }
    return .set(EnumeratedSet(values, isNormalized: true))
  }

  // MARK: - Index Selection

  static func selectInSeq(_ sequence: Value, _ test: Value) throws -> Value {
    let elements = try sequenceElements(sequence, name: "SelectInSeq", position: "first")
    let predicate = try booleanPredicate(
      test, name: "SelectInSeq", position: "third", expected: "boolean-valued operator")
    for (index, element) in elements.enumerated() {
      if try predicate(element) { return .integer(Int32(index + 1)) }
    }
    return .integer(0)
  }

  static func selectLastInSeq(_ sequence: Value, _ test: Value) throws -> Value {
    let elements = try sequenceElements(sequence, name: "SelectLastInSeq", position: "first")
    let predicate = try booleanPredicate(
      test, name: "SelectLastInSeq", position: "third", expected: "boolean-valued function")
    if !elements.isEmpty {
      for index in stride(from: elements.count - 1, through: 0, by: -1) {
        if try predicate(elements[index]) { return .integer(Int32(index + 1)) }
      }
    }
    return .integer(0)
  }

  static func selectInSubSeq(
    _ sequence: Value, from: Value, to: Value, _ test: Value
  ) throws -> Value {
    let bounds = try subsequenceBounds(sequence, from: from, to: to, name: "SelectInSubSeq")
    let predicate = try booleanPredicate(
      test, name: "SelectInSubSeq", position: "fourth", expected: "boolean-valued operator")
    guard bounds.first <= bounds.last else { return .integer(0) }
    for index in bounds.first...bounds.last {
      if try predicate(bounds.elements[index - 1]) {
        return .integer(Int32(index))
      }
    }
    return .integer(0)
  }

  static func selectLastInSubSeq(
    _ sequence: Value, from: Value, to: Value, _ test: Value
  ) throws -> Value {
    let bounds = try subsequenceBounds(sequence, from: from, to: to, name: "SelectLastInSubSeq")
    let predicate = try booleanPredicate(
      test, name: "SelectLastInSubSeq", position: "fourth", expected: "boolean-valued function")
    guard bounds.first <= bounds.last else { return .integer(0) }
    for index in stride(from: bounds.last, through: bounds.first, by: -1) {
      if try predicate(bounds.elements[index - 1]) {
        return .integer(Int32(index))
      }
    }
    return .integer(0)
  }

  // MARK: - Removal and Editing

  static func removeFirst(_ sequence: Value, _ element: Value) throws -> Value {
    let elements = try sequenceElements(sequence, name: "RemoveFirst", position: "first")
    var result: [Value] = []
    result.reserveCapacity(elements.count)
    var didRemove = false
    for candidate in elements {
      if !didRemove {
        let matches = try candidate.isEqual(to: element)
        if matches {
          didRemove = true
          continue
        }
      }
      result.append(candidate)
    }
    return .tuple(TupleValue(result))
  }

  static func removeFirstMatch(_ sequence: Value, _ test: Value) throws -> Value {
    let elements = try sequenceElements(sequence, name: "RemoveFirstMatch", position: "first")
    let predicate = try booleanPredicate(
      test, name: "RemoveFirstMatch", position: "second", expected: "boolean-valued function")
    var result: [Value] = []
    result.reserveCapacity(elements.count)
    var didRemove = false
    for candidate in elements {
      if !didRemove {
        let matches = try predicate(candidate)
        if matches {
          didRemove = true
          continue
        }
      }
      result.append(candidate)
    }
    return .tuple(TupleValue(result))
  }

  static func remove(_ sequence: Value, _ element: Value) throws -> Value {
    let elements = try sequenceElements(sequence, name: "Remove", position: "first")
    var result: [Value] = []
    for candidate in elements {
      let equal = try candidate.isEqual(to: element)
      if !equal { result.append(candidate) }
    }
    return .tuple(TupleValue(result))
  }

  static func replaceAll(_ sequence: Value, _ old: Value, _ new: Value) throws -> Value {
    let elements = try sequenceElements(sequence, name: "ReplaceAll", position: "first")
    var result: [Value] = []
    result.reserveCapacity(elements.count)
    for candidate in elements {
      let matches = try candidate.isEqual(to: old)
      result.append(matches ? new : candidate)
    }
    return .tuple(TupleValue(result))
  }

  static func replaceAt(_ sequence: Value, _ index: Value, _ element: Value) throws -> Value {
    let elements = try sequenceElements(sequence, name: "ReplaceAt", position: "first")
    let position = try sequenceIndex(
      index, count: elements.count, allowEnd: false, name: "ReplaceAt", sequence: sequence)
    var result = elements
    result[position - 1] = element
    return .tuple(TupleValue(result))
  }

  static func insertAt(_ sequence: Value, _ index: Value, _ element: Value) throws -> Value {
    let elements = try sequenceElements(sequence, name: "InsertAt", position: "first")
    let position = try sequenceIndex(
      index, count: elements.count, allowEnd: true, name: "InsertAt", sequence: sequence)
    var result = elements
    result.insert(element, at: position - 1)
    return .tuple(TupleValue(result))
  }

  static func removeAt(_ sequence: Value, _ index: Value) throws -> Value {
    let elements = try sequenceElements(sequence, name: "RemoveAt", position: "first")
    let position = try sequenceIndex(
      index, count: elements.count, allowEnd: false, name: "RemoveAt", sequence: sequence)
    var result = elements
    result.remove(at: position - 1)
    return .tuple(TupleValue(result))
  }

  static func front(_ sequence: Value) throws -> Value {
    let elements = try sequenceElements(sequence, name: "Front", position: "first")
    return .tuple(TupleValue(Array(elements.dropLast())))
  }

  static func last(_ sequence: Value) throws -> Value {
    let elements = try sequenceElements(sequence, name: "Last", position: "first")
    guard let last = elements.last else {
      throw EvaluationError(
        "Attempted to access index 0 of tuple\n\(sequence.printed)\nwhich is out of bounds.")
    }
    return last
  }

  static func reverse(_ sequence: Value) throws -> Value {
    let elements = try sequenceElements(sequence, name: "Reverse", position: "first")
    return .tuple(TupleValue(Array(elements.reversed())))
  }

  // MARK: - Subsequence Replacement

  static func replaceSubSeqAt(
    _ index: Value, _ replacement: Value, _ search: Value, _ sequence: Value
  ) throws -> Value {
    let position = try naturalArgument(index, name: "ReplaceSubSeqAt", position: "first")
    let replacementValues = try sequenceElements(
      replacement, name: "ReplaceSubSeqAt", position: "second")
    let searchValues = try sequenceElements(search, name: "ReplaceSubSeqAt", position: "third")
    let targetValues = try sequenceElements(
      sequence, name: "ReplaceSubSeqAt", position: "fourth")
    let start = position - 1
    guard position >= 1, start <= targetValues.count,
      start + searchValues.count <= targetValues.count
    else {
      throw EvaluationError.module(
        Code.moduleArgumentNotInDomain, "first", "ReplaceSubSeqAt", "fourth",
        sequence.printed, index.printed)
    }
    var result = Array(targetValues[..<start])
    result.append(contentsOf: replacementValues)
    result.append(contentsOf: targetValues[(start + searchValues.count)...])
    return .tuple(TupleValue(result))
  }

  static func replaceFirstSubSeq(
    _ replacement: Value, _ search: Value, _ sequence: Value
  ) throws -> Value {
    if case .string(let replacementString) = replacement,
      case .string(let searchString) = search, case .string(let sequenceString) = sequence
    {
      return .string(stringReplacingFirst(sequenceString.text, searchString.text, replacementString.text))
    }
    let replacementValues = try sequenceElements(
      replacement, name: "ReplaceFirstSubSeq", position: "first")
    let searchValues = try sequenceElements(
      search, name: "ReplaceFirstSubSeq", position: "second")
    let targetValues = try sequenceElements(
      sequence, name: "ReplaceFirstSubSeq", position: "third")
    guard let offset = try firstSubsequenceIndex(searchValues, in: targetValues) else {
      return .tuple(TupleValue(targetValues))
    }
    var result = Array(targetValues[..<offset])
    result.append(contentsOf: replacementValues)
    result.append(contentsOf: targetValues[(offset + searchValues.count)...])
    return .tuple(TupleValue(result))
  }

  static func replaceAllSubSeqs(
    _ replacement: Value, _ search: Value, _ sequence: Value
  ) throws -> Value {
    if case .string(let replacementString) = replacement,
      case .string(let searchString) = search, case .string(let sequenceString) = sequence
    {
      return .string(
        stringReplacingAll(sequenceString.text, searchString.text, replacementString.text))
    }
    let replacementValues = try sequenceElements(
      replacement, name: "ReplaceAllSubSeqs", position: "first")
    let searchValues = try sequenceElements(
      search, name: "ReplaceAllSubSeqs", position: "second")
    let targetValues = try sequenceElements(
      sequence, name: "ReplaceAllSubSeqs", position: "third")
    if try sequencesEqual(searchValues, targetValues) {
      return .tuple(TupleValue(replacementValues))
    }
    if try sequencesEqual(replacementValues, searchValues) {
      return .tuple(TupleValue(targetValues))
    }
    if searchValues.isEmpty {
      var result: [Value] = []
      for element in targetValues {
        result.append(contentsOf: replacementValues)
        result.append(element)
      }
      return .tuple(TupleValue(result))
    }
    var result: [Value] = []
    var offset = 0
    while offset < targetValues.count {
      var matches = offset + searchValues.count <= targetValues.count
      if matches {
        matches = try sequencesEqual(
          Array(targetValues[offset..<(offset + searchValues.count)]), searchValues)
      }
      if matches {
        result.append(contentsOf: replacementValues)
        offset += searchValues.count
      } else {
        result.append(targetValues[offset])
        offset += 1
      }
    }
    return .tuple(TupleValue(result))
  }

  private static func operatorArgument(
    _ value: Value, name: String, position: String
  ) throws -> OperatorValue {
    guard case .operation(let operation) = value else {
      throw EvaluationError("The argument of \(name) should be an operator")
    }
    return operation
  }

  // MARK: - Helpers

  private static func sequenceElements(
    _ value: Value, name: String, position: String = "first",
    errorCode: Int = Code.moduleArgumentError
  ) throws -> [Value] {
    guard let tuple = try value.toTuple() else {
      if errorCode == Code.moduleOneArgumentError {
        throw EvaluationError.module(errorCode, name, "sequence", value.printed)
      }
      throw EvaluationError.module(errorCode, position, name, "sequence", value.printed)
    }
    return tuple.elements
  }

  private static func naturalArgument(_ value: Value, name: String, position: String) throws -> Int {
    guard case .integer(let number) = value else {
      throw EvaluationError.module(
        Code.moduleArgumentError, position, name, "natural", value.printed)
    }
    return Int(number)
  }

  private static func booleanPredicate(
    _ value: Value, name: String, position: String, expected: String
  ) throws -> (Value) throws -> Bool {
    guard case .operation(let operation) = value else {
      throw EvaluationError.module(
        Code.moduleArgumentError, position, name, expected, value.printed)
    }
    return { argument in
      guard case .bool(let isAccepted) = try operation.apply([argument], control: []) else {
        throw EvaluationError.module(
          Code.moduleArgumentError, position, name, expected, value.printed)
      }
      return isAccepted
    }
  }

  private static func subsequenceBounds(
    _ sequence: Value, from: Value, to: Value, name: String
  ) throws -> (elements: [Value], first: Int, last: Int) {
    let elements = try sequenceElements(sequence, name: name, position: "first")
    let first = try naturalArgument(from, name: name, position: "second")
    let last = try naturalArgument(to, name: name, position: "third")
    if first > last { return (elements, first, last) }
    if first < 1 || first > elements.count {
      throw EvaluationError.module(
        Code.moduleArgumentNotInDomain, "second", name, "first", sequence.printed, from.printed)
    }
    if last < 1 || last > elements.count {
      throw EvaluationError.module(
        Code.moduleArgumentNotInDomain, "third", name, "first", sequence.printed, to.printed)
    }
    return (elements, first, last)
  }

  private static func sequenceIndex(
    _ index: Value, count: Int, allowEnd: Bool, name: String, sequence: Value
  ) throws -> Int {
    guard case .integer(let number) = index else {
      throw EvaluationError.module(
        Code.moduleArgumentError, "second", name, "integer", index.printed)
    }
    let position = Int(number)
    let upperBound = allowEnd ? count + 1 : count
    guard position >= 1, position <= upperBound else {
      throw EvaluationError(
        "Attempted to access index \(position) of tuple\n\(sequence.printed)\nwhich is out of bounds."
      )
    }
    return position
  }

  private static func firstSubsequenceIndex(
    _ search: [Value], in sequence: [Value]
  ) throws -> Int? {
    if search.isEmpty { return 0 }
    guard search.count <= sequence.count else { return nil }
    for start in 0...(sequence.count - search.count) {
      var matches = true
      for offset in 0..<search.count {
        let equal = try sequence[start + offset].isEqual(to: search[offset])
        if !equal {
          matches = false
          break
        }
      }
      if matches { return start }
    }
    return nil
  }

  private static func sequencesEqual(_ left: [Value], _ right: [Value]) throws -> Bool {
    guard left.count == right.count else { return false }
    for (first, second) in zip(left, right) {
      let equal = try first.isEqual(to: second)
      if !equal { return false }
    }
    return true
  }

  private static func stringReplacingFirst(_ text: String, _ search: String, _ replacement: String)
    -> String
  {
    let textUnits = Array(text.utf16)
    let searchUnits = Array(search.utf16)
    let replacementUnits = Array(replacement.utf16)
    if searchUnits.isEmpty {
      return String(decoding: replacementUnits + textUnits, as: UTF16.self)
    }
    guard searchUnits.count <= textUnits.count else { return text }
    for start in 0...(textUnits.count - searchUnits.count) {
      if Array(textUnits[start..<(start + searchUnits.count)]) == searchUnits {
        var result = Array(textUnits[..<start])
        result.append(contentsOf: replacementUnits)
        result.append(contentsOf: textUnits[(start + searchUnits.count)...])
        return String(decoding: result, as: UTF16.self)
      }
    }
    return text
  }

  private static func stringReplacingAll(_ text: String, _ search: String, _ replacement: String)
    -> String
  {
    let textUnits = Array(text.utf16)
    let searchUnits = Array(search.utf16)
    let replacementUnits = Array(replacement.utf16)
    if searchUnits.isEmpty {
      if textUnits.isEmpty {
        return String(decoding: replacementUnits, as: UTF16.self)
      }
      var result = replacementUnits
      for (index, unit) in textUnits.enumerated() {
        if index > 0 { result.append(contentsOf: replacementUnits) }
        result.append(unit)
      }
      return String(decoding: result, as: UTF16.self)
    }
    var result: [UInt16] = []
    var offset = 0
    while offset < textUnits.count {
      if offset + searchUnits.count <= textUnits.count,
        Array(textUnits[offset..<(offset + searchUnits.count)]) == searchUnits
      {
        result.append(contentsOf: replacementUnits)
        offset += searchUnits.count
      } else {
        result.append(textUnits[offset])
        offset += 1
      }
    }
    return String(decoding: result, as: UTF16.self)
  }
}
