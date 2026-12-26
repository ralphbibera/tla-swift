import Foundation

private let EMPTY_PARAMS: Set<String> = []
private let EMPTY_WEIGHTS: [Bool] = []

private func makeStaticInfo(_ level: Int, _ arity: Int) -> LevelInfo {
  LevelInfo(
    level: level,
    weights: arity == 0 ? EMPTY_WEIGHTS : Array(repeating: true, count: arity),
    params: EMPTY_PARAMS)
}

private let STATIC_INFOS: [[LevelInfo]] = (0...3).map { level in
  (0...3).map { arity in makeStaticInfo(level, arity) }
}

private func getInfo(_ level: Int, _ arity: Int = 0) -> LevelInfo {
  if level >= 0 && level <= 3 && arity >= 0 && arity <= 3 {
    return STATIC_INFOS[level][arity]
  }
  return LevelInfo(
    level: level,
    weights: arity == 0 ? EMPTY_WEIGHTS : Array(repeating: true, count: arity),
    params: EMPTY_PARAMS)
}

private let BUILTIN_LEVELS: [ObligationBuiltin: (Int, Int)] = [
  .true: (0, 0), .false: (0, 0), .implies: (0, 2), .equiv: (0, 2), .conj: (0, 2),
  .disj: (0, 2), .neg: (0, 1), .eq: (0, 2), .neq: (0, 2), .string: (0, 0),
  .boolean: (0, 0), .subset: (0, 1), .union: (0, 1), .domain: (0, 1), .subseteq: (0, 2),
  .mem: (0, 2), .notmem: (0, 2), .setminus: (0, 2), .cap: (0, 2), .cup: (0, 2),
  .actplus: (3, 2), .boxTrue: (3, 1), .boxFalse: (3, 1), .diamond: (3, 1), .prime: (2, 1),
  .strongPrime: (2, 1), .enabled: (1, 1), .unchanged: (2, 1), .leadsto: (3, 2),
  .cdot: (2, 2), .nat: (0, 0), .int: (0, 0), .real: (0, 0), .infinity: (0, 0),
  .plus: (0, 2), .minus: (0, 2), .times: (0, 2), .ratio: (0, 2), .quotient: (0, 2),
  .remainder: (0, 2), .exp: (0, 2), .divides: (0, 2), .lteq: (0, 2), .lt: (0, 2),
  .gteq: (0, 2), .gt: (0, 2), .range: (0, 2), .uminus: (0, 1), .seq: (0, 1),
  .len: (0, 1), .bseq: (0, 2), .cat: (0, 2), .append: (0, 2), .head: (0, 1),
  .tail: (0, 1), .subseq: (0, 3), .selectSeq: (0, 2), .oneArg: (0, 2), .extend: (0, 2),
  .print: (0, 2), .printT: (0, 1), .assert: (0, 2), .javaTime: (0, 0), .tlcGet: (0, 1),
  .tlcSet: (0, 2), .permutations: (0, 1), .sortSeq: (0, 2), .randomElement: (0, 1),
  .any: (0, 0), .toString: (0, 1), .unprimable: (0, 1),
]

func levelNumber(_ level: ObligationLevel) -> Int {
  switch level {
  case .constant: return 0
  case .state: return 1
  case .action: return 2
  case .temporal: return 3
  case .unknown: return 0
  }
}

private final class LevelParamSet {
  var names: Set<String> = []
  func add(_ name: String) { names.insert(name) }
}

var levelScanFlags = 0

func resetLevelScanFlags() {
  levelScanFlags = 0
}

let LEVEL_STATIC_ZERO = STATIC_INFOS[0][0]

let LEVEL_FLAG_SUB = 1
let LEVEL_FLAG_UNCHANGED = 2
let LEVEL_FLAG_COMMUTE = 4
let LEVEL_FLAG_BINDER = 8
let LEVEL_FLAG_COALESCE = 16
let LEVEL_FLAG_LET_OR_SEQ = 32
let LEVEL_FLAG_EXCEPT = 64
let LEVEL_FLAG_LET = 128

private let ANON_FRESH_BY_LEVEL: [Hyp] = [
  getFresh("", .constant),
  getFresh("", .state),
  getFresh("", .action),
  getFresh("", .temporal),
]

