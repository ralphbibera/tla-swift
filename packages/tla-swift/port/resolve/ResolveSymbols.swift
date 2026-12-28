/// tla-ts src/resolve.ts, lines 422-547

func getVisibleDefinition(_ name: String, _ unit: ResolveUnit) -> Definition? {
  guard let definition = unit.definitions.get(name) else { return nil }
  let binding = getModuleBinding(name, unit, nil)
  let isVisible: Bool
  if definition.isRecursive {
    isVisible = binding?.isPending == true || isSameRange(binding?.range, definition.location.range)
  } else {
    isVisible =
      definition !== unit.selfDefinition
      && (isBefore(definition.location, unit.location)
        || unit.bindings.get(name)?.position === definition.location)
      && (binding == nil || !isBefore(binding!.position, definition.location))
  }
  return isVisible ? definition : nil
}

func findSymbol(_ name: String, _ unit: ResolveUnit) -> ModuleSymbol? {
  if let definition = getVisibleDefinition(name, unit) {
    let declared = definition.isRecursive ? unit.bindings.get(name) : nil
    return ModuleSymbol(
      kind: .definition,
      arity: declared?.arity ?? getArity(definition),
      params: declared?.params ?? getParamArities(definition),
      range: definition.location.range,
      functionArity: getFunctionArity(definition),
      key: unit.getKey(definition.name))
  }
  let binding = getModuleBinding(name, unit, nil)
  if let binding, binding.isPending {
    return Binding(kind: binding.kind, arity: binding.arity, params: binding.params, key: name)
  }
  if let binding, binding.key != nil { return binding }
  return binding != nil && binding!.kind != .instance ? unit.imported(name) : nil
}

func isFact(_ name: String, _ unit: ResolveUnit) -> Bool {
  unit.bindings.get(name)?.kind == .theorem
}

func getGoal(_ name: String, _ unit: ResolveUnit) -> Goal? {
  unit.bindings.get(name)?.goal
}

func isAssumeProveTheorem(_ name: String, _ scope: LocalName?, _ unit: ResolveUnit) -> Bool {
  guard let binding = lookupLocal(scope, name) ?? unit.bindings.get(name) else { return false }
  // SANY sees no ASSUME/PROVE in a theorem whose body an instance wraps in its substitutions.
  if case .assumeProve = binding.goal?.statement { return !binding.isSubstituted }
  return false
}

func findBinding(_ name: String, _ scope: LocalName?, _ unit: ResolveUnit) -> Binding? {
  lookupLocal(scope, name) ?? findSymbol(name, unit)
}

func findLinkedSymbol(_ key: String, _ unit: ResolveUnit) -> ModuleSymbol? {
  if !isKey(key) { return nil }
  let symbol = findSymbol(getKeyName(key), unit)
  return symbol?.key == key ? symbol : nil
}

func getNameRange(_ location: SourceLocation, _ name: String) -> SourceRange {
  SourceRange(
    module: location.range?.module ?? "", start: location,
    end: Point(line: location.line, column: location.column + name.utf16.count - 1))
}

func getSpelledNameRange(_ expression: Expression, _ name: String) -> SourceRange {
  let selectorRange = expression.kind == .operatorReference ? nil : expression.selectorRanges?.last
  if let selectorRange {
    return SourceRange(
      module: selectorRange.module, start: expression.location, end: selectorRange.end)
  }
  return getNameRange(expression.location, expression.spelling ?? name)
}

func getFixity(_ expression: Expression) -> String? {
  if expression.kind != .apply || expression.argumentsRange != nil { return nil }
  if expression.args.count == 2 { return "infix" }
  if expression.args.count != 1 { return nil }
  return expression.operatorName == "-." ? "prefix" : "postfix"
}

func reportUnselectable(_ name: String, _ range: SourceRange, _ unit: ResolveUnit) {
  unit.errors.push(
    SanyError(
      location: formatRange(range),
      message: "Cannot take subexpression of `\(resolveSynonym(name))'."))
}

func isOperatorSymbol(_ name: String) -> Bool {
  guard let first = name.unicodeScalars.first else { return true }
  switch first.properties.generalCategory {
  case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter:
    return false
  default:
    return !(("0"..."9").contains(first) || first == "_")
  }
}

func isStepName(_ name: String) -> Bool {
  let units = Array(name.utf16)
  guard units.count > 1, units[0] == 60 else { return false }
  return (units[1] >= 48 && units[1] <= 57) || units[1] == 42
}

func getOperandIndex(_ operand: SelectorOperand, _ count: Int) -> Int {
  switch operand {
  case .number(let number):
    return number >= 1 && number <= count ? number - 1 : -1
  case .openTuple:
    return count > 0 ? 0 : -1
  case .closeTuple:
    return count == 2 ? 1 : -1
  }
}

func getNameSelectors(_ name: String, _ args: [Expression], _ counts: [Int]?) -> [Selector] {
  let parts = splitName(name)
  let partCounts = counts ?? parts.indices.map { $0 == parts.count - 1 ? args.count : 0 }
  return parts.enumerated().map { index, part in
    let start = Array(partCounts.prefix(index)).reduce(0) { sum, count in sum + count }
    return Selector(
      kind: .name, name: part,
      args: Array(args.dropFirst(start).prefix(getItem(partCounts, index) ?? 0)))
  }
}

func getSelectors(_ reference: Expression) -> [Selector] {
  if reference.kind == .subexpression { return reference.selectors }
  if reference.kind == .identifier {
    return getNameSelectors(reference.name!, [], nil)
  }
  return getNameSelectors(reference.operatorName!, reference.args, reference.argumentCounts)
}

func getBoundSets(_ bounds: [Bound]) -> [Expression] {
  bounds.indices.filter { !hasSameSetAsPrevious(bounds, $0) }.map { bounds[$0].set }
}
