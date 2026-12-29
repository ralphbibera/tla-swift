/// tla-ts src/prover/prep/level-comparison.ts

private enum DeclarationKind: Equatable {
  case level(ProofLevel)
  case variable
  case definition
}

private struct SmtLevelDeclaration {
  var name: String
  var kind: DeclarationKind
  var level: Int
}

private struct Binder {
  var name: String
  var domain: Expr?
  var body: Expr
}

private func getRank(_ kind: DeclarationKind) -> Int? {
  switch kind {
  case .level(.constant): return 0
  case .level(.state): return 1
  case .level(.action): return 2
  case .level(.temporal): return 3
  default: return nil
  }
}

private func isSameUtf16Text(_ left: String, _ right: String) -> Bool {
  left.utf16.elementsEqual(right.utf16)
}

private func isLessUtf16(_ left: String, _ right: String) -> Bool {
  let l = Array(left.utf16)
  let r = Array(right.utf16)
  let limit = min(l.count, r.count)
  for index in 0..<limit where l[index] != r[index] {
    return l[index] < r[index]
  }
  return l.count < r.count
}

// The lists match item by item, and tlapm compares the items before it finds a missing one.
private func isPairwise<Item>(
  _ left: [Item], _ right: [Item], _ isSameItem: (Item, Item) throws -> Bool
) rethrows -> Bool {
  for (index, item) in left.enumerated() {
    if !(try index < right.count && isSameItem(item, right[index])) { return false }
  }
  return left.count == right.count
}

private func getSortedFields(_ fields: [ProofField]) throws -> [(key: String, value: Expr)] {
  let map = OrderedMap<String, Expr>()
  for field in fields.reversed() {
    map.set(field.name, field.value)
  }
  return try ArraySort.sort(map.entries) { first, second in
    isLessUtf16(first.key, second.key) ? -1 : 1
  }
}

private func getDeclaration(_ scope: ProofScope?, _ index: Int) throws -> SmtLevelDeclaration {
  guard let hypScope = getScopeAt(scope, index - 1) else { throw TlapmBugError() }
  let hyp = hypScope.hyp
  switch hyp.core {
  case .fresh(let fresh):
    let kind: DeclarationKind = .level(fresh.level)
    return SmtLevelDeclaration(name: fresh.name, kind: kind, level: getRank(kind) ?? -1)
  case .flex(let name):
    return SmtLevelDeclaration(name: name, kind: .variable, level: 1)
  case .defn(let defnHyp):
    if case .operator(let name, let body, _) = defnHyp.definition.core {
      let level = try getLevelInfo(hypScope.rest, body).level
      return SmtLevelDeclaration(name: name, kind: .definition, level: level)
    }
    throw TlapmBugError()
  case .fact:
    throw TlapmBugError()
  }
}

private func bindBounds(_ scope: ProofScope?, _ bounds: [ProofBound]) -> ProofScope? {
  adjoinAll(scope, bounds.map(getBoundFresh))
}

private func bindParams(_ scope: ProofScope?, _ params: [ProofParam]) -> ProofScope? {
  adjoinAll(scope, params.map(getParamFresh))
}

private func bindDefinitions(_ scope: ProofScope?, _ definitions: [Defn]) -> ProofScope? {
  adjoinAll(scope, definitions.map(getLocalDefn))
}

private func bindFlexible(_ scope: ProofScope?, _ names: [String]) -> ProofScope? {
  adjoinAll(scope, names.map { Hyp(.flex(name: $0)) })
}

private final class LevelComparer {
  let renaming = OrderedMap<String, String>()

  func isSameIndex(
    _ leftScope: ProofScope?, _ rightScope: ProofScope?, _ leftIndex: Int, _ rightIndex: Int
  ) throws -> Bool {
    let left = try getDeclaration(leftScope, leftIndex)
    let right = try getDeclaration(rightScope, rightIndex)
    if left.kind == .level(.unknown) { return leftIndex == rightIndex }
    if left.kind == .variable || left.kind == .definition {
      return isSameUtf16Text(left.name, right.name) && right.kind == left.kind
    }
    let rightRank = getRank(right.kind)
    let isLower =
      (rightRank != nil && rightRank! <= left.level)
      || (right.kind == .definition && right.level <= left.level)
    if !isLower { return false }
    if let renamed = renaming.get(left.name) { return isSameUtf16Text(renamed, right.name) }
    renaming.set(left.name, right.name)
    return true
  }