private var localLevelStack: [Int] = []

private func flushLocalLevels(_ scope: ObligationScope?, _ baseDepth: Int) -> ObligationScope? {
  var current = scope
  if baseDepth < localLevelStack.count {
    for index in baseDepth..<localLevelStack.count {
      current = adjoin(current, ANON_FRESH_BY_LEVEL[localLevelStack[index]])
    }
  }
  return current
}

private func getHypLevel(_ scope: ObligationScope) throws -> LevelInfo {
  if let existing = scope.hypLevel { return existing }
  let hyp = scope.hyp
  let info: LevelInfo
  switch hyp.kind {
  case .flex:
    info = getInfo(1)
  case .fresh(_, let shape, let level, _, _):
    info = getInfo(levelNumber(level), shape)
  case .defn(let definition, _, _, _, _):
    if case .recursive(_, let shape) = definition.kind {
      info = getInfo(levelNumber(.constant), shape)
    } else {
      guard let body = definition.body else { throw TlapmBugError() }
      info = try getLevelInfo(scope.rest, body)
    }
  case .fact(let expression, _, _, _):
    info = getInfo(try getLevelOnly(scope.rest, expression, nil))
  }
  scope.hypLevel = info
  return info
}

private func getLevelOnly(
  _ scope: ObligationScope?, _ expression: Expr, _ paramsOut: LevelParamSet?,
  _ localBase: Int? = nil
) throws -> Int {
  let base = localBase ?? localLevelStack.count
  switch expression.kind {
  case .ix(let index):
    let localCount = localLevelStack.count - base
    if index <= localCount {
      return localLevelStack[localLevelStack.count - index]
    }
    guard let hypScope = getScopeAt(scope, index - 1 - localCount) else {
      throw TlapmBugError()
    }
    if let paramsOut, case .fresh(let name, _, _, _, _) = hypScope.hyp.kind {
      paramsOut.add(name)
    }
    let info = try getHypLevel(hypScope)
    if let paramsOut {
      for name in info.params { paramsOut.add(name) }
    }
    return info.level
  case .internal(let builtin):
    guard let entry = BUILTIN_LEVELS[builtin] else { throw TlapmBugError() }
    return entry.0
  case .opaque, .string, .num:
    return 0
  case .lambda:
    levelScanFlags |= LEVEL_FLAG_BINDER
    let fullScope = localLevelStack.count > base ? flushLocalLevels(scope, base) : scope
    let info = try getLevelInfo(fullScope, expression)
    if let paramsOut {
      for name in info.params { paramsOut.add(name) }
    }
    return info.level
  case .apply(let operatorExpr, let args):
    return try getLevelOnlyApply(
      scope, expression, operatorExpr, args, paramsOut, base)
  case .sequent(let sequent):
    levelScanFlags |= LEVEL_FLAG_BINDER | LEVEL_FLAG_LET_OR_SEQ
    let fullScope = localLevelStack.count > base ? flushLocalLevels(scope, base) : scope
    let context = try getContextLevel(fullScope, sequent.context)
    let activeLevel = try getLevelOnly(context.scope, sequent.active, nil)
    return activeLevel > context.level ? activeLevel : context.level
  case .with(let inner, _), .dot(let inner, _), .parens(let inner, _):
    return try getLevelOnly(scope, inner, paramsOut, base)
  case .letExpr(let definitions, let body):
    levelScanFlags |=
      LEVEL_FLAG_SUB | LEVEL_FLAG_UNCHANGED | LEVEL_FLAG_COMMUTE | LEVEL_FLAG_BINDER
      | LEVEL_FLAG_COALESCE | LEVEL_FLAG_LET_OR_SEQ | LEVEL_FLAG_LET
    let fullScope = localLevelStack.count > base ? flushLocalLevels(scope, base) : scope
    return try getLevelOnly(
      adjoinAll(fullScope, definitions.map(getLocalDefn)), body, paramsOut)
  case .ifExpr(let condition, let consequent, let alternative):
    let c = try getLevelOnly(scope, condition, paramsOut, base)
    let t = try getLevelOnly(scope, consequent, paramsOut, base)
    let e = try getLevelOnly(scope, alternative, paramsOut, base)
    return c > t ? (c > e ? c : e) : t > e ? t : e
  case .list(let bullet, let items):
    _ = bullet
    var level = 0
    for item in items {
      let itemLevel = try getLevelOnly(scope, item, paramsOut, base)
      if itemLevel > level { level = itemLevel }
    }
    return level
  case .quant(let quantifier, let bounds, let body):
    _ = quantifier
    return try getLevelOnlyBounds(scope, bounds, body, paramsOut, base)
  case .fcn(let bounds, let body):
    return try getLevelOnlyBounds(scope, bounds, body, paramsOut, base)
  case .setOf(let element, let bounds):
    return try getLevelOnlySetOf(scope, element, bounds, paramsOut, base)
  case .tquant(let quantifier, let names, let body):
    _ = quantifier
    levelScanFlags |= LEVEL_FLAG_BINDER
    let savedLen = localLevelStack.count
    defer { restoreLocalLevels(savedLen) }
    for _ in names { localLevelStack.append(1) }
    _ = try getLevelOnly(scope, body, nil, base)
    return 3
  case .choose(let name, let domain, let body):
    return try getLevelOnlyBounded(scope, name, domain, body, paramsOut, base)
  case .setSt(let name, let domain, let body):
    return try getLevelOnlyBounded(scope, name, Optional(domain), body, paramsOut, base)
  case .setEnum(let elements):
    var level = 0
    for element in elements {
      let el = try getLevelOnly(scope, element, paramsOut, base)
      if el > level { level = el }
    }
    return level
  case .tuple(let elements):
    var level = 0
    for element in elements {
      let el = try getLevelOnly(scope, element, paramsOut, base)
      if el > level { level = el }
    }
    return level
  case .product(let factors):
    var level = 0
    for factor in factors {
      let fl = try getLevelOnly(scope, factor, paramsOut, base)
      if fl > level { level = fl }
    }
    return level
  case .fcnApp(let function, let args):
    var level = try getLevelOnly(scope, function, paramsOut, base)
    for argument in args {
      let al = try getLevelOnly(scope, argument, paramsOut, base)
      if al > level { level = al }
    }
    return level
  case .arrow(let domain, let range):
    let d = try getLevelOnly(scope, domain, paramsOut, base)
    let r = try getLevelOnly(scope, range, paramsOut, base)
    return d > r ? d : r
  case .rect(let fields), .record(let fields):
    var level = 0
    for field in fields {
      let fl = try getLevelOnly(scope, field.value, paramsOut, base)
      if fl > level { level = fl }
    }
    return level
  case .except(let function, let specs):
    levelScanFlags |= LEVEL_FLAG_EXCEPT
    var level = try getLevelOnly(scope, function, paramsOut, base)
    for spec in specs {
      for point in spec.trail {
        if case .apply(let pointExpr) = point {
          let pl = try getLevelOnly(scope, pointExpr, paramsOut, base)
          if pl > level { level = pl }
        }
      }
      let vl = try getLevelOnly(scope, spec.value, paramsOut, base)
      if vl > level { level = vl }
    }
    return level
  case .sub(let modal, let action, let subscriptExpr):
    _ = modal
    levelScanFlags |= LEVEL_FLAG_SUB | LEVEL_FLAG_COALESCE
    _ = try getLevelOnly(scope, action, paramsOut, base)
    _ = try getLevelOnly(scope, subscriptExpr, paramsOut, base)
    return 2
  case .tsub(let modal, let action, let subscriptExpr):
    _ = modal
    levelScanFlags |= LEVEL_FLAG_SUB | LEVEL_FLAG_COALESCE
    _ = try getLevelOnly(scope, action, nil, base)
    _ = try getLevelOnly(scope, subscriptExpr, nil, base)
    return 3
  case .fair(let fairness, let subscriptExpr, let action):
    _ = fairness
    _ = try getLevelOnly(scope, action, nil, base)
    _ = try getLevelOnly(scope, subscriptExpr, nil, base)
    return 3
  case .caseExpr(let arms, let other):
    var level = 0
    for arm in arms {
      let cl = try getLevelOnly(scope, arm.condition, paramsOut, base)
      if cl > level { level = cl }
      let bl = try getLevelOnly(scope, arm.body, paramsOut, base)
      if bl > level { level = bl }
    }
    if let other {
      let ol = try getLevelOnly(scope, other, paramsOut, base)
      if ol > level { level = ol }
    }
    return level
  case .bang, .at:
    throw TlapmBugError()
  }
}

