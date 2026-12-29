/// tla-ts src/resolve.ts, lines 3434-3762

func isSameSanyError(_ left: SanyError, _ right: SanyError) -> Bool {
  left.location == right.location && left.message == right.message && left.code == right.code
}

func collectSemanticErrors(_ units: [SemanticUnit], _ warnings: ErrorList) throws -> [SanyError] {
  var errors: [SanyError] = []
  for unit in try ArraySort.sort(units, { compareLocations($0.location, $1.location) }) {
    let reported = ErrorList()
    let warned = ErrorList()
    do {
      try unit.check(reported, warned)
    } catch let error as TlaSyntaxError {
      if error.sany == nil && reported.items.isEmpty { throw error }
      reported.push(contentsOf: error.sany?.errors ?? [])
    }
    for item in reported.items {
      if !errors.contains(where: { isSameSanyError($0, item) }) { errors.append(item) }
    }
    for item in warned.items {
      if !warnings.items.contains(where: { isSameSanyError($0, item) }) { warnings.push(item) }
    }
  }
  return errors
}

private final class ResolvedBindings: ModuleBindings {
  let bound: any Symbols
  var localBindings = OrderedMap<String, ModuleBinding>()
  var wrappedBase = OrderedMap<String, ModuleBinding>()

  init(bound: any Symbols) {
    self.bound = bound
  }

  func get(_ name: String) -> ModuleBinding? {
    let local = localBindings.get(name)
    if let local { return local }
    let wrapped = wrappedBase.get(name)
    if let wrapped { return wrapped }
    let base = bound.get(name) ?? coreSymbols.get(name)
    guard let base else { return nil }
    let binding = base.copy()
    binding.position = moduleStart
    wrappedBase.set(name, binding)
    return binding
  }

  func set(_ name: String, _ value: ModuleBinding) {
    localBindings.set(name, value)
  }

  func keys() -> [String] {
    var yielded: Set<String> = []
    var result: [String] = []
    for entry in localBindings.entries {
      yielded.insert(entry.key)
      result.append(entry.key)
    }
    for entry in bound.entries {
      if !yielded.contains(entry.key) {
        yielded.insert(entry.key)
        result.append(entry.key)
      }
    }
    for entry in coreSymbols.entries {
      if !yielded.contains(entry.key) {
        result.append(entry.key)
      }
    }
    return result
  }
}

