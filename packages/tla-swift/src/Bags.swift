/// The Bags operators that TLC computes in Java instead of from their Bags.tla definitions.
enum Bags {
  struct Entry {
    let member: String
    let result: String
    let parameters: [String]
    let run: Builtin
  }

  static let moduleName = "Bags"
  static let emptyBag = Value.function(FunctionValue(domain: [], values: [], isNormalized: true))

  private static let finiteFunction = "a function with a finite domain"

  private static let entries: [String: Entry] = [
    "EmptyBag": Entry(member: "EmptyBag", result: "impl.Value", parameters: [], run: emptyBagOperator),
    "IsABag": Entry(
      member: "IsABag", result: "IBoolValue", parameters: ["Value"], run: isABag),
    "BagCardinality": Entry(
      member: "BagCardinality", result: "impl.IntValue", parameters: ["Value"], run: bagCardinality),
    "BagIn": Entry(member: "BagIn", result: "IBoolValue", parameters: ["Value", "Value"], run: bagIn),
    "CopiesIn": Entry(
      member: "CopiesIn", result: "impl.IntValue", parameters: ["Value", "Value"], run: copiesIn),
    "\\oplus": Entry(
      member: "BagCup", result: "impl.Value", parameters: ["Value", "Value"], run: bagCup),
    "\\ominus": Entry(
      member: "BagDiff", result: "impl.Value", parameters: ["Value", "Value"], run: bagDiff),
    "BagUnion": Entry(
      member: "BagUnion", result: "impl.Value", parameters: ["Value"], run: bagUnion),
    "\\sqsubseteq": Entry(
      member: "SqSubseteq", result: "IBoolValue", parameters: ["Value", "Value"], run: sqSubseteq),
    "BagOfAll": Entry(
      member: "BagOfAll", result: "impl.Value", parameters: ["Value", "Value"], run: bagOfAll),
    "BagToSet": Entry(
      member: "BagToSet", result: "impl.Value", parameters: ["Value"], run: bagToSet),
    "SetToBag": Entry(
      member: "SetToBag", result: "impl.Value", parameters: ["Value"], run: setToBag),
  ]

  static func builtin(named name: String) -> Builtin? {
    entries[name].map(wrap)
  }

  static func addBuiltins(to module: Module) {
    guard module.name == moduleName else { return }
    for symbol in module.definitions {
      guard let definition = symbol.definition, definition.module == module.name,
        let entry = entries[symbol.name]
      else { continue }
      definition.builtin = wrap(entry)
    }
  }

  private static func wrap(_ entry: Entry) -> Builtin {
    let types = entry.parameters.map { "tlc2.value.impl.\($0)" }
    let method =
      "public static tlc2.value.\(entry.result) tlc2.module.\(moduleName).\(entry.member)(\(types.joined(separator: ",")))"
    let run = entry.run
    return { arguments in
      do {
        for (type, argument) in zip(types, arguments)
        where type != "tlc2.value.impl.Value" && argument.javaClassName != type {
          throw EvaluationError("Cannot cast \(argument.javaClassName) to \(type)")
        }
        return try run(arguments)
      } catch let error as EvaluationError where !error.isFromModule {
        throw EvaluationError(Code.moduleValueJavaMethodOverride, [method, error.message])
      }
    }
  }

  private static func argument(_ arguments: BuiltinArguments, _ index: Int, _ name: String) throws -> Value {
    guard arguments.indices.contains(index) else {
      throw EvaluationError("\(name) expects a value as argument \(index + 1)")
    }
    return arguments[index]
  }

  private static func pairs(of function: FunctionValue) -> [(Value, Value)] {
    Array(zip(function.domainElements, function.values))
  }

  private static func isBag(_ function: FunctionValue) -> Bool {
    function.values.allSatisfy { value in
      guard case .integer(let count) = value else { return false }
      return count > 0
    }
  }

  private static func count(_ value: Value, _ error: () -> EvaluationError) throws -> Int {
    guard case .integer(let number) = value else { throw error() }
    return Int(number)
  }

  private static func addCounts(
    _ left: Value, _ right: Value, _ error: () -> EvaluationError
  ) throws -> Value {
    let first = try count(left, error)
    let second = try count(right, error)
    guard let total = Int32(exactly: first + second) else {
      throw EvaluationError.module(Code.moduleOverflow, "\(first)+\(second)")
    }
    return .integer(total)
  }

  private static func addToBag(
    keys: inout [Value], counts: inout [Value], key: Value, count: Value, end: Int? = nil,
    error: () -> EvaluationError
  ) throws {
    let limit = min(end ?? keys.count, keys.count)
    var index = 0
    while index < limit {
      if try key.isEqual(to: keys[index]) {
        counts[index] = try addCounts(counts[index], count, error)
        return
      }
      index += 1
    }
    keys.append(key)
    counts.append(count)
  }

