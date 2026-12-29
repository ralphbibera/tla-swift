/// tla-ts src/obligations/equality.ts

private func isEqualExprList(
  _ left: [Expr], _ right: [Expr], _ delta: Int, _ depth: Int
) throws -> Bool {
  if left.count != right.count { return false }
  for index in left.indices {
    if !(try isEqualExprShifted(left[index], right[index], delta, depth)) { return false }
  }
  return true
}

private func isEqualOptional(
  _ left: Expr?, _ right: Expr?, _ delta: Int, _ depth: Int
) throws -> Bool {
  switch (left, right) {
  case (let lhs?, let rhs?): return try isEqualExprShifted(lhs, rhs, delta, depth)
  case (nil, nil): return true
  default: return false
  }
}

private func isEqualFields(
  _ left: [ProofField], _ right: [ProofField], _ delta: Int, _ depth: Int
) throws -> Bool {
  let leftLen = left.count
  let rightLen = right.count
  if leftLen <= 8 && rightLen <= 8 && leftLen == rightLen {
    var sameOrder = true
    for index in 0..<leftLen {
      if !left[index].name.utf16.elementsEqual(right[index].name.utf16) {
        sameOrder = false
        break
      }
    }
    if sameOrder {
      var hasDup = false
      for outer in 0..<leftLen where !hasDup {
        let name = left[outer].name
        for inner in (outer + 1)..<leftLen {
          if left[inner].name.utf16.elementsEqual(name.utf16) {
            hasDup = true
            break
          }
        }
      }
      if !hasDup {
        for index in 0..<leftLen {
          if !(try isEqualExprShifted(left[index].value, right[index].value, delta, depth)) {
            return false
          }
        }
        return true
      }
    }
  }
  let leftMap = OrderedMap<[UInt16], Expr>()
  for index in 0..<leftLen { leftMap.set(Array(left[index].name.utf16), left[index].value) }
  let rightMap = OrderedMap<[UInt16], Expr>()
  for index in 0..<rightLen { rightMap.set(Array(right[index].name.utf16), right[index].value) }
  if leftMap.size != rightMap.size { return false }
  for (name, value) in leftMap.entries {
    guard let other = rightMap.get(name) else { return false }
    if !(try isEqualExprShifted(value, other, delta, depth)) { return false }
  }
  return true
}

private func isEqualBounds(
  _ left: [ProofBound], _ right: [ProofBound], _ delta: Int, _ depth: Int
) throws -> Bool {
  if left.count != right.count { return false }
  for index in left.indices {
    let lb = left[index]
    let rb = right[index]
    if lb.level != rb.level { return false }
    switch (lb.domain, rb.domain) {
    case (.noDomain, .noDomain), (.ditto, .ditto):
      continue
    case (.domain(let lhs), .domain(let rhs)):
      if !(try isEqualExprShifted(lhs, rhs, delta, depth)) { return false }
    default:
      return false
    }
  }
  return true
}

private func isEqualSelectors(
  _ left: [ProofSelector], _ right: [ProofSelector], _ delta: Int, _ depth: Int
) throws -> Bool {
  if left.count != right.count { return false }
  for index in left.indices {
    switch (left[index], right[index]) {
    case (.down, .down), (.left, .left), (.right, .right), (.at, .at):
      continue
    case (.number(let lv), .number(let rv)):
      if lv != rv { return false }
    case (.instance(let la), .instance(let ra)):
      if !(try isEqualExprList(la, ra, delta, depth)) { return false }
    case (.label(let ll, let la), .label(let rl, let ra)):
      if try !ll.utf16.elementsEqual(rl.utf16) || !isEqualExprList(la, ra, delta, depth) {
        return false
      }
    default:
      return false
    }
  }
  return true
}

private func isEqualDefnShifted(
  _ left: Defn, _ right: Defn, _ delta: Int, _ depth: Int
) throws -> Bool {
  switch (left.core, right.core) {
  case (.operator(_, let lb, _), .operator(_, let rb, _)),
    (.bpragma(_, let lb, _), .bpragma(_, let rb, _)):
    return try isEqualExprShifted(lb, rb, delta, depth)
  case (.instance(_, let li), .instance(_, let ri)):
    if li.args.count != ri.args.count || !li.module.utf16.elementsEqual(ri.module.utf16) {
      return false
    }
    for index in li.args.indices {
      if !li.args[index].utf16.elementsEqual(ri.args[index].utf16) { return false }
    }
    let leftSubstitutions = li.substitutions.map { ProofField(name: $0.name, value: $0.expression) }
    let rightSubstitutions = ri.substitutions.map {
      ProofField(name: $0.name, value: $0.expression)
    }
    return try isEqualFields(leftSubstitutions, rightSubstitutions, delta, depth + li.args.count)
  default:
    return false
  }
}

