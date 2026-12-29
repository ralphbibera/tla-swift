/// tla-ts src/sany/generator-let.ts

private enum LetUnit {
  case recursive([Declaration])
  case instance(Instance)
  case definition(Definition)
}

private func getLetUnits(_ file: SourceFile, _ expression: Expression) throws -> [LetUnit] {
  var units = expression.definitions.map { definition in
    (
      unit: LetUnit.definition(definition),
      span: getDefinitionSpan(file, definition.location, definition.isLocal)
    )
  }
  units += (expression.instances ?? []).map { instance in
    (
      unit: LetUnit.instance(instance),
      span: getDefinitionSpan(file, instance.location, instance.isLocal)
    )
  }
  let letStart = getExpressionSpan(file, expression).start
  let bodyStart = getOperandSpan(file, expression.body!).start
  var recursiveIndexes: [Int] = []
  var index = letStart + 1
  while index < bodyStart {
    let isInUnit = units.contains { $0.span.start <= index && index <= $0.span.end }
    if isToken(file, index, "RECURSIVE") && !isInUnit { recursiveIndexes.append(index) }
    index += 1
  }
  let recursives = recursiveIndexes.enumerated().map { position, start in
    let end = getItem(recursiveIndexes, position + 1) ?? bodyStart
    let declarations = (expression.recursive ?? []).filter { declaration in
      let index = getTokenIndex(file, declaration.location)
      return start < index && index < end
    }
    return (unit: LetUnit.recursive(declarations), span: TokenSpan(start: start, end: start))
  }
  return try ArraySort.sort(units + recursives) { $0.span.start - $1.span.start }.map(\.unit)
}

func generateLet(_ generation: ModuleGeneration, _ expression: Expression) throws -> LetInNode {
  let context = createContext()
  return try withContext(generation, context) {
    generation.curLevel += 1
    generation.recursion.setUnresolvedCount(generation.curLevel, 0)
    let opDefs = DefinitionList()
    let instances = InstanceList()
    for unit in try getLetUnits(generation.file, expression) {
      switch unit {
      case .recursive(let declarations):
        processRecursive(generation, declarations)
      case .instance(let instance):
        try processModuleDefinition(generation, instance, opDefs, instances)
      case .definition(let definition):
        if definition.kind == .function {
          try processFunction(generation, definition, opDefs)
        } else {
          try processOperator(generation, definition, opDefs)
        }
      }
    }
    checkForUndefinedRecursiveOps(generation)
    generation.curLevel = max(generation.curLevel - 1, 0)
    let body = try generateExpression(generation, expression.body!)
    return LetInNode(
      fields: createLevelFields(generation.getId()),
      opDefs: opDefs.items,
      instances: instances.items,
      body: body,
      context: context,
      location: getLocation(generation.file, expression)
    )
  }
}
