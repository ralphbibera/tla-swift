/// tla-ts src/obligations/levels.ts

let obligationEmptyParams: Set<String> = []
private let emptyWeights: [Bool] = []

private func makeStaticInfo(_ level: Int, _ arity: Int) -> LevelInfo {
  LevelInfo(
    level: level,
    weights: arity == 0 ? emptyWeights : Array(repeating: true, count: arity),
    params: obligationEmptyParams)
}

nonisolated(unsafe) let staticInfos: [[LevelInfo]] = [
  [makeStaticInfo(0, 0), makeStaticInfo(0, 1), makeStaticInfo(0, 2), makeStaticInfo(0, 3)],
  [makeStaticInfo(1, 0), makeStaticInfo(1, 1), makeStaticInfo(1, 2), makeStaticInfo(1, 3)],
  [makeStaticInfo(2, 0), makeStaticInfo(2, 1), makeStaticInfo(2, 2), makeStaticInfo(2, 3)],
  [makeStaticInfo(3, 0), makeStaticInfo(3, 1), makeStaticInfo(3, 2), makeStaticInfo(3, 3)],
]

func getInfo(_ level: Int, _ arity: Int = 0) -> LevelInfo {
  if level >= 0 && level <= 3 && arity >= 0 && arity <= 3 {
    return staticInfos[level][arity]
  }
  return LevelInfo(
    level: level,
    weights: arity == 0 ? emptyWeights : Array(repeating: true, count: max(0, arity)),
    params: obligationEmptyParams)
}

let builtinLevels: [ProofBuiltin: (Int, Int)] = [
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
  .len: (0, 1), .bSeq: (0, 2), .cat: (0, 2), .append: (0, 2), .head: (0, 1),
  .tail: (0, 1), .subSeq: (0, 3), .selectSeq: (0, 2), .oneArg: (0, 2), .extend: (0, 2),
  .print: (0, 2), .printT: (0, 1), .assert: (0, 2), .javaTime: (0, 0), .tlcGet: (0, 1),
  .tlcSet: (0, 2), .permutations: (0, 1), .sortSeq: (0, 2), .randomElement: (0, 1),
  .any: (0, 0), .toString: (0, 1), .unprimable: (0, 1),
]

let levelNumbers: [ProofLevel: Int] = [
  .constant: 0, .state: 1, .action: 2, .temporal: 3, .unknown: 0,
]

private final class ObligationLevelState {
  var scanFlags = 0
  var localLevelStack: [Int] = []
}

private let obligationLevelStateKey = ThreadLocalObject { ObligationLevelState() }

var levelScanFlags: Int {
  get { obligationLevelStateKey.get().scanFlags }
  set { obligationLevelStateKey.get().scanFlags = newValue }
}

func resetLevelScanFlags() {
  obligationLevelStateKey.get().scanFlags = 0
}

private func getHypLevel(_ scope: ProofScope) throws -> LevelInfo {
  if let existing = scope.hypLevel { return existing }
  let hyp = scope.hyp
  let info: LevelInfo
  switch hyp.core {
  case .flex:
    info = getInfo(1)
  case .fresh(let fresh):
    info = getInfo(levelNumbers[fresh.level, default: 0], fresh.shape)
  case .defn(let defn):
    let definition = defn.definition
    if case .recursive(_, let shape) = definition.core {
      info = getInfo(levelNumbers[.constant, default: 0], shape)
    } else {
      switch definition.core {
      case .operator(_, let body, _), .bpragma(_, let body, _):
        info = try getLevelInfo(scope.rest, body)
      default:
        throw TlapmBugError()
      }
    }
  case .fact(let fact):
    info = getInfo(try getLevelOnly(scope.rest, fact.expression, nil))
  }
  scope.hypLevel = info
  return info
}

nonisolated(unsafe) let levelStaticZero = staticInfos[0][0]

let levelFlagSub = 1
let levelFlagUnchanged = 2
let levelFlagCommute = 4
let levelFlagBinder = 8
let levelFlagCoalesce = 16
let levelFlagLetOrSeq = 32
let levelFlagExcept = 64
let levelFlagLet = 128

nonisolated(unsafe) private let anonFreshByLevel: [Hyp] = [
  getFresh("", .constant),
  getFresh("", .state),
  getFresh("", .action),
  getFresh("", .temporal),
]

private var localLevelStack: [Int] {
  get { obligationLevelStateKey.get().localLevelStack }
  _modify { yield &obligationLevelStateKey.get().localLevelStack }
}

private func flushLocalLevels(_ scope: ProofScope?, _ baseDepth: Int) -> ProofScope? {
  var current = scope
  if baseDepth < localLevelStack.count {
    for index in baseDepth..<localLevelStack.count {
      current = adjoin(current, anonFreshByLevel[localLevelStack[index]])
    }
  }
  return current
}

