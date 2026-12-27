import Foundation

/// CommunityModules' Statistics.chiSquare operator.
enum ChiSquare {
  private static let epsilon = 10e-15
  private static let lanczosG = 607.0 / 128.0
  private static let lanczos: [Double] = [
    0.9999999999999971, 57.15623566586292, -59.59796035547549, 14.136097974741746,
    -0.4919138160976202, 3.399464998481189e-5, 4.652362892704858e-5, -9.837447530487956e-5,
    1.580887032249125e-4, -2.1026444172410488e-4, 2.1743961811521265e-4,
    -1.643181065367639e-4, 8.441822398385275e-5, -2.6190838401581408e-5,
    3.6899182659531625e-6,
  ]
  private static let halfLog2Pi = 0.5 * log(2 * .pi)

  private static func getLogGamma(_ halves: Double) -> Double {
    if halves <= 8 {
      var product = halves == Double(Int(halves)) ? 1.0 : sqrt(.pi)
      var factor = halves - 1
      while factor > 0 {
        product *= factor
        factor -= 1
      }
      return log(product)
    }
    var sum = 0.0
    for index in stride(from: lanczos.count - 1, through: 1, by: -1) {
      sum += lanczos[index] / (halves + Double(index))
    }
    let shifted = halves + lanczosG + 0.5
    return (halves + 0.5) * log(shifted) - shifted + halfLog2Pi
      + log((sum + lanczos[0]) / halves)
  }

  private static func getSeries(_ shape: Double, _ value: Double) -> Double {
    var term = 1 / shape
    var sum = term
    var index = 1.0
    while abs(term / sum) > epsilon {
      term *= value / (shape + index)
      sum += term
      index += 1
    }
    return sum
  }

  private static func getContinuedFraction(_ shape: Double, _ value: Double) -> Double {
    var result = 1 - shape + value
    var numerator = result
    var denominator = 0.0
    var index = 1.0
    while true {
      let partialDenominator = 2 * index + 1 - shape + value
      let partialNumerator = index * (shape - index)
      denominator = 1 / (partialDenominator + partialNumerator * denominator)
      numerator = partialDenominator + partialNumerator / numerator
      let change = numerator * denominator
      result *= change
      if !(abs(change - 1) >= epsilon) { return result }
      index += 1
    }
  }

  private static func getRegularizedGammaP(_ shape: Double, _ value: Double) -> Double {
    if value == 0 { return 0 }
    let scale = exp(-value + shape * log(value) - getLogGamma(shape))
    return value >= shape + 1
      ? 1 - scale * (1 / getContinuedFraction(shape, value))
      : scale * getSeries(shape, value)
  }

  private static func getChiSquare(_ expected: [Double], _ observed: [Double]) -> Double {
    let expectedSum = expected.reduce(0, +)
    let observedSum = observed.reduce(0, +)
    let ratio = expectedSum == observedSum ? 1.0 : observedSum / expectedSum
    var sum = 0.0
    for index in expected.indices {
      let deviation = observed[index] - ratio * expected[index]
      sum += deviation * deviation / (ratio * expected[index])
    }
    return sum
  }

  static func isChiSquareRejected(_ expected: [Double], _ observed: [Double], _ alpha: Double)
    throws -> Bool
  {
    if !(alpha > 0 && alpha <= 0.5) {
      throw EvaluationError(
        "out of bounds significance level \(format(alpha)), must be between 0 and 0.5")
    }
    let shape = Double(expected.count - 1) / 2
    if shape <= 0 { throw EvaluationError("shape (\(shape))") }
    if expected.count != observed.count {
      throw EvaluationError("\(format(Double(expected.count))) != \(format(Double(observed.count)))")
    }
    if let invalid = expected.first(where: { $0 <= 0 }) {
      throw EvaluationError(
        "\(format(invalid)) is smaller than, or equal to, the minimum (0)")
    }
    if let invalid = observed.first(where: { $0 < 0 }) {
      throw EvaluationError("\(format(invalid)) is smaller than the minimum (0)")
    }
    return 1 - getRegularizedGammaP(shape, getChiSquare(expected, observed) / 2) < alpha
  }

  private static func format(_ value: Double) -> String {
    let formatter = NumberFormatter()
    formatter.locale = Locale(identifier: "en_US")
    formatter.minimumFractionDigits = 0
    formatter.maximumFractionDigits = 3
    formatter.roundingMode = .halfEven
    return formatter.string(from: NSNumber(value: value)) ?? "\(value)"
  }

  private static func moduleArgumentError(_ position: String, _ expected: String, _ value: Value)
    -> EvaluationError
  {
    EvaluationError(
      "Expected \(expected) in position \(position) of operator ChiSquare, but got \(value.printed)")
  }

  private static func toFunction(_ value: Value, _ position: String) throws -> FunctionValue {
    guard case .function(let function) = value else {
      throw moduleArgumentError(position, "function", value)
    }
    return function
  }

  private static func getCounts(_ function: FunctionValue) throws -> [Double] {
    var counts: [Double] = []
    for count in function.values {
      guard case .integer(let number) = count else {
        throw EvaluationError(
          "class \(count.javaClassName) cannot be cast to class tlc2.value.impl.IntValue (\(count.javaClassName) and tlc2.value.impl.IntValue are in unnamed module of loader 'app')"
        )
      }
      counts.append(Double(number))
    }
    return counts
  }

  static let operators: [String: Builtin] = [
    "ChiSquare": overriding("ChiSquare") { arguments in
      let expected = try toFunction(arguments[0], "first")
      let observed = try toFunction(arguments[1], "second")
      guard case .string(let text) = arguments[2] else {
        throw moduleArgumentError(
          "third", "StringValue representing a double in (0, .5]", arguments[2])
      }
      let expectedCounts = try getCounts(expected)
      let observedCounts = try getCounts(observed)
      guard let alpha = Double(text.text.trimmingCharacters(in: .whitespaces)) else {
        let trimmed = text.text.trimmingCharacters(in: .whitespaces)
        throw EvaluationError(
          trimmed.isEmpty ? "empty String" : "For input string: \"\(text.text)\"")
      }
      return .bool(!(try isChiSquareRejected(expectedCounts, observedCounts, alpha)))
    }
  ]

  private static func overriding(_ name: String, _ run: @escaping Builtin) -> Builtin {
    let signature =
      "public static tlc2.value.impl.Value tlc2.overrides.Statistics.chiSquare(tlc2.value.impl.Value,tlc2.value.impl.Value,tlc2.value.impl.Value)"
    return { arguments in
      do {
        return try run(arguments)
      } catch let error as EvaluationError where !error.isFromModule {
        throw EvaluationError(Code.moduleValueJavaMethodOverride, [signature, error.message])
      }
    }
  }

  static func attach(to module: Module) {
    for symbol in module.definitions {
      guard let definition = symbol.definition, definition.module == module.name,
        let builtin = operators[symbol.name]
      else { continue }
      definition.builtin = builtin
    }
  }
}