private func restoreLocalLevels(_ target: Int) {
  if localLevelStack.count > target {
    localLevelStack.removeLast(localLevelStack.count - target)
  }
}

private func getLevelOnlyBounds(
  _ scope: ObligationScope?, _ bounds: [ObligationBound], _ body: Expr,
  _ paramsOut: LevelParamSet?, _ base: Int
) throws -> Int {
  levelScanFlags |= LEVEL_FLAG_BINDER
  var level = 0
  if paramsOut == nil {
    let savedLen = localLevelStack.count
    defer { restoreLocalLevels(savedLen) }
    for bound in bounds {
      if case .domain(let domain) = bound.domain {
        let d = try getLevelOnly(scope, domain, nil, base)
        if d > level { level = d }
      }
    }
    for bound in bounds { localLevelStack.append(levelNumber(bound.level)) }
    let b = try getLevelOnly(scope, body, nil, base)
    return b > level ? b : level
  }
  var innerScope = localLevelStack.count > base ? flushLocalLevels(scope, base) : scope
  for bound in bounds {
    if case .domain(let domain) = bound.domain {
      let d = try getLevelOnly(scope, domain, paramsOut, base)
      if d > level { level = d }
    }
    innerScope = adjoin(innerScope, getBoundFresh(bound))
  }
  let b = try getLevelOnly(innerScope, body, paramsOut)
  return b > level ? b : level
}

