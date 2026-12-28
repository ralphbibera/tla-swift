/// tla-ts src/resolve.ts, lines 2211-2387

func isPendingSelectionReported(
  _ name: String,
  _ args: [Expression]?,
  _ selectorRange: SourceRange?,
  _ argumentsRange: SourceRange?,
  _ scope: LocalName?,
  _ unit: ResolveUnit
) throws -> Bool {
  guard
    let pending = lookupLocal(scope, name) ?? getModuleBinding(name, unit, nil),
    pending.isPending, let selectorRange, let argumentsRange
  else { return false }
  if let args, args.count != pending.arity {
    unit.errors.push(
      SanyError(
        location: formatRange(argumentsRange),
        message: "The operator \(name) requires \(pending.arity) arguments."))
    return true
  }
  for argument in args ?? [] { try resolveExpression(argument, scope, unit) }
  unit.errors.push(
    SanyError(
      location: formatRange(selectorRange),
      message: "Subexpression of  `\(name)' used inside the operator's definition."))
  return true
}

func isUnselectableReported(_ reference: Expression, _ scope: LocalName?, _ unit: ResolveUnit)
  -> Bool
{
  let head = getSelectors(reference)[0]
  guard head.kind == .name, let range = getItem(reference.selectorRanges, 0) else { return false }
  let local = lookupLocal(scope, head.name!)
  guard let binding = local ?? findSymbol(head.name!, unit) else { return false }
  if isSelectableKind(binding.kind) && local?.nonFactStep == nil { return false }
  reportUnselectable(head.name!, range, unit)
  return true
}

// SANY's Generator#selectorToNode stops at a selection's first name when it names a symbol other than an instance.
func isStoppedAtHead(_ reference: Expression, _ scope: LocalName?, _ unit: ResolveUnit) -> Bool {
  let head = getSelectors(reference)[0]
  guard head.kind == .name, let range = getItem(reference.selectorRanges, 0) else { return false }
  let binding =
    lookupLocal(scope, head.name!)
    ?? findSymbol(head.name!, unit)
    ?? getModuleBinding(head.name!, unit, range)
  return binding != nil && binding?.kind != .instance
}

func isHeadReported(
  _ reference: Expression,
  _ isDefEntry: Bool,
  _ scope: LocalName?,
  _ unit: ResolveUnit
) throws -> Bool {
  if isUnselectableReported(reference, scope, unit) { return true }
  let head = getSelectors(reference)[0]
  return try head.kind == .name
    && isPendingSelectionReported(
      head.name!,
      isDefEntry ? nil : head.args,
      getItem(reference.selectorRanges, 0),
      (reference.kind == .identifier ? nil : getItem(reference.argumentRanges, 0) ?? nil)
        ?? reference.location.range,
      scope,
      unit)
}

func isSubexpressionReported(_ expression: Expression, _ scope: LocalName?, _ unit: ResolveUnit)
  throws -> Bool
{
  if try isHeadReported(expression, false, scope, unit)
    || isInstanceArityReported(expression, scope, unit)
    || isSelectionReported(expression, scope, unit)
  {
    return true
  }
  let head = expression.selectors[0]
  let range = getItem(expression.selectorRanges, 0)
  let nameCount = expression.selectors.firstIndex { $0.kind != .name } ?? -1
  let named =
    nameCount == -1
    ? Array(expression.selectors.dropLast()) : Array(expression.selectors.prefix(nameCount))
  let names = named.compactMap { $0.kind == .name ? $0.name : nil }
  let symbolIndex =
    isStoppedAtHead(expression, scope, unit)
    ? -1
    : names.indices.first { index in
      index > 0
        && (findBinding(names.prefix(index + 1).joined(separator: "!"), scope, unit)?.kind
          ?? .instance) != .instance
    } ?? -1
  let isInstance =
    names.count > 1
    && (lookupLocal(scope, names[0]) ?? getModuleBinding(names[0], unit, nil))?.kind == .instance
  let lastRange = getItem(expression.selectorRanges, nameCount - 1)
  if isInstance && symbolIndex == -1, let range, let lastRange {
    _ = try matchInstanceArguments(
      expression.selectors,
      expression.selectorRanges,
      getInstances(names, scope, unit, names.count),
      scope,
      unit)
    unit.errors.push(
      SanyError(
        location: formatRange(
          SourceRange(module: range.module, start: range.start, end: lastRange.end)),
        message: "Unknown operator: `\(resolveSynonym(names.joined(separator: "!")))'."))
    return true
  }
  let name = names.prefix(symbolIndex + 1).joined(separator: "!")
  let symbol = symbolIndex > 0 ? findBinding(name, scope, unit) : nil
  func getArgumentCount(_ end: Int) -> Int {
    expression.selectors.prefix(end).reduce(0) { $0 + $1.args.count }
  }
  let argumentCount = getArgumentCount(symbolIndex + 1)
  let argumentRange =
    (getItem(expression.argumentRanges, symbolIndex) ?? nil) ?? expression.location.range
  if let symbol, symbol.arity != argumentCount, let argumentRange {
    unit.errors.push(
      SanyError(
        location: formatRange(argumentRange),
        message:
          "The operator \(resolveSynonym(name)) requires \(symbol.arity - getArgumentCount(symbolIndex)) arguments."
      ))
    return true
  }
  if head.kind == .name, let range, let lastRange {
    let binding = lookupLocal(scope, head.name!) ?? findSymbol(head.name!, unit)
    let isUnknown = binding == nil && !isFact(head.name!, unit)
    if expression.selectors[1].kind != .name && (isUnknown || binding?.kind == .instance) {
      _ = try matchInstanceArguments(
        expression.selectors,
        expression.selectorRanges,
        getInstances([head.name!], scope, unit, 1),
        scope,
        unit)
      unit.errors.push(
        SanyError(
          location: formatRange(range),
          message: "Unknown operator: `\(resolveSynonym(head.name!))'."))
      return true
    }
    if isUnknown && !isInstance && symbolIndex == -1 {
      unit.errors.push(
        SanyError(
          location: formatRange(
            SourceRange(module: range.module, start: range.start, end: lastRange.end)),
          message: "Unknown operator: `\(resolveSynonym(names.joined(separator: "!")))'."))
      return true
    }
  }
  for argument in expression.selectors.flatMap({ $0.args }) {
    try resolveArgument(argument, scope, unit)
  }
  guard let selected = checkReference(expression, scope, unit, .expression) else { return false }
  if case .none = selected.node { return true }
  return false
}

func reportUnknownModule(_ name: String, _ location: SourceLocation, _ unit: ResolveUnit) {
  guard let range = location.range else { return }
  if unit.isModuleKnown(name, location) { return }
  unit.errors.push(
    SanyError(
      location: formatRange(
        withRangeStart(
          range,
          Point(line: range.end.line, column: range.end.column - name.utf16.count + 1))),
      message: "Module `\(name)' used without being extended or instantiated."))
}
