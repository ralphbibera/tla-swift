import Foundation

struct SmtRecordFieldType: Equatable {
  var name: String
  var type: SmtType
}

indirect enum SmtType: Equatable {
  case idv
  case bool
  case int
  case real
  case string
  case set(SmtType)
  case fun(SmtType, SmtType)
  case product([SmtType])
  case record([SmtRecordFieldType])
}

let IDV: SmtType = .idv
let BOOL: SmtType = .bool
let INT: SmtType = .int
let STRING: SmtType = .string

private let ATOMS: [String] = ["Idv", "Bool", "Int", "Real", "String"]

func getTypeName(_ type: SmtType) -> String {
  switch type {
  case .set(let element):
    return "Set$\(getTypeName(element))$"
  case .fun(let domain, let range):
    return "Fun$\(getTypeName(domain))\(getTypeName(range))$"
  case .product(let items):
    return "Prd$\(items.map(getTypeName).joined())$"
  case .record(let fields):
    return "Rec\(fields.map { "!\($0.name)\(getTypeName($0.type))" }.joined())$"
  case .idv:
    return "Idv"
  case .bool:
    return "Bool"
  case .int:
    return "Int"
  case .real:
    return "Real"
  case .string:
    return "String"
  }
}

func isSameType(_ left: SmtType, _ right: SmtType) -> Bool {
  getTypeName(left) == getTypeName(right)
}

func getTypeKey(_ type: SmtType) -> SmtAxiomArgument {
  switch type {
  case .set(let element):
    return .array([.number(2), getTypeKey(element)])
  case .fun(let domain, let range):
    return .array([.number(4), getTypeKey(domain), getTypeKey(range)])
  case .product(let items):
    return .array([.number(5), .array(items.map(getTypeKey))])
  case .record(let fields):
    return .array([
      .number(6),
      .array(fields.map { .array([.string($0.name), getTypeKey($0.type)]) }),
    ])
  case .idv:
    return .array([.number(1), .number(ATOMS.firstIndex(of: "Idv") ?? 0)])
  case .bool:
    return .array([.number(1), .number(ATOMS.firstIndex(of: "Bool") ?? 0)])
  case .int:
    return .array([.number(1), .number(ATOMS.firstIndex(of: "Int") ?? 0)])
  case .real:
    return .array([.number(1), .number(ATOMS.firstIndex(of: "Real") ?? 0)])
  case .string:
    return .array([.number(1), .number(ATOMS.firstIndex(of: "String") ?? 0)])
  }
}

func getSort(_ type: SmtType?) -> String {
  switch type {
  case .int?: return "Int"
  case .bool?: return "Bool"
  default: return "Idv"
  }
}

struct SmtSearch {
  let infer: (Expr, Int) -> SmtType?
  let isTarget: (Expr, Int) -> Bool
}

func getBuiltin(_ expression: Expr) -> ObligationBuiltin? {
  if case .apply(let op, _) = expression.kind, case .internal(let builtin) = op.kind {
    return builtin
  }
  return nil
}

private func getFirst(_ items: [() -> SmtType?]) -> SmtType? {
  for item in items {
    if let found = item() { return found }
  }
  return nil
}

private func getAgreed(
  _ left: () -> SmtType?, _ right: () -> SmtType?
) -> SmtType? {
  guard let found = left() else { return nil }
  guard let next = right(), isSameType(found, next) else { return nil }
  return next
}

private func visit(
  _ search: SmtSearch, _ isPositive: Bool, _ depth: Int, _ expression: Expr
) -> SmtType? {
  let builtin = getBuiltin(expression)
  let args: [Expr]
  if case .apply(_, let appliedArgs) = expression.kind {
    args = appliedArgs
  } else {
    args = []
  }
  func recurse(_ inner: Expr, _ isInnerPositive: Bool? = nil) -> SmtType? {
    visit(search, isInnerPositive ?? isPositive, depth, inner)
  }
  switch builtin {
  case .mem?, .notmem?:
    if args.count == 2, search.isTarget(args[0], depth),
      (builtin == .notmem) == isPositive
    {
      guard let type = search.infer(args[1], depth), case .set(let element) = type else {
        return nil
      }
      return element
    }
    return nil
  case .eq?, .neq?:
    if args.count != 2 || (builtin == .neq) != isPositive { return nil }
    if search.isTarget(args[0], depth) { return search.infer(args[1], depth) }
    return search.isTarget(args[1], depth) ? search.infer(args[0], depth) : nil
  case .conj?, .disj?:
    if (builtin == .disj) == isPositive {
      return getFirst(args.map { arg in { recurse(arg) } })
    }
    if args.count < 2 { return nil }
    return getAgreed({ recurse(args[0]) }, { recurse(args[1]) })
  case .neg?:
    guard let first = args.first else { return nil }
    return recurse(first, !isPositive)
  case .implies?:
    if args.count < 2 { return nil }
    return getFirst([{ recurse(args[0], !isPositive) }, { recurse(args[1]) }])
  default:
    break
  }
  switch expression.kind {
  case .list(let bullet, let items):
    if bullet != .refs && (bullet == .or) == isPositive {
      return getFirst(items.map { item in { recurse(item) } })
    }
    return nil
  case .quant(let quantifier, let bounds, let body):
    if (quantifier == .forall) == isPositive {
      return visit(search, isPositive, depth + bounds.count, body)
    }
    return nil
  case .sequent(let sequent):
    return isPositive ? visitSequent(search, depth, sequent) : nil
  default:
    return nil
  }
}

private func visitSequent(_ search: SmtSearch, _ depth: Int, _ sequent: Sequent) -> SmtType? {
  var items: [() -> SmtType?] = []
  for (index, hyp) in sequent.context.enumerated() {
    items.append {
      if case .fact(let expression, let visibility, _, _) = hyp.kind,
        visibility == .visible
      {
        return visit(search, false, depth + index, expression)
      }
      return nil
    }
  }
  items.append { visit(search, true, depth + sequent.context.count, sequent.active) }
  return getFirst(items)
}

func searchType(_ search: SmtSearch, _ isPositive: Bool, _ expression: Expr) -> SmtType? {
  visit(search, isPositive, 0, expression)
}
