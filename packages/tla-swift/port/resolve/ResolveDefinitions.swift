/// tla-ts src/resolve.ts, lines 1231-1412

func resolveBounds(_ bounds: [Bound], _ scope: LocalName?, _ unit: ResolveUnit) throws -> LocalName?
{
  for set in getBoundSets(bounds) { try resolveExpression(set, scope, unit) }
  var current = scope
  for bound in bounds {
    current = bindNames(current, getPatternNames(bound.pattern), bound.pattern.ranges, unit)
  }
  return current
}

func isReferenced(_ expression: Expression, _ name: String) -> Bool {
  func visit(_ node: Expression) -> Bool {
    (node.kind == .identifier && node.name == name && isLocallyResolved(node))
      || someChild(node, visit)
  }
  return visit(expression)
}

func resolveDefinition(
  _ definition: Definition, _ scope: LocalName?, _ outer: ResolveUnit, _ recursive: WeakSet<Binding>
) throws -> Bool {
  var unit = outer
  unit.hasLabelScope = true
  unit.labelParams = definition.kind == .function ? getBoundNames(definition.bounds) : []
  unit.labels = LabelSet()
  let name = definition.name
  let range = definition.location.range
  func report(_ message: String) {
    if let range, !unit.isGenerated {
      unit.errors.push(SanyError(location: formatRange(range), message: message))
    }
  }
  let inner: LocalName?
  if definition.kind == .function {
    inner = try resolveBounds(definition.bounds, scope, unit)
  } else {
    inner = bindParams(scope, definition.params, unit)
  }
  let current = lookupLocal(inner, name) ?? getModuleBinding(name, unit, range)
  let isDeclared = current?.isPending == true && recursive.has(current!)
  if current?.isPending == true && !isDeclared {
    report(
      "Recursive \(definition.kind == .function ? "function" : "operator") \(resolveSynonym(name)) defined at wrong LET/IN level."
    )
  } else if current != nil && !isDeclared {
    report(
      definition.kind == .function
        ? "Function name `\(name)' already defined or declared."
        : "Operator \(resolveSynonym(name)) already defined or declared."
    )
  } else if let current, definition.kind == .function, current.arity > 0 {
    report("Function \(resolveSynonym(name)) has operator arguments in its RECURSIVE declaration.")
  } else if let current, definition.kind == .operatorDef,
    // SANY checks only the last parameter's arity here, and Apalache.tla relies on it.
    current.arity != definition.params.count || (definition.params.last?.arity ?? 0) > 0
  {
    report(
      "Definition of \(resolveSynonym(name)) has different arity than its RECURSIVE declaration."
    )
  }
  if let current, isDeclared, definition.kind == .operatorDef {
    current.params = getParamArities(definition)
  }
  if definition.kind == .function {
    let isTaken = current != nil && !isDeclared
    let isTakenByDefinition =
      isTaken && !current!.isPending
      && (current!.kind == .definition || current!.kind == .instance)
    let bodyScope: LocalName?
    if !isTaken {
      bodyScope = Binding(
        kind: .parameter, arity: 0, range: range, name: name, isSelf: !isDeclared, parent: inner)
    } else if isTakenByDefinition {
      bodyScope = inner
    } else {
      bodyScope = scope
    }
    try resolveExpression(definition.body, bodyScope, unit)
    definition.isSelfReferential = isReferenced(definition.body, name)
  } else {
    try resolveExpression(definition.body, inner, unit)
  }
  if let current, isDeclared {
    if definition.kind == .operatorDef || current.arity == 0 {
      current.isPending = false
      current.range = range
    }
    return false
  }
  return definition.kind == .function
    ? current == nil
    : isBindable(
      name,
      lookupLocal(scope, name) ?? getModuleBinding(name, unit, range),
      Binding(kind: .definition, arity: getArity(definition), range: range),
      unit
    )
}

func resolveDefinitions(
  _ definitions: [Definition], _ scope: LocalName?, _ unit: ResolveUnit,
  _ instances: [Instance] = [], _ declarations: [Declaration] = [],
  _ recursive: WeakSet<Binding> = WeakSet()
) throws -> LocalName? {
  var declaredLocals: [(declaration: Declaration, local: LocalName?)] = []
  func bindDeclaration(_ parent: LocalName?, _ declaration: Declaration) -> LocalName? {
    let binding = Binding(
      kind: .definition, arity: declaration.arity,
      params: [Int](repeating: 0, count: declaration.arity), range: declaration.location.range)
    let local: LocalName?
    if isBindable(
      declaration.name,
      lookupLocal(parent, declaration.name)
        ?? getModuleBinding(declaration.name, unit, binding.range),
      binding,
      unit
    ) {
      let added = binding.copy()
      added.name = declaration.name
      added.parent = parent
      added.isPending = true
      local = added
    } else {
      local = nil
    }
    if let local { recursive.add(local) }
    declaredLocals.append((declaration: declaration, local: local))
    return local ?? parent
  }
  enum Pending {
    case instance(Instance)
    case declaration(Declaration)
  }
  func getLocation(_ item: Pending) -> SourceLocation {
    switch item {
    case .instance(let instance): return instance.location
    case .declaration(let declaration): return declaration.location
    }
  }
  var pending: [Pending] =
    (unit.isGenerated ? [] : instances.map { Pending.instance($0) })
    + declarations.map { Pending.declaration($0) }
  pending = try ArraySort.sort(pending) { compareLocations(getLocation($0), getLocation($1)) }
  func resolvePending(_ start: LocalName?, _ isDue: (Pending) -> Bool) throws -> LocalName? {
    let count = pending.firstIndex { !isDue($0) } ?? pending.count
    let due = Array(pending.prefix(count))
    pending.removeFirst(count)
    var current = start
    for item in due {
      if case .instance(let instance) = item {
        current = try resolveLocalInstance(instance, current, unit)
      } else if case .declaration(let declaration) = item {
        current = bindDeclaration(current, declaration)
      }
    }
    return current
  }
  var previous = scope
  for definition in definitions {
    if isInstantiated(definition) && !unit.isGenerated { continue }
    let isCopy = isKey(definition.name) || isInstantiated(definition)
    let current =
      isCopy
      ? previous
      : try resolvePending(previous) { !isBefore(definition.location, getLocation($0)) }
    let local = Binding(
      kind: .definition, arity: getArity(definition), range: definition.location.range,
      functionArity: getFunctionArity(definition), name: definition.name, parent: current)
    if isCopy {
      local.params = getParamArities(definition)
      previous = local
      continue
    }
    let isInstanced = instances.contains { $0.location === definition.location }
    let isGenerated = unit.isGenerated || definition.isLocal
    var inner = unit
    if isInstanced {
      inner.isGenerated = true
      inner.errors = ErrorList()
      inner.warnings = ErrorList()
    } else if isGenerated {
      inner.isGenerated = true
    }
    if try resolveDefinition(definition, current, inner, recursive) {
      local.params = getParamArities(definition)
      previous = local
    } else {
      previous = current
    }
  }
  let resolvedScope = try resolvePending(previous) { _ in true }
  for (declaration, local) in declaredLocals {
    let range = declaration.location.range
    if let range, !unit.isGenerated, local == nil || local!.isPending {
      unit.errors.push(
        SanyError(
          location: formatRange(range),
          message:
            "Symbol \(resolveSynonym(declaration.name)) declared in RECURSIVE statement but not defined."
        ))
    }
  }
  return resolvedScope
}