private func getLevelOnlySetOf(
  _ scope: ObligationScope?, _ element: Expr, _ bounds: [ObligationBound],
  _ paramsOut: LevelParamSet?, _ base: Int
) throws -> Int {
  levelScanFlags |= LEVEL_FLAG_BINDER
  var level = 0
  if paramsOut == nil {
    let savedLen = localLevelStack.count
    defer { restoreLocalLevels(savedLen) }
    for bound in bounds {
      if case .domain(let domain) = bound.domain {
        let d = try getLevelOnly(scope, domain, nil, base)
        if d > level { level = d }
      }
    }
    for bound in bounds { localLevelStack.append(levelNumber(bound.level)) }
    let e = try getLevelOnly(scope, element, nil, base)
    return e > level ? e : level
  }
  var innerScope = localLevelStack.count > base ? flushLocalLevels(scope, base) : scope
  for bound in bounds {
    if case .domain(let domain) = bound.domain {
      let d = try getLevelOnly(scope, domain, paramsOut, base)
      if d > level { level = d }
    }
    innerScope = adjoin(innerScope, getBoundFresh(bound))
  }
  let e = try getLevelOnly(innerScope, element, paramsOut)
  return e > level ? e : level
}

private func getLevelOnlyBounded(
  _ scope: ObligationScope?, _ name: String, _ domain: Expr?, _ body: Expr,
  _ paramsOut: LevelParamSet?, _ base: Int
) throws -> Int {
  levelScanFlags |= LEVEL_FLAG_BINDER
  let d: Int
  if let domain {
    d = try getLevelOnly(scope, domain, paramsOut, base)
  } else {
    d = 0
  }
  if paramsOut == nil {
    let savedLen = localLevelStack.count
    defer { restoreLocalLevels(savedLen) }
    localLevelStack.append(0)
    let b = try getLevelOnly(scope, body, nil, base)
    return b > d ? b : d
  }
  let fullScope = localLevelStack.count > base ? flushLocalLevels(scope, base) : scope
  let hyp: Hyp
  if let domain {
    hyp = getBoundedFresh(name, domain)
  } else {
    hyp = getFresh(name, .constant)
  }
  let b = try getLevelOnly(adjoin(fullScope, hyp), body, paramsOut)
  return b > d ? b : d
}

