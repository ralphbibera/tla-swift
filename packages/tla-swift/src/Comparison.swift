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
          "Attempted to check equality of typed model value \(self) and non-model value\n\(other.printed)"
        )
      }
      return false
    case (.infinite(let set), _):
      if case .any = set.kind, case .infinite = other {} else if case .any = set.kind {
        throw EvaluationError(
          "Attempted to compare overridden value \(printed) with non-overridden value:\n\(other.printed)")
      }
      return try set.compare(other) == 0
    case (_, .model(let model)):
      if isFunctionLike || isEnumerable { _ = try normalizedForComparison() }
      guard model.type == nil else {
        throw EvaluationError(
          "Attempted to check equality of the typed model value \(other) and the non-model value\n\(printed)"
        )
      }
      return false
    default: break
    }
    if isFunctionLike { return try isEqualFunction(to: other) }
    if isEnumerable { return try isEqualSet(to: other) }
    throw equalityError(other)
  }

  private func equalityError(_ other: Value) -> EvaluationError {
    let message: String
    switch self {
    case .bool: message = "compare equality of boolean \(printed) with non-boolean"
    case .integer: message = "check equality of integer \(printed) with non-integer"
    case .string: message = "check equality of string \(printed) with non-string"
    case .record: message = "check equality of record:\n\(printed)\nwith non-record"
    case .operation: message = "check equality of operator \(printed) with"
    default:
      let noun = isFunctionLike ? "function" : "set"
      message = "check equality of the \(noun) \(printed) with the value"
    }
    let separator: String
    if case .record = self { separator = "\n" } else { separator = ":\n" }
    return EvaluationError("Attempted to \(message)\(separator)\(other.printed)")
  }

  private func comparisonError(_ other: Value) -> EvaluationError {
    let message: String
    switch self {
    case .bool: message = "boolean \(printed) with non-boolean:"
    case .integer: message = "integer \(printed) with non-integer:"
    case .string: message = "string \(printed) with non-string:"
    case .record: message = "record:\n\(printed)\nwith non-record"
    case .operation: message = "operator \(printed) with value:"
    default:
      message = "the \(isFunctionLike ? "function" : "set") \(printed) with the value:"
    }
    return EvaluationError("Attempted to compare \(message)\n\(other.printed)")
  }

  private func normalizedForComparison() throws -> EnumeratedSet? {
    if case .interval = self { return nil }
    guard isEnumerable else { return nil }
    let set = try convertToCachedSet()
    return set
  }

  private func isEqualSet(to other: Value) throws -> Bool {
    if case .interval(let left) = self, case .interval(let right) = other {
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
    default: break
    }
    let left = try convertToCachedSet()
    guard other.isEnumerable else { throw Value.set(left).equalityError(other) }
    let right = try other.convertToCachedSet()
    guard left !== right else { return true }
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
    if case .record = self, !other.isFunctionLike { throw equalityError(other) }
    let left = try toFunction()!
    guard let right = try other.toFunction() else {
      throw Value.function(left).equalityError(other)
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
            "Attempted to compare an integer with non-integer:\n\(explicit.printed).")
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
          "Attempted to compare the typed model value \(self) and non-model value\n\(other.printed)"
        )
      }
      return -1
    case (.infinite(let set), _):
      if case .any = set.kind, case .infinite = other {} else if case .any = set.kind {
        throw EvaluationError(
          "Attempted to compare overridden value \(printed) with non-overridden value:\n\(other.printed)")
      }
      return try set.compare(other)
    case (_, .model(let model)):
      _ = try normalizedForComparison()
      guard model.type == nil else {
        throw EvaluationError(
          "Attempted to compare the typed model value \(other) and the non-model value\n\(printed)")
      }
      return 1
    case (.interval(let left), .interval(let right)):
      let difference = try left.size() - right.size()
      if difference != 0 || left.isEmpty { return difference }
      return left.low < right.low ? -1 : left.low == right.low ? 0 : 1
    default: break
    }
    if isFunctionLike { return try compareFunction(other) }
    guard isEnumerable else { throw comparisonError(other) }
    let left = try convertToCachedSet()
    guard other.isEnumerable else { throw Value.set(left).comparisonError(other) }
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
    if case .record = self, !other.isFunctionLike { throw comparisonError(other) }
    let left = try toFunction()!
    guard let right = try other.toFunction() else {
      throw Value.function(left).comparisonError(other)
    }
    try left.normalize()
    try right.normalize()
    if left.values.count != right.values.count { return left.values.count - right.values.count }
    if left.interval != nil || right.interval != nil {
      for (first, second) in zip(left.domainElements, right.domainElements) {
        guard case .integer(let number) = first, case .integer(let otherNumber) = second else {
          let explicit = left.interval == nil ? first : second
          throw EvaluationError(
            "Attempted to compare integer with non-integer\(left.interval == nil ? "" : ":")\n\(explicit.printed)."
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
