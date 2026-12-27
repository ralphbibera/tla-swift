import Foundation

private func collectLetInstances(_ expression: SyntaxExpression, _ names: inout [String]) {
  if expression.kind == .letIn {
    for instance in expression.instances ?? [] { names.append(instance.module) }
    for definition in expression.definitions {
      collectDefinitionInstances(definition, &names)
    }
  }
  for child in getChildren(expression) { collectLetInstances(child, &names) }
}

private func collectDefinitionInstances(_ definition: SyntaxDefinition, _ names: inout [String]) {
  for expression in getDefinitionExpressions(definition) {
    collectLetInstances(expression, &names)
  }
}

private func collectProofInstances(_ proof: SyntaxProof, _ names: inout [String]) {
  for step in proof.steps {
    if let instance = step.body.instance { names.append(instance.module) }
    for item in step.body.definitions {
      if case .instance(let instance) = item { names.append(instance.module) }
      if case .definition(let definition) = item {
        collectDefinitionInstances(definition, &names)
      }
    }
    if let proof = step.proof { collectProofInstances(proof, &names) }
  }
}
}

private func collectModuleDependencies(_ module: SyntaxModule) -> [String] {
  var names = module.extends
  for instance in module.instances { names.append(instance.module) }
  for definition in module.definitions {
    collectDefinitionInstances(definition, &names)
  }
  for unit in module.units {
    if let definition = unit.definition {
      collectDefinitionInstances(definition, &names)
    }
    if let instance = unit.instance { names.append(instance.module) }
    if let assumption = unit.assumption {
      collectLetInstances(assumption.expression, &names)
    }
    if let proof = unit.theorem?.proof { collectProofInstances(proof, &names) }
  }
  for inner in module.modules {
    names.append(contentsOf: collectModuleDependencies(inner))
  }
  return names
}

private func hasNestedModule(_ module: SyntaxModule, name: String) -> Bool {
  module.modules.contains { $0.name == name || hasNestedModule($0, name: name) }
    || module.units.contains {
      guard let nested = $0.module else { return false }
      return nested.name == name || hasNestedModule(nested, name: name)
    }
}

func parseSanySpecification(
  _ rootSource: String,
  loadModule: (String) -> String?
) throws -> [SanyParsedSource] {
  var sources: [String: SanyParsedSource] = [:]
  var visiting: Set<String> = []
  var order: [String] = []

  func parseSource(_ name: String, _ text: String) throws -> SanyParsedSource {
    let module = try parse(text, .sany)
    if module.name != name {
      throw SanyGeneratorError(
        "File name '\(name)' does not match the name '\(module.name)' of the top level module it contains.")
    }
    return SanyParsedSource(text: text, module: module)
  }

  func visit(_ name: String, _ text: String?) throws {
    if sources[name] != nil { return }
    if visiting.contains(name) { return }
    guard let text else {
      throw SanyGeneratorError("Could not find module \(name)")
    }
    visiting.insert(name)
    let source = try parseSource(name, text)
    sources[name] = source
    let directExtends = Set(source.module.extends)
    for dependency in collectModuleDependencies(source.module) where dependency != name {
      if hasNestedModule(source.module, name: dependency)
        && !directExtends.contains(dependency)
      {
        continue
      }
      if let dependencyText = loadModule(dependency) {
        try visit(dependency, dependencyText)
      } else if directExtends.contains(dependency),
        let extracted = Parser.extractModule(source: rootSource, name: dependency)
      {
        try visit(dependency, extracted)
      } else if !hasNestedModule(source.module, name: dependency) {
        throw SanyFatalError(
          location: "In module \(name)",
          message:
            "Cannot find source file for module \(dependency) imported in module \(name).")
      }
    }
    }
    visiting.remove(name)
    order.append(name)
  }

  let rootName = (try? parse(rootSource, .sany).name) ?? ""
  try visit(rootName, rootSource)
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
