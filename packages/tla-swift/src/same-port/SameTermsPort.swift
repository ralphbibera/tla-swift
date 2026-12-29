/// tla-ts src/typescript/same/terms.ts
import Foundation

enum SamePortSort: String, Hashable, CaseIterable {
  case bool = "Bool"
  case int = "Int"
  case num = "Num"
  case string = "String"
}

enum SamePortConstant: Hashable {
  case bool(Bool)
  case number(Double)
  case string([UInt16])

  var isTrue: Bool {
    if case .bool(let value) = self { return value }
    return false
  }

  static func == (left: SamePortConstant, right: SamePortConstant) -> Bool {
    switch (left, right) {
    case (.bool(let a), .bool(let b)):
      return a == b
    case (.number(let a), .number(let b)):
      return a.bitPattern == b.bitPattern || (a.isNaN && b.isNaN)
    case (.string(let a), .string(let b)):
      return a == b
    default:
      return false
    }
  }

  func hash(into hasher: inout Hasher) {
    switch self {
    case .bool(let value):
      hasher.combine(UInt8(0))
      hasher.combine(value)
    case .number(let value):
      hasher.combine(UInt8(1))
      hasher.combine(value.isNaN ? Double.nan.bitPattern : value.bitPattern)
    case .string(let units):
      hasher.combine(UInt8(2))
      hasher.combine(units)
    }
  }
}

enum SamePortOperator: String, Hashable {
  case and
  case not
  case choose
  case equal
  case add
  case subtract
  case multiply
  case divide
  case negate
  case absolute
  case root
  case floor
  case ceiling
  case truncate
  case larger
  case smaller
  case isNaN
  case isLess
  case isAtMost
  case isSameNumber
  case isLessCount
  case getLength
  case toFloat
  case concatenate
  case startsWith
  case endsWith
  case includes
  case isTextLess
  case remainder
  case power
  case round
  case bitAnd
  case bitOr
  case bitXor
  case shiftLeft
  case shiftRight
  case shiftRightUnsigned
  case formatNumber
  case parseNumber
  case lowerCase
  case upperCase
  case trim
}

private struct SamePortOperation: Sendable {
  let sort: SamePortSort
  let smt: String?
  let isCommutative: Bool
  let compute: @Sendable ([SamePortConstant]) throws -> SamePortConstant
}

enum SamePortTermKind {
  case literal(SamePortConstant)
  case symbol
  case application(SamePortOperator, [SamePortTerm])
}

final class SamePortTerm: Hashable {
  let id: Int
  let sort: SamePortSort
  let kind: SamePortTermKind

  init(id: Int, sort: SamePortSort, kind: SamePortTermKind) {
    self.id = id
    self.sort = sort
    self.kind = kind
  }

  static func == (left: SamePortTerm, right: SamePortTerm) -> Bool {
    left === right
  }

  func hash(into hasher: inout Hasher) {
    hasher.combine(id)
  }
}

typealias SamePortAssignment = OrderedMap<SamePortTerm, SamePortConstant>

let samePortEmptyConstants: [SamePortSort: SamePortConstant] = [
  .bool: .bool(false),
  .int: .number(0),
  .num: .number(0),
  .string: .string([]),
]

func samePortIsObjectSame(_ left: SamePortConstant, _ right: SamePortConstant) -> Bool {
  left == right
}

func samePortIsNegativeZero(_ value: Double) -> Bool {
  value == 0 && value.sign == .minus
}

private func toNumber(_ constant: SamePortConstant) throws -> Double {
  guard case .number(let value) = constant else {
    throw TlaInvariantError("A number term isn't a number")
  }
  return value
}

private func toText(_ constant: SamePortConstant) throws -> [UInt16] {
  guard case .string(let value) = constant else {
    throw TlaInvariantError("A string term isn't a string")
  }
  return value
}

private func toInt32(_ value: Double) -> Int32 {
  if value.isNaN || value.isInfinite || value == 0 { return 0 }
  let truncated = value.rounded(.towardZero)
  let two32 = 4_294_967_296.0
  var mod = truncated.truncatingRemainder(dividingBy: two32)
  if mod < 0 { mod += two32 }
  let uint32 = UInt32(mod)
  return Int32(bitPattern: uint32)
}

private func toUInt32(_ value: Double) -> UInt32 {
  UInt32(bitPattern: toInt32(value))
}

private func jsRound(_ value: Double) -> Double {
  if value.isNaN || value.isInfinite || value == 0 { return value }
  if value >= -0.5 && value < 0 { return -0.0 }
  let floored = value.rounded(.down)
  if floored == value { return value }
  return (value - floored) >= 0.5 ? floored + 1 : floored
}