  private static func findCount(
    _ pairs: [(Value, Value)], _ element: Value
  ) throws -> Value? {
    for (key, count) in pairs where try element.isEqual(to: key) { return count }
    return nil
  }

  private static func getCount(_ arguments: BuiltinArguments, _ name: String) throws -> Int32? {
    let element = try argument(arguments, 0, name)
    let bag = try argument(arguments, 1, name)
    guard let function = try bag.toFunction() else {
      throw EvaluationError.module(Code.moduleArgumentError, "second", name, "bag", bag.printed)
    }
    for (key, value) in pairs(of: function) where try element.isEqual(to: key) {
      guard case .integer(let count) = value else {
        throw EvaluationError.module(Code.moduleArgumentError, "second", name, "bag", bag.printed)
      }
      return count
    }
    return nil
  }

  private static func emptyBagOperator(_ arguments: BuiltinArguments) throws -> Value {
    emptyBag
  }

  private static func isABag(_ arguments: BuiltinArguments) throws -> Value {
    let value = try argument(arguments, 0, "IsABag")
    if case .set = value { return .bool(false) }
    guard let function = try value.toFunction() else { return .bool(false) }
    return .bool(isBag(function))
  }

  private static func bagCardinality(_ arguments: BuiltinArguments) throws -> Value {
    let value = try argument(arguments, 0, "BagCardinality")
    guard let function = try value.toFunction() else {
      throw EvaluationError.module(
        Code.moduleApplyingToWrongValue, "BagCardinality", finiteFunction, value.printed)
    }
    var total = 0
    for countValue in function.values {
      guard case .integer(let count) = countValue, count > 0 else {
        throw EvaluationError.module(
          Code.moduleApplyingToWrongValue, "BagCardinality", "a bag", value.printed)
      }
      guard let sum = Int32(exactly: total + Int(count)) else {
        throw EvaluationError.module(Code.moduleOverflow, "\(total)+\(count)")
      }
      total = Int(sum)
    }
    return .integer(Int32(total))
  }

  private static func bagIn(_ arguments: BuiltinArguments) throws -> Value {
    let count = try getCount(arguments, "BagIn")
    return .bool(count.map { $0 > 0 } ?? false)
  }

  private static func copiesIn(_ arguments: BuiltinArguments) throws -> Value {
    .integer(try getCount(arguments, "CopiesIn") ?? 0)
  }

  private static func bagCup(_ arguments: BuiltinArguments) throws -> Value {
    let leftValue = try argument(arguments, 0, "(+)")
    let rightValue = try argument(arguments, 1, "(+)")
    let leftFunction = try leftValue.toFunction()
    let rightFunction = try rightValue.toFunction()
    guard let left = leftFunction, isBag(left) else {
      throw EvaluationError.module(
        Code.moduleArgumentError, "first", "(+)", "bag", leftValue.printed)
    }
    guard let right = rightFunction, isBag(right) else {
      throw EvaluationError.module(
        Code.moduleArgumentError, "second", "(+)", "bag", rightValue.printed)
    }
    let leftPairs = pairs(of: left)
    var keys = leftPairs.map { $0.0 }
    var counts = leftPairs.map { $0.1 }
    let leftCount = keys.count
    let createError: () -> EvaluationError = {
      EvaluationError.module(Code.moduleArgumentError, "second", "(+)", "bag", rightValue.printed)
    }
    for (key, count) in pairs(of: right) {
      try addToBag(
        keys: &keys, counts: &counts, key: key, count: count, end: leftCount, error: createError)
    }
    return .function(FunctionValue(domain: keys, values: counts, isNormalized: false))
  }

  private static func bagDiff(_ arguments: BuiltinArguments) throws -> Value {
    let leftValue = try argument(arguments, 0, "(-)")
    let rightValue = try argument(arguments, 1, "(-)")
    guard let left = try leftValue.toFunction() else {
      throw EvaluationError.module(
        Code.moduleArgumentError, "first", "(-)", "bag", leftValue.printed)
    }
    guard let right = try rightValue.toFunction() else {
      throw EvaluationError.module(
        Code.moduleArgumentError, "second", "(-)", "bag", rightValue.printed)
    }
    let leftError: () -> EvaluationError = {
      EvaluationError.module(Code.moduleArgumentError, "first", "(-)", "bag", leftValue.printed)
    }
    let rightError: () -> EvaluationError = {
      EvaluationError.module(Code.moduleArgumentError, "second", "(-)", "bag", rightValue.printed)
    }
    let rightPairs = pairs(of: right)
    var keys: [Value] = []
    var counts: [Value] = []
    for (key, leftCountValue) in pairs(of: left) {
      let leftCount = try count(leftCountValue, leftError)
      if let removedValue = try findCount(rightPairs, key) {
        let removedCount = try count(removedValue, rightError)
        let difference = leftCount - removedCount
        guard let checked = Int32(exactly: difference) else {
          throw EvaluationError.module(Code.moduleOverflow, "\(leftCount)-\(removedCount)")
        }
        if checked > 0 {
          keys.append(key)
          counts.append(.integer(checked))
        }
      } else if leftCount > 0 {
        keys.append(key)
        counts.append(leftCountValue)
      }
    }
    return .function(
      FunctionValue(domain: keys, values: counts, isNormalized: left.isNormalized))
  }