  func isSameDefinition(
    _ leftScope: ProofScope?, _ rightScope: ProofScope?, _ left: Defn, _ right: Defn
  ) throws -> Bool {
    switch (left.core, right.core) {
    case (.operator(_, let leftBody, _), .operator(_, let rightBody, _)),
      (.bpragma(_, let leftBody, _), .bpragma(_, let rightBody, _)):
      return try isSame(leftScope, rightScope, leftBody, rightBody)
    case (.instance(_, let leftInstance), .instance(_, let rightInstance)):
      let leftArgs = leftInstance.args
      let rightArgs = rightInstance.args
      func bindArgs(_ scope: ProofScope?, _ args: [String]) -> ProofScope? {
        adjoinAll(scope, args.map { getFresh($0, .unknown) })
      }
      func getFields(_ instance: InstanceDefinition) throws -> [(key: String, value: Expr)] {
        try getSortedFields(
          instance.substitutions.map { ProofField(name: $0.name, value: $0.expression) })
      }
      return try isPairwise(leftArgs, rightArgs, isSameUtf16Text)
        && isSameUtf16Text(leftInstance.module, rightInstance.module)
        && isSameFields(
          bindArgs(leftScope, leftArgs),
          bindArgs(rightScope, rightArgs),
          getFields(leftInstance),
          getFields(rightInstance))
    default:
      return false
    }
  }

  func isSameFields(
    _ leftScope: ProofScope?, _ rightScope: ProofScope?,
    _ left: [(key: String, value: Expr)], _ right: [(key: String, value: Expr)]
  ) throws -> Bool {
    try isPairwise(left, right) { leftField, rightField in
      try isSameUtf16Text(leftField.key, rightField.key)
        && isSame(leftScope, rightScope, leftField.value, rightField.value)
    }
  }

  func isSameBounds(
    _ leftScope: ProofScope?, _ rightScope: ProofScope?,
    _ left: [ProofBound], _ right: [ProofBound]
  ) throws -> Bool {
    try isPairwise(left, right) { leftBound, rightBound in
      if leftBound.level != rightBound.level { return false }
      switch (leftBound.domain, rightBound.domain) {
      case (.domain(let leftExpr), .domain(let rightExpr)):
        return try isSame(leftScope, rightScope, leftExpr, rightExpr)
      case (.noDomain, .noDomain), (.ditto, .ditto):
        return true
      default:
        return false
      }
    }
  }

  func isSameHyp(
    _ leftScope: ProofScope?, _ rightScope: ProofScope?, _ left: Hyp, _ right: Hyp
  ) throws -> Bool {
    switch (left.core, right.core) {
    case (.fresh(let lf), .fresh(let rf)):
      if lf.level != rf.level || lf.shape != rf.shape { return false }
      if let ld = lf.domain, let rd = rf.domain {
        return try isSame(leftScope, rightScope, ld, rd)
      }
      return lf.domain == nil && rf.domain == nil
    case (.flex, .flex):
      return true
    case (.defn(let ld), .defn(let rd)):
      return try isSameDefinition(leftScope, rightScope, ld.definition, rd.definition)
        && ld.isLocal == rd.isLocal
    case (.fact(let lf), .fact(let rf)):
      return try isSame(leftScope, rightScope, lf.expression, rf.expression)
    default:
      return false
    }
  }

  func isSameContext(
    _ leftScope: ProofScope?, _ rightScope: ProofScope?, _ left: [Hyp], _ right: [Hyp]
  ) throws -> Bool {
    if left.isEmpty || right.isEmpty { return left.count == right.count }
    return try isSameHyp(leftScope, rightScope, left[0], right[0])
      && isSameContext(
        adjoin(leftScope, left[0]),
        adjoin(rightScope, right[0]),
        Array(left.dropFirst()),
        Array(right.dropFirst()))
  }

  func isSameBinder(
    _ leftScope: ProofScope?, _ rightScope: ProofScope?, _ left: Binder, _ right: Binder
  ) throws -> Bool {
    guard let leftDomain = left.domain, let rightDomain = right.domain else {
      return try left.domain == nil && right.domain == nil
        && isSame(
          adjoin(leftScope, getFresh(left.name, .constant)),
          adjoin(rightScope, getFresh(right.name, .constant)),
          left.body,
          right.body)
    }
    return try isSame(leftScope, rightScope, leftDomain, rightDomain)
      && isSame(
        adjoin(leftScope, getBoundedFresh(left.name, leftDomain)),
        adjoin(rightScope, getBoundedFresh(right.name, rightDomain)),
        left.body,
        right.body)
  }