private func jsLarger(_ left: Double, _ right: Double) -> Double {
  if left.isNaN || right.isNaN { return .nan }
  if left < right { return right }
  if right < left { return left }
  return left.sign == .minus ? right : left
}

private func jsSmaller(_ left: Double, _ right: Double) -> Double {
  if left.isNaN || right.isNaN { return .nan }
  if left < right { return left }
  if right < left { return right }
  return left.sign == .minus ? left : right
}

private func jsTextStartsWith(_ text: [UInt16], _ part: [UInt16]) -> Bool {
  text.count >= part.count && text.prefix(part.count).elementsEqual(part)
}

private func jsTextEndsWith(_ text: [UInt16], _ part: [UInt16]) -> Bool {
  text.count >= part.count && text.suffix(part.count).elementsEqual(part)
}

private func jsTextIncludes(_ text: [UInt16], _ part: [UInt16]) -> Bool {
  if part.isEmpty { return true }
  if part.count > text.count { return false }
  let limit = text.count - part.count
  for start in 0...limit {
    if text[start..<(start + part.count)].elementsEqual(part) { return true }
  }
  return false
}

private func jsTextLess(_ left: [UInt16], _ right: [UInt16]) -> Bool {
  let limit = min(left.count, right.count)
  for index in 0..<limit {
    if left[index] != right[index] { return left[index] < right[index] }
  }
  return left.count < right.count
}

private func jsFormatNumber(_ value: Double) -> [UInt16] {
  if value.isNaN { return Array("NaN".utf16) }
  if value == 0 { return Array("0".utf16) }
  if value.isInfinite { return Array((value < 0 ? "-Infinity" : "Infinity").utf16) }
  let isNegative = value < 0
  let shortest = String(abs(value))
  var significand = ""
  var exponent = 0
  if let eIndex = shortest.firstIndex(where: { $0 == "e" || $0 == "E" }) {
    significand = String(shortest[..<eIndex])
    exponent = Int(shortest[shortest.index(after: eIndex)...]) ?? 0
  } else {
    significand = shortest
  }
  var digits = ""
  var fractional = 0
  var seenDot = false
  for ch in significand {
    if ch == "." {
      seenDot = true
    } else {
      digits.append(ch)
      if seenDot { fractional += 1 }
    }
  }
  var n = digits.count - fractional + exponent
  while let first = digits.first, first == "0" {
    digits.removeFirst()
    n -= 1
  }
  while let last = digits.last, last == "0" {
    digits.removeLast()
  }
  let k = digits.count
  let raw: String
  if k <= n && n <= 21 {
    raw = digits + String(repeating: "0", count: n - k)
  } else if 0 < n && n <= 21 {
    let split = digits.index(digits.startIndex, offsetBy: n)
    raw = "\(digits[..<split]).\(digits[split...])"
  } else if -6 < n && n <= 0 {
    raw = "0.\(String(repeating: "0", count: -n))\(digits)"
  } else if k == 1 {
    let exp = n - 1
    raw = "\(digits)e\(exp >= 0 ? "+" : "")\(exp)"
  } else {
    let exp = n - 1
    let rest = digits[digits.index(after: digits.startIndex)...]
    raw = "\(digits[digits.startIndex]).\(rest)e\(exp >= 0 ? "+" : "")\(exp)"
  }
  return Array((isNegative ? "-" + raw : raw).utf16)
}

private func isJsTrimUnit(_ unit: UInt16) -> Bool {
  (0x09...0x0d).contains(unit) || unit == 0x20 || unit == 0xa0 || unit == 0x1680
    || (0x2000...0x200a).contains(unit) || unit == 0x2028 || unit == 0x2029
    || unit == 0x202f || unit == 0x205f || unit == 0x3000 || unit == 0xfeff
}

private func parseRadixDouble(
  _ digits: Substring, bitsPerDigit: Int, digitValue: (UInt8) -> Int?
) -> Double {
  if digits.isEmpty { return .nan }
  var bits: [UInt8] = []
  bits.reserveCapacity(digits.count * bitsPerDigit)
  for byte in digits.utf8 {
    guard let value = digitValue(byte) else { return .nan }
    for shift in stride(from: bitsPerDigit - 1, through: 0, by: -1) {
      let bit = UInt8((value >> shift) & 1)
      if !bits.isEmpty || bit == 1 { bits.append(bit) }
    }
  }
  if bits.isEmpty { return 0 }
  if bits.count > 1024 { return .infinity }
  var mantissa: UInt64 = 0
  for index in 0..<min(53, bits.count) {
    mantissa = (mantissa << 1) | UInt64(bits[index])
  }
  if bits.count <= 53 { return Double(mantissa) }
  let round = bits[53] == 1
  var hasSticky = false
  if bits.count > 54 {
    for index in 54..<bits.count where bits[index] == 1 {
      hasSticky = true
      break
    }
  }
  if round && (hasSticky || (mantissa & 1) == 1) {
    mantissa += 1
  }
  return scalbn(Double(mantissa), bits.count - 53)
}

