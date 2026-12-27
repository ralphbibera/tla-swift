import Foundation

indirect enum SameSort: Equatable {
  case bool
  case int
  case string
  case array(SameSort)
  case record
  case optional(SameSort)
  case tuple([SameSort])
  case dictionary(SameSort, SameSort)
}

struct SameIntegerType: Equatable, Hashable {
  let bits: Int
  let isSigned: Bool

  static let signed64 = SameIntegerType(bits: 64, isSigned: true)
  static let signed32 = SameIntegerType(bits: 32, isSigned: true)
  static let signed16 = SameIntegerType(bits: 16, isSigned: true)
  static let signed8 = SameIntegerType(bits: 8, isSigned: true)
  static let unsigned64 = SameIntegerType(bits: 64, isSigned: false)
  static let unsigned32 = SameIntegerType(bits: 32, isSigned: false)
  static let unsigned16 = SameIntegerType(bits: 16, isSigned: false)
  static let unsigned8 = SameIntegerType(bits: 8, isSigned: false)

  var minimumText: String {
    switch (bits, isSigned) {
    case (64, true): return "-9223372036854775808"
    case (32, true): return "-2147483648"
    case (16, true): return "-32768"
    case (8, true): return "-128"
    default: return "0"
    }
  }

  var maximumText: String {
    switch (bits, isSigned) {
    case (64, true): return "9223372036854775807"
    case (32, true): return "2147483647"
    case (16, true): return "32767"
    case (8, true): return "127"
    case (64, false): return "18446744073709551615"
    case (32, false): return "4294967295"
    case (16, false): return "65535"
    case (8, false): return "255"
    default: return "0"
    }
  }

  var displayName: String {
    switch (bits, isSigned) {
    case (64, true): return "Int"
    case (32, true): return "Int32"
    case (16, true): return "Int16"
    case (8, true): return "Int8"
    case (64, false): return "UInt64"
    case (32, false): return "UInt32"
    case (16, false): return "UInt16"
    case (8, false): return "UInt8"
    default: return isSigned ? "Int\(bits)" : "UInt\(bits)"
    }
  }

  func contains(_ value: SameIntegerValue) -> Bool {
    switch (self.isSigned, value) {
    case (true, .signed(let number)):
      guard let bounds = signedBounds else { return false }
      return number >= bounds.min && number <= bounds.max
    case (false, .unsigned(let number)):
      guard let maximum = unsignedMaximum else { return false }
      return number <= maximum
    default:
      return false
    }
  }

  var signedBounds: (min: Int64, max: Int64)? {
    guard isSigned else { return nil }
    switch bits {
    case 64: return (Int64.min, Int64.max)
    case 32: return (Int64(Int32.min), Int64(Int32.max))
    case 16: return (Int64(Int16.min), Int64(Int16.max))
    case 8: return (Int64(Int8.min), Int64(Int8.max))
    default: return nil
    }
  }

  var unsignedMaximum: UInt64? {
    guard !isSigned else { return nil }
    switch bits {
    case 64: return UInt64.max
    case 32: return UInt64(UInt32.max)
    case 16: return UInt64(UInt16.max)
    case 8: return UInt64(UInt8.max)
    default: return nil
    }
  }

  func parseLiteral(_ literal: SwiftSourceInteger) -> SameIntegerValue? {
    if isSigned {
      guard let number = literal.int64Value, contains(.signed(number)) else { return nil }
      return .signed(number)
    }
    guard !literal.text.hasPrefix("-"),
      let number = literal.uint64Value, contains(.unsigned(number))
    else { return nil }
    return .unsigned(number)
  }

  func negated(_ value: SameIntegerValue) -> SameIntegerValue? {
    guard isSigned, case .signed(let number) = value,
      let bounds = signedBounds, number != bounds.min
    else { return nil }
    return .signed(-number)
  }

