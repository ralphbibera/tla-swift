/// tla-ts src/obligations/levels.ts

private final class FlatLevelState {
  var infos: [LevelInfo?] = []
  var freshNames: [String?] = []
  var coalesce: [Int] = []
  var defns: [Defn?] = []
}

private let flatLevelStateKey = ThreadLocalObject { FlatLevelState() }

private var flatInfoStack: [LevelInfo?] {
  get { flatLevelStateKey.get().infos }
  _modify { yield &flatLevelStateKey.get().infos }
}

private var flatFreshNameStack: [String?] {
  get { flatLevelStateKey.get().freshNames }
  _modify { yield &flatLevelStateKey.get().freshNames }
}

private var flatCoalesceStack: [Int] {
  get { flatLevelStateKey.get().coalesce }
  _modify { yield &flatLevelStateKey.get().coalesce }
}

private var flatDefnStack: [Defn?] {
  get { flatLevelStateKey.get().defns }
  _modify { yield &flatLevelStateKey.get().defns }
}

private func restoreFlatLevels(_ target: Int) {
  if flatInfoStack.count > target {
    let count = flatInfoStack.count - target
    flatInfoStack.removeLast(count)
    flatFreshNameStack.removeLast(count)
    flatCoalesceStack.removeLast(count)
    flatDefnStack.removeLast(count)
  }
}

private func resolveFlatLocalInfo(
  _ hyps: [Hyp], _ infos: [LevelInfo], _ hypCount: Int, _ slot: Int, _ localBase: Int
) throws -> LevelInfo {
  guard flatInfoStack.indices.contains(slot) else { throw TlapmBugError() }
  if let existing = flatInfoStack[slot] { return existing }
  guard let def = flatDefnStack[slot] else { throw TlapmBugError() }
  let savedInfos = Array(flatInfoStack[slot...])
  let savedNames = Array(flatFreshNameStack[slot...])
  let savedCoalesce = Array(flatCoalesceStack[slot...])
  let savedDefns = Array(flatDefnStack[slot...])
  restoreFlatLevels(slot)
  let info: LevelInfo
  do {
    defer {
      restoreFlatLevels(slot)
      for i in savedInfos.indices {
        flatInfoStack.append(savedInfos[i])
        flatFreshNameStack.append(savedNames[i])
        flatCoalesceStack.append(savedCoalesce[i])
        flatDefnStack.append(savedDefns[i])
      }
    }
    info = try getDefnLevelInfoFlat(hyps, infos, hypCount, def, localBase)
  }
  flatInfoStack[slot] = info
  return info
}

private func getDefnLevelInfoFlat(
  _ hyps: [Hyp], _ infos: [LevelInfo], _ hypCount: Int, _ definition: Defn, _ localBase: Int
) throws -> LevelInfo {
  switch definition.core {
  case .recursive(_, let shape):
    return getInfo(levelNumbers[.constant, default: 0], shape)
  case .operator(_, let body, _), .bpragma(_, let body, _):
    return try getLevelInfoFlat(hyps, infos, hypCount, body, localBase)
  default:
    throw TlapmBugError()
  }
}

