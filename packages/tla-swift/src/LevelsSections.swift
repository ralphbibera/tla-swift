/// tla-ts src/levels.ts, lines 690-965

func getRecursiveSections(
  _ base: LevelScope, _ root: RecursiveRoot, _ hasRecursiveLet: Bool = true,
  _ getInstanceSymbols: @escaping (_ instance: Instance) throws -> [Definition] = { _ in [] }
) throws -> [RecursiveSection] {
  var sections: [RecursiveSection] = []
  var pending: [Int: Set<String>] = [:]
  var frames: [ScopeFrame] = []
  var scopes: [LevelScope?] = []
  var pendingCount = 0
  var depth = 0

  func getScope() -> LevelScope {
    var start = frames.count
    while start > 0 && scopes[start - 1] == nil { start -= 1 }
    var scope: LevelScope = start > 0 ? scopes[start - 1]! : base
    for index in start..<frames.count {
      switch frames[index] {
      case .bound(let names, let binder):
        scope = bindFormals(scope, toFormals(names), binder)
      case .letIn(let expression):
        scope = createLetScope(expression, scope)
      case .definition(let definition):
        if definition.kind == .function {
          scope = bindFormals(scope, toFormals(getBoundNames(definition.bounds)))
        } else {
          scope = bindFormals(scope, definition.params, definition)
        }
      }
      scopes[index] = scope
    }
    return scope
  }

  func walkInFrame(_ frame: ScopeFrame, _ expression: Expression) throws {
    frames.append(frame)
    scopes.append(nil)
    try walkExpression(expression)
    frames.removeLast()
    scopes.removeLast()
  }

  func walkExpression(_ expression: Expression) throws {
    if expression.kind != .letIn {
      try forEachChild(expression) { child, bound in
        if bound.isEmpty {
          try walkExpression(child)
        } else {
          try walkInFrame(
            .bound(names: bound, binder: expression.kind == .lambda ? expression : nil), child)
        }
      }
      return
    }
    frames.append(.letIn(expression))
    scopes.append(nil)
    depth += 1
    try walkUnits(
      try getLetUnits(expression),
      { instance in
        expression.definitions.filter { definition in
          definition.name.hasPrefix("\(instance.name ?? "undefined")!")
            && (definition.kind == .function || definition.theoremRange == nil)
        }
      })
    depth -= 1
    try walkExpression(expression.body!)
    frames.removeLast()
    scopes.removeLast()
  }

  func walkDefinition(_ definition: Definition) throws {
    if definition.kind == .function {
      for index in 0..<definition.bounds.count {
        try walkExpression(definition.bounds[index].set)
      }
    }
    try walkInFrame(.definition(definition), definition.body)
    if pendingCount == 0 { return }
    if pending[depth] == nil { pending[depth] = [] }
    if definition.isRecursive && pending[depth]!.remove(definition.name) != nil {
      pendingCount -= 1
      return
    }
    let isRechecked = !pending[depth]!.isEmpty
    sections.last?.members.items.append(
      SectionMember(definition: definition, scope: getScope(), isRechecked: isRechecked))
  }

  func declareRecursive(_ definitions: [Definition], _ location: SourceLocation) {
    if pendingCount == 0 {
      sections.append(RecursiveSection(location: location, members: SectionMembers()))
    }
    if pending[depth] == nil { pending[depth] = [] }
    for definition in definitions {
      if pending[depth]!.contains(definition.name) { continue }
      pending[depth]!.insert(definition.name)
      pendingCount += 1
    }
    for definition in definitions {
      sections.last?.members.items.append(
        SectionMember(definition: definition, scope: getScope(), isRechecked: true))
    }
  }

  func walkUnits(
    _ units: [ModuleUnit], _ getInnerInstanceSymbols: (_ instance: Instance) throws -> [Definition]
  ) throws {
    let recursiveDefinitions = OrderedMap<String, [Definition]>()
    for unit in units where unit.kind == .definition && unit.definition!.isRecursive {
      let name = unit.definition!.name
      recursiveDefinitions.set(name, (recursiveDefinitions.get(name) ?? []) + [unit.definition!])
    }
    for unit in units {
      if unit.kind == .recursive {
        declareRecursive(
          unit.declarations.flatMap { declaration in
            recursiveDefinitions.get(declaration.name) ?? []
          },
          unit.location)
        continue
      }
      if unit.kind == .instance && pendingCount > 0 {
        // SANY puts the definitions an INSTANCE creates, but not its theorems, in the recursive section open where it is written.
        if pending[depth] == nil { pending[depth] = [] }
        let isRechecked = pending[depth]!.count > 0
        for definition in try getInnerInstanceSymbols(unit.instance!) {
          sections.last?.members.items.append(
            SectionMember(definition: definition, scope: getScope(), isRechecked: isRechecked))
        }
      }
      if pendingCount == 0 && !hasRecursiveLet { continue }
      if unit.kind == .assumption {
        try walkExpression(unit.assumption!.expression)
      } else if unit.kind == .theorem {
        if case .expression(let statement) = unit.theorem!.statement {
          try walkExpression(statement)
        }
      } else if unit.kind == .definition {
        try walkDefinition(unit.definition!)
      }
    }
  }

  switch root {
  case .units(let units):
    try walkUnits(units, getInstanceSymbols)
  case .letIn(let expression):
    try walkExpression(expression)
  }
  return sections
}

func getLetUnits(_ expression: Expression) throws -> [ModuleUnit] {
  var entries: [(location: SourceLocation, unit: ModuleUnit)] = []
  for declaration in expression.recursive ?? [] {
    let unit = ModuleUnit(kind: .recursive, location: declaration.location)
    unit.declarations = [declaration]
    entries.append((location: declaration.location, unit: unit))
  }
  for definition in expression.definitions
  where !isInstantiated(definition) && !isCalledCopy(definition)
    && definition.isLetSubstitute == nil
  {
    let unit = ModuleUnit(kind: .definition, location: definition.location)
    unit.definition = definition
    entries.append((location: definition.location, unit: unit))
  }
  for instance in expression.instances ?? [] {
    let unit = ModuleUnit(kind: .instance, location: instance.location)
    unit.instance = instance
    entries.append((location: instance.location, unit: unit))
  }
  return try ArraySort.sort(entries, { isBefore($0.location, $1.location) ? -1 : 1 }).map(\.unit)
}

func isLogicalOperator(_ name: String) -> Bool {
  ["/\\", "\\/", "=>", "<=>"].contains(name)
}

func isMixed(_ levels: [Int]) -> Bool {
  levels.contains(actionLevel) && levels.contains(temporalLevel)
}

func getWrittenRange(_ expression: Expression) -> SourceRange? {
  parenthesizedRanges.get(expression) ?? expression.location.range
}

func isOperatorApplication(_ expression: Expression) -> Bool {
  expression.kind != .letIn && expression.kind != .label
}

func getApplicationError(_ operatorLevels: OperatorLevels, _ detail: String) -> String {
  "Level error in applying operator \(resolveSynonym(operatorLevels.name)):\n\(detail)"
}

func getExceedingError(_ operatorLevels: OperatorLevels, _ index: Int) -> String {
  getApplicationError(
    operatorLevels,
    "The level of argument \(index + 1) exceeds the maximum level allowed by the operator"
  )
}
