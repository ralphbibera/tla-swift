struct LevelComparisonDeclaration {
  enum Kind: Equatable {
    case level(ObligationLevel)
    case variable
    case definition
  }

  let name: String
  let kind: Kind
  let level: Int
}

private let levelComparisonRanks: [ObligationLevel: Int] = [
  .constant: 0, .state: 1, .action: 2, .temporal: 3,
]

private struct LevelComparisonBinder {
  let name: String
  let domain: Expr?
  let body: Expr
}

private func levelComparisonIsPairwise<Item>(
  _ left: [Item], _ right: [Item], _ isSameItem: (Item, Item) throws -> Bool
) rethrows -> Bool {
  guard left.count == right.count else { return false }
  for index in left.indices where !(try isSameItem(left[index], right[index])) { return false }
  return true
}

private func levelComparisonSortedFields(_ fields: [ObligationField]) -> [ObligationField] {
  var seen: Set<String> = []
  var result: [ObligationField] = []
  for field in fields.reversed() where seen.insert(field.name).inserted {
    result.append(field)
  }
  return result.sorted { $0.name < $1.name }
}

private func levelComparisonGetDeclaration(
  _ scope: ObligationScope?, _ index: Int
) throws -> LevelComparisonDeclaration {
  guard let hypScope = getScopeAt(scope, index - 1) else { throw TlapmBugError() }
  switch hypScope.hyp.kind {
  case .fresh(let name, _, let level, _, _):
    return LevelComparisonDeclaration(
      name: name, kind: .level(level), level: levelComparisonRanks[level] ?? -1)
  case .flex(let name):
    return LevelComparisonDeclaration(name: name, kind: .variable, level: 1)
  case .defn(let definition, _, _, _, _):
    if case .operator(_, let body, _) = definition.kind {
      let level = try getLevelInfo(hypScope.rest, body).level
      return LevelComparisonDeclaration(name: definition.name, kind: .definition, level: level)
    }
    throw TlapmBugError()
  default:
    throw TlapmBugError()
  }
}

private func levelComparisonBindBounds(
  _ scope: ObligationScope?, _ bounds: [ObligationBound]
) -> ObligationScope? {
  adjoinAll(scope, bounds.map(getBoundFresh))
}

private func levelComparisonBindParams(
  _ scope: ObligationScope?, _ params: [ObligationParam]
) -> ObligationScope? {
  adjoinAll(scope, params.map(getParamFresh))
}

private func levelComparisonBindDefinitions(
  _ scope: ObligationScope?, _ definitions: [Defn]
) -> ObligationScope? {
  adjoinAll(scope, definitions.map(getLocalDefn))
}

private func levelComparisonBindFlexible(
  _ scope: ObligationScope?, _ names: [String]
) -> ObligationScope? {
  adjoinAll(scope, names.map { Hyp(kind: .flex($0)) })
}