private func getLevelOnlyFlat(
  _ hyps: [Hyp], _ infos: [LevelInfo], _ hypCount: Int, _ expression: Expr,
  _ paramsOut: OrderedSet<String>?, _ localBase: Int? = nil
) throws -> Int {
  let base = localBase ?? flatInfoStack.count
  switch expression.core {
  case .ix(let index):
    let localCount = flatInfoStack.count - base
    if index <= localCount {
      let slot = flatInfoStack.count - index
      if let paramsOut, flatFreshNameStack.indices.contains(slot),
        let freshName = flatFreshNameStack[slot]
      {
        paramsOut.add(freshName)
      }
      let info = try resolveFlatLocalInfo(hyps, infos, hypCount, slot, base)
      if let paramsOut {
        for name in info.params { paramsOut.add(name) }
      }
      return info.level
    }
    let pos = hypCount - (index - localCount)
    guard pos >= 0, pos < hypCount, hyps.indices.contains(pos), infos.indices.contains(pos) else {
      throw TlapmBugError()
    }
    let hyp = hyps[pos]
    if let paramsOut, case .fresh(let fresh) = hyp.core { paramsOut.add(fresh.name) }
    let info = infos[pos]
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
    let info = try getLevelInfoFlat(hyps, infos, hypCount, expression, base)
    if let paramsOut {
      for name in info.params { paramsOut.add(name) }
    }
    return info.level
  case .apply(let operatorExpr, let args):
    return try getLevelOnlyFlatApply(
      hyps, infos, hypCount, expression, operatorExpr, args, paramsOut, base)
  case .sequent(let sequent):
    levelScanFlags |= levelFlagBinder | levelFlagLetOrSeq
    let savedLen = flatInfoStack.count
    var maxLevel = 0
    defer { restoreFlatLevels(savedLen) }
    for hyp in sequent.context {
      let info: LevelInfo
      let freshName: String?
      let coalesce: Int
      switch hyp.core {
      case .flex:
        info = staticInfos[1][0]
        freshName = nil
        coalesce = 0
      case .fresh(let fresh):
        if fresh.domain != nil {
          levelScanFlags |=
            levelFlagSub | levelFlagUnchanged | levelFlagCommute | levelFlagCoalesce
        }
        info = getInfo(levelNumbers[fresh.level, default: 0], fresh.shape)
        freshName = fresh.name
        coalesce = fresh.level == .constant ? 0 : 1
      case .defn(let defn):
        info = try getDefnLevelInfoFlat(hyps, infos, hypCount, defn.definition, base)
        freshName = nil
        coalesce = 1
      case .fact(let fact):
        info = getInfo(try getLevelOnlyFlat(hyps, infos, hypCount, fact.expression, nil, base))
        freshName = nil
        coalesce = 1
      }
      if info.level > maxLevel { maxLevel = info.level }
      flatInfoStack.append(info)
      flatFreshNameStack.append(freshName)
      flatCoalesceStack.append(coalesce)
      flatDefnStack.append(nil)
    }
    let activeLevel = try getLevelOnlyFlat(hyps, infos, hypCount, sequent.active, nil, base)
    return activeLevel > maxLevel ? activeLevel : maxLevel
  case .with(let inner, _), .dot(let inner, _), .parens(let inner, _):
    return try getLevelOnlyFlat(hyps, infos, hypCount, inner, paramsOut, base)
  case .letIn(let definitions, let body):
    levelScanFlags |=
      levelFlagSub | levelFlagUnchanged | levelFlagCommute | levelFlagBinder
      | levelFlagCoalesce | levelFlagLetOrSeq | levelFlagLet
    let savedLen = flatInfoStack.count
    defer { restoreFlatLevels(savedLen) }
    for definition in definitions {
      flatInfoStack.append(nil)
      flatFreshNameStack.append(nil)
      flatCoalesceStack.append(1)
      flatDefnStack.append(definition)
    }
    return try getLevelOnlyFlat(hyps, infos, hypCount, body, paramsOut, base)
  case .ifThenElse(let condition, let consequent, let alternative):
    let c = try getLevelOnlyFlat(hyps, infos, hypCount, condition, paramsOut, base)
    let t = try getLevelOnlyFlat(hyps, infos, hypCount, consequent, paramsOut, base)
    let e = try getLevelOnlyFlat(hyps, infos, hypCount, alternative, paramsOut, base)
    return c > t ? (c > e ? c : e) : t > e ? t : e
  case .list(_, let items):
    var level = 0
    for item in items {
      let itemLevel = try getLevelOnlyFlat(hyps, infos, hypCount, item, paramsOut, base)
      if itemLevel > level { level = itemLevel }
    }
    return level
  case .quant(_, let bounds, let body):
    return try getLevelOnlyFlatBounds(hyps, infos, hypCount, bounds, body, paramsOut, base)
  case .fcn(let bounds, let body):
    return try getLevelOnlyFlatBounds(hyps, infos, hypCount, bounds, body, paramsOut, base)
  case .setOf(let element, let bounds):
    return try getLevelOnlyFlatSetOf(hyps, infos, hypCount, element, bounds, paramsOut, base)
  case .tquant(_, let names, let body):
    levelScanFlags |= levelFlagBinder
    let savedLen = flatInfoStack.count
    defer { restoreFlatLevels(savedLen) }
    for _ in names {
      flatInfoStack.append(staticInfos[1][0])
      flatFreshNameStack.append(nil)
      flatCoalesceStack.append(0)
      flatDefnStack.append(nil)
    }
    _ = try getLevelOnlyFlat(hyps, infos, hypCount, body, nil, base)
    return 3
  case .choose(let name, let domain, let body):
    return try getLevelOnlyFlatBounded(hyps, infos, hypCount, name, domain, body, paramsOut, base)
  case .setSt(let name, let domain, let body):
    return try getLevelOnlyFlatBounded(
      hyps, infos, hypCount, name, Optional(domain), body, paramsOut, base)
  case .setEnum(let elements):
    var level = 0
    for element in elements {
      let el = try getLevelOnlyFlat(hyps, infos, hypCount, element, paramsOut, base)
      if el > level { level = el }
    }
    return level
  case .tuple(let elements):
    var level = 0
    for element in elements {
      let el = try getLevelOnlyFlat(hyps, infos, hypCount, element, paramsOut, base)
      if el > level { level = el }
    }
    return level
  case .product(let factors):
    var level = 0
    for factor in factors {
      let fl = try getLevelOnlyFlat(hyps, infos, hypCount, factor, paramsOut, base)
      if fl > level { level = fl }
    }
    return level
  case .fcnApp(let function, let args):
    var level = try getLevelOnlyFlat(hyps, infos, hypCount, function, paramsOut, base)
    for argument in args {
      let al = try getLevelOnlyFlat(hyps, infos, hypCount, argument, paramsOut, base)
      if al > level { level = al }
    }
    return level
  case .arrow(let domain, let range):
    let d = try getLevelOnlyFlat(hyps, infos, hypCount, domain, paramsOut, base)
    let r = try getLevelOnlyFlat(hyps, infos, hypCount, range, paramsOut, base)
    return d > r ? d : r
  case .rect(let fields), .record(let fields):
    var level = 0
    for field in fields {
      let fl = try getLevelOnlyFlat(hyps, infos, hypCount, field.value, paramsOut, base)
      if fl > level { level = fl }
    }
    return level
  case .except(let function, let specs):
    levelScanFlags |= levelFlagExcept
    var level = try getLevelOnlyFlat(hyps, infos, hypCount, function, paramsOut, base)
    for spec in specs {
      for point in spec.trail {
        if case .apply(let pointExpr) = point {
          let pl = try getLevelOnlyFlat(hyps, infos, hypCount, pointExpr, paramsOut, base)
          if pl > level { level = pl }
        }
      }
      let vl = try getLevelOnlyFlat(hyps, infos, hypCount, spec.value, paramsOut, base)
      if vl > level { level = vl }
    }
    return level
  case .sub(_, let action, let subscriptExpr):
    levelScanFlags |= levelFlagSub | levelFlagCoalesce
    _ = try getLevelOnlyFlat(hyps, infos, hypCount, action, paramsOut, base)
    _ = try getLevelOnlyFlat(hyps, infos, hypCount, subscriptExpr, paramsOut, base)
    return 2
  case .tsub(_, let action, let subscriptExpr):
    levelScanFlags |= levelFlagSub | levelFlagCoalesce
    _ = try getLevelOnlyFlat(hyps, infos, hypCount, action, nil, base)
    _ = try getLevelOnlyFlat(hyps, infos, hypCount, subscriptExpr, nil, base)
    return 3
  case .fair(_, let subscriptExpr, let action):
    _ = try getLevelOnlyFlat(hyps, infos, hypCount, action, nil, base)
    _ = try getLevelOnlyFlat(hyps, infos, hypCount, subscriptExpr, nil, base)
    return 3
  case .caseOf(let arms, let other):
    var level = 0
    for arm in arms {
      let cl = try getLevelOnlyFlat(hyps, infos, hypCount, arm.condition, paramsOut, base)
      if cl > level { level = cl }
      let bl = try getLevelOnlyFlat(hyps, infos, hypCount, arm.body, paramsOut, base)
      if bl > level { level = bl }
    }
    if let other {
      let ol = try getLevelOnlyFlat(hyps, infos, hypCount, other, paramsOut, base)
      if ol > level { level = ol }
    }
    return level
  case .bang, .at:
    throw TlapmBugError()
  }
}

