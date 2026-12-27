import Foundation

private struct SanyModuleDependency {
  var name: String
  var importer: String
  var namingModule: String
}

private struct SanyModuleDependencies {
  var extendees: [SanyModuleDependency] = []
  var instancees: [SanyModuleDependency] = []
}

private func addInstances(
  _ instance: SyntaxInstance, _ instances: inout [SyntaxInstance]
) {
  instances.append(instance)
  for substitution in instance.substitutions {
    addLetInstances(substitution.expression, &instances)
  }
}

private func addLetInstances(
  _ expression: SyntaxExpression, _ instances: inout [SyntaxInstance]
) {
  if expression.kind == .letIn {
    for definition in expression.definitions {
      addDefinitionInstances(definition, &instances)
    }
    for instance in expression.instances ?? [] {
      addInstances(instance, &instances)
    }
    if let body = expression.body { addLetInstances(body, &instances) }
    return
  }
  for child in getChildren(expression) {
    addLetInstances(child, &instances)
  }
}

private func addDefinitionInstances(
  _ definition: SyntaxDefinition, _ instances: inout [SyntaxInstance]
) {
  for expression in getDefinitionExpressions(definition) {
    addLetInstances(expression, &instances)
  }
  if let statement = definition.statement {
    addAssumeProveInstances(statement, &instances)
  }
}

private func addFactInstances(
  _ facts: [SyntaxFact], _ instances: inout [SyntaxInstance]
) {
  for fact in facts {
    if case .expression(let expression) = fact {
      addLetInstances(expression, &instances)
    }
  }
}

private func addUseOrHideInstances(
  _ use: SyntaxUseOrHide, _ instances: inout [SyntaxInstance]
) {
  addFactInstances(use.facts, &instances)
  addFactInstances(use.defs, &instances)
}

private func addAssumeProveInstances(
  _ assumeProve: SyntaxAssumeProve, _ instances: inout [SyntaxInstance]
) {
  for assumption in assumeProve.assumptions {
    switch assumption {
    case .expression(let expression):
      addLetInstances(expression, &instances)
    case .newSymbol(let newSymbol):
      if let set = newSymbol.set { addLetInstances(set, &instances) }
    case .assumeProve(let nested):
      addAssumeProveInstances(nested, &instances)
    }
  }
  addLetInstances(assumeProve.conclusion, &instances)
}

private func addStepInstances(
  _ body: SyntaxStepBody, _ instances: inout [SyntaxInstance]
) {
  switch body.kind {
  case .useOrHide:
    if let use = body.useOrHide { addUseOrHideInstances(use, &instances) }
  case .instance:
    if let instance = body.instance { addInstances(instance, &instances) }
  case .define:
    for item in body.definitions {
      switch item {
      case .instance(let instance): addInstances(instance, &instances)
      case .definition(let definition): addDefinitionInstances(definition, &instances)
      }
    }
  case .have, .caseOf:
    if let expression = body.expression { addLetInstances(expression, &instances) }
  case .witness:
    for expression in body.expressions { addLetInstances(expression, &instances) }
  case .take, .pick:
    for bound in body.bounds { addLetInstances(bound.set, &instances) }
    if body.kind == .pick, let expression = body.body {
      addLetInstances(expression, &instances)
    }
  case .assertion:
    if let statement = body.statement {
      switch statement {
      case .expression(let expression): addLetInstances(expression, &instances)
      case .assumeProve(let assumeProve):
        addAssumeProveInstances(assumeProve, &instances)
      }
    }
  case .qed:
    break
  }
}

private func addProofInstances(
  _ proof: SyntaxProof, _ instances: inout [SyntaxInstance]
) {
  if proof.kind == .by {
    addFactInstances(proof.facts, &instances)
    addFactInstances(proof.defs, &instances)
    return
  }
  guard proof.kind == .steps else { return }
  for step in proof.steps {
    addStepInstances(step.body, &instances)
    if let nested = step.proof { addProofInstances(nested, &instances) }
  }
}

private func isInternalInstance(_ module: SyntaxModule, _ instance: SyntaxInstance) -> Bool {
  var seen: Set<String> = []
  for unit in module.units {
    if let inner = unit.module { seen.insert(inner.name) }
    if unit.kind == .instance, let current = unit.instance,
      current.module == instance.module
    {
      return seen.contains(instance.module)
    }
  }
  return module.modules.contains { inner in
    inner.name == instance.module
      && (inner.location.line < instance.location.line
        || (inner.location.line == instance.location.line
          && inner.location.column < instance.location.column))
  }
}

