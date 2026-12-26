import Foundation

/// The Java overrides of TLC's standard Bags module.
enum BagsOperators {
  private static let finiteFunction = "a function with a finite domain"

  static let builtins: [String: Builtin] = [
    "EmptyBag": { _ in
      .function(FunctionValue(domain: [], values: [], isNormalized: true))
    },
    "IsABag": overriding(
      "public static tlc2.value.IBoolValue tlc2.module.Bags.IsABag(tlc2.value.impl.Value)"
    ) { arguments in
      guard let function = try asFunction(arguments[0]) else { return .bool(false) }
      return .bool(isBag(function))
    },
    "BagCardinality": overriding(
      "public static tlc2.value.impl.IntValue tlc2.module.Bags.BagCardinality(tlc2.value.impl.Value)"
    ) { arguments in
      let value = arguments[0]
      guard let function = try asFunction(value) else {
        throw wrongValueError("BagCardinality", finiteFunction, value)
      }
      let bagError = wrongValueError("BagCardinality", "a bag", value)
      var total: Int32 = 0
      for count in function.values {
        guard case .integer(let number) = count, number > 0 else { throw bagError }
        let sum = Int64(total) + Int64(number)
        guard sum <= Int64(Int32.max) else {
          throw EvaluationError.module(Code.moduleOverflow, "\(total)+\(number)")
        }
        total = Int32(sum)
      }
      return .integer(total)
    },
    "BagIn": overriding(
      "public static tlc2.value.IBoolValue tlc2.module.Bags.BagIn(tlc2.value.impl.Value,tlc2.value.impl.Value)"
    ) { arguments in
      let count = try bagCount(arguments, name: "BagIn")
      guard case .integer(let number) = count else { return .bool(false) }
      return .bool(number > 0)
    },
    "CopiesIn": overriding(
      "public static tlc2.value.impl.IntValue tlc2.module.Bags.CopiesIn(tlc2.value.impl.Value,tlc2.value.impl.Value)"
    ) { arguments in
      try bagCount(arguments, name: "CopiesIn")
    },
    "\\oplus": overriding(
      "public static tlc2.value.impl.Value tlc2.module.Bags.BagCup(tlc2.value.impl.Value,tlc2.value.impl.Value)"
    ) { arguments in
      let left = try bagArgument(arguments[0], position: "first", name: "(+)")
      let right = try bagArgument(arguments[1], position: "second", name: "(+)")
      var pairs = try writtenPairs(left)
      let rightPairs = try writtenPairs(right)
      let errorValue = arguments[1]
      for pair in rightPairs {
        try addToBag(
          &pairs, key: pair.key, count: pair.value, existingEnd: left.values.count,
          error: {
            moduleArgumentError("second", "(+)", "bag", errorValue)
          })
      }
      return functionValue(pairs)
    },
    "\\ominus": overriding(
      "public static tlc2.value.impl.Value tlc2.module.Bags.BagDiff(tlc2.value.impl.Value,tlc2.value.impl.Value)"
    ) { arguments in
      let leftValue = arguments[0]
      let rightValue = arguments[1]
      guard let left = try asFunction(leftValue) else {
        throw moduleArgumentError("first", "(-)", "bag", leftValue)
      }
      guard let right = try asFunction(rightValue) else {
        throw moduleArgumentError("second", "(-)", "bag", rightValue)
      }
      let leftError = moduleArgumentError("first", "(-)", "bag", leftValue)
      let rightError = moduleArgumentError("second", "(-)", "bag", rightValue)
      let leftPairs = try writtenPairs(left)
      let rightPairs = try writtenPairs(right)
      var result: [Pair] = []
      for pair in leftPairs {
        guard case .integer(let count) = pair.value else { throw leftError }
        var difference = count
        if let other = try findPair(rightPairs, pair.key) {
          guard case .integer(let removed) = other.value else { throw rightError }
          let value = Int64(count) - Int64(removed)
          guard value >= Int64(Int32.min), value <= Int64(Int32.max) else {
            throw EvaluationError.module(Code.moduleOverflow, "\(count)-\(removed)")
          }
          difference = Int32(value)
        }
        if difference > 0 {
          result.append(Pair(key: pair.key, value: .integer(difference)))
        }
      }
      return try sortedFunction(result)
    },
    "BagUnion": overriding(
      "public static tlc2.value.impl.Value tlc2.module.Bags.BagUnion(tlc2.value.impl.Value)"
    ) { arguments in
      let set = arguments[0]
      guard set.isEnumerable else {
        throw wrongValueError("BagUnion", "a finite enumerable set", set)
      }
      let elements = try set.enumerateNormalized()
      if elements.isEmpty {
        return .function(FunctionValue(domain: [], values: [], isNormalized: true))
      }
      if elements.count == 1 { return elements[0] }
      let unionError = EvaluationError.module(Code.moduleBagUnion1, set.printed)
      func asBag(_ value: Value) throws -> FunctionValue {
        guard let function = try asFunction(value) else { throw unionError }
        return function
      }
      var pairs = try writtenPairs(try asBag(elements[0]))
      for element in elements.dropFirst() {
        let bag = try asBag(element)
        for pair in try writtenPairs(bag) {
          try addToBag(
            &pairs, key: pair.key, count: pair.value, error: { unionError })
        }
      }
      return functionValue(pairs)
    },
    "\\sqsubseteq": overriding(
      "public static tlc2.value.IBoolValue tlc2.module.Bags.SqSubseteq(tlc2.value.impl.Value,tlc2.value.impl.Value)"
    ) { arguments in
      let leftValue = arguments[0]
      let rightValue = arguments[1]
      guard let left = try asFunction(leftValue) else {
        throw wrongValueError("\\sqsubseteq", finiteFunction, leftValue)
      }
      guard let right = try asFunction(rightValue) else {
        throw wrongValueError("\\sqsubseteq", finiteFunction, rightValue)
      }
      let leftError = wrongValueError("\\sqsubseteq", "a bag", leftValue)
      let rightError = wrongValueError("\\sqsubseteq", "a bag", rightValue)
      let rightPairs = try writtenPairs(right)
      for pair in try writtenPairs(left) {
        guard case .integer(let leftCount) = pair.value else { throw leftError }
        var rightCount: Int32 = 0
        if let other = try findPair(rightPairs, pair.key) {
          guard case .integer(let value) = other.value else { throw rightError }
          rightCount = value
        }
        if leftCount > rightCount { return .bool(false) }
      }
      return .bool(true)
    },
    "BagOfAll": overriding(
      "public static tlc2.value.impl.Value tlc2.module.Bags.BagOfAll(tlc2.value.impl.Value,tlc2.value.impl.Value)"
    ) { arguments in
      let operation = try operatorArgument(arguments[0], name: "BagOfAll")
      let value = arguments[1]
      guard let function = try asFunction(value) else {
        throw moduleArgumentError("second", "BagOfAll", finiteFunction, value)
      }
      var pairs: [Pair] = []
      let error = moduleArgumentError("second", "BagOfAll", "bag", value)
      for pair in try writtenPairs(function) {
        let key = try operation.apply([pair.key], control: [])
        try addToBag(&pairs, key: key, count: pair.value, error: { error })
      }
      return functionValue(pairs)
    },
    "BagToSet": overriding(
      "public static tlc2.value.impl.Value tlc2.module.Bags.BagToSet(tlc2.value.impl.Value)"
    ) { arguments in
      let value = arguments[0]
      guard let function = try asFunction(value) else {
        throw wrongValueError("BagToSet", finiteFunction, value)
      }
      try function.normalize()
      if let interval = function.interval { return .interval(interval) }
      return .set(EnumeratedSet(function.domain, isNormalized: function.isNormalized))
    },
    "SetToBag": overriding(
      "public static tlc2.value.impl.Value tlc2.module.Bags.SetToBag(tlc2.value.impl.Value)"
    ) { arguments in
      let value = arguments[0]
      guard value.isEnumerable else {
        throw wrongValueError("BagToSet", finiteFunction, value)
      }
      let elements = try value.enumerateNormalized()
      return try sortedFunction(
        elements.map { Pair(key: $0, value: .integer(1)) })
    },
  ]

