extension Evaluator {
  /// Tests an already assigned primed value against a set expression without building the set.
  func containsAssigned(
    _ element: Value, in expression: Expression, _ context: Context?
  ) throws -> Bool? {
    switch expression.operation {
    case .powerset:
      let base = try evaluate(expression.arguments[0], context)
      guard element.isEnumerable else { return nil }
      return try element.isSubset(of: base)
    case .product:
      guard let tuple = try element.toTuple() else { return nil }
      let sets = try expression.arguments.map { try evaluate($0, context) }
      guard tuple.elements.count == sets.count else { return false }
      for (base, item) in zip(sets, tuple.elements) where try !base.contains(item) {
        return false
      }
      return true
    case .setOfFunctions:
      guard let function = try element.toFunction() else { return nil }
      try function.normalize()
      let domain = try evaluate(expression.arguments[0], context)
      let range = try evaluate(expression.arguments[1], context)
      let hasSameDomain =
        function.interval == nil
        ? try domain.isEqual(to: function.domainValue)
        : try function.domainValue.isEqual(to: domain)
      guard hasSameDomain else { return false }
      for value in function.values where try !range.contains(value) { return false }
      return true
    case .setOfRecords:
      guard let record = try element.toRecord() else { return nil }
      record.normalize()
      guard let names = expression.cachedFieldNames else {
        let names = expression.fields.map(InternedString.get)
        expression.cachedFieldNames = names
        return try containsAssignedRecord(record, names: names, expression, context)
      }
      return try containsAssignedRecord(record, names: names, expression, context)
    default:
      return nil
    }
  }

  private func containsAssignedRecord(
    _ record: RecordValue, names: [InternedString], _ expression: Expression, _ context: Context?
  ) throws -> Bool {
    guard names.count == record.names.count else { return false }
    for index in names.indices {
      guard names[index] === record.names[index] else { return false }
      let field = try evaluate(expression.arguments[index], context)
      guard try field.contains(record.values[index]) else { return false }
    }
    return true
  }
}