func isEqualHypShifted(
  _ left: Hyp, _ right: Hyp, _ deltaRight: Int, _ depth: Int = 0
) throws -> Bool {
  switch (left.core, right.core) {
  case (.fresh(let lf), .fresh(let rf)):
    return try lf.level == rf.level
      && lf.shape == rf.shape
      && isEqualOptional(lf.domain, rf.domain, deltaRight, depth)
  case (.flex, .flex):
    return true
  case (.defn(let ld), .defn(let rd)):
    return try isEqualDefnShifted(ld.definition, rd.definition, deltaRight, depth)
      && ld.isLocal == rd.isLocal
  case (.fact(let lf), .fact(let rf)):
    return try isEqualExprShifted(lf.expression, rf.expression, deltaRight, depth)
  default:
    return false
  }
}

func isEqualHyp(_ left: Hyp, _ right: Hyp) throws -> Bool {
  try isEqualHypShifted(left, right, 0, 0)
}

private func isEqualSequentShifted(
  _ left: Sequent, _ right: Sequent, _ delta: Int, _ depth: Int
) throws -> Bool {
  let lc = left.context
  let rc = right.context
  if lc.count != rc.count { return false }
  for index in lc.indices {
    if !(try isEqualHypShifted(lc[index], rc[index], delta, depth + index)) { return false }
  }
  return try isEqualExprShifted(left.active, right.active, delta, depth + lc.count)
}