func levelComparisonCompare(
  _ factScope: ObligationScope?, _ goalScope: ObligationScope?,
  _ fact: Expr, _ goal: Expr
) throws -> Bool {
  var renaming: [String: String] = [:]

  func isSameIndex(
    _ leftScope: ObligationScope?, _ rightScope: ObligationScope?,
    _ leftIndex: Int, _ rightIndex: Int
  ) throws -> Bool {
    let left = try levelComparisonGetDeclaration(leftScope, leftIndex)
    let right = try levelComparisonGetDeclaration(rightScope, rightIndex)
    if case .level(.unknown) = left.kind { return leftIndex == rightIndex }
    if left.kind == .variable || left.kind == .definition {
      return left.name == right.name && right.kind == left.kind
    }
    var rightLevel: Int?
    if case .level(let rightLevelValue) = right.kind {
      rightLevel = levelComparisonRanks[rightLevelValue]
    }
    let isLower =
      (rightLevel != nil && rightLevel! <= left.level) ||
      (right.kind == .definition && right.level <= left.level)
    if !isLower { return false }
    if let renamed = renaming[left.name] { return renamed == right.name }
    renaming[left.name] = right.name
    return true
  }

  func isSameFields(
    _ leftScope: ObligationScope?, _ rightScope: ObligationScope?,
    _ left: [ObligationField], _ right: [ObligationField]
  ) throws -> Bool {
    try levelComparisonIsPairwise(left, right) { leftField, rightField in
      try leftField.name == rightField.name
        && isSame(leftScope, rightScope, leftField.value, rightField.value)
    }
  }

  func isSameDefinition(
    _ leftScope: ObligationScope?, _ rightScope: ObligationScope?,
    _ left: Defn, _ right: Defn
  ) throws -> Bool {
    switch (left.kind, right.kind) {
    case (.operator(_, let leftBody, _), .operator(_, let rightBody, _)):
      return try isSame(leftScope, rightScope, leftBody, rightBody)
    case (.bpragma(_, let leftBody, _), .bpragma(_, let rightBody, _)):
      return try isSame(leftScope, rightScope, leftBody, rightBody)
    case (.instance(_, let leftInstance), .instance(_, let rightInstance)):
      let leftArgs = leftInstance.args
      let rightArgs = rightInstance.args
      let bindArgs: (ObligationScope?, [String]) -> ObligationScope? = { scope, args in
        adjoinAll(scope, args.map { getFresh($0, .unknown) })
      }
      let getFields: (InstanceDefinition) -> [ObligationField] = { definition in
        levelComparisonSortedFields(
          definition.substitutions.map { ObligationField(name: $0.name, value: $0.expression) })
      }
      return try levelComparisonIsPairwise(leftArgs, rightArgs) { $0 == $1 }
        && leftInstance.module == rightInstance.module
        && (try isSameFields(
          bindArgs(leftScope, leftArgs), bindArgs(rightScope, rightArgs),
          getFields(leftInstance), getFields(rightInstance)))
    default:
      return false
    }
  }

  func isSameBounds(
    _ leftScope: ObligationScope?, _ rightScope: ObligationScope?,
    _ left: [ObligationBound], _ right: [ObligationBound]
  ) throws -> Bool {
    try levelComparisonIsPairwise(left, right) { leftBound, rightBound in
      if leftBound.level != rightBound.level { return false }
      if case .domain(let leftDomain) = leftBound.domain,
        case .domain(let rightDomain) = rightBound.domain
      {
        return try isSame(leftScope, rightScope, leftDomain, rightDomain)
      }
      switch (leftBound.domain, rightBound.domain) {
      case (.noDomain, .noDomain), (.ditto, .ditto):
        return true
      default:
        return false
      }
    }
  }

  func isSameHyp(
    _ leftScope: ObligationScope?, _ rightScope: ObligationScope?,
    _ left: Hyp, _ right: Hyp
  ) throws -> Bool {
    switch (left.kind, right.kind) {
    case (
      .fresh(let leftName, let leftShape, let leftLevel, let leftDomain, _),
      .fresh(let rightName, let rightShape, let rightLevel, let rightDomain, _)
    ):
      _ = leftName
      _ = rightName
      if leftLevel != rightLevel || leftShape != rightShape { return false }
      if let leftDomain, let rightDomain {
        return try isSame(leftScope, rightScope, leftDomain, rightDomain)
      }
      return leftDomain == nil && rightDomain == nil
    case (.flex, .flex):
      return true
    case (.defn(let leftDefinition, _, _, let leftIsLocal, _),
      .defn(let rightDefinition, _, _, let rightIsLocal, _)):
      return (try isSameDefinition(leftScope, rightScope, leftDefinition, rightDefinition))
        && leftIsLocal == rightIsLocal
    case (.fact(let leftExpression, _, _, _), .fact(let rightExpression, _, _, _)):
      return try isSame(leftScope, rightScope, leftExpression, rightExpression)
    default:
      return false
    }
  }

  func isSameContext(
    _ leftScope: ObligationScope?, _ rightScope: ObligationScope?,
    _ left: [Hyp], _ right: [Hyp]
  ) throws -> Bool {
    if left.isEmpty || right.isEmpty { return left.isEmpty == right.isEmpty }
    return try isSameHyp(leftScope, rightScope, left[0], right[0])
      && isSameContext(
        adjoin(leftScope, left[0]), adjoin(rightScope, right[0]),
        Array(left.dropFirst()), Array(right.dropFirst()))
  }

  func isSameBinder(
    _ leftScope: ObligationScope?, _ rightScope: ObligationScope?,
    _ left: LevelComparisonBinder, _ right: LevelComparisonBinder
  ) throws -> Bool {
    guard let leftDomain = left.domain, let rightDomain = right.domain else {
      return try left.domain == nil && right.domain == nil
        && isSame(
          adjoin(leftScope, getFresh(left.name, .constant)),
          adjoin(rightScope, getFresh(right.name, .constant)),
          left.body, right.body)
    }
    return try isSame(leftScope, rightScope, leftDomain, rightDomain)
      && isSame(
        adjoin(leftScope, getBoundedFresh(left.name, leftDomain)),
        adjoin(rightScope, getBoundedFresh(right.name, rightDomain)),
        left.body, right.body)
  }

  func isSame(
    _ leftScope: ObligationScope?, _ rightScope: ObligationScope?,
    _ left: Expr, _ right: Expr
  ) throws -> Bool {
    if case .parens(let inner, _) = left.kind {
      return try isSame(leftScope, rightScope, inner, right)
    }
    if case .parens(let inner, _) = right.kind {
      return try isSame(leftScope, rightScope, left, inner)
    }
    func recurse(_ leftInner: Expr, _ rightInner: Expr) throws -> Bool {
      try isSame(leftScope, rightScope, leftInner, rightInner)
    }
    func recurseList(_ leftInner: [Expr], _ rightInner: [Expr]) throws -> Bool {
      try levelComparisonIsPairwise(leftInner, rightInner, recurse)
    }
    switch left.kind {
    case .ix(let leftIndex):
      if case .ix(let rightIndex) = right.kind {
        return try isSameIndex(leftScope, rightScope, leftIndex, rightIndex)
      }
      return false
    case .opaque(let leftName):
      if case .opaque(let rightName) = right.kind { return leftName == rightName }
      return false
    case .internal(let leftBuiltin):
      if case .internal(let rightBuiltin) = right.kind { return leftBuiltin == rightBuiltin }
      return false
    case .lambda(let leftParams, let leftBody):
      if case .lambda(let rightParams, let rightBody) = right.kind,
        leftParams.count == rightParams.count
      {
        return try isSame(
          levelComparisonBindParams(leftScope, leftParams),
          levelComparisonBindParams(rightScope, rightParams),
          leftBody, rightBody)
      }
      return false
    case .apply(let leftOperator, let leftArgs):
      if case .apply(let rightOperator, let rightArgs) = right.kind {
        return try recurse(leftOperator, rightOperator) && recurseList(leftArgs, rightArgs)
      }
      return false
    case .sequent(let leftSequent):
      if case .sequent(let rightSequent) = right.kind {
        return try isSameContext(
          leftScope, rightScope, leftSequent.context, rightSequent.context)
          && isSame(
            adjoinAll(leftScope, leftSequent.context),
            adjoinAll(rightScope, rightSequent.context),
            leftSequent.active, rightSequent.active)
      }
      return false
    case .bang(let leftExpression, let leftSelectors):
      guard case .bang(let rightExpression, let rightSelectors) = right.kind,
        try recurse(leftExpression, rightExpression)
      else { return false }
      var isPrefix = true
      for (index, selector) in leftSelectors.enumerated() {
        guard index < rightSelectors.count else { break }
        let other = rightSelectors[index]
        switch (selector, other) {
        case (.number(let value), .number(let otherValue)):
          isPrefix = value == otherValue
        case (.instance(let args), .instance(let otherArgs)):
          isPrefix = try recurseList(args, otherArgs)
        case (.label(let label, let args), .label(let otherLabel, let otherArgs)):
          isPrefix = try label == otherLabel && recurseList(args, otherArgs)
        default:
          isPrefix = false
        }
        if !isPrefix { break }
      }
      if isPrefix && leftSelectors.count != rightSelectors.count {
        throw TlapmBugError("Invalid_argument")
      }
      return isPrefix
    case .with(let leftExpression, _):
      if case .with(let rightExpression, _) = right.kind {
        return try recurse(leftExpression, rightExpression)
      }
      return false
    case .letExpr(let leftDefinitions, let leftBody):
      if case .letExpr(let rightDefinitions, let rightBody) = right.kind {
        return try levelComparisonIsPairwise(leftDefinitions, rightDefinitions) {
          leftDefinition, rightDefinition in
          try isSameDefinition(leftScope, rightScope, leftDefinition, rightDefinition)
        } && isSame(
          levelComparisonBindDefinitions(leftScope, leftDefinitions),
          levelComparisonBindDefinitions(rightScope, rightDefinitions),
          leftBody, rightBody)
      }
      return false
    case .ifExpr(let leftCondition, let leftConsequent, let leftAlternative):
      if case .ifExpr(let rightCondition, let rightConsequent, let rightAlternative) = right.kind {
        return try recurse(leftCondition, rightCondition)
          && recurse(leftConsequent, rightConsequent)
          && recurse(leftAlternative, rightAlternative)
      }
      return false
    case .list(let leftBullet, let leftItems):
      if case .list(let rightBullet, let rightItems) = right.kind {
        return try leftBullet == rightBullet && recurseList(leftItems, rightItems)
      }
      return false
    case .quant(let leftQuantifier, let leftBounds, let leftBody):
      if case .quant(let rightQuantifier, let rightBounds, let rightBody) = right.kind {
        return try leftQuantifier == rightQuantifier
          && isSameBounds(leftScope, rightScope, leftBounds, rightBounds)
          && isSame(
            levelComparisonBindBounds(leftScope, leftBounds),
            levelComparisonBindBounds(rightScope, leftBounds),
            leftBody, rightBody)
      }
      return false
    case .tquant(let leftQuantifier, let leftNames, let leftBody):
      if case .tquant(let rightQuantifier, let rightNames, let rightBody) = right.kind {
        return try leftQuantifier == rightQuantifier
          && levelComparisonIsPairwise(leftNames, rightNames) { $0 == $1 }
          && isSame(
            levelComparisonBindFlexible(leftScope, leftNames),
            levelComparisonBindFlexible(rightScope, rightNames),
            leftBody, rightBody)
      }
      return false
    case .choose(let name, let domain, let body):
      guard case .choose(let rightName, let rightDomain, let rightBody) = right.kind else {
        return false
      }
      let binder = LevelComparisonBinder(name: name, domain: domain, body: body)
      return try isSameBinder(
        leftScope, rightScope, binder,
        LevelComparisonBinder(name: rightName, domain: rightDomain, body: rightBody))
    case .setSt(let name, let domain, let body):
      guard case .setSt(let rightName, let rightDomain, let rightBody) = right.kind else {
        return false
      }
      let binder = LevelComparisonBinder(name: name, domain: domain, body: body)
      return try isSameBinder(
        leftScope, rightScope, binder,
        LevelComparisonBinder(name: rightName, domain: rightDomain, body: rightBody))
    case .setOf(let leftElement, let leftBounds):
      if case .setOf(let rightElement, let rightBounds) = right.kind {
        return try isSame(
          levelComparisonBindBounds(leftScope, leftBounds),
          levelComparisonBindBounds(rightScope, rightBounds),
          leftElement, rightElement)
          && isSameBounds(leftScope, rightScope, leftBounds, rightBounds)
      }
      return false
    case .setEnum(let leftElements):
      if case .setEnum(let rightElements) = right.kind {
        return try recurseList(leftElements, rightElements)
      }
      return false
    case .arrow(let leftDomain, let leftRange):
      if case .arrow(let rightDomain, let rightRange) = right.kind {
        return try recurse(leftDomain, rightDomain) && recurse(leftRange, rightRange)
      }
      return false
    case .fcn(let leftBounds, let leftBody):
      if case .fcn(let rightBounds, let rightBody) = right.kind {
        return try isSameBounds(leftScope, rightScope, leftBounds, rightBounds)
          && isSame(
            levelComparisonBindBounds(leftScope, leftBounds),
            levelComparisonBindBounds(rightScope, rightBounds),
            leftBody, rightBody)
      }
      return false
    case .fcnApp(let leftFunction, let leftArgs):
      if case .fcnApp(let rightFunction, let rightArgs) = right.kind {
        return try recurseList([leftFunction] + leftArgs, [rightFunction] + rightArgs)
      }
      return false
    case .tuple(let leftElements):
      if case .tuple(let rightElements) = right.kind {
        return try recurseList(leftElements, rightElements)
      }
      return false
    case .product(let leftElements):
      if case .product(let rightElements) = right.kind {
        return try recurseList(leftElements, rightElements)
      }
      return false
    case .rect(let leftFields):
      if case .rect(let rightFields) = right.kind {
        return try isSameFields(
          leftScope, rightScope,
          levelComparisonSortedFields(leftFields), levelComparisonSortedFields(rightFields))
      }
      return false
    case .record(let leftFields):
      if case .record(let rightFields) = right.kind {
        return try isSameFields(
          leftScope, rightScope,
          levelComparisonSortedFields(leftFields), levelComparisonSortedFields(rightFields))
      }
      return false
    case .except(let leftFunction, let leftSpecs):
      if case .except(let rightFunction, let rightSpecs) = right.kind {
        return try recurse(leftFunction, rightFunction)
          && levelComparisonIsPairwise(leftSpecs, rightSpecs) { leftSpec, rightSpec in
            try levelComparisonIsPairwise(leftSpec.trail, rightSpec.trail) {
              leftPoint, rightPoint in
              if case .dot(let leftField) = leftPoint {
                if case .dot(let rightField) = rightPoint { return leftField == rightField }
                return false
              }
              if case .apply(let leftExpression) = leftPoint,
                case .apply(let rightExpression) = rightPoint
              {
                return try recurse(leftExpression, rightExpression)
              }
              return false
            } && recurse(leftSpec.value, rightSpec.value)
          }
      }
      return false
    case .dot(let leftExpression, let leftField):
      if case .dot(let rightExpression, let rightField) = right.kind {
        return try recurse(leftExpression, rightExpression) && leftField == rightField
      }
      return false
    case .sub(let leftModal, let leftAction, let leftSubscript):
      if case .sub(let rightModal, let rightAction, let rightSubscript) = right.kind {
        return try leftModal == rightModal
          && recurse(leftAction, rightAction)
          && recurse(leftSubscript, rightSubscript)
      }
      return false
    case .tsub(let leftModal, let leftAction, let leftSubscript):
      if case .tsub(let rightModal, let rightAction, let rightSubscript) = right.kind {
        return try leftModal == rightModal
          && recurse(leftAction, rightAction)
          && recurse(leftSubscript, rightSubscript)
      }
      return false
    case .fair(let leftFairness, let leftSubscript, let leftAction):
      if case .fair(let rightFairness, let rightSubscript, let rightAction) = right.kind {
        return try leftFairness == rightFairness
          && recurse(leftSubscript, rightSubscript)
          && recurse(leftAction, rightAction)
      }
      return false
    case .caseExpr(let leftArms, let leftOther):
      if case .caseExpr(let rightArms, let rightOther) = right.kind {
        return try levelComparisonIsPairwise(leftArms, rightArms) { leftArm, rightArm in
          try recurse(leftArm.condition, rightArm.condition)
            && recurse(leftArm.body, rightArm.body)
        } && (leftOther != nil && rightOther != nil
          ? try recurse(leftOther!, rightOther!)
          : leftOther == nil && rightOther == nil)
      }
      return false
    case .string(let leftValue):
      if case .string(let rightValue) = right.kind { return leftValue == rightValue }
      return false
    case .num(let leftInteger, let leftFraction):
      if case .num(let rightInteger, let rightFraction) = right.kind {
        return leftInteger == rightInteger && leftFraction == rightFraction
      }
      return false
    case .at(let leftIsExcept):
      if case .at(let rightIsExcept) = right.kind { return leftIsExcept == rightIsExcept }
      return false
    case .parens:
      return false
    }
  }

  func levelComparisonBinder(_ expression: Expr) -> LevelComparisonBinder {
    switch expression.kind {
    case .choose(let name, let domain, let body):
      return LevelComparisonBinder(name: name, domain: domain, body: body)
    case .setSt(let name, let domain, let body):
      return LevelComparisonBinder(name: name, domain: domain, body: body)
    default:
      obligationFail("Expected binder expression")
    }
  }

  let isMatch = try isSame(factScope, goalScope, fact, goal)
  let factHyps = getScopeHyps(factScope)
  let isDeclared = renaming.map { left, right in
    left == right
      || factHyps.reduce(false) { isFound, hyp in
        if case .fact = hyp.kind { return isFound }
        if case .defn(let definition, _, _, _, _) = hyp.kind,
          case .operator = definition.kind
        {
          return isFound || definition.name == left
        }
        if case .defn = hyp.kind { return isFound }
        if case .fresh(let name, _, _, _, _) = hyp.kind { return isFound || name == left }
        if case .flex(let name) = hyp.kind { return isFound || name == left }
        return isFound
      }
  }
  return isMatch && isDeclared.allSatisfy { $0 }
}

func checkLevelChange(_ sequent: Sequent) throws -> Sequent {
  let goalScope = adjoinAll(nil, sequent.context)
  var isProved = false
  for (index, hyp) in sequent.context.enumerated() {
    guard case .fact(let expression, let visibility, _, _) = hyp.kind,
      visibility == .visible
    else { continue }
    let factScope = getScopeAt(goalScope, sequent.context.count - index)
    if case .sequent(let innerSequent) = expression.kind {
      if try levelComparisonCompare(
        adjoinAll(factScope, innerSequent.context), goalScope,
        innerSequent.active, sequent.active)
      {
        isProved = true
        break
      }
    } else if try levelComparisonCompare(factScope, goalScope, expression, sequent.active) {
      isProved = true
      break
    }
  }
  if !isProved {
    throw TlaProverError("LevelComparison proof directive did not succeed.\n")
  }
  return Sequent(context: sequent.context, active: Expr(.internal(.true)))
}
