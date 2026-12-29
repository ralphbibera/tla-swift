/// tla-ts src/resolve.ts, lines 2651-2934

func resolveNewSymbol(_ symbol: NewSymbol, _ scope: LocalName?, _ unit: ResolveUnit)
  throws -> LocalName?
{
  if let set = symbol.set { try resolveExpression(set, scope, unit) }
  return bindName(
    scope,
    symbol.name,
    Binding(kind: .new(symbol.level), arity: symbol.arity, range: symbol.nameRange),
    unit)
}

func resolveAssumeProve(
  _ assumeProve: AssumeProve, _ scope: LocalName?, _ unit: ResolveUnit,
  _ isNested: Bool = false
) throws -> LocalName? {
  let isBoxed = assumeProve.isBoxed == true
  let range = assumeProve.location.range
  func report(_ message: String) {
    guard let range else { return }
    let end = Point(
      line: range.start.line, column: range.start.column + (isBoxed ? 7 : 5))
    unit.errors.push(
      SanyError(location: formatRange(withRangeEnd(range, end)), message: message))
  }
  if isBoxed != (assumeProve.isProveBoxed == true) {
    report(
      isBoxed
        ? "[]ASSUME matched by PROVE instead of []PROVE"
        : "ASSUME matched by []PROVE instead of PROVE")
  }
  if isBoxed && lookupLocal(scope, inAssume) != nil {
    report("[]ASSUME used within the scope of an ordinary ASSUME's assumptions")
  }
  let assumeScope: LocalName? =
    isBoxed
    ? scope
    : Binding(kind: .constant, arity: 0, name: inAssume, parent: scope)
  var currentScope = assumeScope
  var currentUnit = unit
  for assumption in assumeProve.assumptions {
    switch assumption {
    case .newSymbol(let symbol):
      currentScope = try resolveNewSymbol(symbol, currentScope, currentUnit)
      if isNested { currentUnit.isLabelForbidden = true }
    case .expression(let expression):
      try resolveExpression(expression, currentScope, currentUnit)
    case .assumeProve(let assumption):
      if assumption.label == nil {
        _ = try resolveAssumeProve(assumption, currentScope, currentUnit, true)
      } else if let label = assumption.label, !isLabelReported(label.location, currentUnit) {
        var labelUnit = currentUnit
        labelUnit.labelParams = []
        labelUnit.labels = LabelSet()
        _ = try resolveAssumeProve(assumption, currentScope, labelUnit, true)
        checkLabel(label.name, [], nil, label.location, currentScope, currentUnit)
      }
    }
  }
  try resolveExpression(assumeProve.conclusion, currentScope, currentUnit)
  return currentScope
}

func resolveStatement(
  _ statement: TheoremStatement, _ scope: LocalName?, _ unit: ResolveUnit
) throws -> LocalName? {
  if case .assumeProve(let assumeProve) = statement {
    return try resolveAssumeProve(assumeProve, scope, unit)
  }
  if case .expression(let expression) = statement {
    try resolveExpression(expression, scope, unit)
  }
  return scope
}

func resolveProof(_ proof: Proof?, _ scope: LocalName?, _ outer: ResolveUnit) throws {
  var unit = outer
  if outer.hasLabelScope { unit.hasLabelScope = false }
  if let proof, proof.kind == .by {
    try checkUseOrHide(FactStatement(proof), scope, unit)
  }
  guard let proof, proof.kind == .steps else { return }
  let atSteps = getAtSteps(proof.steps)
  var current = scope
  for step in proof.steps {
    current = try resolveStep(step, current, unit, atSteps.get(ObjectIdentifier(step))?.at)
  }
}

func getInstanceBinding(_ instance: Instance) -> Binding {
  Binding(
    kind: .instance,
    arity: instance.params.count,
    params: instance.params.map(\.arity),
    range: instance.location.range)
}

func resolveLocalInstance(_ instance: Instance, _ scope: LocalName?, _ unit: ResolveUnit)
  throws -> LocalName?
{
  let instanced = try resolveInstance(instance, scope, unit)
  if instance.name == nil { return instanced }
  return bindName(instanced, instance.name!, getInstanceBinding(instance), unit)
}

func getStepGoal(_ body: StepBody, _ location: SourceLocation) -> Goal? {
  func createGoal(_ keyword: String, _ statement: Expression) -> Goal {
    Goal(
      statement: .expression(statement), isSuffices: false, isInProof: false, keyword: keyword)
  }
  switch body.kind {
  case .have:
    let tuple = Expression(kind: .tuple, location: location)
    tuple.elements = [body.expression!]
    return createGoal("HAVE", tuple)
  case .caseOf:
    let tuple = Expression(kind: .tuple, location: location)
    tuple.elements = [body.expression!]
    return createGoal("CASE", tuple)
  case .witness:
    let tuple = Expression(kind: .tuple, location: location)
    tuple.elements = body.expressions
    return createGoal("WITNESS", tuple)
  case .take:
    let tuple = Expression(kind: .tuple, location: location)
    tuple.elements = getBoundSets(body.bounds)
    return createGoal("TAKE", tuple)
  case .pick:
    if body.bounds.count > 0 {
      let exists = Expression(kind: .exists, location: location)
      exists.bounds = body.bounds
      exists.body = body.body
      return createGoal("PICK", exists)
    }
    let quantifier = Expression(kind: .unboundedQuantifier, location: location)
    quantifier.quantifier = .exists
    quantifier.names = body.names
    quantifier.body = body.body
    return createGoal("PICK", quantifier)
  case .qed:
    let tuple = Expression(kind: .tuple, location: location)
    tuple.elements = []
    return createGoal("QED step", tuple)
  default:
    return nil
  }
}

