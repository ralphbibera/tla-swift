import Foundation

private enum LetUnit {
  case recursive([SyntaxDeclaration])
  case instance(SyntaxInstance)
  case definition(SyntaxDefinition)
}

private func letSourceRange(_ location: SyntaxSourceLocation) -> SourceRange? {
  guard let range = location.range else { return nil }
  return SourceRange(
    module: range.module,
    start: SourcePosition(line: range.start.line, column: range.start.column),
    end: SourcePosition(line: range.end.line, column: range.end.column))
}

private func getLetUnits(_ file: SourceFile, _ expression: SyntaxExpression) -> [LetUnit] {
  var units: [(unit: LetUnit, span: TokenSpan)] = []
  for definition in expression.definitions {
    units.append(
      (.definition(definition), getDefinitionSpan(file, definition)))
  }
  for instance in expression.instances ?? [] {
    units.append((.instance(instance), getDefinitionSpan(file, instance)))
  }
  let letStart = getExpressionSpan(file, letSourceRange(expression.location)).start
  let bodyStart = getOperandSpan(file, expression.body!).start
  var recursiveIndexes: [Int] = []
  if letStart + 1 < bodyStart {
    for index in (letStart + 1)..<bodyStart {
    let isInUnit = units.contains { $0.span.start <= index && index <= $0.span.end }
      if isToken(file, index, "RECURSIVE") && !isInUnit {
        recursiveIndexes.append(index)
      }
    }
  }
  let recursives: [(unit: LetUnit, span: TokenSpan)] = recursiveIndexes.enumerated().map {
    position, start in
    let end = position + 1 < recursiveIndexes.count ? recursiveIndexes[position + 1] : bodyStart
    let declarations = (expression.recursive ?? []).filter { declaration in
      let range = declaration.location.range
      let point = SourcePosition(
        line: range?.start.line ?? declaration.location.line,
        column: range?.start.column ?? declaration.location.column)
      let index = getTokenIndex(file, point)
      return start < index && index < end
    }
    return (.recursive(declarations), TokenSpan(start: start, end: start))
  }
  return (units + recursives)
    .sorted { $0.span.start < $1.span.start }
    .map(\.unit)
}

func generateLet(_ generation: ModuleGeneration, _ expression: SyntaxExpression) -> LetInNode {
  let context = SanyContext()
  return withContext(generation, context) {
    generation.curLevel += 1
    if generation.recursion.unresolvedCount.count <= generation.curLevel {
      generation.recursion.unresolvedCount.append(
        contentsOf: repeatElement(0, count: generation.curLevel - generation.recursion.unresolvedCount.count + 1))
    }
    generation.recursion.unresolvedCount[generation.curLevel] = 0
    var opDefs: [AnyDefNode] = []
    var instances: [InstanceNode] = []
    for unit in getLetUnits(generation.file!, expression) {
      switch unit {
      case .recursive(let declarations):
        processRecursive(generation, declarations)
      case .instance(let instance):
        var optionalDefinitions: [AnyDefNode]? = opDefs
        var optionalInstances: [InstanceNode]? = instances
        processModuleDefinition(generation, instance, &optionalDefinitions, &optionalInstances)
        opDefs = optionalDefinitions ?? []
        instances = optionalInstances ?? []
      case .definition(let definition):
        var optionalDefinitions: [AnyDefNode]? = opDefs
        if definition.kind == .function {
          processFunction(generation, definition, &optionalDefinitions)
        } else {
          processOperator(generation, definition, &optionalDefinitions)
        }
        opDefs = optionalDefinitions ?? []
      }
    }
    checkForUndefinedRecursiveOps(generation)
    generation.curLevel = max(generation.curLevel - 1, 0)
    let body = generateExpression(generation, expression.body!)
    return LetInNode(
      id: generation.getId(), opDefs: opDefs, instances: instances, body: body,
      context: context, location: getLocation(generation.file, expression))
  }
}
