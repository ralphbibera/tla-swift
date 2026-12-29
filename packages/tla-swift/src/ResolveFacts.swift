/// tla-ts src/resolve.ts, lines 2388-2650

func checkFact(_ fact: Fact, _ reference: Fact, _ scope: LocalName?, _ unit: ResolveUnit) throws
  -> String?
{
  guard case .expression(let fact) = fact else {
    if case .moduleFact(let name, let location) = fact {
      reportUnknownModule(name, location, unit)
    }
    return nil
  }
  var referenced: Expression?
  if case .expression(let expression) = reference {
    referenced = expression
  }
  if fact.kind == .exceptAt, let range = fact.location.range {
    unit.errors.push(
      SanyError(
        location: formatRange(range),
        message: "Unknown operator: `@'."
      ))
    return builtinLocation
  }
  if let referenced, isReference(referenced),
    try isHeadReported(referenced, false, scope, unit)
      || (isStoppedAtHead(referenced, scope, unit)
        && (try isSelectionReported(fact, scope, unit)))
  {
    return builtinLocation
  }
  let hidden = getHiddenExpressionLocation(fact, referenced ?? fact, scope, unit)
  if selections.has(fact) {
    try resolveExpression(fact, scope, unit)
    return hidden
  }
  if try isInstanceArityReported(fact, scope, unit) { return builtinLocation }
  let selected = checkReference(fact, scope, unit, .fact)
  if let selected {
    guard let node = selected.node else { return builtinLocation }
    switch node {
    case .newSymbol: return nil
    case .assumeProve(let inner) where inner.label == nil: return nil
    default: return fact.location.range.map(formatRange)
    }
  }
  if fact.kind == .subexpression {
    return try isSubexpressionReported(fact, scope, unit) ? builtinLocation : hidden
  }
  let name = fact.kind == .identifier ? fact.name! : fact.kind == .apply ? fact.operatorName! : ""
  if fact.kind == .identifier, lookupLocal(scope, name)?.nonFactStep != nil {
    unit.errors.push(
      SanyError(
        location: formatRange(getSpelledNameRange(fact, name)),
        message: "Step number of non-fact used as a fact"
      ))
    return builtinLocation
  }
  let theorem = unit.bindings.get(name)
  if fact.kind == .apply, let theorem, theorem.kind == .theorem, theorem.arity != fact.args.count {
    try reportApplyArity(fact, name, theorem.arity, scope, unit)
    return builtinLocation
  }
  if fact.kind == .apply, let theorem, theorem.kind == .theorem, let params = theorem.params {
    _ = try matchOperatorArguments(fact, name, params, scope, unit)
  }
  let instance = lookupLocal(scope, name) ?? getModuleBinding(name, unit, nil)
  if fact.kind == .identifier, let instance, instance.kind == .instance, instance.arity != 0 {
    unit.errors.push(
      SanyError(
        location: formatRange(getSpelledNameRange(fact, name)),
        message: "The operator \(name) requires \(instance.arity) arguments."
      ))
    return builtinLocation
  }
  if !isFact(name, unit)
    && lookupLocal(scope, name)?.goal == nil
    && !(fact.kind == .identifier && isInstanceName(name, scope, unit))
  {
    try resolveExpression(fact, scope, unit)
  }
  return hidden
}

func isDefinitionEntry(
  _ def: Fact, _ entryErrors: [DefEntryError], _ scope: LocalName?, _ unit: ResolveUnit
) throws -> Bool {
  guard case .expression(let def) = def else {
    if case .moduleFact(let name, let location) = def {
      reportUnknownModule(name, location, unit)
      return unit.isModuleKnown(name, location)
    }
    return false
  }
  unit.errors.push(
    contentsOf: entryErrors.map { error in
      SanyError(location: formatSanyLocation(error.location), message: error.message)
    })
  if entryErrors.count > 0 { return false }
  let binder = getDefEntryBinder(def)
  let reference = binder ?? selections.get(def) ?? def
  guard let range = reference.location.range else { return true }
  let name =
    reference.kind == .identifier
    ? reference.name!
    : reference.kind == .apply || reference.kind == .operatorReference
      ? reference.operatorName!
      : ""
  let local = lookupLocal(scope, name)
  let binding = local ?? findSymbol(name, unit) ?? getModuleBinding(name, unit, range)
  if binding == nil && isFact(name, unit) { return true }
  // Deviation from SANY: Generator#genIdToSelector throws an internal error on the arguments of a name after a prefix, as in DEF A!B(1); tla-swift rejects them as Generator#selectorToNode rejects a selector's arguments in a DEF clause.
  let isDefined: Bool
  if isReference(reference) && getSelectors(reference).count > 1
    && (binding == nil || getSelectorArgumentError(reference, true) != nil
      || isStoppedAtHead(reference, scope, unit))
  {
    isDefined = try isDefinitionSelected(def, reference, scope, unit)
  } else {
    isDefined = name.isEmpty || isDefinitionName(name, local, binding, range, unit)
  }
  if isDefined { return true }
  unit.errors.push(
    SanyError(
      location: formatRange((binder != nil ? def : reference).location.range ?? range),
      message: "DEF clause entry should describe a defined operator."
    ))
  return false
}