  func isSameSelector(
    _ leftScope: ProofScope?, _ rightScope: ProofScope?,
    _ selector: ProofSelector, _ other: ProofSelector
  ) throws -> Bool {
    func recurseList(_ left: [Expr], _ right: [Expr]) throws -> Bool {
      try isPairwise(left, right) { try isSame(leftScope, rightScope, $0, $1) }
    }
    switch (selector, other) {
    case (.number(let lv), .number(let rv)): return lv == rv
    case (.instance(let la), .instance(let ra)): return try recurseList(la, ra)
    case (.label(let ll, let la), .label(let rl, let ra)):
      return try isSameUtf16Text(ll, rl) && recurseList(la, ra)
    case (.down, .down), (.left, .left), (.right, .right), (.at, .at): return true
    default: return false
    }
  }

  func isSame(
    _ leftScope: ProofScope?, _ rightScope: ProofScope?, _ left: Expr, _ right: Expr
  ) throws -> Bool {
    if case .parens(let inner, _) = left.core {
      return try isSame(leftScope, rightScope, inner, right)
    }
    if case .parens(let inner, _) = right.core {
      return try isSame(leftScope, rightScope, left, inner)
    }
    func recurse(_ leftInner: Expr, _ rightInner: Expr) throws -> Bool {
      try isSame(leftScope, rightScope, leftInner, rightInner)
    }
    func recurseList(_ leftInner: [Expr], _ rightInner: [Expr]) throws -> Bool {
      try isPairwise(leftInner, rightInner, recurse)
    }
    switch left.core {
    case .ix(let leftIndex):
      guard case .ix(let rightIndex) = right.core else { return false }
      return try isSameIndex(leftScope, rightScope, leftIndex, rightIndex)
    case .opaque(let leftName):
      guard case .opaque(let rightName) = right.core else { return false }
      return isSameUtf16Text(leftName, rightName)
    case .internal(let leftBuiltin):
      guard case .internal(let rightBuiltin) = right.core else { return false }
      return leftBuiltin == rightBuiltin
    case .lambda(let leftParams, let leftBody):
      guard case .lambda(let rightParams, let rightBody) = right.core,
        leftParams.count == rightParams.count
      else { return false }
      return try isSame(
        bindParams(leftScope, leftParams),
        bindParams(rightScope, rightParams),
        leftBody,
        rightBody)
    case .apply(let leftOp, let leftArgs):
      guard case .apply(let rightOp, let rightArgs) = right.core else { return false }
      return try recurse(leftOp, rightOp) && recurseList(leftArgs, rightArgs)
    case .sequent(let leftSeq):
      guard case .sequent(let rightSeq) = right.core else { return false }
      return try isSameContext(leftScope, rightScope, leftSeq.context, rightSeq.context)
        && isSame(
          adjoinAll(leftScope, leftSeq.context),
          adjoinAll(rightScope, rightSeq.context),
          leftSeq.active,
          rightSeq.active)
    case .bang(let leftExpr, let leftSelectors):
      guard case .bang(let rightExpr, let rightSelectors) = right.core,
        try recurse(leftExpr, rightExpr)
      else { return false }
      var isPrefix = true
      for (index, selector) in leftSelectors.enumerated() where index < rightSelectors.count {
        if !(try isSameSelector(leftScope, rightScope, selector, rightSelectors[index])) {
          isPrefix = false
          break
        }
      }
      if isPrefix && leftSelectors.count != rightSelectors.count {
        throw TlapmBugError("Invalid_argument")
      }
      return isPrefix
    case .with(let leftExpr, _):
      guard case .with(let rightExpr, _) = right.core else { return false }
      return try recurse(leftExpr, rightExpr)
    case .letIn(let leftDefs, let leftBody):
      guard case .letIn(let rightDefs, let rightBody) = right.core else { return false }
      return try isPairwise(leftDefs, rightDefs) {
        try isSameDefinition(leftScope, rightScope, $0, $1)
      }
        && isSame(
          bindDefinitions(leftScope, leftDefs),
          bindDefinitions(rightScope, rightDefs),
          leftBody,
          rightBody)
    case .ifThenElse(let lCond, let lCons, let lAlt):
      guard case .ifThenElse(let rCond, let rCons, let rAlt) = right.core else { return false }
      return try recurse(lCond, rCond) && recurse(lCons, rCons) && recurse(lAlt, rAlt)
    case .list(let lBullet, let lItems):
      guard case .list(let rBullet, let rItems) = right.core, lBullet == rBullet else {
        return false
      }
      return try recurseList(lItems, rItems)
    // tlapm binds the goal's bound names as the fact's.
    case .quant(let lQuant, let lBounds, let lBody):
      guard case .quant(let rQuant, let rBounds, let rBody) = right.core,
        lQuant == rQuant,
        try isSameBounds(leftScope, rightScope, lBounds, rBounds)
      else { return false }
      return try isSame(
        bindBounds(leftScope, lBounds), bindBounds(rightScope, lBounds), lBody, rBody)
    case .tquant(let lQuant, let lNames, let lBody):
      guard case .tquant(let rQuant, let rNames, let rBody) = right.core,
        lQuant == rQuant,
        isPairwise(lNames, rNames, isSameUtf16Text)
      else { return false }
      return try isSame(
        bindFlexible(leftScope, lNames), bindFlexible(rightScope, lNames), lBody, rBody)
    case .choose(let lName, let lDomain, let lBody):
      guard case .choose(let rName, let rDomain, let rBody) = right.core else { return false }
      return try isSameBinder(
        leftScope, rightScope,
        Binder(name: lName, domain: lDomain, body: lBody),
        Binder(name: rName, domain: rDomain, body: rBody))
    case .setSt(let lName, let lDomain, let lBody):
      guard case .setSt(let rName, let rDomain, let rBody) = right.core else { return false }
      return try isSameBinder(
        leftScope, rightScope,
        Binder(name: lName, domain: lDomain, body: lBody),
        Binder(name: rName, domain: rDomain, body: rBody))
    case .setOf(let lElement, let lBounds):
      guard case .setOf(let rElement, let rBounds) = right.core else { return false }
      return try isSame(
        bindBounds(leftScope, lBounds), bindBounds(rightScope, rBounds), lElement, rElement)
        && isSameBounds(leftScope, rightScope, lBounds, rBounds)
    case .setEnum(let lElements):
      guard case .setEnum(let rElements) = right.core else { return false }
      return try recurseList(lElements, rElements)
    case .arrow(let lDomain, let lRange):
      guard case .arrow(let rDomain, let rRange) = right.core else { return false }
      return try recurse(lDomain, rDomain) && recurse(lRange, rRange)
    case .fcn(let lBounds, let lBody):
      guard case .fcn(let rBounds, let rBody) = right.core,
        try isSameBounds(leftScope, rightScope, lBounds, rBounds)
      else { return false }
      return try isSame(
        bindBounds(leftScope, lBounds), bindBounds(rightScope, lBounds), lBody, rBody)
    case .fcnApp(let lFn, let lArgs):
      guard case .fcnApp(let rFn, let rArgs) = right.core else { return false }
      return try recurseList([lFn] + lArgs, [rFn] + rArgs)
    case .tuple(let lElements):
      guard case .tuple(let rElements) = right.core else { return false }
      return try recurseList(lElements, rElements)
    case .product(let lFactors):
      guard case .product(let rFactors) = right.core else { return false }
      return try recurseList(lFactors, rFactors)
    case .rect(let lFields):
      guard case .rect(let rFields) = right.core else { return false }
      return try isSameFields(
        leftScope, rightScope, getSortedFields(lFields), getSortedFields(rFields))
    case .record(let lFields):
      guard case .record(let rFields) = right.core else { return false }
      return try isSameFields(
        leftScope, rightScope, getSortedFields(lFields), getSortedFields(rFields))
    case .except(let lFn, let lSpecs):
      guard case .except(let rFn, let rSpecs) = right.core, try recurse(lFn, rFn) else {
        return false
      }
      return try isPairwise(lSpecs, rSpecs) { leftSpec, rightSpec in
        let sameTrail = try isPairwise(leftSpec.trail, rightSpec.trail) { leftPoint, rightPoint in
          switch (leftPoint, rightPoint) {
          case (.dot(let lf), .dot(let rf)):
            return isSameUtf16Text(lf, rf)
          case (.apply(let le), .apply(let re)):
            return try recurse(le, re)
          default:
            return false
          }
        }
        return try sameTrail && recurse(leftSpec.value, rightSpec.value)
      }
    case .dot(let lExpr, let lField):
      guard case .dot(let rExpr, let rField) = right.core else { return false }
      return try recurse(lExpr, rExpr) && isSameUtf16Text(lField, rField)
    case .sub(let lModal, let lAction, let lSub):
      guard case .sub(let rModal, let rAction, let rSub) = right.core, lModal == rModal else {
        return false
      }
      return try recurse(lAction, rAction) && recurse(lSub, rSub)
    case .tsub(let lModal, let lAction, let lSub):
      guard case .tsub(let rModal, let rAction, let rSub) = right.core, lModal == rModal else {
        return false
      }
      return try recurse(lAction, rAction) && recurse(lSub, rSub)
    case .fair(let lFair, let lSub, let lAction):
      guard case .fair(let rFair, let rSub, let rAction) = right.core, lFair == rFair else {
        return false
      }
      return try recurse(lSub, rSub) && recurse(lAction, rAction)
    // Deviation from tlapm: LevelComparison can prove a false goal if it ignores later CASE arms.
    case .caseOf(let lArms, let lOther):
      guard case .caseOf(let rArms, let rOther) = right.core else { return false }
      let sameArms = try isPairwise(lArms, rArms) { leftArm, rightArm in
        try recurse(leftArm.condition, rightArm.condition) && recurse(leftArm.body, rightArm.body)
      }
      guard sameArms else { return false }
      if let lOther, let rOther { return try recurse(lOther, rOther) }
      return lOther == nil && rOther == nil
    case .string(let lValue):
      guard case .string(let rValue) = right.core else { return false }
      return isSameUtf16Text(lValue, rValue)
    case .num(let lInt, let lFrac):
      guard case .num(let rInt, let rFrac) = right.core else { return false }
      return isSameUtf16Text(lInt, rInt) && isSameUtf16Text(lFrac, rFrac)
    case .at(let lExcept):
      guard case .at(let rExcept) = right.core else { return false }
      return lExcept == rExcept
    case .parens:
      return false
    }
  }
}