private func isJsDecimalLiteral(_ trimmed: String) -> Bool {
  let bytes = Array(trimmed.utf8)
  var index = 0
  if index < bytes.count && (bytes[index] == 43 || bytes[index] == 45) { index += 1 }
  var hasDigits = false
  while index < bytes.count && bytes[index] >= 48 && bytes[index] <= 57 {
    hasDigits = true
    index += 1
  }
  if index < bytes.count && bytes[index] == 46 {
    index += 1
    while index < bytes.count && bytes[index] >= 48 && bytes[index] <= 57 {
      hasDigits = true
      index += 1
    }
  }
  if !hasDigits { return false }
  if index < bytes.count && (bytes[index] == 101 || bytes[index] == 69) {
    index += 1
    if index < bytes.count && (bytes[index] == 43 || bytes[index] == 45) { index += 1 }
    var hasExpDigits = false
    while index < bytes.count && bytes[index] >= 48 && bytes[index] <= 57 {
      hasExpDigits = true
      index += 1
    }
    if !hasExpDigits { return false }
  }
  return index == bytes.count
}

private func jsParseNumber(_ units: [UInt16]) -> Double {
  var start = 0
  while start < units.count && isJsTrimUnit(units[start]) { start += 1 }
  var end = units.count
  while end > start && isJsTrimUnit(units[end - 1]) { end -= 1 }
  if start == end { return 0 }
  let trimmed = String(decoding: units[start..<end], as: UTF16.self)
  if trimmed == "Infinity" || trimmed == "+Infinity" { return .infinity }
  if trimmed == "-Infinity" { return -.infinity }
  if trimmed.hasPrefix("0x") || trimmed.hasPrefix("0X") {
    return parseRadixDouble(trimmed.dropFirst(2), bitsPerDigit: 4) { byte in
      if byte >= 48 && byte <= 57 { return Int(byte - 48) }
      if byte >= 65 && byte <= 70 { return Int(byte - 55) }
      if byte >= 97 && byte <= 102 { return Int(byte - 87) }
      return nil
    }
  }
  if trimmed.hasPrefix("0b") || trimmed.hasPrefix("0B") {
    return parseRadixDouble(trimmed.dropFirst(2), bitsPerDigit: 1) { byte in
      byte == 48 || byte == 49 ? Int(byte - 48) : nil
    }
  }
  if trimmed.hasPrefix("0o") || trimmed.hasPrefix("0O") {
    return parseRadixDouble(trimmed.dropFirst(2), bitsPerDigit: 3) { byte in
      byte >= 48 && byte <= 55 ? Int(byte - 48) : nil
    }
  }
  guard isJsDecimalLiteral(trimmed) else { return .nan }
  return Double(trimmed) ?? .nan
}

private func jsTrim(_ units: [UInt16]) -> [UInt16] {
  var start = 0
  while start < units.count && isJsTrimUnit(units[start]) { start += 1 }
  var end = units.count
  while end > start && isJsTrimUnit(units[end - 1]) { end -= 1 }
  return Array(units[start..<end])
}

private func mapJsCase(_ units: [UInt16], _ transform: (String) -> String) -> [UInt16] {
  var out: [UInt16] = []
  out.reserveCapacity(units.count)
  var index = 0
  while index < units.count {
    let unit = units[index]
    if (0xD800...0xDBFF).contains(unit) && index + 1 < units.count
      && (0xDC00...0xDFFF).contains(units[index + 1])
    {
      let scalar = String(decoding: units[index...(index + 1)], as: UTF16.self)
      out.append(contentsOf: transform(scalar).utf16)
      index += 2
    } else if (0xD800...0xDFFF).contains(unit) {
      out.append(unit)
      index += 1
    } else if let scalar = Unicode.Scalar(unit) {
      out.append(contentsOf: transform(String(scalar)).utf16)
      index += 1
    } else {
      out.append(unit)
      index += 1
    }
  }
  return out
}