func moveStep(_ named: LocalName?, _ from: LocalName?, _ parent: LocalName?) -> LocalName? {
  if parent === from { return named }
  if let named, named !== from {
    let moved = named.copy()
    moved.parent = parent
    return moved
  }
  return parent
}

func resolveStep(
  _ step: ProofStep, _ scope: LocalName?, _ unit: ResolveUnit, _ stepAt: Expression?
) throws -> LocalName? {
  let body = step.body
  var stepUnit = unit
  if step.name != nil {
    stepUnit.hasLabelScope = true
    stepUnit.labelParams = []
    stepUnit.labels = LabelSet()
  }
  let goal = getStepGoal(body, step.location)
  let start = step.head.start
  let token = Array(step.token.utf16)
  let numberRange: SourceRange? =
    step.name == nil
    ? nil
    : withRangeEnd(
      step.head, Point(line: start.line, column: start.column + token.count - 1))
  if numberRange != nil
    && (getItem(token, 1) == 42 || getItem(token, 1) == 43)
  {
    unit.errors.push(
      SanyError(
        location: formatRange(numberRange!),
        message: "<*> and <+> cannot be used for a named step."
      ))
  }
  func bindStep(_ parent: LocalName?, _ stepGoal: Goal?) -> LocalName? {
    if step.name == nil { return parent }
    return bindName(
      parent,
      step.name!,
      Binding(kind: .theorem, arity: 0, range: numberRange, goal: stepGoal),
      unit)
  }
  func bindNonFactStep(_ parent: LocalName?, _ nonFactStep: NonFactStep) -> LocalName? {
    if step.name == nil { return parent }
    return bindName(
      parent,
      step.name!,
      Binding(kind: .theorem, arity: 0, range: step.head, nonFactStep: nonFactStep),
      unit)
  }
  switch body.kind {
  case .assertion:
    var assertUnit = stepUnit
    assertUnit.stepAt = stepAt
    let assumed = try resolveStatement(body.statement!, scope, assertUnit)
    var keyword: String? = nil
    if body.isSuffices, case .expression = body.statement! {
      keyword = "SUFFICES"
    }
    let assertion = Goal(
      statement: body.statement!, isSuffices: body.isSuffices, isInProof: true,
      keyword: keyword)
    let named = bindStep(scope, assertion)
    try resolveProof(
      step.proof, moveStep(named, scope, body.isSuffices ? scope : assumed), unit)
    assertion.isInProof = false
    return moveStep(named, scope, body.isSuffices ? assumed : scope)
  case .useOrHide:
    try checkUseOrHide(FactStatement(body.useOrHide!), scope, unit)
    return bindNonFactStep(scope, body.useOrHide!.kind == .hide ? .hide : .use)
  case .instance:
    return bindNonFactStep(try resolveLocalInstance(body.instance!, scope, stepUnit), .instance)
  case .define:
    var current = scope
    for definition in body.definitions {
      switch definition {
      case .definition(let definition):
        current = try resolveDefinitions([definition], current, unit, [], [], unit.recursive)
      case .instance(let instance):
        current = try resolveLocalInstance(instance, current, stepUnit)
      }
    }
    return bindNonFactStep(current, .define)
  case .have, .caseOf:
    try resolveExpression(body.expression!, scope, stepUnit)
    let named = bindStep(scope, goal)
    try resolveProof(step.proof, named, unit)
    return named
  case .witness:
    for expression in body.expressions {
      try resolveExpression(expression, scope, stepUnit)
    }
    return bindStep(scope, goal)
  case .take:
    return bindStep(
      bindNames(
        try resolveBounds(body.bounds, scope, stepUnit),
        body.names, body.nameRanges, stepUnit),
      goal)
  case .pick:
    let picked = bindNames(
      try resolveBounds(body.bounds, scope, stepUnit),
      body.names, body.nameRanges, stepUnit)
    var pickedUnit = stepUnit
    pickedUnit.labelParams =
      stepUnit.labelParams + getBoundNames(body.bounds) + body.names
    try resolveExpression(body.body!, picked, pickedUnit)
    let named = bindStep(scope, goal)
    try resolveProof(step.proof, named, unit)
    return moveStep(named, scope, picked)
  default:
    let named = bindStep(scope, goal)
    try resolveProof(step.proof, named, unit)
    return named
  }
}

func getTheoremGoal(_ theorem: Theorem) -> Goal? {
  if theorem.name != nil, case .assumeProve = theorem.statement {
    return Goal(
      statement: theorem.statement, isSuffices: false, isInProof: false, keyword: nil)
  }
  return nil
}

func resolveTheorem(
  _ theorem: Theorem, _ unit: ResolveUnit, _ bindings: any ModuleBindings,
  _ isDefinitionBody: Bool
) throws {
  let scope: LocalName? =
    isDefinitionBody ? nil : try resolveStatement(theorem.statement, nil, unit)
  let goal = getTheoremGoal(theorem)
  if theorem.name != nil {
    bindModuleName(
      bindings,
      theorem.name!,
      Binding(kind: .theorem, arity: 0, range: theorem.location.range, goal: goal),
      unit)
  }
  if goal != nil { goal!.isInProof = true }
  try resolveProof(theorem.proof, scope, unit)
  if goal != nil { goal!.isInProof = false }
}
