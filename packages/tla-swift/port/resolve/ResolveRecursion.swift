/// tla-ts src/resolve.ts, lines 2968-3164

func isTheoremDefinition(_ module: Module, _ definition: Definition) -> Bool {
  let theorems = module.theorems
  let assumptions = module.assumptions
  if theorems.count == 0 && assumptions.count == 0 { return false }
  let name = definition.name
  let line = definition.location.line
  let column = definition.location.column
  for item in theorems {
    if item.name == name && item.location.line == line && item.location.column == column {
      return true
    }
  }
  for item in assumptions {
    if item.name == name && item.location.line == line && item.location.column == column {
      return true
    }
  }
  return false
}

func getStepDefinitions(_ proof: Proof?) -> [Definition] {
  guard let proof, proof.kind == .steps else { return [] }
  return proof.steps.flatMap { step -> [Definition] in
    var list: [Definition] = []
    if step.body.kind == .define {
      for item in step.body.definitions {
        if case .definition(let definition) = item { list.append(definition) }
      }
    }
    list.append(contentsOf: getStepDefinitions(step.proof))
    return list
  }
}

func getProofDefinitions(_ module: Module) -> [Definition] {
  module.theorems.flatMap { theorem in getStepDefinitions(theorem.proof) }
}

func getRecursiveDefinitions(
  _ module: Module, _ declarations: [Declaration], _ definitions: [Definition]
) -> OrderedMap<String, [Definition]> {
  if declarations.count == 0 { return OrderedMap<String, [Definition]>() }
  var names = Set<String>()
  for i in 0..<declarations.count { names.insert(declarations[i].name) }
  let hasTheoremsOrAssumptions = module.theorems.count > 0 || module.assumptions.count > 0
  let result = OrderedMap<String, [Definition]>()
  let addDef: (Definition) -> Void = { definition in
    result.set(definition.name, (result.get(definition.name) ?? []) + [definition])
  }
  for index in 0..<definitions.count {
    let definition = definitions[index]
    if names.contains(definition.name)
      && (!hasTheoremsOrAssumptions || !isTheoremDefinition(module, definition))
    {
      addDef(definition)
    }
  }
  if module.theorems.count > 0 {
    let proofDefs = getProofDefinitions(module)
    for index in 0..<proofDefs.count {
      let definition = proofDefs[index]
      if names.contains(definition.name) && !isTheoremDefinition(module, definition) {
        addDef(definition)
      }
    }
  }
  return result
}

// SANY counts a RECURSIVE declaration whose name is taken, and nothing defines it.
func getOpenRecursive(
  _ declarations: [RecursiveDeclaration], _ definitions: OrderedMap<String, [Definition]>,
  _ location: SourceLocation
) -> [RecursiveDeclaration] {
  declarations.filter { declared in
    isBefore(declared.declaration.location, location)
      && (declared.isTaken
        || definitions.get(declared.declaration.name)?.contains { definition in
          isBefore(declared.declaration.location, definition.location)
            && isBefore(definition.location, location)
            && (definition.kind == .operatorDef || declared.declaration.arity == 0)
        } != true)
  }
}

// SANY shares its RECURSIVE counter with inner modules: their undefined declarations stay counted, and each module's end takes the count off the sum that flags a section.
func getRecursiveCount(
  _ start: RecursiveCount, _ declarations: [RecursiveDeclaration], _ nested: [NestedRecursion],
  _ definitions: OrderedMap<String, [Definition]>, _ location: SourceLocation
) -> RecursiveCount {
  RecursiveCount(
    declarations: getOpenRecursive(
      start.declarations + declarations
        + nested.flatMap { item in
          item.declarations.map { declaration in
            RecursiveDeclaration(declaration: declaration, isTaken: true)
          }
        },
      definitions,
      location),
    closed: nested.last(where: { isBefore($0.location, location) })?.closed ?? start.closed)
}

func getRecursiveBinding(_ declaration: Declaration, _ key: String) -> ModuleBinding {
  Binding(
    kind: .definition, arity: declaration.arity,
    params: [Int](repeating: 0, count: declaration.arity), range: declaration.location.range,
    key: key, isPending: true, position: declaration.location)
}

func getDeclarationSymbol(
  _ declaration: Declaration, _ kind: SymbolKind, _ getKey: (String) -> String
) -> ModuleSymbol {
  ModuleSymbol(
    kind: kind, arity: declaration.arity, range: declaration.location.range,
    key: kind == .constant ? getKey(declaration.name) : declaration.name)
}

func createSymbols(_ module: Module, _ unit: ModuleResolution) -> SymbolLookup {
  if module.constants.count == 0 && module.variables.count == 0 {
    return { name in unit.imported.get(name) ?? coreSymbols.get(name) }
  }
  let own = OrderedMap<String, ModuleSymbol>()
  for constant in module.constants {
    own.set(constant.name, getDeclarationSymbol(constant, .constant, unit.getKey))
  }
  for variable in module.variables {
    own.set(variable.name, getDeclarationSymbol(variable, .variable, unit.getKey))
  }
  return { name in own.get(name) ?? unit.imported.get(name) ?? coreSymbols.get(name) }
}