private func getLevelOnlyApply(
  _ scope: ObligationScope?, _ expression: Expr, _ operatorExpr: Expr, _ args: [Expr],
  _ paramsOut: LevelParamSet?, _ base: Int
) throws -> Int {
  if isBuiltinApply(operatorExpr, .prime),
    case .apply(_, let primeArgs) = operatorExpr.kind, primeArgs.count == 1
  {
    levelScanFlags |= LEVEL_FLAG_COMMUTE | LEVEL_FLAG_COALESCE
    let rewritten = Expr(
      .apply(primeArgs[0], args), location: expression.location, isAtomic: expression.isAtomic)
    return try getLevelOnly(scope, rewritten, paramsOut, base)
  }
  if case .opaque = operatorExpr.kind {
    var level = 0
    for argument in args {
      let argLevel = try getLevelOnly(scope, argument, paramsOut, base)
      if argLevel > level { level = argLevel }
    }
    return level
  }
  if case .internal(let builtin) = operatorExpr.kind {
    if args.count == 1 {
      let argument = args[0]
      if builtin == .prime || builtin == .strongPrime {
        levelScanFlags |=
          builtin == .prime ? LEVEL_FLAG_COMMUTE | LEVEL_FLAG_COALESCE : LEVEL_FLAG_COALESCE
        if try getLevelOnly(scope, argument, nil, base) > 1 { throw TlapmBugError() }
        return 2
      }
      if builtin == .enabled {
        levelScanFlags |= LEVEL_FLAG_COALESCE
        if try getLevelOnly(scope, argument, nil, base) > 2 { throw TlapmBugError() }
        return 1
      }
      if builtin == .unchanged {
        levelScanFlags |= LEVEL_FLAG_UNCHANGED | LEVEL_FLAG_COALESCE
        if try getLevelOnly(scope, argument, paramsOut, base) > 1 { throw TlapmBugError() }
        return 2
      }
      if builtin == .boxTrue || builtin == .diamond {
        levelScanFlags |= LEVEL_FLAG_COMMUTE | LEVEL_FLAG_COALESCE
      } else if builtin == .boxFalse {
        levelScanFlags |= LEVEL_FLAG_COALESCE
      }
    }
    if builtin == .cdot {
      levelScanFlags |= LEVEL_FLAG_COALESCE
      for argument in args {
        _ = try getLevelOnly(scope, argument, nil, base)
      }
      return 2
    }
    if builtin == .leadsto {
      levelScanFlags |= LEVEL_FLAG_COALESCE
      for argument in args {
        _ = try getLevelOnly(scope, argument, nil, base)
      }
      return 3
    }
    guard let entry = BUILTIN_LEVELS[builtin] else { throw TlapmBugError() }
    if entry.1 != args.count {
      throw TlaProofError(
        "Invalid number of arguments", failure: "Expr.Levels: ARITY",
        locus: expression.location)
    }
    var level = entry.0
    for argument in args {
      let argLevel = try getLevelOnly(scope, argument, paramsOut, base)
      if argLevel > level { level = argLevel }
    }
    return level
  }
  var opInfo: LevelInfo
  if case .ix(let operatorIndex) = operatorExpr.kind {
    let localCount = localLevelStack.count - base
    if operatorIndex <= localCount {
      let lv = localLevelStack[localLevelStack.count - operatorIndex]
      if lv != 0 { levelScanFlags |= LEVEL_FLAG_COALESCE }
      opInfo = getInfo(lv, 0)
    } else {
      guard let hypScope = getScopeAt(scope, operatorIndex - 1 - localCount) else {
        throw TlapmBugError()
      }
      let hyp = hypScope.hyp
      switch hyp.kind {
      case .flex:
        break
      case .fresh(_, _, let level, _, _):
        if level != .constant { levelScanFlags |= LEVEL_FLAG_COALESCE }
      default:
        levelScanFlags |= LEVEL_FLAG_COALESCE
      }
      if let paramsOut, case .fresh(let name, _, _, _, _) = hyp.kind {
        paramsOut.add(name)
      }
      opInfo = try getHypLevel(hypScope)
    }
  } else {
    let fullScope = localLevelStack.count > base ? flushLocalLevels(scope, base) : scope
    opInfo = try getLevelInfo(fullScope, operatorExpr)
  }
  let weights = opInfo.weights
  if weights.count != args.count {
    throw TlaProofError(
      "Invalid number of arguments", failure: "Expr.Levels: ARITY",
      locus: expression.location)
  }
  var level = opInfo.level
  if let paramsOut {
    for name in opInfo.params { paramsOut.add(name) }
  }
  for index in args.indices {
    let argLevel = try getLevelOnly(scope, args[index], weights[index] ? paramsOut : nil, base)
    if weights[index] && argLevel > level { level = argLevel }
  }
  return level
}