func isDefinitionName(
  _ name: String, _ local: LocalName?, _ binding: Binding?, _ range: SourceRange,
  _ unit: ResolveUnit
) -> Bool {
  if binding == nil {
    unit.errors.push(
      SanyError(
        location: formatRange(range),
        message: "Unknown operator: `\(resolveSynonym(name))'."
      ))
  }
  if local?.nonFactStep == .define { return true }
  if local?.nonFactStep != nil {
    unit.errors.push(
      SanyError(
        location: formatRange(range),
        message: "DEF clause entry refers to a non-definition step."
      ))
  }
  return binding != nil && isSelectableKind(binding!.kind) && !isStepName(name)
}

func isDefinitionSelected(
  _ def: Expression, _ reference: Expression, _ scope: LocalName?, _ unit: ResolveUnit
) throws -> Bool {
  func report(_ range: SourceRange?, _ message: String) -> Bool {
    if let range {
      unit.errors.push(SanyError(location: formatRange(range), message: message))
    }
    return false
  }
  let argumentError = getSelectorArgumentError(reference, true)
  if let argumentError, argumentError.index == 0 {
    return report(argumentError.range, argumentError.message)
  }
  if try isHeadReported(reference, true, scope, unit) { return false }
  let selectors = getSelectors(reference)
  let ranges = reference.selectorRanges
  let failed = selectionErrors.get(def)
  if failed == nil && !selections.has(def) {
    if let argumentError { return report(argumentError.range, argumentError.message) }
    if checkReference(reference, scope, unit, .definition) != nil { return false }
    let first = getItem(ranges, 0)
    let last = getItem(ranges, selectors.lastIndex { $0.kind == .name } ?? -1)
    let names = selectors.flatMap { selector in
      selector.kind == .name ? [selector.name!] : []
    }
    let range = first.flatMap { first in last.map { withRangeEnd(first, $0.end) } }
    return report(
      range,
      "Unknown operator: `\(resolveSynonym(names.joined(separator: "!")))'."
    )
  }
  if let argumentError { return report(argumentError.range, argumentError.message) }
  let error: SanyError?
  if let failed {
    error = findNullError(failed.nulls) ?? failed.error
  } else {
    error = findNullError(nullSelections.get(def))
  }
  if let error {
    unit.errors.push(error)
    return false
  }
  return selectors.last?.kind == .name && getItem(selectors, selectors.count - 2)?.kind != .name
}

func getHiddenExpressionLocation(
  _ fact: Expression, _ reference: Expression, _ scope: LocalName?, _ unit: ResolveUnit
) -> String? {
  let range = fact.location.range.map(formatRange)
  if selections.has(fact) {
    return findNullError(nullSelections.get(fact)) != nil
      ? builtinLocation
      : reference.location.range.map(formatRange)
  }
  if selectionErrors.has(fact) || fact.kind == .exceptAt { return builtinLocation }
  switch fact.kind {
  case .number, .string, .decimal, .letIn, .label:
    return nil
  case .identifier, .apply, .subexpression:
    let first = getSelectors(fact)[0]
    if fact.kind == .subexpression || first.kind != .name { return nil }
    let name = fact.kind == .identifier ? fact.name! : fact.operatorName!
    let goal = lookupLocal(scope, first.name!)?.goal ?? getGoal(first.name!, unit)
    if isFact(name, unit)
      || goal != nil
      || (isStepName(name) && lookupLocal(scope, name) != nil)
      || (fact.kind == .identifier && isInstanceName(name, scope, unit))
    {
      return nil
    }
    let binding = findBinding(name, scope, unit)
    let count = fact.kind == .apply ? fact.args.count : 0
    // Deviation from SANY: UseOrHideNode#factCheck crashes on a fact whose operator Generator#generateExpression could not resolve, where tla-swift reports it like a null node.
    return binding?.arity == count ? range : builtinLocation
  default:
    return range
  }
}

func checkUseOrHide(_ statement: FactStatement, _ scope: LocalName?, _ unit: ResolveUnit) throws {
  let references = factReferences.get(statement.owner) ?? statement.facts
  var hidden: [String?] = []
  for (index, fact) in statement.facts.enumerated() {
    hidden.append(try checkFact(fact, references[index], scope, unit))
  }
  let factCount = statement.facts.filter { fact in
    if case .moduleFact(let name, let location) = fact {
      return unit.isModuleKnown(name, location)
    }
    return true
  }.count
  var defCount = 0
  for (index, def) in statement.defs.enumerated() {
    if try isDefinitionEntry(def, statement.defErrors?[index] ?? [], scope, unit) {
      defCount += 1
    }
  }
  for location in hidden {
    if let location, statement.kind == .hide {
      unit.errors.push(
        SanyError(
          location: location,
          message:
            "The only expression allowed as a fact in a HIDE is \nthe name of a theorem, assumption, or step."
        ))
    }
  }
  let range = statement.location.range
  if factCount + defCount == 0, let range {
    let location = formatRange(range)
    if !statement.isOnly && statement.facts.count + statement.defs.count == 0 {
      unit.errors.push(SanyError(location: location, message: "Empty BY, USE, or HIDE"))
    }
    unit.errors.push(
      SanyError(
        location: location,
        message: statement.kind == .by ? "Empty BY" : "Empty USE or HIDE statement."
      ))
  }
}