  static func attach(to module: Module) {
    for symbol in module.definitions {
      guard let definition = symbol.definition, definition.module == module.name,
        let builtin = builtins[symbol.name]
      else { continue }
      definition.builtin = builtin
    }
  }


  private static func overriding(_ signature: String, _ run: @escaping Builtin) -> Builtin {
    { arguments in
      do {
        return try run(arguments)
      } catch let error as EvaluationError where !error.isFromModule {
        throw EvaluationError(Code.moduleValueJavaMethodOverride, [signature, error.message])
      }
    }
  }

  private struct Pair {
    let key: Value
    var value: Value
  }

  private static func asFunction(_ value: Value) throws -> FunctionValue? {
    if case .lambda(let lambda) = value, !lambda.domains[0].isEnumerable {
      throw EvaluationError(
        "Attempted to compute the number of elements in the overridden value \(lambda.domains[0].printed)."
      )
    }
    return try value.toFunction()
  }

  private static func isBag(_ function: FunctionValue) -> Bool {
    for value in function.values {
      guard case .integer(let count) = value, count > 0 else { return false }
    }
    return true
  }

  private static func bagCount(_ arguments: [Value], name: String) throws -> Value {
    let element = arguments[0]
    let bag = arguments[1]
    guard let function = try asFunction(bag) else {
      throw moduleArgumentError("second", name, "bag", bag)
    }
    let pairs = try writtenPairs(function)
    guard let found = try findPair(pairs, element) else {
      return .integer(0)
    }
    guard case .integer = found.value else {
      throw moduleArgumentError("second", name, "bag", bag)
    }
    return found.value
  }