private func getLevelOnly(
  _ scope: ProofScope?, _ expression: Expr, _ paramsOut: OrderedSet<String>?,
  _ localBase: Int? = nil
) throws -> Int {
  let base = localBase ?? localLevelStack.count
  switch expression.core {
  case .ix(let index):
    let localCount = localLevelStack.count - base
    if index <= localCount {
      let slot = localLevelStack.count - index
      guard localLevelStack.indices.contains(slot) else { throw TlapmBugError() }
      return localLevelStack[slot]
    }
    guard let hypScope = getScopeAt(scope, index - 1 - localCount) else {
      throw TlapmBugError()
    }
    if let paramsOut, case .fresh(let fresh) = hypScope.hyp.core {
      paramsOut.add(fresh.name)
    }
    let info = try getHypLevel(hypScope)
    if let paramsOut {
      for name in info.params { paramsOut.add(name) }
    }
    return info.level
  case .internal(let builtin):
    guard let entry = builtinLevels[builtin] else { throw TlapmBugError() }
    return entry.0
  case .opaque, .string, .num:
    return 0
  case .lambda:
    levelScanFlags |= levelFlagBinder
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
    levelScanFlags |= levelFlagBinder | levelFlagLetOrSeq
    let fullScope = localLevelStack.count > base ? flushLocalLevels(scope, base) : scope
    let context = try getContextLevel(fullScope, sequent.context)
    let activeLevel = try getLevelOnly(context.scope, sequent.active, nil)
    return activeLevel > context.level ? activeLevel : context.level
  case .with(let inner, _), .dot(let inner, _), .parens(let inner, _):
    return try getLevelOnly(scope, inner, paramsOut, base)
  case .letIn(let definitions, let body):
    levelScanFlags |=
      levelFlagSub | levelFlagUnchanged | levelFlagCommute | levelFlagBinder
      | levelFlagCoalesce | levelFlagLetOrSeq | levelFlagLet
    let fullScope = localLevelStack.count > base ? flushLocalLevels(scope, base) : scope
    return try getLevelOnly(
      adjoinAll(fullScope, definitions.map(getLocalDefn)), body, paramsOut)
  case .ifThenElse(let condition, let consequent, let alternative):
    let c = try getLevelOnly(scope, condition, paramsOut, base)
    let t = try getLevelOnly(scope, consequent, paramsOut, base)
    let e = try getLevelOnly(scope, alternative, paramsOut, base)
    return c > t ? (c > e ? c : e) : t > e ? t : e
  case .list(_, let items):
    var level = 0
    for item in items {
      let itemLevel = try getLevelOnly(scope, item, paramsOut, base)
      if itemLevel > level { level = itemLevel }
    }
    return level
  case .quant(_, let bounds, let body):
    return try getLevelOnlyBounds(scope, bounds, body, paramsOut, base)
  case .fcn(let bounds, let body):
    return try getLevelOnlyBounds(scope, bounds, body, paramsOut, base)
  case .setOf(let element, let bounds):
    return try getLevelOnlySetOf(scope, element, bounds, paramsOut, base)
  case .tquant(_, let names, let body):
    levelScanFlags |= levelFlagBinder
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
    levelScanFlags |= levelFlagExcept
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
  case .sub(_, let action, let subscriptExpr):
    levelScanFlags |= levelFlagSub | levelFlagCoalesce
    _ = try getLevelOnly(scope, action, paramsOut, base)
    _ = try getLevelOnly(scope, subscriptExpr, paramsOut, base)
    return 2
  case .tsub(_, let action, let subscriptExpr):
    levelScanFlags |= levelFlagSub | levelFlagCoalesce
    _ = try getLevelOnly(scope, action, nil, base)
    _ = try getLevelOnly(scope, subscriptExpr, nil, base)
    return 3
  case .fair(_, let subscriptExpr, let action):
    _ = try getLevelOnly(scope, action, nil, base)
    _ = try getLevelOnly(scope, subscriptExpr, nil, base)
    return 3
  case .caseOf(let arms, let other):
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
  _ scope: ProofScope?, _ bounds: [ProofBound], _ body: Expr,
  _ paramsOut: OrderedSet<String>?, _ base: Int
) throws -> Int {
  levelScanFlags |= levelFlagBinder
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
    for bound in bounds { localLevelStack.append(levelNumbers[bound.level, default: 0]) }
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
  _ scope: ProofScope?, _ element: Expr, _ bounds: [ProofBound],
  _ paramsOut: OrderedSet<String>?, _ base: Int
) throws -> Int {
  levelScanFlags |= levelFlagBinder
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
    for bound in bounds { localLevelStack.append(levelNumbers[bound.level, default: 0]) }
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
  _ scope: ProofScope?, _ name: String, _ domain: Expr?, _ body: Expr,
  _ paramsOut: OrderedSet<String>?, _ base: Int
) throws -> Int {
  levelScanFlags |= levelFlagBinder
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
  _ scope: ProofScope?, _ expression: Expr, _ operatorExpr: Expr, _ args: [Expr],
  _ paramsOut: OrderedSet<String>?, _ base: Int
) throws -> Int {
  if isBuiltinApply(operatorExpr, .prime),
    case .apply(_, let primeArgs) = operatorExpr.core, primeArgs.count == 1
  {
    levelScanFlags |= levelFlagCommute | levelFlagCoalesce
    let rewritten = expression.with(.apply(operator: primeArgs[0], args: args))
    return try getLevelOnly(scope, rewritten, paramsOut, base)
  }
  if case .opaque = operatorExpr.core {
    var level = 0
    for argument in args {
      let argLevel = try getLevelOnly(scope, argument, paramsOut, base)
      if argLevel > level { level = argLevel }
    }
    return level
  }
  if case .internal(let builtin) = operatorExpr.core {
    if args.count == 1 {
      let argument = args[0]
      if builtin == .prime || builtin == .strongPrime {
        levelScanFlags |=
          builtin == .prime ? levelFlagCommute | levelFlagCoalesce : levelFlagCoalesce
        if try getLevelOnly(scope, argument, nil, base) > 1 { throw TlapmBugError() }
        return 2
      }
      if builtin == .enabled {
        levelScanFlags |= levelFlagCoalesce
        // Deviation from tlapm: SANY gives ENABLED's argument weight zero, even through user-defined operators.
        if try getLevelOnly(scope, argument, nil, base) > 2 { throw TlapmBugError() }
        return 1
      }
      if builtin == .unchanged {
        levelScanFlags |= levelFlagUnchanged | levelFlagCoalesce
        if try getLevelOnly(scope, argument, paramsOut, base) > 1 { throw TlapmBugError() }
        return 2
      }
      if builtin == .boxTrue || builtin == .diamond {
        levelScanFlags |= levelFlagCommute | levelFlagCoalesce
      } else if builtin == .boxFalse {
        levelScanFlags |= levelFlagCoalesce
      }
    }
    if builtin == .cdot {
      levelScanFlags |= levelFlagCoalesce
      for argument in args {
        _ = try getLevelOnly(scope, argument, nil, base)
      }
      return 2
    }
    if builtin == .leadsto {
      levelScanFlags |= levelFlagCoalesce
      for argument in args {
        _ = try getLevelOnly(scope, argument, nil, base)
      }
      return 3
    }
    guard let entry = builtinLevels[builtin] else { throw TlapmBugError() }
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
  let opInfo: LevelInfo
  if case .ix(let operatorIndex) = operatorExpr.core {
    let localCount = localLevelStack.count - base
    if operatorIndex <= localCount {
      let slot = localLevelStack.count - operatorIndex
      guard localLevelStack.indices.contains(slot) else { throw TlapmBugError() }
      let lv = localLevelStack[slot]
      if lv != 0 { levelScanFlags |= levelFlagCoalesce }
      opInfo = getInfo(lv, 0)
    } else {
      guard let hypScope = getScopeAt(scope, operatorIndex - 1 - localCount) else {
        throw TlapmBugError()
      }
      let hyp = hypScope.hyp
      switch hyp.core {
      case .flex:
        break
      case .fresh(let fresh):
        if fresh.level != .constant { levelScanFlags |= levelFlagCoalesce }
      default:
        levelScanFlags |= levelFlagCoalesce
      }
      if let paramsOut, case .fresh(let fresh) = hyp.core {
        paramsOut.add(fresh.name)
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

func checkHypLevel(_ scope: ProofScope) throws -> Int {
  try getHypLevel(scope).level
}

func getExprLevel(_ scope: ProofScope?, _ expression: Expr) throws -> Int {
  try getLevelOnly(scope, expression, nil)
}

func getContextLevel(_ scope: ProofScope?, _ hyps: [Hyp]) throws
  -> (scope: ProofScope?, level: Int)
{
  var current = scope
  var maxLevel = 0
  for hyp in hyps {
    if case .fresh(let fresh) = hyp.core, fresh.domain != nil {
      levelScanFlags |=
        levelFlagSub | levelFlagUnchanged | levelFlagCommute | levelFlagCoalesce
    }
    let currentScope = adjoin(current, hyp)
    current = currentScope
    let level = try getHypLevel(currentScope).level
    if level > maxLevel { maxLevel = level }
  }
  return (current, maxLevel)
}

func getLevelInfo(_ scope: ProofScope?, _ expression: Expr) throws -> LevelInfo {
  if case .lambda(let params, let body) = expression.core {
    levelScanFlags |= levelFlagBinder
    let bodyParams = OrderedSet<String>()
    let level = try getLevelOnly(
      adjoinAll(scope, params.map(getParamFresh)), body, bodyParams)
    if bodyParams.size == 0 {
      return LevelInfo(
        level: level, weights: Array(repeating: false, count: params.count),
        params: obligationEmptyParams)
    }
    var weights: [Bool] = []
    for param in params {
      weights.append(bodyParams.has(param.name))
      bodyParams.delete(param.name)
    }
    return LevelInfo(
      level: level, weights: weights,
      params: bodyParams.size == 0 ? obligationEmptyParams : Set(bodyParams))
  }
  if case .ix(let index) = expression.core {
    guard let hypScope = getScopeAt(scope, index - 1) else { throw TlapmBugError() }
    return try getHypLevel(hypScope)
  }
  if case .internal(let builtin) = expression.core {
    guard let entry = builtinLevels[builtin] else { throw TlapmBugError() }
    return getInfo(entry.0, entry.1)
  }
  return getInfo(try getLevelOnly(scope, expression, nil))
}