private func getLevelOnlyFlatBounds(
  _ hyps: [Hyp], _ infos: [LevelInfo], _ hypCount: Int, _ bounds: [ProofBound], _ body: Expr,
  _ paramsOut: OrderedSet<String>?, _ base: Int
) throws -> Int {
  levelScanFlags |= levelFlagBinder
  var level = 0
  let savedLen = flatInfoStack.count
  defer { restoreFlatLevels(savedLen) }
  for bound in bounds {
    if case .domain(let domain) = bound.domain {
      let d = try getLevelOnlyFlat(hyps, infos, hypCount, domain, paramsOut, base)
      if d > level { level = d }
    }
  }
  for bound in bounds {
    let lv = levelNumbers[bound.level, default: 0]
    flatInfoStack.append(staticInfos[lv][0])
    flatFreshNameStack.append(bound.name)
    flatCoalesceStack.append(bound.level == .constant ? 0 : 1)
    flatDefnStack.append(nil)
  }
  let b = try getLevelOnlyFlat(hyps, infos, hypCount, body, paramsOut, base)
  return b > level ? b : level
}

private func getLevelOnlyFlatSetOf(
  _ hyps: [Hyp], _ infos: [LevelInfo], _ hypCount: Int, _ element: Expr, _ bounds: [ProofBound],
  _ paramsOut: OrderedSet<String>?, _ base: Int
) throws -> Int {
  levelScanFlags |= levelFlagBinder
  var level = 0
  let savedLen = flatInfoStack.count
  defer { restoreFlatLevels(savedLen) }
  for bound in bounds {
    if case .domain(let domain) = bound.domain {
      let d = try getLevelOnlyFlat(hyps, infos, hypCount, domain, paramsOut, base)
      if d > level { level = d }
    }
  }
  for bound in bounds {
    let lv = levelNumbers[bound.level, default: 0]
    flatInfoStack.append(staticInfos[lv][0])
    flatFreshNameStack.append(bound.name)
    flatCoalesceStack.append(bound.level == .constant ? 0 : 1)
    flatDefnStack.append(nil)
  }
  let e = try getLevelOnlyFlat(hyps, infos, hypCount, element, paramsOut, base)
  return e > level ? e : level
}