func samePortUpperCase(_ units: [UInt16]) -> [UInt16] {
  mapJsCase(units) { $0.uppercased() }
}

private func jsLowerCase(_ units: [UInt16]) -> [UInt16] {
  mapJsCase(units) { $0.lowercased() }
}

private func jsUpperCase(_ units: [UInt16]) -> [UInt16] {
  samePortUpperCase(units)
}

private func isJsInteger(_ value: Double) -> Bool {
  value.isFinite && value == value.rounded(.towardZero)
}

private func define(
  _ sort: SamePortSort,
  _ smt: String?,
  _ compute: @escaping @Sendable ([SamePortConstant]) throws -> SamePortConstant,
  isCommutative: Bool = false
) -> SamePortOperation {
  SamePortOperation(sort: sort, smt: smt, isCommutative: isCommutative, compute: compute)
}

private func defineUnary(
  _ sort: SamePortSort,
  _ smt: String?,
  _ compute: @escaping @Sendable (Double) -> SamePortConstant
) -> SamePortOperation {
  define(sort, smt, { constants in compute(try toNumber(constants[0])) })
}

private func defineBinary(
  _ sort: SamePortSort,
  _ smt: String?,
  _ compute: @escaping @Sendable (Double, Double) -> SamePortConstant,
  isCommutative: Bool = false
) -> SamePortOperation {
  define(
    sort, smt,
    { constants in compute(try toNumber(constants[0]), try toNumber(constants[1])) },
    isCommutative: isCommutative)
}

private func defineText(
  _ sort: SamePortSort,
  _ smt: String,
  _ compute: @escaping @Sendable ([UInt16], [UInt16]) -> SamePortConstant
) -> SamePortOperation {
  define(sort, smt, { constants in compute(try toText(constants[0]), try toText(constants[1])) })
}

private let operations: [SamePortOperator: SamePortOperation] = [
  .and: define(.bool, "and", { .bool($0.allSatisfy(\.isTrue)) }),
  .not: define(.bool, "not", { .bool(!$0[0].isTrue) }),
  .choose: define(.bool, "ite", { $0[0].isTrue ? $0[1] : $0[2] }),
  .equal: define(.bool, "=", { .bool(samePortIsObjectSame($0[0], $0[1])) }, isCommutative: true),
  .add: defineBinary(.num, "fp.add RNE", { .number($0 + $1) }, isCommutative: true),
  .subtract: defineBinary(.num, "fp.sub RNE", { .number($0 - $1) }),
  .multiply: defineBinary(.num, "fp.mul RNE", { .number($0 * $1) }, isCommutative: true),
  .divide: defineBinary(.num, "fp.div RNE", { .number($0 / $1) }),
  .negate: defineUnary(.num, "fp.neg", { .number(-$0) }),
  .absolute: defineUnary(.num, "fp.abs", { .number(abs($0)) }),
  .root: defineUnary(.num, "fp.sqrt RNE", { .number($0.squareRoot()) }),
  .floor: defineUnary(.num, "fp.roundToIntegral RTN", { .number($0.rounded(.down)) }),
  .ceiling: defineUnary(.num, "fp.roundToIntegral RTP", { .number($0.rounded(.up)) }),
  .truncate: defineUnary(.num, "fp.roundToIntegral RTZ", { .number($0.rounded(.towardZero)) }),
  .larger: defineBinary(.num, "larger", { .number(jsLarger($0, $1)) }, isCommutative: true),
  .smaller: defineBinary(.num, "smaller", { .number(jsSmaller($0, $1)) }, isCommutative: true),
  .isNaN: defineUnary(.bool, "fp.isNaN", { .bool($0.isNaN) }),
  .isLess: defineBinary(.bool, "fp.lt", { .bool($0 < $1) }),
  .isAtMost: defineBinary(.bool, "fp.leq", { .bool($0 <= $1) }),
  .isSameNumber: defineBinary(.bool, "fp.eq", { .bool($0 == $1) }, isCommutative: true),
  .isLessCount: defineBinary(.bool, "<", { .bool($0 < $1) }),
  .getLength: define(.int, "str.len", { .number(Double(try toText($0[0]).count)) }),
  .toFloat: defineUnary(.num, "toFloat", { .number($0) }),
  .concatenate: defineText(.string, "str.++", { .string($0 + $1) }),
  .startsWith: defineText(.bool, "startsWith", { .bool(jsTextStartsWith($0, $1)) }),
  .endsWith: defineText(.bool, "endsWith", { .bool(jsTextEndsWith($0, $1)) }),
  .includes: defineText(.bool, "str.contains", { .bool(jsTextIncludes($0, $1)) }),
  .isTextLess: defineText(.bool, "str.<", { .bool(jsTextLess($0, $1)) }),
  .remainder: defineBinary(.num, nil, { .number($0.truncatingRemainder(dividingBy: $1)) }),
  .power: defineBinary(.num, nil, { .number(pow($0, $1)) }),
  .round: defineUnary(.num, nil, { .number(jsRound($0)) }),
  .bitAnd: defineBinary(
    .num, nil, { .number(Double(toInt32($0) & toInt32($1))) }, isCommutative: true),
  .bitOr: defineBinary(
    .num, nil, { .number(Double(toInt32($0) | toInt32($1))) }, isCommutative: true),
  .bitXor: defineBinary(
    .num, nil, { .number(Double(toInt32($0) ^ toInt32($1))) }, isCommutative: true),
  .shiftLeft: defineBinary(
    .num, nil, { .number(Double(toInt32($0) &<< Int32(toUInt32($1) & 0x1f))) }),
  .shiftRight: defineBinary(
    .num, nil, { .number(Double(toInt32($0) &>> Int32(toUInt32($1) & 0x1f))) }),
  .shiftRightUnsigned: defineBinary(
    .num, nil, { .number(Double(toUInt32($0) &>> (toUInt32($1) & 0x1f))) }),
  .formatNumber: defineUnary(.string, nil, { .string(jsFormatNumber($0)) }),
  .parseNumber: define(.num, nil, { .number(jsParseNumber(try toText($0[0]))) }),
  .lowerCase: define(.string, nil, { .string(jsLowerCase(try toText($0[0]))) }),
  .upperCase: define(.string, nil, { .string(jsUpperCase(try toText($0[0]))) }),
  .trim: define(.string, nil, { .string(jsTrim(try toText($0[0]))) }),
]

