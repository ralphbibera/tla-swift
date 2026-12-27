extension Value {
  func isEqual(to other: Value) throws -> Bool {
    switch (self, other) {
    case (.integer(let left), .integer(let right)): return left == right
    case (.string(let left), .string(let right)): return left === right
    case (.bool(let left), .bool(let right)): return left == right
    case (.model(let left), .model(let right)):
      if let type = left.type, let otherType = right.type, type != otherType {
        throw EvaluationError(
          "Attempted to check equality of the differently-typed model values \(self) and \(other)")
      }
      return left == right
    case (.model(let model), _):
      guard model.type == nil else {
        throw EvaluationError(
          "Attempted to check equality of typed model value \(self) and non-model value\n\(try other.checkedPrinted())"
        )
      }
      return false
    case (.infinite(let set), _):
      if case .model = other { return false }
      if case .infinite = other {
        if case .any = set.kind {
          var error = EvaluationError(
            Code.moduleCompareValue,
            [Value.infinite(set).printed, other.printed],
            isFromModule: true, isCodedEvaluator: true)
          error.isAnyCompare = true
          throw error
        }
        do {
          return try set.compare(other) == 0
        } catch let error as EvaluationError where
          error.isFromModule && error.code == Code.moduleCompareValue
        {
          var wrapped = EvaluationError(
            Code.moduleCompareValue, error.parameters ?? [],
            isFromModule: true, isCodedEvaluator: true)
          wrapped.isAnyCompare = error.isAnyCompare
          throw wrapped
        }
      }
      var error = EvaluationError(
        "Attempted to compare overridden value \(try checkedPrinted()) with non-overridden value:\n\(try other.checkedPrinted())")
      error.isOverriddenCompare = true
      error = error.fingerprinted()
      throw error
    case (_, .model(let model)):
      if case .lambda = self { _ = try toFunction() }
      guard model.type == nil else {
        throw EvaluationError(
          "Attempted to check equality of the typed model value \(other) and the non-model value\n\(try checkedPrinted())"
        )
      }
      return false
    case (.kSubset(let left), .kSubset(let right)):
      let leftEmpty = try left.isEmptySet()
      let rightEmpty = try right.isEmptySet()
      if leftEmpty || rightEmpty { return leftEmpty == rightEmpty }
      guard left.size == right.size else { return false }
      return try left.size == 0 || left.base.isEqual(to: right.base)
    case (.kSubset(let left), .powerset(let right)):
      if try left.isEmptySet() { return false }
      return try left.size == 0 && right.base.isEmptySet()
    case (.powerset(let left), .kSubset(let right)):
      if try right.isEmptySet() { return false }
      return try right.size == 0 && left.base.isEmptySet()
    default: break
    }
    if isFunctionLike { return try isEqualFunction(to: other) }
    if isEnumerable { return try isEqualSet(to: other) }
    throw try equalityError(other)
  }

  private func equalityError(_ other: Value) throws -> EvaluationError {
    let message: String
    switch self {
    case .bool: message = "compare equality of boolean \(try checkedPrinted()) with non-boolean"
    case .integer: message = "check equality of integer \(try checkedPrinted()) with non-integer"
    case .string: message = "check equality of string \(try checkedPrinted()) with non-string"
    case .record: message = "check equality of record:\n\(try checkedPrinted())\nwith non-record"
    case .operation: message = "check equality of operator \(try checkedPrinted()) with"
    default:
      let noun = isFunctionLike ? "function" : "set"
      message = "check equality of the \(noun) \(try checkedPrinted()) with the value"
    }
    let separator: String
    if case .record = self { separator = "\n" } else { separator = ":\n" }
    return EvaluationError("Attempted to \(message)\(separator)\(try other.checkedPrinted())")
  }

  private func comparisonError(_ other: Value) throws -> EvaluationError {
    let message: String
    switch self {
    case .bool: message = "boolean \(try checkedPrinted()) with non-boolean:"
    case .integer: message = "integer \(try checkedPrinted()) with non-integer:"
    case .string: message = "string \(try checkedPrinted()) with non-string:"
    case .record: message = "record:\n\(try checkedPrinted())\nwith non-record"
    case .operation: message = "operator \(try checkedPrinted()) with value:"
    default:
      message = "the \(isFunctionLike ? "function" : "set") \(try checkedPrinted()) with the value:"
    }
    return EvaluationError("Attempted to compare \(message)\n\(try other.checkedPrinted())")
  }

  private func normalizedForComparison() throws -> EnumeratedSet? {
    if case .interval = self { return nil }
    guard isEnumerable else { return nil }
    let set = try convertToCachedSet()
    return set
  }

  private func isEqualSet(to other: Value) throws -> Bool {
    if case .set(let set) = self { try set.normalize() }
    if case .set(let set) = other { try set.normalize() }
    if case .filtered = self { _ = try convertToCachedSet() }
    if case .filtered = other { _ = try other.convertToCachedSet() }
    if try isEmptySet() {
      guard other.isEnumerable else { throw try Value.set(try convertToCachedSet()).equalityError(other) }
      if try other.isEmptySet() { return true }
      _ = try other.convertToCachedSet()
      return false
    }
    if other.isEnumerable, try other.isEmptySet() {
      _ = try normalizedForComparison()
      return false
    }
    if case .interval(let left) = self, case .interval(let right) = other {
      _ = try left.size()
      _ = try right.size()
      return left.isEmpty ? right.isEmpty : left.low == right.low && left.high == right.high
    }
    switch (self, other) {
    case (.functionSet(let left), .functionSet(let right)):
      let isLeftEmpty = try isEmptySet()
      if try isLeftEmpty || other.isEmptySet() { return try isLeftEmpty == other.isEmptySet() }
      guard try left.domain.isEqual(to: right.domain) else { return false }
      return try left.domain.isEmptySet() || left.range.isEqual(to: right.range)
    case (.tupleSet(let left), .tupleSet(let right)):
      let isLeftEmpty = try isEmptySet()
      if try isLeftEmpty || other.isEmptySet() { return try isLeftEmpty == other.isEmptySet() }
      guard left.sets.count == right.sets.count else { return false }
      for (first, second) in zip(left.sets, right.sets) where try !first.isEqual(to: second) {
        return false
      }
      return true
    case (.recordSet(let left), .recordSet(let right)):
      let isLeftEmpty = try isEmptySet()
      if try isLeftEmpty || other.isEmptySet() { return try isLeftEmpty == other.isEmptySet() }
      guard left.names == right.names else { return false }
      for (first, second) in zip(left.values, right.values) where try !first.isEqual(to: second) {
        return false
      }
      return true
    case (.powerset(let left), .powerset(let right)):
      return try left.base.isEqual(to: right.base)
    case (.kSubset(let left), .kSubset(let right)):
      let leftEmpty = try left.isEmptySet()
      let rightEmpty = try right.isEmptySet()
      if leftEmpty || rightEmpty { return leftEmpty == rightEmpty }
      guard left.size == right.size else { return false }
      return try left.size == 0 || left.base.isEqual(to: right.base)
    case (.kSubset(let left), .powerset(let right)):
      if try left.isEmptySet() { return false }
      return try left.size == 0 && right.base.isEmptySet()
    case (.powerset(let left), .kSubset(let right)):
      if try right.isEmptySet() { return false }
      return try right.size == 0 && left.base.isEmptySet()
    default: break
    }
    guard other.isEnumerable else {
      let left = try convertToCachedSet()
      throw try Value.set(left).equalityError(other)
    }
    if case .set = self {} else if try cardinality64() != other.cardinality64() {
      return false
    }
    var rightCache: EnumeratedSet?
    if case .set = self, case .set = other {} else {
      rightCache = try other.convertToCachedSet()
    }
    let left = try convertToCachedSet()
    let right = try rightCache ?? other.convertToCachedSet()
    guard left.elements.count == right.elements.count else { return false }
    for (first, second) in zip(left.elements, right.elements)
    where try !first.isEqual(to: second) {
      return false
    }
    return true
  }

  private func isEqualFunction(to other: Value) throws -> Bool {
    if case .record(let left) = self, let right = try other.toRecord() {
      left.normalize()
      right.normalize()
      guard left.names == right.names else { return false }
      return try Self.areEqual(left.values, right.values)
    }
    if case .tuple(let left) = self, let right = try other.toTuple() {
      return try left.elements.count == right.elements.count
        && Self.areEqual(left.elements, right.elements)
    }
    if case .record = self { throw try equalityError(other) }
    let left = try toFunction()!
    guard let right = try other.toFunction() else {
      throw try Value.function(left).equalityError(other)
    }
    try left.normalize()
    try right.normalize()
    if let first = left.interval, let second = right.interval {
      let isSame =
        first.isEmpty ? second.isEmpty : first.low == second.low && first.high == second.high
      return try isSame && Self.areEqual(left.values, right.values)
    }
    guard left.values.count == right.values.count else { return false }
    if left.interval != nil || right.interval != nil {
      for (first, second) in zip(left.domainElements, right.domainElements) {
        let explicit = left.interval == nil ? first : second
        guard case .integer(let number) = first, case .integer(let otherNumber) = second else {
          throw EvaluationError(
            "Attempted to compare an integer with non-integer:\n\(try explicit.checkedPrinted()).")
        }
        if number != otherNumber { return false }
      }
    } else if try !Self.areEqual(left.domain, right.domain) {
      return false
    }
    return try Self.areEqual(left.values, right.values)
  }

  private static func areEqual(_ left: [Value], _ right: [Value]) throws -> Bool {
    for (first, second) in zip(left, right) where try !first.isEqual(to: second) { return false }
    return true
  }

  /// Negative, zero or positive, in the order TLC sorts sets.
  func compare(_ other: Value) throws -> Int {
    switch (self, other) {
    case (.integer(let left), .integer(let right)): return left < right ? -1 : left == right ? 0 : 1
    case (.string(let left), .string(let right)): return left.compare(right)
    case (.bool(let left), .bool(let right)): return (left ? 1 : 0) - (right ? 1 : 0)
    case (.model(let left), .model(let right)):
      if let type = left.type, let otherType = right.type, type != otherType {
        throw EvaluationError(
          "Attempted to compare the differently-typed model values \(self) and \(other)")
      }
      return left.name.compare(right.name)
    case (.model(let model), _):
      guard model.type == nil else {
        throw EvaluationError(
          "Attempted to compare the typed model value \(self) and non-model value\n\(try other.checkedPrinted())"
        )
      }
      return -1
    case (.infinite(let set), _):
      if case .infinite = other {
        if case .any = set.kind {
          var error = EvaluationError.module(
            Code.moduleCompareValue, Value.infinite(set).printed, other.printed)
          error.isAnyCompare = true
          throw error
        }
        return try set.compare(other)
      }
      var error = EvaluationError(
        "Attempted to compare overridden value \(try checkedPrinted()) with non-overridden value:\n\(try other.checkedPrinted())")
      error.isOverriddenCompare = true
      error = error.fingerprinted()
      throw error
    case (_, .model(let model)):
      if case .lambda = self { _ = try toFunction() }
      guard model.type == nil else {
        throw EvaluationError(
          "Attempted to compare the typed model value \(other) and the non-model value\n\(try checkedPrinted())")
      }
      return 1
    case (.interval(let left), .interval(let right)):
      let difference = try left.size() - right.size()
      if difference != 0 || left.isEmpty { return difference }
      return left.low < right.low ? -1 : left.low == right.low ? 0 : 1
    case (.kSubset(let left), .kSubset(let right)):
      let leftEmpty = try left.isEmptySet()
      let rightEmpty = try right.isEmptySet()
      if leftEmpty || rightEmpty {
        if leftEmpty && rightEmpty { return 0 }
        return leftEmpty ? -1 : 1
      }
      if left.size == right.size {
        return try left.size == 0 ? 0 : left.base.compare(right.base)
      }
      let leftCount = try left.cardinality()
      let rightCount = try right.cardinality()
      if leftCount != rightCount { return leftCount - rightCount }
      return try left.base.isEqual(to: right.base) ? left.size - right.size : -1
    case (.kSubset(let left), .powerset(let right)):
      if try left.isEmptySet() { return -1 }
      let leftCount = try left.cardinality()
      let rightCount = try Value.powerset(Powerset(right.base)).size()
      return leftCount == rightCount ? (try left.size == 0 && right.base.isEmptySet() ? 0 : -1) : leftCount - rightCount
    case (.powerset(let left), .kSubset(let right)):
      return -((try Value.kSubset(KSubset(size: right.size, base: right.base)).compare(.powerset(left))))
    default: break
    }
    if isFunctionLike { return try compareFunction(other) }
    guard isEnumerable else { throw try comparisonError(other) }
    guard other.isEnumerable else {
      let left = try convertToCachedSet()
      throw try Value.set(left).comparisonError(other)
    }
    var bothSets = false
    if case .set = self, case .set = other { bothSets = true }
    if !bothSets {
      let leftCount = try cardinality64()
      let rightCount = try other.cardinality64()
      if leftCount != rightCount { return leftCount < rightCount ? -1 : 1 }
    }
    let left = try convertToCachedSet()
    let right = try other.convertToCachedSet()
    guard left !== right else { return 0 }
    let difference = left.elements.count - right.elements.count
    return try difference != 0
      ? difference : Self.compareLists(left.elements, right.elements)
  }

  private func compareFunction(_ other: Value) throws -> Int {
    if case .record(let left) = self, let right = try other.toRecord() {
      left.normalize()
      right.normalize()
      if left.names.count != right.names.count { return left.names.count - right.names.count }
      for (first, second) in zip(left.names, right.names) where first !== second {
        return first.compare(second)
      }
      return try Self.compareLists(left.values, right.values)
    }
    if case .tuple(let left) = self, let right = try other.toTuple() {
      let difference = left.elements.count - right.elements.count
      return try difference != 0 ? difference : Self.compareLists(left.elements, right.elements)
    }
    if case .record = self { throw try comparisonError(other) }
    let left = try toFunction()!
    guard let right = try other.toFunction() else {
      throw try Value.function(left).comparisonError(other)
    }
    try left.normalize()
    try right.normalize()
    if left.values.count != right.values.count { return left.values.count - right.values.count }
    if left.interval != nil || right.interval != nil {
      for (first, second) in zip(left.domainElements, right.domainElements) {
        guard case .integer(let number) = first, case .integer(let otherNumber) = second else {
          let explicit = left.interval == nil ? first : second
          throw EvaluationError(
            "Attempted to compare integer with non-integer\(left.interval == nil ? "" : ":")\n\(try explicit.checkedPrinted())."
          )
        }
        if number != otherNumber { return number < otherNumber ? -1 : 1 }
      }
    } else {
      let order = try Self.compareLists(left.domain, right.domain)
      if order != 0 { return order }
    }
    return try Self.compareLists(left.values, right.values)
  }

  private static func compareLists(_ left: [Value], _ right: [Value]) throws -> Int {
    for (first, second) in zip(left, right) {
      let order = try first.compare(second)
      if order != 0 { return order }
    }
    return 0
  }
}

extension Value {
  /// TLC's toString normalizes the sets it prints, so a failed sort aborts the message.
  func checkedPrinted() throws -> String {
    try validateSetSort()
    return printed
  }

  func checkedPrintedSymbolically() throws -> String {
    let session = CheckSession.current
    let previous = session.expandValues
    session.expandValues = false
    defer { session.expandValues = previous }
    return try checkedPrinted()
  }

  private func validateSetSort() throws {
    switch self {
    case .set(let set):
      try set.normalize()
      for element in set.elements { try element.validateSetSort() }
    case .tuple(let tuple):
      for element in tuple.elements { try element.validateSetSort() }
    case .record(let record):
      for value in record.values { try value.validateSetSort() }
    case .function(let function):
      for key in function.domain { try key.validateSetSort() }
      for value in function.values { try value.validateSetSort() }
    default: break
    }
  }
}