func isEqualExprShifted(
  _ left: Expr, _ right: Expr, _ deltaRight: Int, _ depth: Int = 0
) throws -> Bool {
  var lhs = left
  var rhs = right
  while case .parens(let inner, _) = lhs.core { lhs = inner }
  while case .parens(let inner, _) = rhs.core { rhs = inner }
  if deltaRight == 0 && lhs === rhs { return true }
  if deltaRight != 0, case .apply(let op, let args) = rhs.core,
    isLambdaOrApply(op) || args.isEmpty
  {
    return try isEqualExprShifted(lhs, shiftExpr(deltaRight, rhs), 0, depth)
  }
  switch (lhs.core, rhs.core) {
  case (.ix(let lIdx), .ix(let rIdx)):
    if rIdx > depth {
      let (shifted, overflow) = rIdx.addingReportingOverflow(deltaRight)
      return !overflow && lIdx == shifted
    }
    return lIdx == rIdx
  case (.opaque(let ln), .opaque(let rn)):
    return ln.utf16.elementsEqual(rn.utf16)
  case (.internal(let lb), .internal(let rb)):
    return lb == rb
  case (.lambda(let lp, let lb), .lambda(let rp, let rb)):
    return try lp.count == rp.count && isEqualExprShifted(lb, rb, deltaRight, depth + lp.count)
  case (.apply(let lo, let la), .apply(let ro, let ra)):
    return try la.count == ra.count
      && isEqualExprShifted(lo, ro, deltaRight, depth)
      && isEqualExprList(la, ra, deltaRight, depth)
  case (.sequent(let ls), .sequent(let rs)):
    return try isEqualSequentShifted(ls, rs, deltaRight, depth)
  case (.bang(let le, let ls), .bang(let re, let rs)):
    return try isEqualExprShifted(le, re, deltaRight, depth)
      && isEqualSelectors(ls, rs, deltaRight, depth)
  case (.with(let le, _), .with(let re, _)):
    return try isEqualExprShifted(le, re, deltaRight, depth)
  case (.letIn(let ld, let lb), .letIn(let rd, let rb)):
    if ld.count != rd.count { return false }
    for index in ld.indices {
      if !(try isEqualDefnShifted(ld[index], rd[index], deltaRight, depth + index)) {
        return false
      }
    }
    return try isEqualExprShifted(lb, rb, deltaRight, depth + ld.count)
  case (.ifThenElse(let lc, let lt, let le), .ifThenElse(let rc, let rt, let re)):
    return try isEqualExprShifted(lc, rc, deltaRight, depth)
      && isEqualExprShifted(lt, rt, deltaRight, depth)
      && isEqualExprShifted(le, re, deltaRight, depth)
  case (.list(let lb, let li), .list(let rb, let ri)):
    return try lb == rb && isEqualExprList(li, ri, deltaRight, depth)
  case (.quant(let lq, let lb, let lBody), .quant(let rq, let rb, let rBody)):
    return try lq == rq
      && isEqualBounds(lb, rb, deltaRight, depth)
      && isEqualExprShifted(lBody, rBody, deltaRight, depth + lb.count)
  case (.tquant(let lq, let ln, let lb), .tquant(let rq, let rn, let rb)):
    if lq != rq || ln.count != rn.count { return false }
    for index in ln.indices {
      if !ln[index].utf16.elementsEqual(rn[index].utf16) { return false }
    }
    return try isEqualExprShifted(lb, rb, deltaRight, depth + ln.count)
  case (.choose(_, let ld, let lb), .choose(_, let rd, let rb)):
    return try isEqualOptional(ld, rd, deltaRight, depth)
      && isEqualExprShifted(lb, rb, deltaRight, depth + 1)
  case (.setSt(_, let ld, let lb), .setSt(_, let rd, let rb)):
    return try isEqualExprShifted(ld, rd, deltaRight, depth)
      && isEqualExprShifted(lb, rb, deltaRight, depth + 1)
  case (.setOf(let le, let lb), .setOf(let re, let rb)):
    return try isEqualBounds(lb, rb, deltaRight, depth)
      && isEqualExprShifted(le, re, deltaRight, depth + lb.count)
  case (.setEnum(let le), .setEnum(let re)), (.tuple(let le), .tuple(let re)):
    return try isEqualExprList(le, re, deltaRight, depth)
  case (.arrow(let ld, let lr), .arrow(let rd, let rr)):
    return try isEqualExprShifted(ld, rd, deltaRight, depth)
      && isEqualExprShifted(lr, rr, deltaRight, depth)
  case (.fcn(let lb, let lBody), .fcn(let rb, let rBody)):
    return try isEqualBounds(lb, rb, deltaRight, depth)
      && isEqualExprShifted(lBody, rBody, deltaRight, depth + lb.count)
  case (.fcnApp(let lf, let la), .fcnApp(let rf, let ra)):
    return try la.count == ra.count
      && isEqualExprShifted(lf, rf, deltaRight, depth)
      && isEqualExprList(la, ra, deltaRight, depth)
  case (.product(let lf), .product(let rf)):
    return try isEqualExprList(lf, rf, deltaRight, depth)
  case (.rect(let lf), .rect(let rf)), (.record(let lf), .record(let rf)):
    return try isEqualFields(lf, rf, deltaRight, depth)
  case (.except(let lf, let ls), .except(let rf, let rs)):
    if try ls.count != rs.count || !isEqualExprShifted(lf, rf, deltaRight, depth) {
      return false
    }
    for index in ls.indices {
      let lSpec = ls[index]
      let rSpec = rs[index]
      if lSpec.trail.count != rSpec.trail.count { return false }
      for pointIndex in lSpec.trail.indices {
        switch (lSpec.trail[pointIndex], rSpec.trail[pointIndex]) {
        case (.dot(let lField), .dot(let rField)):
          if !lField.utf16.elementsEqual(rField.utf16) { return false }
        case (.apply(let lExpr), .apply(let rExpr)):
          if !(try isEqualExprShifted(lExpr, rExpr, deltaRight, depth)) { return false }
        default:
          return false
        }
      }
      if !(try isEqualExprShifted(lSpec.value, rSpec.value, deltaRight, depth)) { return false }
    }
    return true
  case (.dot(let le, let lf), .dot(let re, let rf)):
    return try lf.utf16.elementsEqual(rf.utf16) && isEqualExprShifted(le, re, deltaRight, depth)
  case (.sub(let lm, let la, let ls), .sub(let rm, let ra, let rs)),
    (.tsub(let lm, let la, let ls), .tsub(let rm, let ra, let rs)):
    return try lm == rm
      && isEqualExprShifted(la, ra, deltaRight, depth)
      && isEqualExprShifted(ls, rs, deltaRight, depth)
  case (.fair(let lf, let ls, let la), .fair(let rf, let rs, let ra)):
    return try lf == rf
      && isEqualExprShifted(ls, rs, deltaRight, depth)
      && isEqualExprShifted(la, ra, deltaRight, depth)
  // Deviation from tlapm: comparing only the first CASE arm can discharge a false obligation.
  case (.caseOf(let la, let lo), .caseOf(let ra, let ro)):
    if la.count != ra.count { return false }
    for index in la.indices {
      if try !isEqualExprShifted(la[index].condition, ra[index].condition, deltaRight, depth)
        || !isEqualExprShifted(la[index].body, ra[index].body, deltaRight, depth)
      {
        return false
      }
    }
    return try isEqualOptional(lo, ro, deltaRight, depth)
  case (.string(let lv), .string(let rv)):
    return lv.utf16.elementsEqual(rv.utf16)
  case (.num(let li, let lf), .num(let ri, let rf)):
    return li.utf16.elementsEqual(ri.utf16) && lf.utf16.elementsEqual(rf.utf16)
  case (.at(let lExcept), .at(let rExcept)):
    return lExcept == rExcept
  default:
    return false
  }
}

func isEqualExpr(_ left: Expr, _ right: Expr) throws -> Bool {
  try isEqualExprShifted(left, right, 0, 0)
}
