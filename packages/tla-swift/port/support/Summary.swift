/// tla-ts src/tlc/summary.ts, lines 1-129
import Foundation

let outDegreeBuckets = 32

func getOptimisticProbability(_ distinctStates: Int, _ generatedStates: Int) -> Double {
  Double(distinctStates) * ((Double(generatedStates) - Double(distinctStates)) / 0x1p64)
}

private let actualProbabilityThreshold = 1e-10

func isActualProbabilityShown(_ distinctStates: Int, _ generatedStates: Int) -> Bool {
  getOptimisticProbability(distinctStates, generatedStates) >= actualProbabilityThreshold
}

private func withDecimalPoint(_ text: String) -> String {
  text.contains(".") ? text : "\(text).0"
}

func toJavaString(_ value: Double) throws -> String {
  let magnitude = abs(value)
  if magnitude >= 1e-3 && magnitude < 1e7 { return withDecimalPoint(getNumberText(value)) }
  let text = getNumberText(value)
  let exponential = text.split(separator: "e")
  let mantissa: String
  let exponent: String
  if exponential.count == 2 {
    (mantissa, exponent) = (String(exponential[0]), String(exponential[1]))
  } else if value == 0 {
    (mantissa, exponent) = ("0", "0")
  } else if value.isFinite {
    let decimal = text.dropFirst(value < 0 ? 1 : 0).split(separator: ".")
    let digits = decimal.joined()
    let significant = digits.drop(while: { $0 == "0" })
    let trimmed = significant.reversed().drop(while: { $0 == "0" }).reversed()
    let point = decimal[0].utf16.count - (digits.utf16.count - significant.utf16.count)
    let fraction = String(trimmed.dropFirst())
    mantissa =
      (value < 0 ? "-" : "") + String(trimmed.prefix(1))
      + (fraction.isEmpty ? "" : ".\(fraction)")
    exponent = String(point - 1)
  } else {
    throw SummaryError.missingExponent
  }
  return "\(withDecimalPoint(mantissa))E\(exponent.replacingOccurrences(of: "+", with: ""))"
}

private func summaryIsDigit(_ character: String?) -> Bool {
  character.map { $0 >= "0" && $0 <= "9" } ?? false
}

func formatProbability(_ value: Double) throws -> String {
  if value == 0 { return "0.0" }
  let text = try toJavaString(value)
  let characters = text.map(String.init)
  var next = 0
  var digits = 0
  var result = ""
  while getItem(characters, next) == "0" { next += 1 }
  while summaryIsDigit(getItem(characters, next)) {
    result += characters[next]
    next += 1
    digits += 1
  }
  if next == text.utf16.count { return result }
  if getItem(characters, next) != "." { return text }
  next += 1
  if digits >= 2 {
    while summaryIsDigit(getItem(characters, next)) { next += 1 }
  } else {
    result += "."
    if digits == 0 {
      while getItem(characters, next) == "0" {
        result += characters[next]
        next += 1
      }
    }
    while summaryIsDigit(getItem(characters, next)) && digits < 2 {
      result += characters[next]
      next += 1
      digits += 1
    }
    if summaryIsDigit(getItem(characters, next)) && (Double(characters[next]) ?? .nan) >= 5 {
      result = roundUp(result)
    }
    while summaryIsDigit(getItem(characters, next)) { next += 1 }
  }
  if next >= text.utf16.count { return result }
  if getItem(characters, next) == "E" { return "\(result)\(text.dropFirst(next))" }
  return text
}

private func roundUp(_ digits: String) -> String {
  let position = digits.utf16.count - 1
  if position < 0 { return "1" }
  let last = String(Array(digits)[position])
  let front = String(digits.prefix(position))
  if last == "." { return "\(roundUp(front))." }
  if last == "9" { return "\(roundUp(front))0" }
  return "\(front)\(getNumberText((Double(last) ?? .nan) + 1))"
}

func getActualProbability(_ distance: Int64) throws -> Double {
  var exponent = 0
  while pow(Decimal(10), exponent + 1) < Decimal(distance) * 10 { exponent += 1 }
  let scale = pow(Decimal(10), exponent + 1)
  guard distance != 0 else { throw SummaryError.divisionByZero }
  var ratio = scale / Decimal(distance)
  var quotient = Decimal()
  NSDecimalRound(&quotient, &ratio, 0, distance < 0 ? .up : .down)
  let isRoundedUp = (scale - quotient * Decimal(distance)) * 2 >= Decimal(distance)
  return Double("\(quotient + (isRoundedUp ? 1 : 0))e-\(exponent + 1)") ?? .nan
}

func getFingerprintDistance(
  _ distinctStates: Int, _ generatedStates: Int,
  _ forEachRun: (@escaping (inout [Int64]) throws -> Void) throws -> Void
) throws -> Int64? {
  if !isActualProbabilityShown(distinctStates, generatedStates) { return nil }
  var narrowest = Double.infinity
  var widest: Int64 = 0x7fff_ffff_ffff_ffff
  var previous: Int64?
  try forEachRun { run in
    if run.isEmpty { return }
    run = try ArraySort.sort(run) { left, right in
      left < right ? -1 : (left > right ? 1 : 0)
    }
    let fingerprints = run
    if let previous, (previous < 0) == (fingerprints[0] < 0) {
      let gap = fingerprints[0] - previous
      if gap < widest { widest = gap }
    }
    previous = fingerprints.last
    let words = fingerprints.flatMap {
      [Int32(truncatingIfNeeded: $0), Int32(truncatingIfNeeded: $0 >> 32)]
    }
    for index in 1..<fingerprints.count {
      let high = words[2 * index + 1]
      let previousHigh = words[2 * index - 1]
      if (high < 0) != (previousHigh < 0) { continue }
      let highGap = Int(high) - Int(previousHigh)
      if highGap <= 0x10_0000 {
        let gap =
          highGap * 0x1_0000_0000 + Int(UInt32(bitPattern: words[2 * index]))
          - Int(UInt32(bitPattern: words[2 * index - 2]))
        narrowest = min(narrowest, Double(gap))
      } else {
        let gap = fingerprints[index] - fingerprints[index - 1]
        if gap < widest { widest = gap }
      }
    }
  }
  if narrowest == Double.infinity { return widest }
  let narrow = Int64(narrowest)
  return narrow < widest ? narrow : widest
}

func getOutDegreeSummary(_ buckets: [Int]) -> String? {
  var observations = 0.0
  for count in buckets { observations += Double(count) }
  if observations == 0 { return nil }
  let degrees = buckets.enumerated().flatMap { degree, count in count > 0 ? [degree] : [] }
  var total = 0.0
  for (degree, count) in buckets.enumerated() { total += Double(count) * Double(degree) }
  let position = (observations * 0.95).rounded(.down)
  var cumulativeCount = 0.0
  let percentile = degrees.first { degree in
    cumulativeCount += Double(buckets[degree])
    return cumulativeCount > position
  }
  let average = total / observations
  let lower = average.rounded(.down)
  let rounded = average - lower < 0.5 ? lower : lower + 1
  return
    "The average outdegree of the complete state graph is \(getNumberText(rounded)) (minimum is \(degrees.first.map(String.init) ?? "undefined"), the maximum \(degrees.last.map(String.init) ?? "undefined") and the 95th percentile is \(percentile.map(String.init) ?? "undefined"))."
}

private enum SummaryError: String, Error, CustomStringConvertible {
  case missingExponent = "Cannot read properties of undefined (reading 'replace')"
  case divisionByZero = "Division by zero"

  var description: String { rawValue }
}