private let smtHeader = """
  (define-sort Num () Float64)
  (define-fun larger ((left Num) (right Num)) Num (ite (or (fp.isNaN left) (fp.isNaN right)) (_ NaN 11 53) (ite (fp.lt left right) right (ite (fp.lt right left) left (ite (fp.isNegative left) right left)))))
  (define-fun smaller ((left Num) (right Num)) Num (ite (or (fp.isNaN left) (fp.isNaN right)) (_ NaN 11 53) (ite (fp.lt left right) left (ite (fp.lt right left) right (ite (fp.isNegative left) left right)))))
  (define-fun toFloat ((count Int)) Num ((_ to_fp 11 53) RNE (to_real count)))
  (define-fun startsWith ((text String) (part String)) Bool (str.prefixof part text))
  (define-fun endsWith ((text String) (part String)) Bool (str.suffixof part text))
  """

private let literalLeavesLimit = 16

private func escapeText(_ units: [UInt16]) -> String {
  var result = ""
  result.reserveCapacity(units.count)
  for unit in units {
    if unit >= 32 && unit < 127 && unit != 34 && unit != 92, let scalar = Unicode.Scalar(unit) {
      result.unicodeScalars.append(scalar)
    } else {
      result += "\\u{\(String(unit, radix: 16))}"
    }
  }
  return result
}

private func formatFloat(_ value: Double) -> String {
  if value.isNaN { return "(_ NaN 11 53)" }
  let hex = String(value.bitPattern, radix: 16)
  let padded = String(repeating: "0", count: max(0, 16 - hex.count)) + hex
  return "((_ to_fp 11 53) #x\(padded))"
}

private func formatInteger(_ value: Double) -> String {
  let magnitude = abs(value)
  let formatted = formatBigInteger(magnitude)
  return value < 0 ? "(- \(formatted))" : formatted
}

private func formatBigInteger(_ value: Double) -> String {
  if value <= Double(UInt64.max) && value == value.rounded(.towardZero) {
    return String(UInt64(value))
  }
  return String(format: "%.0f", value)
}

private func formatConstant(_ sort: SamePortSort, _ value: SamePortConstant) -> String {
  switch value {
  case .number(let number):
    return sort == .num ? formatFloat(number) : formatInteger(number)
  case .string(let units):
    return "\"\(escapeText(units))\""
  case .bool(let flag):
    return flag ? "true" : "false"
  }
}

func samePortGetName(_ term: SamePortTerm) -> String {
  "t\(term.id)"
}

private let costlyOperators: Set<SamePortOperator> = [.multiply, .divide, .root]

