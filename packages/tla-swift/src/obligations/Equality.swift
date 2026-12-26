import Foundation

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
  guard let left, let right else { return left == nil && right == nil }
  return try isEqualExprShifted(left, right, delta, depth)
}

private func isEqualFields(
  _ left: [ObligationField], _ right: [ObligationField], _ delta: Int, _ depth: Int
) throws -> Bool {
  let leftLen = left.count
  let rightLen = right.count
  if leftLen <= 8 && rightLen <= 8 && leftLen == rightLen {
    var sameOrder = true
    for index in 0..<leftLen where left[index].name != right[index].name {
      sameOrder = false
      break
    }
    if sameOrder {
      var hasDuplicate = false
      for index in 0..<leftLen where !hasDuplicate {
        let name = left[index].name
        for other in (index + 1)..<leftLen where left[other].name == name {
          hasDuplicate = true
          break
        }
      }
      if !hasDuplicate {
        for index in 0..<leftLen {
          if !(try isEqualExprShifted(
            left[index].value, right[index].value, delta, depth))
          {
            return false
          }
        }
        return true
      }
    }
  }
  var leftMap: [String: Expr] = [:]
  for field in left { leftMap[field.name] = field.value }
  var rightMap: [String: Expr] = [:]
  for field in right { rightMap[field.name] = field.value }
  if leftMap.count != rightMap.count { return false }
  for (name, value) in leftMap {
    guard let other = rightMap[name] else { return false }
    if !(try isEqualExprShifted(value, other, delta, depth)) { return false }
  }
  return true
}

private func isEqualBounds(
  _ left: [ObligationBound], _ right: [ObligationBound], _ delta: Int, _ depth: Int
) throws -> Bool {
  if left.count != right.count { return false }
  for index in left.indices {
    let lb = left[index]
    let rb = right[index]
    if lb.level != rb.level { return false }
    switch (lb.domain, rb.domain) {
    case (.noDomain, .noDomain), (.ditto, .ditto):
      break
    case (.domain(let leftExpr), .domain(let rightExpr)):
      if !(try isEqualExprShifted(leftExpr, rightExpr, delta, depth)) { return false }
    default:
      return false
    }
  }
  return true
}

private func isEqualSelectors(
  _ left: [ObligationSelector], _ right: [ObligationSelector], _ delta: Int, _ depth: Int
) throws -> Bool {
  if left.count != right.count { return false }
  for index in left.indices {
    switch (left[index], right[index]) {
    case (.down, .down), (.left, .left), (.right, .right), (.at, .at):
      break
    case (.number(let l), .number(let r)):
      if l != r { return false }
    case (.instance(let l), .instance(let r)):
      if !(try isEqualExprList(l, r, delta, depth)) { return false }
    case (.label(let ll, let l), .label(let rl, let r)):
      if ll != rl { return false }
      if !(try isEqualExprList(l, r, delta, depth)) { return false }
    default:
      return false
    }
  }
  return true
}

private func isEqualDefnShifted(
  _ left: Defn, _ right: Defn, _ delta: Int, _ depth: Int
) throws -> Bool {
  switch (left.kind, right.kind) {
  case (.operator(_, let leftBody, _), .operator(_, let rightBody, _)):
    return try isEqualExprShifted(leftBody, rightBody, delta, depth)
  case (.bpragma(_, let leftBody, _), .bpragma(_, let rightBody, _)):
    return try isEqualExprShifted(leftBody, rightBody, delta, depth)
  case (.instance(_, let leftInstance), .instance(_, let rightInstance)):
    if leftInstance.args.count != rightInstance.args.count
      || leftInstance.module != rightInstance.module
    {
      return false
    }
    for index in leftInstance.args.indices
    where leftInstance.args[index] != rightInstance.args[index] {
      return false
    }
    let leftSubs = leftInstance.substitutions.map {
      ObligationField(name: $0.name, value: $0.expression)
    }
    let rightSubs = rightInstance.substitutions.map {
      ObligationField(name: $0.name, value: $0.expression)
    }
    return try isEqualFields(leftSubs, rightSubs, delta, depth + leftInstance.args.count)
  default:
    return false
  }
}