func checkHypLevel(_ scope: ObligationScope) throws -> Int {
  try getHypLevel(scope).level
}

func getExprLevel(_ scope: ObligationScope?, _ expression: Expr) throws -> Int {
  try getLevelOnly(scope, expression, nil)
}

func getContextLevel(_ scope: ObligationScope?, _ hyps: [Hyp]) throws
  -> (scope: ObligationScope?, level: Int)
{
  var current = scope
  var maxLevel = 0
  for hyp in hyps {
    if case .fresh(_, _, _, let domain, _) = hyp.kind, domain != nil {
      levelScanFlags |=
        LEVEL_FLAG_SUB | LEVEL_FLAG_UNCHANGED | LEVEL_FLAG_COMMUTE | LEVEL_FLAG_COALESCE
    }
    current = adjoin(current, hyp)
    guard let currentScope = current else { continue }
    let level = try getHypLevel(currentScope).level
    if level > maxLevel { maxLevel = level }
  }
  return (current, maxLevel)
}

func getLevelInfo(_ scope: ObligationScope?, _ expression: Expr) throws -> LevelInfo {
  if case .lambda(let params, let body) = expression.kind {
    levelScanFlags |= LEVEL_FLAG_BINDER
    let bodyParams = LevelParamSet()
    let level = try getLevelOnly(
      adjoinAll(scope, params.map(getParamFresh)), body, bodyParams)
    if bodyParams.names.isEmpty {
      return LevelInfo(
        level: level, weights: Array(repeating: false, count: params.count), params: EMPTY_PARAMS)
    }
    var weights: [Bool] = []
    var remaining = bodyParams.names
    for param in params {
      weights.append(remaining.contains(param.name))
      remaining.remove(param.name)
    }
    return LevelInfo(
      level: level, weights: weights, params: remaining.isEmpty ? EMPTY_PARAMS : remaining)
  }
  if case .ix(let index) = expression.kind {
    guard let hypScope = getScopeAt(scope, index - 1) else { throw TlapmBugError() }
    return try getHypLevel(hypScope)
  }
  if case .internal(let builtin) = expression.kind {
    guard let entry = BUILTIN_LEVELS[builtin] else { throw TlapmBugError() }
    return getInfo(entry.0, entry.1)
  }
  return getInfo(try getLevelOnly(scope, expression, nil))
}

private func makeFlatScope(
  _ hyps: [Hyp], _ infos: [LevelInfo], _ hypCount: Int
) -> ObligationScope? {
  var scope: ObligationScope?
  for index in 0..<hypCount {
    let node = adjoin(scope, hyps[index])
    if index < infos.count { node.hypLevel = infos[index] }
    scope = node
  }
  return scope
}

func getHypLevelInfoFlat(
  _ hyps: [Hyp], _ infos: [LevelInfo], _ hypCount: Int, _ hyp: Hyp
) throws -> LevelInfo {
  let scope = makeFlatScope(hyps, infos, hypCount)
  switch hyp.kind {
  case .flex:
    return STATIC_INFOS[1][0]
  case .fresh(_, let shape, let level, _, _):
    return getInfo(levelNumber(level), shape)
  case .defn(let definition, _, _, _, _):
    if case .recursive(_, let shape) = definition.kind {
      return getInfo(levelNumber(.constant), shape)
    }
    guard let body = definition.body else { throw TlapmBugError() }
    return try getLevelInfo(scope, body)
  case .fact(let expression, _, _, _):
    return getInfo(try getLevelOnly(scope, expression, nil))
  }
}

func getExprLevelFlat(
  _ hyps: [Hyp], _ infos: [LevelInfo], _ hypCount: Int, _ expression: Expr
) throws -> Int {
  try getLevelOnly(makeFlatScope(hyps, infos, hypCount), expression, nil)
}