private func isCostly(_ term: SamePortTerm) -> Bool {
  guard case .application(let op, let operands) = term.kind else { return false }
  if costlyOperators.contains(op) { return true }
  if op == .add || op == .subtract {
    return operands.allSatisfy {
      if case .literal = $0.kind { return false }
      return true
    }
  }
  return false
}

func samePortHasCostlyTerms(_ terms: [SamePortTerm]) -> Bool {
  terms.contains { isCostly($0) }
}

func samePortGetSubterms(_ roots: [SamePortTerm]) -> [SamePortTerm] {
  var found: Set<SamePortTerm> = []
  var pending = roots
  while let term = pending.popLast() {
    if found.contains(term) { continue }
    found.insert(term)
    if case .application(_, let operands) = term.kind {
      pending.append(contentsOf: operands)
    }
  }
  return found.sorted { $0.id < $1.id }
}

func samePortFormatScript(_ terms: [SamePortTerm], _ isExact: Bool) -> String {
  let opaque = OrderedSet<String>()
  var lines: [String] = []
  lines.reserveCapacity(terms.count)
  for term in terms {
    switch term.kind {
    case .symbol:
      lines.append("(declare-const \(samePortGetName(term)) \(term.sort.rawValue))")
    case .literal(let value):
      lines.append(
        "(define-fun \(samePortGetName(term)) () \(term.sort.rawValue) \(formatConstant(term.sort, value)))"
      )
    case .application(let op, let operands):
      let smt = (isExact || !isCostly(term)) ? operations[op]?.smt : nil
      if smt == nil {
        let sorts = operands.map(\.sort.rawValue).joined(separator: " ")
        opaque.add("(declare-fun \(op.rawValue) (\(sorts)) \(term.sort.rawValue))")
      }
      let callee = smt ?? op.rawValue
      let args = operands.map(samePortGetName).joined(separator: " ")
      lines.append(
        "(define-fun \(samePortGetName(term)) () \(term.sort.rawValue) (\(callee) \(args)))")
    }
  }
  var allLines = [smtHeader]
  allLines.append(contentsOf: opaque.items)
  allLines.append(contentsOf: lines)
  return allLines.joined(separator: "\n")
}

func samePortEvaluateTerms(
  _ terms: [SamePortTerm],
  _ assignment: SamePortAssignment
) throws -> OrderedMap<SamePortTerm, SamePortConstant> {
  let values = OrderedMap<SamePortTerm, SamePortConstant>()
  for term in terms {
    let constant: SamePortConstant
    switch term.kind {
    case .literal(let value):
      constant = value
    case .symbol:
      constant = assignment.get(term) ?? samePortEmptyConstants[term.sort] ?? .bool(false)
    case .application(let op, let operands):
      guard let operation = operations[op] else {
        throw TlaInvariantError("Unknown operator \(op.rawValue)")
      }
      var args: [SamePortConstant] = []
      args.reserveCapacity(operands.count)
      for operand in operands {
        guard let value = values.get(operand) else {
          throw TlaInvariantError("Missing evaluated operand \(samePortGetName(operand))")
        }
        args.append(value)
      }
      constant = try operation.compute(args)
    }
    values.set(term, constant)
  }
  return values
}

private func getLiteralLeaves(_ term: SamePortTerm) -> Double {
  switch term.kind {
  case .literal:
    return 1
  case .application(.choose, let operands):
    return getLiteralLeaves(operands[1]) + getLiteralLeaves(operands[2])
  default:
    return .infinity
  }
}

final class SamePortTerms {
  private var table: [String: SamePortTerm] = [:]
  private var nextId = 0
  let trueTerm: SamePortTerm
  let falseTerm: SamePortTerm

  init() {
    let initialTrue = SamePortTerm(id: 0, sort: .bool, kind: .literal(.bool(true)))
    let initialFalse = SamePortTerm(id: 1, sort: .bool, kind: .literal(.bool(false)))
    trueTerm = initialTrue
    falseTerm = initialFalse
    nextId = 2
    table["Bool true"] = initialTrue
    table["Bool false"] = initialFalse
  }

  private func intern(_ key: String, _ create: (Int) -> SamePortTerm) -> SamePortTerm {
    if let known = table[key] { return known }
    let created = create(nextId)
    nextId += 1
    table[key] = created
    return created
  }

  private func constantKey(_ sort: SamePortSort, _ value: SamePortConstant) -> String {
    switch value {
    case .bool(let flag):
      return "\(sort.rawValue) \(flag ? "true" : "false")"
    case .number(let number):
      if samePortIsNegativeZero(number) { return "\(sort.rawValue) -0" }
      if number.isNaN { return "\(sort.rawValue) NaN" }
      return "\(sort.rawValue) \(String(number.bitPattern, radix: 16))"
    case .string(let units):
      let encoded = units.map { String($0, radix: 16) }.joined(separator: ",")
      return "\(sort.rawValue) \"\(encoded)\""
    }
  }