  var baseSample: [SameIntegerValue] {
    if isSigned {
      return (-3...3).compactMap { number in
        let candidate = SameIntegerValue.signed(Int64(number))
        return contains(candidate) ? candidate : nil
      }
    }
    return (0...3).compactMap { number in
      let candidate = SameIntegerValue.unsigned(UInt64(number))
      return contains(candidate) ? candidate : nil
    }
  }

  var endpoints: [SameIntegerValue] {
    if isSigned, let bounds = signedBounds {
      return [.signed(bounds.min), .signed(bounds.max)]
    }
    if let maximum = unsignedMaximum {
      return [.unsigned(0), .unsigned(maximum)]
    }
    return []
  }
}

enum SameIntegerValue: Equatable, Hashable {
  case signed(Int64)
  case unsigned(UInt64)

  var description: String {
    switch self {
    case .signed(let number): return String(number)
    case .unsigned(let number): return String(number)
    }
  }

  var smtText: String { description }
}

func sameIntegerType(for type: SwiftSourceType) -> SameIntegerType? {
  switch type {
  case .int: return .signed64
  case .named(let name):
    switch name {
    case "Int64", "Int": return .signed64
    case "Int32": return .signed32
    case "Int16": return .signed16
    case "Int8": return .signed8
    case "UInt", "UInt64": return .unsigned64
    case "UInt32": return .unsigned32
    case "UInt16": return .unsigned16
    case "UInt8": return .unsigned8
    default: return nil
    }
  default:
    return nil
  }
}