private func compare(
  _ factScope: ProofScope?, _ goalScope: ProofScope?, _ fact: Expr, _ goal: Expr
) throws -> Bool {
  let comparer = LevelComparer()
  let isMatch = try comparer.isSame(factScope, goalScope, fact, goal)
  let factHyps = getScopeHyps(factScope)
  let isDeclared = try comparer.renaming.entries.map { entry -> Bool in
    if isSameUtf16Text(entry.key, entry.value) { return true }
    var isFound = false
    for hyp in factHyps {
      switch hyp.core {
      case .fact:
        continue
      case .defn(let defnHyp):
        guard case .operator(let name, _, _) = defnHyp.definition.core else {
          throw TlapmBugError()
        }
        if isSameUtf16Text(name, entry.key) { isFound = true }
      case .fresh(let fresh):
        if isSameUtf16Text(fresh.name, entry.key) { isFound = true }
      case .flex(let name):
        if isSameUtf16Text(name, entry.key) { isFound = true }
      }
    }
    return isFound
  }
  return isMatch && isDeclared.allSatisfy { $0 }
}

func checkLevelChange(_ sequent: Sequent) throws -> Sequent {
  let goalScope = adjoinAll(nil, sequent.context)
  var isProved = false
  for (index, hyp) in sequent.context.enumerated() {
    guard case .fact(let factHyp) = hyp.core, factHyp.visibility == .visible else { continue }
    let factScope = getScopeAt(goalScope, sequent.context.count - index)
    let fact = factHyp.expression
    let matched: Bool
    if case .sequent(let inner) = fact.core {
      matched = try compare(
        adjoinAll(factScope, inner.context), goalScope, inner.active, sequent.active)
    } else {
      matched = try compare(factScope, goalScope, fact, sequent.active)
    }
    if matched {
      isProved = true
      break
    }
  }
  if !isProved { throw TlaProverError("LevelComparison proof directive did not succeed.\n") }
  return Sequent(context: sequent.context, active: Expr(.internal(.true)))
}