  func literal(_ sort: SamePortSort, _ value: SamePortConstant) -> SamePortTerm {
    intern(constantKey(sort, value)) { id in
      SamePortTerm(id: id, sort: sort, kind: .literal(value))
    }
  }

  func createSymbol(_ sort: SamePortSort) -> SamePortTerm {
    let created = SamePortTerm(id: nextId, sort: sort, kind: .symbol)
    nextId += 1
    return created
  }

  private func applyRaw(
    _ op: SamePortOperator, _ sort: SamePortSort, _ operands: [SamePortTerm]
  ) -> SamePortTerm {
    let key = "\(op.rawValue) \(operands.map { String($0.id) }.joined(separator: " "))"
    return intern(key) { id in
      SamePortTerm(id: id, sort: sort, kind: .application(op, operands))
    }
  }

  func not(_ term: SamePortTerm) -> SamePortTerm {
    if term === trueTerm { return falseTerm }
    if term === falseTerm { return trueTerm }
    if case .application(.not, let operands) = term.kind { return operands[0] }
    return applyRaw(.not, .bool, [term])
  }

  private func getConjuncts(_ term: SamePortTerm) -> [SamePortTerm] {
    if case .application(.and, let operands) = term.kind { return operands }
    return [term]
  }

  func and(_ operands: SamePortTerm...) -> SamePortTerm {
    and(operands)
  }

  func and(_ operands: [SamePortTerm]) -> SamePortTerm {
    let conjuncts = OrderedSet<SamePortTerm>()
    for operand in operands {
      for item in getConjuncts(operand) { conjuncts.add(item) }
    }
    var hasChanged = true
    while hasChanged {
      hasChanged = false
      let snapshot = conjuncts.items
      for conjunct in snapshot {
        if conjunct === falseTerm || conjuncts.has(not(conjunct)) { return falseTerm }
        if conjunct === trueTerm {
          conjuncts.delete(conjunct)
          continue
        }
        guard case .application(.not, let notOperands) = conjunct.kind else { continue }
        let members = getConjuncts(notOperands[0])
        if members.count == 1 { continue }
        if members.contains(where: { conjuncts.has(not($0)) }) {
          conjuncts.delete(conjunct)
          continue
        }
        let open = members.filter { !conjuncts.has($0) }
        if open.count == members.count { continue }
        conjuncts.delete(conjunct)
        for added in getConjuncts(not(and(open))) { conjuncts.add(added) }
        hasChanged = true
      }
    }
    if conjuncts.size == 0 { return trueTerm }
    let sorted = conjuncts.items.sorted { $0.id < $1.id }
    return sorted.count == 1 ? sorted[0] : applyRaw(.and, .bool, sorted)
  }

  func or(_ operands: SamePortTerm...) -> SamePortTerm {
    or(operands)
  }

  func or(_ operands: [SamePortTerm]) -> SamePortTerm {
    not(and(operands.map(not)))
  }

  func choose(
    _ test: SamePortTerm, _ whenTrue: SamePortTerm, _ whenFalse: SamePortTerm
  ) -> SamePortTerm {
    if test === trueTerm || whenTrue === whenFalse { return whenTrue }
    if test === falseTerm { return whenFalse }
    if whenTrue.sort == .bool {
      return and(not(and(test, not(whenTrue))), not(and(not(test), not(whenFalse))))
    }
    if case .application(.not, let testOperands) = test.kind {
      return choose(testOperands[0], whenFalse, whenTrue)
    }
    if case .application(.choose, let trueOperands) = whenTrue.kind, trueOperands[0] === test {
      return choose(test, trueOperands[1], whenFalse)
    }
    if case .application(.choose, let falseOperands) = whenFalse.kind, falseOperands[0] === test {
      return choose(test, whenTrue, falseOperands[2])
    }
    return applyRaw(.choose, whenTrue.sort, [test, whenTrue, whenFalse])
  }

  private func getCount(_ term: SamePortTerm) -> SamePortTerm? {
    if case .application(.toFloat, let operands) = term.kind { return operands[0] }
    return nil
  }

