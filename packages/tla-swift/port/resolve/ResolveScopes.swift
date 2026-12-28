/// tla-ts src/resolve.ts, lines 213-421

func isUnresolved(_ expression: Expression) -> Bool {
  unresolvedExpressions.has(expression)
}

func copyResolution(_ expression: Expression, _ copy: Expression) {
  if unresolvedExpressions.has(expression) { unresolvedExpressions.add(copy) }
  if emptyExpressions.has(expression) { emptyExpressions.add(copy) }
}

// SANY's failed selection is an operator application with no operands.
func isEmptyExpression(_ expression: Expression) -> Bool {
  emptyExpressions.has(expression) || findNullError(nullSelections.get(expression)) != nil
}

func hasNoOperands(_ expression: Expression) -> Bool {
  expression.kind == .apply
    && generatedArgumentCounts.get(expression) == nil
    && isEmptyExpression(expression)
}

func findNullSelection(_ nulls: [NullSelection]?) -> NullSelection? {
  nulls?.first { selection in
    selection.isEmpty
      ? emptyExpressions.has(selection.node)
      : unresolvedExpressions.has(selection.node)
  }
}

func findNullError(_ nulls: [NullSelection]?) -> SanyError? {
  findNullSelection(nulls)?.error
}

func isKey(_ name: String) -> Bool {
  guard let index = name.lastIndex(of: keySeparator) else { return false }
  return index > name.startIndex && index < name.index(before: name.endIndex)
}

func getKeyName(_ key: String) -> String {
  isKey(key) ? String(key[..<key.lastIndex(of: keySeparator)!]) : key
}

func isBefore(_ left: SourceLocation, _ right: SourceLocation) -> Bool {
  left.line < right.line || (left.line == right.line && left.column < right.column)
}

func compareLocations(_ left: SourceLocation, _ right: SourceLocation) -> Int {
  isBefore(left, right) ? -1 : isBefore(right, left) ? 1 : 0
}

func getArity(_ definition: Definition) -> Int {
  definition.kind == .operatorDef ? definition.params.count : 0
}

func getParamArities(_ definition: Definition) -> [Int] {
  if definition.kind != .operatorDef { return [] }
  return definition.params.map(\.arity)
}

func isInstantiated(_ definition: Definition) -> Bool {
  definition.name.contains("!")
}

func getFunctionArity(_ definition: Definition) -> Int? {
  definition.kind == .function && !isInstantiated(definition)
    ? definition.bounds.count
    : nil
}

func lookupLocal(_ scope: LocalName?, _ name: String) -> LocalName? {
  var current = scope
  while let currentScope = current {
    if currentScope.name == name { return currentScope }
    current = currentScope.parent
  }
  return nil
}

func getModuleBinding(_ name: String, _ unit: ResolveUnit, _ range: SourceRange?)
  -> ModuleBinding?
{
  guard let binding = unit.bindings.get(name), isBefore(binding.position, unit.location),
    range == nil || isBefore(binding.position, range!.start)
  else { return nil }
  return binding
}

func isSameRange(_ left: SourceRange?, _ right: SourceRange?) -> Bool {
  guard let left, let right else { return false }
  return left.module == right.module
    && left.start.line == right.start.line
    && left.start.column == right.start.column
    && left.end.line == right.end.line
    && left.end.column == right.end.column
}

func isBindable(_ name: String, _ current: Binding?, _ added: Binding, _ unit: ResolveUnit)
  -> Bool
{
  guard let current else { return true }
  // SANY's ThmOrAssumpDefNode constructor adds a theorem's copy to the symbol table before it sets the copy's arity.
  let addedArity = added.isCopiedTheorem ? 0 : added.arity
  if isSameRange(current.sourceRange ?? current.range, added.sourceRange ?? added.range)
    && current.kind == added.kind
    && current.arity == addedArity
  {
    return false
  }
  guard let range = added.range else { return true }
  if unit.isGenerated || (current.kind != .builtin && current.range == nil) { return true }
  let location = formatRange(range)
  let existing = current.range.map(formatRange) ?? "undefined"
  if current.kind == .builtin {
    unit.errors.push(
      SanyError(
        location: location,
        message:
          "Symbol \(resolveSynonym(name)) is a built-in operator, and cannot be redefined."
      ))
  } else if added.kind == .parameter || current.kind != added.kind || current.arity != addedArity
    || (current.nonFactStep == nil) != (added.nonFactStep == nil)
  {
    unit.errors.push(
      SanyError(
        location: location,
        message:
          "Multiply-defined symbol '\(resolveSynonym(name))': this definition or declaration conflicts \nwith the one at \(existing)."
      ))
  } else {
    unit.warnings.push(
      SanyError(
        location: location,
        message:
          "Multiple declarations or definitions for symbol \(resolveSynonym(name)).  \nThis duplicates the one at \(existing)."
      ))
  }
  return false
}

func bindName(_ scope: LocalName?, _ name: String, _ added: Binding, _ unit: ResolveUnit)
  -> LocalName?
{
  if isBindable(
    name, lookupLocal(scope, name) ?? getModuleBinding(name, unit, added.range), added, unit)
  {
    let local = added.copy()
    local.name = name
    local.parent = scope
    return local
  }
  return scope
}

func bindModuleName(
  _ bindings: any ModuleBindings, _ name: String, _ added: Binding, _ unit: ResolveUnit
) {
  if isBindable(name, bindings.get(name), added, unit) {
    let binding = added.copy()
    binding.position = unit.location
    bindings.set(name, binding)
  }
}

func bindNames(
  _ scope: LocalName?, _ names: [String], _ ranges: [SourceRange]?, _ unit: ResolveUnit
) -> LocalName? {
  var current = scope
  for (index, name) in names.enumerated() {
    current = bindName(
      current, name,
      Binding(kind: .parameter, arity: 0, range: getItem(ranges, index)),
      unit)
  }
  return current
}

func bindParams(_ scope: LocalName?, _ params: [OperatorParam], _ unit: ResolveUnit)
  -> LocalName?
{
  var current = scope
  for param in params {
    current = bindName(
      current, param.name,
      Binding(kind: .parameter, arity: param.arity, range: param.location?.range),
      unit)
  }
  return current
}

func getPatternNames(_ pattern: BoundPattern) -> [String] {
  pattern.kind == .name ? [pattern.name!] : pattern.names
}

func getBoundNames(_ bounds: [Bound]) -> [String] {
  bounds.flatMap { bound in getPatternNames(bound.pattern) }
}
