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
  }
  for inner in module.modules {
    names.append(contentsOf: collectModuleDependencies(inner))
  }
  return names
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
    return SanyParsedSource(text: text, module: module)
  }

  func visit(_ name: String, _ text: String?) throws {
    if sources[name] != nil { return }
    if visiting.contains(name) { return }
    guard let text else { return }
    visiting.insert(name)
    let source = try parseSource(name, text)
    sources[name] = source
    for dependency in collectModuleDependencies(source.module) where dependency != name {
      try visit(dependency, loadModule(dependency))
    }
    visiting.remove(name)
    order.append(name)
  }

  let rootName = (try? parse(rootSource, .sany).name) ?? ""
  try visit(rootName, rootSource)
  return order.compactMap { sources[$0] }
}