func resolveModule(
  _ module: Module, _ unit: ModuleResolution, _ resolved: Set<ObjectIdentifier>
) throws -> ResolvedModule {
  let symbols = createSymbols(module, unit)
  let bindings = ResolvedBindings(bound: unit.bound)
  let recursive = WeakSet<Binding>()
  let outerBindings = OrderedMap<String, ModuleBinding>()
  for declared in unit.recursiveCount.declarations where !declared.isTaken {
    outerBindings.set(
      declared.declaration.name,
      getRecursiveBinding(declared.declaration, unit.getKey(declared.declaration.name)))
  }
  for entry in outerBindings.entries {
    bindings.set(entry.key, entry.value)
    recursive.add(entry.value)
  }
  let nestedDefinitions = unit.nestedRecursion.flatMap { $0.definitions }
  let recursiveDeclarations = getRecursiveDeclarations(module)
  let recursiveDefinitions = getRecursiveDefinitions(
    module,
    unit.recursiveCount.declarations.map { $0.declaration } + recursiveDeclarations,
    module.definitions + nestedDefinitions)
  var declarations: [RecursiveDeclaration] = []
  func createCheck(
    _ location: SourceLocation,
    _ selfDefinition: Definition?,
    _ hasLabelScope: Bool,
    _ check: @escaping (ResolveUnit) throws -> Void
  ) -> SemanticUnit {
    SemanticUnit(location: location) { errors, warnings in
      var inner = ResolveUnit(
        imported: symbols,
        linkSymbol: unit.linkSymbol,
        getInstance: unit.getInstance,
        definitions: unit.definitions,
        getKey: unit.getKey,
        isModuleKnown: unit.isModuleKnown,
        location: location,
        selfDefinition: selfDefinition,
        bindings: bindings,
        recursive: recursive,
        errors: errors,
        warnings: warnings,
        goalOperands: unit.goalOperands,
        goalSelections: unit.goalSelections)
      inner.hasLabelScope = hasLabelScope
      try check(inner)
    }
  }
  let definitionBodies = Set(module.definitions.map { ObjectIdentifier($0.body) })
  func bindDeclarations(_ innerDeclarations: [Declaration], _ kind: SymbolKind) -> [SemanticUnit] {
    innerDeclarations.map { declaration in
      createCheck(declaration.location, nil, false) { inner in
        bindModuleName(
          bindings,
          declaration.name,
          getDeclarationSymbol(declaration, kind, inner.getKey),
          inner)
      }
    }
  }
  let end = module.location.range?.end ?? module.location
  var units: [SemanticUnit] = []
  for item in module.units {
    let section: (type: String, location: SourceLocation)?
    switch item.kind {
    case .variables: section = ("A VARIABLE declaration", item.location)
    case .constants: section = ("A declaration", item.location)
    case .module: section = ("A MODULE ", item.module!.location)
    case .theorem: section = ("A THEOREM", item.theorem!.location)
    case .assumption: section = ("An ASSUME", item.assumption!.location)
    case .use: section = ("A USE or HIDE", item.use!.location)
    default: section = nil
    }
    guard let section, let range = section.location.range else { continue }
    units.append(
      SemanticUnit(location: section.location) { errors, _ in
        let count = getRecursiveCount(
          unit.recursiveCount,
          declarations,
          unit.nestedRecursion,
          recursiveDefinitions,
          section.location)
        if count.declarations.count > count.closed {
          errors.push(
            SanyError(
              location: formatRange(range),
              message:
                "\(section.type) may not appear within a recursive definition section."))
        }
      })
  }
  for instance in module.instances {
    units.append(
      createCheck(instance.location, nil, false) { inner in
        _ = bindParams(nil, instance.params, inner)
      })
  }
  for report in unit.reports.items {
    units.append(
      SemanticUnit(location: report.location) { errors, warnings in
        errors.push(contentsOf: report.errors.items)
        warnings.push(contentsOf: report.warnings.items)
      })
  }
  for definition in nestedDefinitions {
    units.append(
      SemanticUnit(location: definition.location) { _, _ in
        let binding = bindings.get(definition.name)
        if !(binding?.isPending == true) { return }
        binding!.isPending = false
        binding!.range = definition.location.range
        if definition.kind == .operatorDef { binding!.params = getParamArities(definition) }
      })
  }
  units.append(contentsOf: bindDeclarations(module.constants, .constant))
  units.append(contentsOf: bindDeclarations(module.variables, .variable))
  for declaration in recursiveDeclarations {
    units.append(
      createCheck(declaration.location, nil, false) { inner in
        let binding = getRecursiveBinding(declaration, unit.getKey(declaration.name))
        let isBound = isBindable(
          declaration.name,
          bindings.get(declaration.name),
          binding,
          inner)
        if isBound {
          bindings.set(declaration.name, binding)
          recursive.add(binding)
        }
        declarations.append(RecursiveDeclaration(declaration: declaration, isTaken: !isBound))
      })
  }
  for definition in module.definitions {
    units.append(
      createCheck(definition.location, definition, true) { inner in
        if resolved.contains(ObjectIdentifier(definition)) {
          bindings.set(
            definition.name,
            Binding(
              kind: .definition,
              arity: getArity(definition),
              range: definition.location.range,
              position: definition.location))
        } else if isTheoremDefinition(module, definition) {
          try resolveExpression(definition.body, nil, inner)
        } else if try resolveDefinition(definition, nil, inner, recursive) {
          bindings.set(
            definition.name,
            Binding(
              kind: .definition,
              arity: getArity(definition),
              range: definition.location.range,
              position: definition.location))
        }
      })
  }
  for instance in module.instances {
    units.append(
      createCheck(instance.location, nil, false) { inner in
        if let symbols = unit.instanced.get(instance) {
          for entry in symbols.entries {
            bindModuleName(bindings, entry.key, entry.value, inner)
          }
        }
        if let name = instance.name {
          bindModuleName(bindings, name, getInstanceBinding(instance), inner)
        }
      })
  }
  for assumption in module.assumptions {
    units.append(
      createCheck(assumption.location, nil, assumption.name != nil) { inner in
        if !definitionBodies.contains(ObjectIdentifier(assumption.expression)) {
          try resolveExpression(assumption.expression, nil, inner)
        }
        if let name = assumption.name {
          bindModuleName(
            bindings,
            name,
            Binding(kind: .theorem, arity: 0, range: assumption.location.range),
            inner)
        }
      })
  }
  for theorem in module.theorems {
    units.append(
      createCheck(theorem.location, nil, theorem.name != nil) { inner in
        let isDefinitionBody: Bool
        if case .expression(let statement) = theorem.statement {
          isDefinitionBody = definitionBodies.contains(ObjectIdentifier(statement))
        } else {
          isDefinitionBody = false
        }
        try resolveTheorem(theorem, inner, bindings, isDefinitionBody)
      })
  }
  for use in module.uses {
    units.append(
      createCheck(use.location, nil, false) { inner in
        try checkUseOrHide(FactStatement(use), nil, inner)
      })
  }
  units.append(
    SemanticUnit(location: end) { errors, _ in
      for item in getOpenRecursive(declarations, recursiveDefinitions, end) {
        let range = item.declaration.location.range
        if let range {
          errors.push(
            SanyError(
              location: formatRange(range),
              message:
                "Symbol \(resolveSynonym(item.declaration.name)) declared in RECURSIVE statement but not defined."
            ))
        }
      }
    })
  let semanticErrors = try collectSemanticErrors(units, unit.warnings)
  let endCount = getRecursiveCount(
    unit.recursiveCount,
    declarations,
    unit.nestedRecursion,
    recursiveDefinitions,
    end)
  return ResolvedModule(
    errors: semanticErrors,
    boundDefinitions: module.definitions.filter { definition in
      !outerBindings.has(definition.name)
        && isSameRange(bindings.get(definition.name)?.range, definition.location.range)
    },
    boundRecursive:
      declarations
      .filter { item in
        !item.isTaken && bindings.get(item.declaration.name)?.isPending == true
      }
      .map { $0.declaration },
    boundTheorems: module.theorems.flatMap { theorem -> [BoundTheorem] in
      if theorem.name == nil { return [] }
      let name = theorem.name!
      let binding = bindings.get(name)
      return binding?.goal != nil && isSameRange(binding!.range, theorem.location.range)
        ? [BoundTheorem(name: name, location: theorem.location, goal: binding!.goal!)]
        : []
    },
    recursion: NestedRecursion(
      location: module.location,
      definitions: (module.definitions + getProofDefinitions(module) + nestedDefinitions).filter {
        definition in
        isSameRange(outerBindings.get(definition.name)?.range, definition.location.range)
      },
      declarations: endCount.declarations
        .filter { item in
          !unit.recursiveCount.declarations.contains { $0 === item }
        }
        .map { $0.declaration },
      closed: endCount.closed + endCount.declarations.count))
}