  private func compareCounts(
    _ op: SamePortOperator, _ left: SamePortTerm, _ right: SamePortTerm
  ) throws -> SamePortTerm? {
    guard (getCount(left) ?? getCount(right)) != nil else { return nil }
    func round(_ term: SamePortTerm, _ toInteger: (Double) -> Double) throws -> SamePortTerm? {
      if let count = getCount(term) { return count }
      if case .literal(let value) = term.kind {
        let number = try toNumber(value)
        if number.isFinite {
          return literal(.int, .number(toInteger(number) + 0))
        }
      }
      return nil
    }
    func compare(_ first: SamePortTerm, _ second: SamePortTerm) throws -> SamePortTerm? {
      guard let low = try round(first, { $0.rounded(.down) }),
        let high = try round(second, { $0.rounded(.up) })
      else { return nil }
      return applyRaw(.isLessCount, .bool, [low, high])
    }
    if op == .isLess { return try compare(left, right) }
    if op == .isAtMost {
      guard let isMore = try compare(right, left) else { return nil }
      return not(isMore)
    }
    if op != .isSameNumber && op != .equal { return nil }
    let other = getCount(left) == nil ? left : right
    if case .literal(let value) = other.kind {
      let number = try toNumber(value)
      let isNever = !isJsInteger(number) || (op == .equal && samePortIsNegativeZero(number))
      if isNever { return falseTerm }
    }
    guard let first = try round(left, { $0.rounded(.towardZero) }),
      let second = try round(right, { $0.rounded(.towardZero) })
    else { return nil }
    return try apply(.equal, first, second)
  }

  func apply(_ op: SamePortOperator, _ operands: SamePortTerm...) throws -> SamePortTerm {
    try apply(op, operands)
  }

  func apply(_ op: SamePortOperator, _ operands: [SamePortTerm]) throws -> SamePortTerm {
    if op == .and { return and(operands) }
    if op == .not { return not(operands[0]) }
    if op == .choose { return choose(operands[0], operands[1], operands[2]) }
    guard let operation = operations[op] else {
      throw TlaInvariantError("Unknown operator \(op.rawValue)")
    }
    let left = operands[0]
    let right = operands.count > 1 ? operands[1] : nil
    if op == .equal, let right {
      if left === right { return trueTerm }
      if left.sort == .bool { return choose(left, right, not(right)) }
    }
    var constants: [SamePortConstant] = []
    for operand in operands {
      if case .literal(let value) = operand.kind { constants.append(value) }
    }
    if constants.count == operands.count {
      return literal(operation.sort, try operation.compute(constants))
    }
    let product = operands.reduce(1.0) { $0 * getLiteralLeaves($1) }
    if product <= Double(literalLeavesLimit),
      let index = operands.firstIndex(where: {
        if case .application = $0.kind { return true }
        return false
      }),
      case .application(_, let chosenOperands) = operands[index].kind
    {
      var whenTrueOperands = operands
      whenTrueOperands[index] = chosenOperands[1]
      var whenFalseOperands = operands
      whenFalseOperands[index] = chosenOperands[2]
      return choose(
        chosenOperands[0],
        try apply(op, whenTrueOperands),
        try apply(op, whenFalseOperands))
    }
    if let right, let compared = try compareCounts(op, left, right) { return compared }
    let orderedOperands: [SamePortTerm]
    if let right, operation.isCommutative && right.id < left.id {
      orderedOperands = [right, left]
    } else {
      orderedOperands = operands
    }
    return applyRaw(op, operation.sort, orderedOperands)
  }

  func substitute(
    _ root: SamePortTerm,
    _ replacements: OrderedMap<SamePortTerm, SamePortTerm>
  ) throws -> SamePortTerm {
    let results = OrderedMap<SamePortTerm, SamePortTerm>()
    for term in samePortGetSubterms([root]) {
      var operands: [SamePortTerm] = []
      var isChanged = false
      if case .application(let op, let originalOperands) = term.kind {
        operands.reserveCapacity(originalOperands.count)
        for operand in originalOperands {
          guard let mapped = results.get(operand) else {
            throw TlaInvariantError("Missing substituted operand \(samePortGetName(operand))")
          }
          if mapped !== operand { isChanged = true }
          operands.append(mapped)
        }
        let replacement: SamePortTerm
        if let mapped = replacements.get(term) {
          replacement = mapped
        } else {
          replacement = isChanged ? try apply(op, operands) : term
        }
        results.set(term, replacement)
      } else {
        results.set(term, replacements.get(term) ?? term)
      }
    }
    guard let result = results.get(root) else {
      throw TlaInvariantError("Missing substituted root \(samePortGetName(root))")
    }
    return result
  }
}

func samePortCreateTerms() throws -> SamePortTerms {
  SamePortTerms()
}
