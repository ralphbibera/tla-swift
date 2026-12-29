/// tla-ts src/prover/smt/types.ts

struct SmtRecordFieldType: Equatable {
  var name: String
  var type: Type
}

indirect enum Type: Equatable {
  case idv
  case bool
  case int
  case real
  case string
  case set(Type)
  case fun(Type, Type)
  case product([Type])
  case record([SmtRecordFieldType])
}

let idv: Type = .idv
let bool: Type = .bool
let int: Type = .int
let string: Type = .string

private let atoms: [String] = ["Idv", "Bool", "Int", "Real", "String"]

func getTypeName(_ type: Type) -> String {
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

func isSameType(_ left: Type, _ right: Type) -> Bool {
  getTypeName(left).utf16.elementsEqual(getTypeName(right).utf16)
}

func getTypeKey(_ type: Type) -> AxiomArgument {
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
    return .array([.number(1), .number(atoms.firstIndex(of: "Idv") ?? -1)])
  case .bool:
    return .array([.number(1), .number(atoms.firstIndex(of: "Bool") ?? -1)])
  case .int:
    return .array([.number(1), .number(atoms.firstIndex(of: "Int") ?? -1)])
  case .real:
    return .array([.number(1), .number(atoms.firstIndex(of: "Real") ?? -1)])
  case .string:
    return .array([.number(1), .number(atoms.firstIndex(of: "String") ?? -1)])
  }
}

func getSort(_ type: Type?) -> String {
  switch type {
  case .int?: return "Int"
  case .bool?: return "Bool"
  default: return "Idv"
  }
}

struct SmtTypeSearch {
  let infer: (Expr, Int) throws -> Type?
  let isTarget: (Expr, Int) -> Bool
}

func getBuiltin(_ expression: Expr) -> ProofBuiltin? {
  if case .apply(let op, _) = expression.core, case .internal(let builtin) = op.core {
    return builtin
  }
  return nil
}

private func getFirst(_ items: [() throws -> Type?]) throws -> Type? {
  for item in items {
    if let found = try item() { return found }
  }
  return nil
}

private func getAgreed(
  _ left: () throws -> Type?, _ right: () throws -> Type?
) rethrows -> Type? {
  guard let found = try left() else { return nil }
  guard let next = try right(), isSameType(found, next) else { return nil }
  return next
}

private func visit(
  _ search: SmtTypeSearch, _ isPositive: Bool, _ depth: Int, _ expression: Expr
) throws -> Type? {
  let builtin = getBuiltin(expression)
  let args: [Expr]
  if case .apply(_, let appliedArgs) = expression.core {
    args = appliedArgs
  } else {
    args = []
  }
  func recurse(_ inner: Expr, _ isInnerPositive: Bool? = nil) throws -> Type? {
    try visit(search, isInnerPositive ?? isPositive, depth, inner)
  }
  switch builtin {
  case .mem?, .notmem?:
    if args.count == 2, search.isTarget(args[0], depth),
      (builtin == .notmem) == isPositive
    {
      guard let type = try search.infer(args[1], depth), case .set(let element) = type else {
        return nil
      }
      return element
    }
    return nil
  case .eq?, .neq?:
    if args.count != 2 || (builtin == .neq) != isPositive { return nil }
    if search.isTarget(args[0], depth) { return try search.infer(args[1], depth) }
    return search.isTarget(args[1], depth) ? try search.infer(args[0], depth) : nil
  case .conj?, .disj?:
    if (builtin == .disj) == isPositive {
      return try getFirst(args.map { arg in { try recurse(arg) } })
    }
    return try getAgreed(
      { try args.first.flatMap { try recurse($0) } },
      { args.count > 1 ? try recurse(args[1]) : nil })
  case .neg?:
    guard let first = args.first else { return nil }
    return try recurse(first, !isPositive)
  case .implies?:
    return try getFirst([
      { try args.first.flatMap { try recurse($0, !isPositive) } },
      { args.count > 1 ? try recurse(args[1]) : nil },
    ])
  default:
    break
  }
  switch expression.core {
  // tlapm's T_hyps folds a list that must agree from None, so it never agrees.
  case .list(let bullet, let items):
    if bullet != .refs && (bullet == .or) == isPositive {
      return try getFirst(items.map { item in { try recurse(item) } })
    }
    return nil
  case .quant(let quantifier, let bounds, let body):
    if (quantifier == .forall) == isPositive {
      return try visit(search, isPositive, depth + bounds.count, body)
    }
    return nil
  case .sequent(let sequent):
    return isPositive ? try visitSequent(search, depth, sequent) : nil
  default:
    return nil
  }
}

private func visitSequent(_ search: SmtTypeSearch, _ depth: Int, _ sequent: Sequent) throws -> Type?
{
  var items: [() throws -> Type?] = []
  for (index, hyp) in sequent.context.enumerated() {
    items.append {
      if case .fact(let fact) = hyp.core, fact.visibility == .visible {
        return try visit(search, false, depth + index, fact.expression)
      }
      return nil
    }
  }
  items.append { try visit(search, true, depth + sequent.context.count, sequent.active) }
  return try getFirst(items)
}

func searchType(_ search: SmtTypeSearch, _ isPositive: Bool, _ expression: Expr) throws -> Type? {
  try visit(search, isPositive, 0, expression)
}