  private static func bagArgument(_ value: Value, position: String, name: String) throws
    -> FunctionValue
  {
    guard let function = try asFunction(value), isBag(function) else {
      throw moduleArgumentError(position, name, "bag", value)
    }
    return function
  }

  private static func writtenPairs(_ function: FunctionValue) throws -> [Pair] {
    try function.normalize()
    return zip(function.domainElements, function.values).map {
      Pair(key: $0.0, value: $0.1)
    }
  }

  private static func findPair(_ pairs: [Pair], _ key: Value) throws -> Pair? {
    for pair in pairs where try key.isEqual(to: pair.key) { return pair }
    return nil
  }

  private static func addToBag(
    _ pairs: inout [Pair], key: Value, count: Value, existingEnd: Int? = nil,
    error: () -> EvaluationError
  ) throws {
    let limit = existingEnd ?? pairs.count
    var found: Int?
    var index = 0
    while index < min(limit, pairs.count) {
      if try key.isEqual(to: pairs[index].key) {
        found = index
        break
      }
      index += 1
    }
    if let found {
      guard case .integer(let left) = pairs[found].value else { throw error() }
      guard case .integer(let right) = count else { throw error() }
      let sum = Int64(left) + Int64(right)
      guard sum >= Int64(Int32.min), sum <= Int64(Int32.max) else {
        throw EvaluationError.module(Code.moduleOverflow, "\(left)+\(right)")
      }
      pairs[found].value = .integer(Int32(sum))
    } else {
      pairs.append(Pair(key: key, value: count))
    }
  }

  private static func functionValue(_ pairs: [Pair]) -> Value {
    .function(
      FunctionValue(
        domain: pairs.map(\.key), values: pairs.map(\.value), isNormalized: false))
  }

  private static func sortedFunction(_ pairs: [Pair]) throws -> Value {
    var order: [Int] = []
    for index in pairs.indices {
      var position = order.count
      while position > 0 {
        let comparison = try pairs[index].key.compare(pairs[order[position - 1]].key)
        if comparison > 0 { break }
        position -= 1
      }
      order.insert(index, at: position)
    }
    return .function(
      FunctionValue(
        domain: order.map { pairs[$0].key }, values: order.map { pairs[$0].value },
        isNormalized: true))
  }

  private static func moduleArgumentError(
    _ position: String, _ name: String, _ expected: String, _ value: Value
  ) -> EvaluationError {
    EvaluationError.module(Code.moduleArgumentError, position, name, expected, value.printed)
  }

  private static func wrongValueError(_ name: String, _ expected: String, _ value: Value)
    -> EvaluationError
  {
    EvaluationError.module(
      Code.moduleApplyingToWrongValue, name, expected, value.printed)
  }

  private static func operatorArgument(_ value: Value, name: String) throws -> OperatorValue {
    guard case .operation(let operation) = value else {
      throw moduleArgumentError("first", name, "operator", value)
    }
    return operation
  }
}