private func getLevelOnlyFlatBounded(
  _ hyps: [Hyp], _ infos: [LevelInfo], _ hypCount: Int, _ name: String, _ domain: Expr?,
  _ body: Expr, _ paramsOut: OrderedSet<String>?, _ base: Int
) throws -> Int {
  levelScanFlags |= levelFlagBinder
  let d: Int
  if let domain {
    d = try getLevelOnlyFlat(hyps, infos, hypCount, domain, paramsOut, base)
  } else {
    d = 0
  }
  let savedLen = flatInfoStack.count
  defer { restoreFlatLevels(savedLen) }
  flatInfoStack.append(staticInfos[0][0])
  flatFreshNameStack.append(name)
  flatCoalesceStack.append(0)
  flatDefnStack.append(nil)
  let b = try getLevelOnlyFlat(hyps, infos, hypCount, body, paramsOut, base)
  return b > d ? b : d
}

private func getLevelOnlyFlatApply(
  _ hyps: [Hyp], _ infos: [LevelInfo], _ hypCount: Int, _ expression: Expr, _ operatorExpr: Expr,
  _ args: [Expr], _ paramsOut: OrderedSet<String>?, _ base: Int
) throws -> Int {
  if isBuiltinApply(operatorExpr, .prime),
    case .apply(_, let primeArgs) = operatorExpr.core, primeArgs.count == 1
  {
    levelScanFlags |= levelFlagCommute | levelFlagCoalesce
    let rewritten = expression.with(.apply(operator: primeArgs[0], args: args))
    return try getLevelOnlyFlat(hyps, infos, hypCount, rewritten, paramsOut, base)
  }
  if case .opaque = operatorExpr.core {
    var level = 0
    for argument in args {
      let argLevel = try getLevelOnlyFlat(hyps, infos, hypCount, argument, paramsOut, base)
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
        if try getLevelOnlyFlat(hyps, infos, hypCount, argument, nil, base) > 1 {
          throw TlapmBugError()
        }
        return 2
      }
      if builtin == .enabled {
        levelScanFlags |= levelFlagCoalesce
        if try getLevelOnlyFlat(hyps, infos, hypCount, argument, nil, base) > 2 {
          throw TlapmBugError()
        }
        return 1
      }
      if builtin == .unchanged {
        levelScanFlags |= levelFlagUnchanged | levelFlagCoalesce
        if try getLevelOnlyFlat(hyps, infos, hypCount, argument, paramsOut, base) > 1 {
          throw TlapmBugError()
        }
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
        _ = try getLevelOnlyFlat(hyps, infos, hypCount, argument, nil, base)
      }
      return 2
    }
    if builtin == .leadsto {
      levelScanFlags |= levelFlagCoalesce
      for argument in args {
        _ = try getLevelOnlyFlat(hyps, infos, hypCount, argument, nil, base)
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
      let argLevel = try getLevelOnlyFlat(hyps, infos, hypCount, argument, paramsOut, base)
      if argLevel > level { level = argLevel }
    }
    return level
  }
  let opInfo: LevelInfo
  if case .ix(let operatorIndex) = operatorExpr.core {
    let localCount = flatInfoStack.count - base
    if operatorIndex <= localCount {
      let slot = flatInfoStack.count - operatorIndex
      if flatCoalesceStack.indices.contains(slot) && flatCoalesceStack[slot] != 0 {
        levelScanFlags |= levelFlagCoalesce
      }
      if let paramsOut, flatFreshNameStack.indices.contains(slot),
        let freshName = flatFreshNameStack[slot]
      {
        paramsOut.add(freshName)
      }
      opInfo = try resolveFlatLocalInfo(hyps, infos, hypCount, slot, base)
    } else {
      let pos = hypCount - (operatorIndex - localCount)
      guard pos >= 0, pos < hypCount, hyps.indices.contains(pos), infos.indices.contains(pos) else {
        throw TlapmBugError()
      }
      let hyp = hyps[pos]
      switch hyp.core {
      case .flex: break
      case .fresh(let fresh) where fresh.level == .constant: break
      default: levelScanFlags |= levelFlagCoalesce
      }
      if let paramsOut, case .fresh(let fresh) = hyp.core { paramsOut.add(fresh.name) }
      opInfo = infos[pos]
    }
  } else {
    opInfo = try getLevelInfoFlat(hyps, infos, hypCount, operatorExpr, base)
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
    let argLevel = try getLevelOnlyFlat(
      hyps, infos, hypCount, args[index], weights[index] ? paramsOut : nil, base)
    if weights[index] && argLevel > level { level = argLevel }
  }
  return level
}

