/// tla-ts src/chi-square.ts
import Foundation

private func formatNumber(_ value: Double) -> String {
  let formatter = NumberFormatter()
  formatter.locale = Locale(identifier: "en_US")
  formatter.positiveInfinitySymbol = "∞"
  formatter.numberStyle = .decimal
  formatter.maximumFractionDigits = 3
  formatter.roundingMode = .halfEven
  return formatter.string(from: NSNumber(value: value)) ?? ""
}

private let epsilon = 10e-15

private let lanczosG = 607.0 / 128

private let lanczos = [
  0.9999999999999971, 57.15623566586292, -59.59796035547549, 14.136097974741746,
  -0.4919138160976202, 3.399464998481189e-5, 4.652362892704858e-5, -9.837447530487956e-5,
  1.580887032249125e-4, -2.1026444172410488e-4, 2.1743961811521265e-4, -1.643181065367639e-4,
  8.441822398385275e-5, -2.6190838401581408e-5, 3.6899182659531625e-6,
]

private let halfLog2Pi = 0.5 * log(2 * Double.pi)

private func getLogGamma(_ halves: Double) -> Double {
  if halves <= 8 {
    var product = halves == halves.rounded() ? 1 : sqrt(Double.pi)
    var factor = halves - 1
    while factor > 0 {
      product *= factor
      factor -= 1
    }
    return log(product)
  }
  var sum = 0.0
  var index = lanczos.count - 1
  while index > 0 {
    sum += lanczos[index] / (halves + Double(index))
    index -= 1
  }
  let shifted = halves + lanczosG + 0.5
  return
    (halves + 0.5) * log(shifted) - shifted + halfLog2Pi
    + log((sum + lanczos[0]) / halves)
}

private func getSeries(_ shape: Double, _ value: Double) -> Double {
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

private func getContinuedFraction(_ shape: Double, _ value: Double) -> Double {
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

private func getRegularizedGammaP(_ shape: Double, _ value: Double) -> Double {
  if value == 0 { return 0 }
  let scale = exp(-value + shape * log(value) - getLogGamma(shape))
  return value >= shape + 1
    ? 1 - scale * (1 / getContinuedFraction(shape, value))
    : scale * getSeries(shape, value)
}

private func getChiSquare(_ expected: [Double], _ observed: [Double]) -> Double {
  let expectedSum = expected.reduce(0) { $0 + $1 }
  let observedSum = observed.reduce(0) { $0 + $1 }
  let ratio = expectedSum == observedSum ? 1 : observedSum / expectedSum
  return expected.enumerated().reduce(0) { sum, entry in
    let deviation = observed[entry.offset] - ratio * entry.element
    return sum + (deviation * deviation) / (ratio * entry.element)
  }
}

func isChiSquareRejected(_ expected: [Double], _ observed: [Double], _ alpha: Double) throws -> Bool
{
  // Deviation from TLC: Commons Math accepts the significance level NaN, which passes every distribution.
  if !(alpha > 0 && alpha <= 0.5) {
    throw TlaEvaluationError(
      "out of bounds significance level \(formatNumber(alpha)), must be between 0 and 0.5")
  }
  let shape = Double(expected.count - 1) / 2
  if shape <= 0 {
    throw TlaEvaluationError(
      "shape (\(shape == shape.rounded() ? String(Int(shape)) : String(shape)))")
  }
  if expected.count != observed.count {
    throw TlaEvaluationError(
      "\(formatNumber(Double(expected.count))) != \(formatNumber(Double(observed.count)))")
  }
  if let invalidExpected = expected.first(where: { $0 <= 0 }) {
    throw TlaEvaluationError(
      "\(formatNumber(invalidExpected)) is smaller than, or equal to, the minimum (0)")
  }
  if let invalidObserved = observed.first(where: { $0 < 0 }) {
    throw TlaEvaluationError(
      "\(formatNumber(invalidObserved)) is smaller than the minimum (0)")
  }
  return 1 - getRegularizedGammaP(shape, getChiSquare(expected, observed) / 2) < alpha
}
