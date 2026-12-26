import Foundation

private let factTagUnknown: UInt8 = 0
private let factTagSequent: UInt8 = 1
private let factTagList: UInt8 = 2
private let factTagQuant: UInt8 = 3
private let factTagApplyEq: UInt8 = 4
private let factTagApplyMem: UInt8 = 5
private let factTagApplyNeg: UInt8 = 6
private let factTagApplyConj: UInt8 = 7
private let factTagApplyDisj: UInt8 = 8
private let factTagApplyImplies: UInt8 = 9
private let factTagApplyEquiv: UInt8 = 10
private let factTagApplyInternalOther: UInt8 = 11
private let factTagApplyNonInternal: UInt8 = 12
private let factTagIx: UInt8 = 13
private let factTagInternal: UInt8 = 14
private let factTagOther: UInt8 = 15

func isTemporalBuiltin(_ builtin: ObligationBuiltin) -> Bool {
  switch builtin {
  case .boxTrue, .boxFalse, .diamond, .actplus, .leadsto, .cdot: return true
  default: return false
  }
}

func getAccess(_ base: Expr, _ point: ExceptPoint) -> Expr {
  switch point {
  case .dot(let field):
    return placeAt(.dot(base, field), from: base)
  case .apply(let expression):
    return placeAt(.fcnApp(base, [expression]), from: base)
  }
}

func getRecordField(_ record: Expr, _ point: ExceptPoint) -> ObligationField? {
  let name: String?
  switch point {
  case .dot(let field):
    name = field
  case .apply(let expression):
    if case .string(let value) = expression.kind {
      name = value
    } else {
      name = nil
    }
  }
  guard case .record(let fields) = record.kind, let name else { return nil }
  return fields.first { $0.name == name }
}

func getExpandedExprTag(_ expression: Expr) -> UInt8 {
  var expr = expression
  while case .parens(let inner, _) = expr.kind { expr = inner }
  switch expr.kind {
  case .sequent: return factTagSequent
  case .list: return factTagList
  case .quant: return factTagQuant
  case .ix: return factTagIx
  case .internal: return factTagInternal
  case .apply(let op, _):
    if case .internal(let builtin) = op.kind {
      switch builtin {
      case .eq: return factTagApplyEq
      case .mem: return factTagApplyMem
      case .neg: return factTagApplyNeg
      case .conj: return factTagApplyConj
      case .disj: return factTagApplyDisj
      case .implies: return factTagApplyImplies
      case .equiv: return factTagApplyEquiv
      default: return factTagApplyInternalOther
      }
    }
    return factTagApplyNonInternal
  default: return factTagOther
  }
}

func getRawFactTag(_ rawExpr: Expr, _ origIdx: Int, _ rawExprs: [Expr?]) -> UInt8 {
  var current = rawExpr
  var curIndex = origIdx
  while true {
    while case .parens(let inner, _) = current.kind { current = inner }
    if case .letExpr = current.kind { return factTagUnknown }
    if case .except = current.kind { return factTagUnknown }
    if case .ix(let index) = current.kind {
      let slot = curIndex - index
      if slot < 0 { return factTagIx }
      guard let next = rawExprs[slot] else { return factTagIx }
      current = next
      curIndex = slot
      continue
    }
    if case .apply(let op, let args) = current.kind {
      if args.isEmpty { return factTagUnknown }
      if case .internal = op.kind { return getExpandedExprTag(current) }
      if case .ix = op.kind {
        var cur: Expr? = op
        var opIdx = curIndex
        while let candidate = cur, case .ix(let index) = candidate.kind {
          let slot = opIdx - index
          if slot < 0 { return factTagApplyNonInternal }
          cur = rawExprs[slot]
          opIdx = slot
        }
        guard let candidate = cur else { return factTagApplyNonInternal }
        if case .lambda(let params, let body0) = candidate.kind, params.count == args.count {
          var body = body0
          while case .parens(let inner, _) = body.kind { body = inner }
          if case .sequent = body.kind { return factTagSequent }
        }
        return factTagUnknown
      }
      return factTagUnknown
    }
    return getExpandedExprTag(current)
  }
}

func isUnbounded(_ bound: ObligationBound) -> Bool {
  if case .noDomain = bound.domain { return true }
  return false
}

func extractEqualities(_ expression: Expr) -> ([Expr], Expr?) {
  if case .list(let bullet, let items) = expression.kind,
    bullet == .and || bullet == .refs
  {
    var equalities: [Expr] = []
    var rest: [Expr] = []
    for item in items {
      let part = extractEqualities(item)
      equalities.append(contentsOf: part.0)
      if let remainder = part.1 { rest.append(remainder) }
    }
    if rest.count <= 1 { return (equalities, rest.first) }
    return (equalities, placeAt(.list(.and, rest), from: expression))
  }
  if case .apply(let op, let args) = expression.kind, case .internal(let builtin) = op.kind {
    if builtin == .conj && args.count == 2 {
      let left = extractEqualities(args[0])
      let right = extractEqualities(args[1])
      let equalities = left.0 + right.0
      if let leftRest = left.1, let rightRest = right.1 {
        return (equalities, placeAt(.apply(op, [leftRest, rightRest]), from: expression))
      }
      return (equalities, left.1 ?? right.1)
    }
    if builtin == .eq { return ([expression], nil) }
  }
  if case .internal(let builtin) = expression.kind, builtin == .true { return ([], nil) }
  if case .quant(let quantifier, let bounds, let body) = expression.kind,
    quantifier == .forall, bounds.allSatisfy(isUnbounded)
  {
    let extracted = extractEqualities(body)
    func quantify(_ inner: Expr, _ from: Expr) -> Expr {
      placeAt(.quant(.forall, bounds, inner), from: from)
    }
    return (
      extracted.0.map { quantify($0, $0) },
      extracted.1.map { quantify($0, expression) }
    )
  }
  return ([], expression)
}