indirect enum SameTerm: Equatable {
  case boolean(Bool)
  case string(String)
  case integer(String)
  case symbol(String, SameSort)
  case not(SameTerm)
  case and([SameTerm])
  case or([SameTerm])
  case equal(SameTerm, SameTerm)
  case less(SameTerm, SameTerm)
  case atMost(SameTerm, SameTerm)
  case add(SameTerm, SameTerm)
  case subtract(SameTerm, SameTerm)
  case multiply(SameTerm, SameTerm)
  case choose(SameTerm, SameTerm, SameTerm)
  case raw(String)

  static let trueTerm = SameTerm.boolean(true)
  static let falseTerm = SameTerm.boolean(false)

  static func conjunction(_ terms: [SameTerm]) -> SameTerm {
    var flat: [SameTerm] = []
    for term in terms {
      if case .and(let nested) = term { flat.append(contentsOf: nested) }
      else { flat.append(term) }
    }
    if flat.contains(.boolean(false)) { return .boolean(false) }
    let rest = flat.filter { $0 != .boolean(true) }
    if rest.isEmpty { return .boolean(true) }
    return rest.count == 1 ? rest[0] : .and(rest)
  }

  static func disjunction(_ terms: [SameTerm]) -> SameTerm {
    var flat: [SameTerm] = []
    for term in terms {
      if case .or(let nested) = term { flat.append(contentsOf: nested) }
      else { flat.append(term) }
    }
    if flat.contains(.boolean(true)) { return .boolean(true) }
    let rest = flat.filter { $0 != .boolean(false) }
    if rest.isEmpty { return .boolean(false) }
    return rest.count == 1 ? rest[0] : .or(rest)
  }

  static func negation(_ term: SameTerm) -> SameTerm {
    switch term {
    case .boolean(let value): return .boolean(!value)
    case .not(let inner): return inner
    default: return .not(term)
    }
  }

  static func equality(_ left: SameTerm, _ right: SameTerm) -> SameTerm {
    if left == right { return .boolean(true) }
    return .equal(left, right)
  }

  static func sum(_ left: SameTerm, _ right: SameTerm) -> SameTerm {
    if case .integer(let l) = left, case .integer(let r) = right,
      let a = Int64(l), let b = Int64(r)
    {
      let result = a.addingReportingOverflow(b)
      if !result.overflow { return .integer(String(result.partialValue)) }
    }
    return .add(left, right)
  }

  static func difference(_ left: SameTerm, _ right: SameTerm) -> SameTerm {
    if case .integer(let l) = left, case .integer(let r) = right,
      let a = Int64(l), let b = Int64(r)
    {
      let result = a.subtractingReportingOverflow(b)
      if !result.overflow { return .integer(String(result.partialValue)) }
    }
    return .subtract(left, right)
  }

  static func product(_ left: SameTerm, _ right: SameTerm) -> SameTerm {
    if case .integer(let l) = left, case .integer(let r) = right,
      let a = Int64(l), let b = Int64(r)
    {
      let result = a.multipliedReportingOverflow(by: b)
      if !result.overflow { return .integer(String(result.partialValue)) }
    }
    return .multiply(left, right)
  }

  static func ite(_ condition: SameTerm, _ whenTrue: SameTerm, _ whenFalse: SameTerm) -> SameTerm {
    switch condition {
    case .boolean(true): return whenTrue
    case .boolean(false): return whenFalse
    default:
      return whenTrue == whenFalse ? whenTrue : .choose(condition, whenTrue, whenFalse)
    }
  }

  func substituting(_ name: String, with replacement: SameTerm) -> SameTerm {
    switch self {
    case .boolean, .string, .integer, .raw:
      return self
    case .symbol(let symbol, _):
      return symbol == name ? replacement : self
    case .not(let inner):
      return .not(inner.substituting(name, with: replacement))
    case .and(let terms):
      return .and(terms.map { $0.substituting(name, with: replacement) })
    case .or(let terms):
      return .or(terms.map { $0.substituting(name, with: replacement) })
    case .equal(let left, let right):
      return .equal(
        left.substituting(name, with: replacement), right.substituting(name, with: replacement))
    case .less(let left, let right):
      return .less(
        left.substituting(name, with: replacement), right.substituting(name, with: replacement))
    case .atMost(let left, let right):
      return .atMost(
        left.substituting(name, with: replacement), right.substituting(name, with: replacement))
    case .add(let left, let right):
      return .add(
        left.substituting(name, with: replacement), right.substituting(name, with: replacement))
    case .subtract(let left, let right):
      return .subtract(
        left.substituting(name, with: replacement), right.substituting(name, with: replacement))
    case .multiply(let left, let right):
      return .multiply(
        left.substituting(name, with: replacement), right.substituting(name, with: replacement))
    case .choose(let condition, let whenTrue, let whenFalse):
      return .choose(
        condition.substituting(name, with: replacement),
        whenTrue.substituting(name, with: replacement),
        whenFalse.substituting(name, with: replacement))
    }
  }

  func smt() -> String {
    switch self {
    case .boolean(let value): return value ? "true" : "false"
    case .string(let value):
      return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    case .integer(let value):
      return value.hasPrefix("-") ? "(- \(value.dropFirst()))" : value
    case .symbol(let name, _): return name
    case .not(let inner): return "(not \(inner.smt()))"
    case .and(let terms):
      return terms.count == 1
        ? terms[0].smt() : "(and \(terms.map { $0.smt() }.joined(separator: " ")))"
    case .or(let terms):
      return terms.count == 1
        ? terms[0].smt() : "(or \(terms.map { $0.smt() }.joined(separator: " ")))"
    case .equal(let left, let right): return "(= \(left.smt()) \(right.smt()))"
    case .less(let left, let right): return "(< \(left.smt()) \(right.smt()))"
    case .atMost(let left, let right): return "(<= \(left.smt()) \(right.smt()))"
    case .add(let left, let right): return "(+ \(left.smt()) \(right.smt()))"
    case .subtract(let left, let right): return "(- \(left.smt()) \(right.smt()))"
    case .multiply(let left, let right): return "(* \(left.smt()) \(right.smt()))"
    case .choose(let condition, let whenTrue, let whenFalse):
      return "(ite \(condition.smt()) \(whenTrue.smt()) \(whenFalse.smt()))"
    case .raw(let text): return text
    }
  }
}

struct SameSymbol {
  let name: String
  let sort: SameSort
  let integerType: SameIntegerType?
}