private func getModuleDependencies(_ module: SyntaxModule) -> SanyModuleDependencies {
  var result = SanyModuleDependencies()
  func visit(_ current: SyntaxModule, _ context: [String: SyntaxModule]) {
    func isExternal(_ name: String) -> Bool { context[name] == nil }
    for name in current.extends where isExternal(name) {
      result.extendees.append(
        SanyModuleDependency(name: name, importer: current.name, namingModule: current.name))
    }
    var instances: [SyntaxInstance] = []
    for unit in current.units {
      switch unit.kind {
      case .instance:
        if let instance = unit.instance { addInstances(instance, &instances) }
      case .definition:
        if let definition = unit.definition {
          addDefinitionInstances(definition, &instances)
        }
      case .theorem:
        if let theorem = unit.theorem {
          switch theorem.statement {
          case .expression(let expression):
            addLetInstances(expression, &instances)
          case .assumeProve(let assumeProve):
            addAssumeProveInstances(assumeProve, &instances)
          }
          if let proof = theorem.proof { addProofInstances(proof, &instances) }
        }
      case .assumption:
        if let assumption = unit.assumption {
          addLetInstances(assumption.expression, &instances)
        }
      case .use:
        if let use = unit.use { addUseOrHideInstances(use, &instances) }
      default:
        break
      }
    }
    for instance in instances
    where isExternal(instance.module) && !isInternalInstance(current, instance) {
      result.instancees.append(
        SanyModuleDependency(
          name: instance.module, importer: current.name, namingModule: current.name))
    }
    var peers = context
    for inner in current.modules {
      var innerContext = peers
      var extended: Set<String> = []
      func addExtendedInnerModules(_ extender: SyntaxModule) {
        guard extended.insert(extender.name).inserted else { return }
        for name in extender.extends {
          guard let extendee = innerContext[name] else { continue }
          for extendeeInner in extendee.modules where innerContext[extendeeInner.name] == nil {
            innerContext[extendeeInner.name] = extendeeInner
          }
          addExtendedInnerModules(extendee)
        }
      }
      addExtendedInnerModules(inner)
      visit(inner, innerContext)
      peers[inner.name] = inner
    }
  }
  visit(module, [:])
  return result
}

func parseSanySpecification(
  _ rootSource: String,
  loadModule: (String) -> String?,
  onParse: ((String) -> Void)? = nil
) throws -> [SanyParsedSource] {
  var sources: [String: SanyParsedSource] = [:]
  var visiting: Set<String> = []
  var path: [String] = []
  var order: [String] = []

  func parseSource(
    _ name: String, _ text: String, parsed: SyntaxModule? = nil
  ) throws -> SanyParsedSource {
    let module = try parsed ?? parse(text, .sany)
    if module.name != name {
      throw SanyGeneratorError(
        "File name '\(name)' does not match the name '\(module.name)' of the top level module it contains.")
    }
    return SanyParsedSource(text: text, module: module)
  }

  func visit(_ name: String, _ text: String, parsed: SyntaxModule? = nil) throws {
    if let cycleStart = path.firstIndex(of: name) {
      let cycle = (Array(path[cycleStart...]) + [name])
        .map { "\($0).tla" }.joined(separator: " --> ")
      throw SanyFatalError(
        location: "Unknown location",
        message: "Circular dependency among .tla files; dependency cycle is:\n\n  \(cycle)")
    }
    if sources[name] != nil || visiting.contains(name) { return }
    visiting.insert(name)
    path.append(name)
    onParse?(name)
    let source = try parseSource(name, text, parsed: parsed)
    sources[name] = source
    let dependencies = getModuleDependencies(source.module)
    for dependency in dependencies.extendees + dependencies.instancees {
      guard let dependencyText = loadModule(dependency.name) else {
        throw SanyFatalError(
          location: "In module \(dependency.namingModule)",
          message:
            "Cannot find source file for module \(dependency.name) imported in module \(dependency.namingModule).")
      }
      try visit(dependency.name, dependencyText)
    }
    path.removeLast()
    order.append(name)
  }

  let rootModule = try? parse(rootSource, .sany)
  let rootName = rootModule?.name ?? ""
  try visit(rootName, rootSource, parsed: rootModule)
  return order.compactMap { sources[$0] }
}

private func addLetInstances(
  _ expression: SyntaxExpression, _ importer: String,
  _ names: inout [(name: String, importer: String)]
) {
  if expression.kind == .letIn {
    for instance in expression.instances ?? [] { names.append((instance.module, importer)) }
    for definition in expression.definitions {
      addDefinitionInstances(definition, importer, &names)
    }
  }
  for child in getChildren(expression) { addLetInstances(child, importer, &names) }
}

private func addDefinitionInstances(
  _ definition: SyntaxDefinition, _ importer: String,
  _ names: inout [(name: String, importer: String)]
) {
  for expression in getDefinitionExpressions(definition) {
    addLetInstances(expression, importer, &names)
  }
}

func collectSanyModuleDependencies(
  _ module: SyntaxModule
) -> [(name: String, importer: String)] {
  var names: [(name: String, importer: String)] = []
  let importer = module.name
  for name in module.extends { names.append((name, importer)) }
  for instance in module.instances { names.append((instance.module, importer)) }
  for definition in module.definitions {
    addDefinitionInstances(definition, importer, &names)
  }
  for unit in module.units {
    if let definition = unit.definition {
      addDefinitionInstances(definition, importer, &names)
    }
    if let instance = unit.instance { names.append((instance.module, importer)) }
    if let assumption = unit.assumption {
      addLetInstances(assumption.expression, importer, &names)
    }
  }
  for inner in module.modules {
    names.append(contentsOf: collectSanyModuleDependencies(inner))
  }
  return names
}

func collectSanyModuleNames(_ module: SyntaxModule) -> [String] {
  var names = [module.name]
  for inner in module.modules {
    names.append(contentsOf: collectSanyModuleNames(inner))
  }
  return names
}