private func getLevelInfoFlat(
  _ hyps: [Hyp], _ infos: [LevelInfo], _ hypCount: Int, _ expression: Expr,
  _ localBase: Int? = nil
) throws -> LevelInfo {
  let base = localBase ?? flatInfoStack.count
  if case .lambda(let params, let body) = expression.core {
    levelScanFlags |= levelFlagBinder
    let bodyParams = OrderedSet<String>()
    let savedLen = flatInfoStack.count
    let level: Int
    do {
      defer { restoreFlatLevels(savedLen) }
      for param in params {
        flatInfoStack.append(getInfo(0, param.shape))
        flatFreshNameStack.append(param.name)
        flatCoalesceStack.append(1)
        flatDefnStack.append(nil)
      }
      level = try getLevelOnlyFlat(hyps, infos, hypCount, body, bodyParams, base)
    }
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
    let localCount = flatInfoStack.count - base
    if index <= localCount {
      let slot = flatInfoStack.count - index
      return try resolveFlatLocalInfo(hyps, infos, hypCount, slot, base)
    }
    let pos = hypCount - (index - localCount)
    guard pos >= 0, pos < hypCount, infos.indices.contains(pos) else { throw TlapmBugError() }
    return infos[pos]
  }
  if case .internal(let builtin) = expression.core {
    guard let entry = builtinLevels[builtin] else { throw TlapmBugError() }
    return getInfo(entry.0, entry.1)
  }
  return getInfo(try getLevelOnlyFlat(hyps, infos, hypCount, expression, nil, base))
}

func getHypLevelInfoFlat(
  _ hyps: [Hyp], _ infos: [LevelInfo], _ hypCount: Int, _ hyp: Hyp
) throws -> LevelInfo {
  switch hyp.core {
  case .flex:
    return staticInfos[1][0]
  case .fresh(let fresh):
    return getInfo(levelNumbers[fresh.level, default: 0], fresh.shape)
  case .defn(let defn):
    return try getDefnLevelInfoFlat(hyps, infos, hypCount, defn.definition, flatInfoStack.count)
  case .fact(let fact):
    return getInfo(try getLevelOnlyFlat(hyps, infos, hypCount, fact.expression, nil))
  }
}

func getExprLevelFlat(
  _ hyps: [Hyp], _ infos: [LevelInfo], _ hypCount: Int, _ expression: Expr
) throws -> Int {
  try getLevelOnlyFlat(hyps, infos, hypCount, expression, nil)
}
