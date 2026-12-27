import Foundation

enum SameSort: Equatable {
  case bool
  case int
  case string
}

indirect enum SameTerm: Equatable {
  case boolean(Bool)
  case integer(Int64)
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
    if case .integer(let l) = left, case .integer(let r) = right {
      return .integer(l + r)
    }
    return .add(left, right)
  }

  static func difference(_ left: SameTerm, _ right: SameTerm) -> SameTerm {
    if case .integer(let l) = left, case .integer(let r) = right {
      return .integer(l - r)
    }
    return .subtract(left, right)
  }

  static func product(_ left: SameTerm, _ right: SameTerm) -> SameTerm {
    if case .integer(let l) = left, case .integer(let r) = right {
      return .integer(l * r)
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

  func smt() -> String {
    switch self {
    case .boolean(let value): return value ? "true" : "false"
    case .integer(let value):
      return value < 0 ? "(- \(-value))" : String(value)
    case .symbol(let name, _): return name
    case .not(let inner): return "(not \(inner.smt()))"
    case .and(let terms): return terms.count == 1 ? terms[0].smt() : "(and \(terms.map { $0.smt() }.joined(separator: " ")))"
    case .or(let terms): return terms.count == 1 ? terms[0].smt() : "(or \(terms.map { $0.smt() }.joined(separator: " ")))"
    case .equal(let left, let right): return "(= \(left.smt()) \(right.smt()))"
    case .less(let left, let right): return "(< \(left.smt()) \(right.smt()))"
    case .atMost(let left, let right): return "(<= \(left.smt()) \(right.smt()))"
    case .add(let left, let right): return "(+ \(left.smt()) \(right.smt()))"
    case .subtract(let left, let right): return "(- \(left.smt()) \(right.smt()))"
    case .multiply(let left, let right): return "(* \(left.smt()) \(right.smt()))"
    case .choose(let condition, let whenTrue, let whenFalse):
      return "(ite \(condition.smt()) \(whenTrue.smt()) \(whenFalse.smt()))"
    }
  }
}

struct SameSymbol {
  let name: String
  let sort: SameSort
}