  private static func bagUnion(_ arguments: BuiltinArguments) throws -> Value {
    let set = try argument(arguments, 0, "BagUnion")
    guard set.isEnumerable else {
      throw EvaluationError.module(
        Code.moduleApplyingToWrongValue, "BagUnion", "a finite enumerable set", set.printed)
    }
    let elements = try set.enumerateNormalized()
    if elements.count < 2 { return elements.first ?? emptyBag }
    let createError: () -> EvaluationError = {
      EvaluationError.module(Code.moduleBagUnion1, set.printed)
    }
    guard let first = try elements[0].toFunction() else { throw createError() }
    let firstPairs = pairs(of: first)
    var keys = firstPairs.map { $0.0 }
    var counts = firstPairs.map { $0.1 }
    for element in elements.dropFirst() {
      guard let function = try element.toFunction() else { throw createError() }
      for (key, count) in pairs(of: function) {
        try addToBag(
          keys: &keys, counts: &counts, key: key, count: count, error: createError)
      }
    }
    return .function(FunctionValue(domain: keys, values: counts, isNormalized: false))
  }

  private static func sqSubseteq(_ arguments: BuiltinArguments) throws -> Value {
    let leftValue = try argument(arguments, 0, "\\sqsubseteq")
    let rightValue = try argument(arguments, 1, "\\sqsubseteq")
    guard let left = try leftValue.toFunction() else {
      throw EvaluationError.module(
        Code.moduleApplyingToWrongValue, "\\sqsubseteq", finiteFunction, leftValue.printed)
    }
    guard let right = try rightValue.toFunction() else {
      throw EvaluationError.module(
        Code.moduleApplyingToWrongValue, "\\sqsubseteq", finiteFunction, rightValue.printed)
    }
    let leftError: () -> EvaluationError = {
      EvaluationError.module(
        Code.moduleApplyingToWrongValue, "\\sqsubseteq", "a bag", leftValue.printed)
    }
    let rightError: () -> EvaluationError = {
      EvaluationError.module(
        Code.moduleApplyingToWrongValue, "\\sqsubseteq", "a bag", rightValue.printed)
    }
    let rightPairs = pairs(of: right)
    for (key, leftCountValue) in pairs(of: left) {
      let leftCount = try count(leftCountValue, leftError)
      var rightCount = 0
      if let found = try findCount(rightPairs, key) {
        rightCount = try count(found, rightError)
      }
      if leftCount > rightCount { return .bool(false) }
    }
    return .bool(true)
  }

  private static func bagOfAll(_ arguments: BuiltinArguments) throws -> Value {
    guard arguments.indices.contains(0), case .operation(let operation) = arguments[0] else {
      throw EvaluationError.module(
        Code.moduleArgumentErrorAn, "first", "BagOfAll", "operator",
        arguments.first?.printed ?? "")
    }
    let value = try argument(arguments, 1, "BagOfAll")
    guard let function = try value.toFunction() else {
      throw EvaluationError.module(
        Code.moduleArgumentError, "second", "BagOfAll", "function with a finite domain",
        value.printed)
    }
    let createError: () -> EvaluationError = {
      EvaluationError.module(Code.moduleArgumentError, "second", "BagOfAll", "bag", value.printed)
    }
    var keys: [Value] = []
    var counts: [Value] = []
    for (key, count) in pairs(of: function) {
      let mapped = try operation.apply([key], control: [])
      try addToBag(
        keys: &keys, counts: &counts, key: mapped, count: count, error: createError)
    }
    return .function(FunctionValue(domain: keys, values: counts, isNormalized: false))
  }

  private static func bagToSet(_ arguments: BuiltinArguments) throws -> Value {
    let value = try argument(arguments, 0, "BagToSet")
    guard let function = try value.toFunction() else {
      throw EvaluationError.module(
        Code.moduleApplyingToWrongValue, "BagToSet", finiteFunction, value.printed)
    }
    try function.normalize()
    return function.domainValue
  }

  private static func setToBag(_ arguments: BuiltinArguments) throws -> Value {
    let value = try argument(arguments, 0, "SetToBag")
    guard value.isEnumerable else {
      throw EvaluationError.module(
        Code.moduleApplyingToWrongValue, "BagToSet", finiteFunction, value.printed)
    }
    let elements: [Value]
    if case .set(let set) = value {
      elements = set.elements
    } else {
      elements = try value.enumerate()
    }
    let function = FunctionValue(
      domain: elements, values: elements.map { _ in .integer(1) }, isNormalized: false)
    try function.normalize()
    return .function(function)
  }
}