func isEqualHypShifted(_ left: Hyp, _ right: Hyp, _ deltaRight: Int, _ depth: Int = 0) throws
  -> Bool
{
  switch (left.kind, right.kind) {
  case (
    .fresh(let ll, let ls, let llevel, let ldomain, _),
    .fresh(let rl, let rs, let rlevel, let rdomain, _)
  ):
    _ = (ll, rl)
    if !(llevel == rlevel && ls == rs) { return false }
    return try isEqualOptional(ldomain, rdomain, deltaRight, depth)
  case (.flex, .flex):
    return true
  case (
    .defn(let ld, _, _, let lLocal, _),
    .defn(let rd, _, _, let rLocal, _)
  ):
    if !(try isEqualDefnShifted(ld, rd, deltaRight, depth)) { return false }
    return lLocal == rLocal
  case (.fact(let le, _, _, _), .fact(let re, _, _, _)):
    return try isEqualExprShifted(le, re, deltaRight, depth)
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
  let leftContext = left.context
  let rightContext = right.context
  if leftContext.count != rightContext.count { return false }
  for index in leftContext.indices {
    if !(try isEqualHypShifted(
      leftContext[index], rightContext[index], delta, depth + index))
    {
      return false
    }
  }
  return try isEqualExprShifted(left.active, right.active, delta, depth + leftContext.count)
}

private func expressionIsApplyLike(_ expression: Expr) -> Bool {
  switch expression.kind {
  case .lambda, .apply: return true
  default: return false
  }
}

func isEqualExprShifted(
  _ left: Expr, _ right: Expr, _ deltaRight: Int, _ depth: Int = 0
) throws -> Bool {
  var left = left
  var right = right
  while case .parens(let inner, _) = left.kind { left = inner }
  while case .parens(let inner, _) = right.kind { right = inner }
  if deltaRight == 0 && left === right { return true }
  if deltaRight != 0, case .apply(let operatorExpr, let args) = right.kind,
    expressionIsApplyLike(operatorExpr) || args.isEmpty
  {
    let shifted = try shiftExpr(deltaRight, right)
    return try isEqualExprShifted(left, shifted, 0, depth)
  }
  switch left.kind {
  case .parens:
    return false
  case .ix(let leftIndex):
    guard case .ix(let rightIndex) = right.kind else { return false }
    return leftIndex == (rightIndex > depth ? rightIndex + deltaRight : rightIndex)
  case .opaque(let name):
    guard case .opaque(let otherName) = right.kind else { return false }
    return name == otherName
  case .internal(let builtin):
    guard case .internal(let otherBuiltin) = right.kind else { return false }
    return builtin == otherBuiltin
  case .lambda(let params, let body):
    guard case .lambda(let otherParams, let otherBody) = right.kind else { return false }
    if !(params.count == otherParams.count) { return false }
    return try isEqualExprShifted(body, otherBody, deltaRight, depth + params.count)
  case .apply(let operatorExpr, let args):
    guard case .apply(let otherOperator, let otherArgs) = right.kind else { return false }
    if !(args.count == otherArgs.count) { return false }
    if !(try isEqualExprShifted(operatorExpr, otherOperator, deltaRight, depth)) { return false }
    return try isEqualExprList(args, otherArgs, deltaRight, depth)
  case .sequent(let sequent):
    guard case .sequent(let otherSequent) = right.kind else { return false }
    return try isEqualSequentShifted(sequent, otherSequent, deltaRight, depth)
  case .bang(let expression, let selectors):
    guard case .bang(let otherExpression, let otherSelectors) = right.kind else { return false }
    if !(try isEqualExprShifted(expression, otherExpression, deltaRight, depth)) { return false }
    return try isEqualSelectors(selectors, otherSelectors, deltaRight, depth)
  case .with(let expression, _):
    guard case .with(let otherExpression, _) = right.kind else { return false }
    return try isEqualExprShifted(expression, otherExpression, deltaRight, depth)
  case .letExpr(let definitions, let body):
    guard case .letExpr(let otherDefinitions, let otherBody) = right.kind else { return false }
    if definitions.count != otherDefinitions.count { return false }
    for index in definitions.indices {
      if !(try isEqualDefnShifted(
        definitions[index], otherDefinitions[index], deltaRight, depth + index))
      {
        return false
      }
    }
    return try isEqualExprShifted(body, otherBody, deltaRight, depth + definitions.count)
  case .ifExpr(let condition, let consequent, let alternative):
    guard case .ifExpr(let otherCondition, let otherConsequent, let otherAlternative) = right.kind
    else { return false }
    if !(try isEqualExprShifted(condition, otherCondition, deltaRight, depth)) { return false }
    if !(try isEqualExprShifted(consequent, otherConsequent, deltaRight, depth)) { return false }
    return try isEqualExprShifted(alternative, otherAlternative, deltaRight, depth)
  case .list(let bullet, let items):
    guard case .list(let otherBullet, let otherItems) = right.kind else { return false }
    if !(bullet == otherBullet) { return false }
    return try isEqualExprList(items, otherItems, deltaRight, depth)
  case .quant(let quantifier, let bounds, let body):
    guard case .quant(let otherQuantifier, let otherBounds, let otherBody) = right.kind else {
      return false
    }
    if !(quantifier == otherQuantifier) { return false }
    if !(try isEqualBounds(bounds, otherBounds, deltaRight, depth)) { return false }
    return try isEqualExprShifted(body, otherBody, deltaRight, depth + bounds.count)
  case .tquant(let quantifier, let names, let body):
    guard case .tquant(let otherQuantifier, let otherNames, let otherBody) = right.kind else {
      return false
    }
    if quantifier != otherQuantifier || names.count != otherNames.count { return false }
    for index in names.indices where names[index] != otherNames[index] { return false }
    return try isEqualExprShifted(body, otherBody, deltaRight, depth + names.count)
  case .choose(let name, let domain, let body):
    guard case .choose(_, let otherDomain, let otherBody) = right.kind else { return false }
    _ = name
    if !(try isEqualOptional(domain, otherDomain, deltaRight, depth)) { return false }
    return try isEqualExprShifted(body, otherBody, deltaRight, depth + 1)
  case .setSt(let name, let domain, let body):
    guard case .setSt(_, let otherDomain, let otherBody) = right.kind else { return false }
    _ = name
    if !(try isEqualExprShifted(domain, otherDomain, deltaRight, depth)) { return false }
    return try isEqualExprShifted(body, otherBody, deltaRight, depth + 1)
  case .setOf(let element, let bounds):
    guard case .setOf(let otherElement, let otherBounds) = right.kind else { return false }
    if !(try isEqualBounds(bounds, otherBounds, deltaRight, depth)) { return false }
    return try isEqualExprShifted(element, otherElement, deltaRight, depth + bounds.count)
  case .setEnum(let elements):
    guard case .setEnum(let otherElements) = right.kind else { return false }
    return try isEqualExprList(elements, otherElements, deltaRight, depth)
  case .tuple(let elements):
    guard case .tuple(let otherElements) = right.kind else { return false }
    return try isEqualExprList(elements, otherElements, deltaRight, depth)
  case .arrow(let domain, let range):
    guard case .arrow(let otherDomain, let otherRange) = right.kind else { return false }
    if !(try isEqualExprShifted(domain, otherDomain, deltaRight, depth)) { return false }
    return try isEqualExprShifted(range, otherRange, deltaRight, depth)
  case .fcn(let bounds, let body):
    guard case .fcn(let otherBounds, let otherBody) = right.kind else { return false }
    if !(try isEqualBounds(bounds, otherBounds, deltaRight, depth)) { return false }
    return try isEqualExprShifted(body, otherBody, deltaRight, depth + bounds.count)
  case .fcnApp(let function, let args):
    guard case .fcnApp(let otherFunction, let otherArgs) = right.kind else { return false }
    if !(args.count == otherArgs.count) { return false }
    if !(try isEqualExprShifted(function, otherFunction, deltaRight, depth)) { return false }
    return try isEqualExprList(args, otherArgs, deltaRight, depth)
  case .product(let factors):
    guard case .product(let otherFactors) = right.kind else { return false }
    return try isEqualExprList(factors, otherFactors, deltaRight, depth)
  case .rect(let fields):
    guard case .rect(let otherFields) = right.kind else { return false }
    return try isEqualFields(fields, otherFields, deltaRight, depth)
  case .record(let fields):
    guard case .record(let otherFields) = right.kind else { return false }
    return try isEqualFields(fields, otherFields, deltaRight, depth)
  case .except(let function, let specs):
    guard case .except(let otherFunction, let otherSpecs) = right.kind else { return false }
    if specs.count != otherSpecs.count { return false }
    if !(try isEqualExprShifted(function, otherFunction, deltaRight, depth)) { return false }
    for index in specs.indices {
      let leftSpec = specs[index]
      let rightSpec = otherSpecs[index]
      if leftSpec.trail.count != rightSpec.trail.count { return false }
      for pointIndex in leftSpec.trail.indices {
        switch (leftSpec.trail[pointIndex], rightSpec.trail[pointIndex]) {
        case (.dot(let leftField), .dot(let rightField)):
          if leftField != rightField { return false }
        case (.apply(let leftExpr), .apply(let rightExpr)):
          if !(try isEqualExprShifted(leftExpr, rightExpr, deltaRight, depth)) { return false }
        default:
          return false
        }
      }
      if !(try isEqualExprShifted(leftSpec.value, rightSpec.value, deltaRight, depth)) {
        return false
      }
    }
    return true
  case .dot(let expression, let field):
    guard case .dot(let otherExpression, let otherField) = right.kind else { return false }
    if !(field == otherField) { return false }
    return try isEqualExprShifted(expression, otherExpression, deltaRight, depth)
  case .sub(let modal, let action, let subscriptExpr):
    guard case .sub(let otherModal, let otherAction, let otherSubscript) = right.kind else {
      return false
    }
    if !(modal == otherModal) { return false }
    if !(try isEqualExprShifted(action, otherAction, deltaRight, depth)) { return false }
    return try isEqualExprShifted(subscriptExpr, otherSubscript, deltaRight, depth)
  case .tsub(let modal, let action, let subscriptExpr):
    guard case .tsub(let otherModal, let otherAction, let otherSubscript) = right.kind else {
      return false
    }
    if !(modal == otherModal) { return false }
    if !(try isEqualExprShifted(action, otherAction, deltaRight, depth)) { return false }
    return try isEqualExprShifted(subscriptExpr, otherSubscript, deltaRight, depth)
  case .fair(let fairness, let subscriptExpr, let action):
    guard case .fair(let otherFairness, let otherSubscript, let otherAction) = right.kind else {
      return false
    }
    if !(fairness == otherFairness) { return false }
    if !(try isEqualExprShifted(subscriptExpr, otherSubscript, deltaRight, depth)) { return false }
    return try isEqualExprShifted(action, otherAction, deltaRight, depth)
  case .caseExpr(let arms, let other):
    guard case .caseExpr(let otherArms, let otherOther) = right.kind else { return false }
    if arms.count != otherArms.count { return false }
    for index in arms.indices {
      if !(try isEqualExprShifted(
        arms[index].condition, otherArms[index].condition, deltaRight, depth))
      {
        return false
      }
      if !(try isEqualExprShifted(
        arms[index].body, otherArms[index].body, deltaRight, depth))
      {
        return false
      }
    }
    return try isEqualOptional(other, otherOther, deltaRight, depth)
  case .string(let value):
    guard case .string(let otherValue) = right.kind else { return false }
    return value == otherValue
  case .num(let integer, let fraction):
    guard case .num(let otherInteger, let otherFraction) = right.kind else { return false }
    return integer == otherInteger && fraction == otherFraction
  case .at(let isExcept):
    guard case .at(let otherIsExcept) = right.kind else { return false }
    return isExcept == otherIsExcept
  }
}

func isEqualExpr(_ left: Expr, _ right: Expr) throws -> Bool {
  try isEqualExprShifted(left, right, 0, 0)
}
