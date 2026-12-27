import Foundation

private let syntaxBuilderModuleName = ""

func buildSyntaxNameParts(
  _ name: String, _ expression: SyntaxExpression, _ module: String, _ args: [Expression],
  _ argumentLocation: Location?
) -> [NamePart] {
  let names = name.split(separator: "!", omittingEmptySubsequences: false).map(String.init)
  let ranges = expression.selectorRanges
  let counts = expression.argumentCounts
  var arguments = args
  var parts: [NamePart] = []
  var offset = 0
  for (index, partName) in names.enumerated() {
    var partArguments: [Expression] = []
    if let counts {
      let count = counts[safe: index] ?? 0
      if offset < arguments.count {
        partArguments = Array(arguments[offset..<min(offset + count, arguments.count)])
      }
      offset += count
    } else if index == names.count - 1 {
      partArguments = arguments
    }
    let range = ranges?[safe: index]
    let location =
      range.map { syntaxLowerRange($0, module) }
      ?? syntaxLowerLocation(expression.location, module)
    parts.append(NamePart(
      name: partName, arguments: partArguments, location: location,
      argumentLocation: index == names.count - 1 ? argumentLocation : nil))
  }
  arguments = []
  return parts
}

func buildSyntaxBound(_ bound: SyntaxBound, _ module: String) -> Bound {
  let pattern = bound.pattern
  var names: [Identifier] = []
  if pattern.kind == .name, let name = pattern.name {
    let location =
      pattern.ranges?.first.map { syntaxLowerRange($0, module) }
      ?? syntaxLowerLocation(bound.set.location, module)
    names = [Identifier(name: name, location: location)]
  } else {
    for (index, name) in pattern.names.enumerated() {
      let location =
        pattern.ranges?[safe: index].map { syntaxLowerRange($0, module) }
        ?? syntaxLowerLocation(bound.set.location, module)
      names.append(Identifier(name: name, location: location))
    }
  }
  return Bound(
    names: names, isTuple: pattern.kind == .tuple,
    domain: buildSyntaxExpression(bound.set, module))
}

func buildSyntaxBounds(_ bounds: [SyntaxBound], _ module: String) -> [Bound] {
  var result: [Bound] = []
  var indexBySet: [ObjectIdentifier: Int] = [:]
  for source in bounds {
    let built = buildSyntaxBound(source, module)
    let key = ObjectIdentifier(source.set)
    if let existingIndex = indexBySet[key], existingIndex == result.count - 1 {
      let merged = Bound(
        names: result[existingIndex].names + built.names,
        isTuple: result[existingIndex].isTuple || built.isTuple,
        domain: built.domain)
      result[existingIndex] = merged
    } else {
      indexBySet[key] = result.count
      result.append(built)
    }
  }
  return result
}

func buildSyntaxDefinition(_ definition: SyntaxDefinition, _ module: String) -> DefinitionSyntax {
  let parameters = definition.params.map {
    OperatorDeclaration(
      name: Operators.canonical($0.name), arity: $0.arity,
      location: syntaxLowerLocation($0.location ?? definition.location, module))
  }
  let body: DefinitionBody
  if definition.kind == .function {
    body = .function(
      buildSyntaxBounds(definition.bounds, module),
      buildSyntaxExpression(definition.body, module))
  } else {
    body = .expression(buildSyntaxExpression(definition.body, module))
  }
  return DefinitionSyntax(
    name: Identifier(
      name: Operators.canonical(definition.name),
      location: syntaxLowerLocation(definition.location, module)),
    parameters: parameters, body: body, isLocal: definition.isLocal,
    location: syntaxLowerLocation(definition.location, module))
}

func buildSyntaxInstance(_ instance: SyntaxInstance, _ module: String) -> InstanceSyntax {
  let name = Identifier(
    name: instance.module, location: syntaxLowerLocation(instance.location, module))
  return InstanceSyntax(
    module: name,
    substitutions: instance.substitutions.map {
      (name: Identifier(
        name: Operators.canonical($0.name),
        location: syntaxLowerLocation(
          SyntaxPoint(
            line: $0.nameRange.start.line, column: $0.nameRange.start.column,
            range: $0.nameRange), module)),
       expression: buildSyntaxExpression($0.expression, module))
    },
    location: syntaxLowerLocation(instance.location, module))
}
func buildSyntaxExpression(_ expression: SyntaxExpression, _ module: String) -> Expression {
  let location = syntaxLowerLocation(expression.location, module)
  func make(_ operation: Operation, _ arguments: [Expression] = []) -> Expression {
    Expression(operation, arguments, at: location)
  }
  switch expression.kind {
  case .number:
    let result = make(.numeral)
    result.text = expression.text ?? ""
    return result
  case .decimal:
    let result = make(.decimal)
    result.text = expression.text ?? ""
    return result
  case .string:
    let result = make(.string)
    result.text = expression.stringValue ?? ""
    return result
  case .identifier:
    let name = expression.name ?? ""
    let result = make(.name)
    result.parts = buildSyntaxNameParts(name, expression, module, [], nil)
    return result
  case .operatorReference:
    let name = Operators.canonical(expression.operatorName ?? "")
    let result = make(.name)
    result.parts = [NamePart(name: name, arguments: [], location: location)]
    return result
  case .apply:
    let rawName = expression.operatorName ?? ""
    let name = Operators.canonical(rawName)
    let arguments = expression.args.map { buildSyntaxExpression($0, module) }
    if arguments.isEmpty {
      let result = make(.name)
      result.parts = [NamePart(name: name, arguments: [], location: location)]
      return result
    }
    if name.contains("!") {
      let result = make(.name)
      result.parts = buildSyntaxNameParts(
        expression.operatorName ?? name, expression, module, arguments,
        expression.argumentsRange.map { syntaxLowerRange($0, module) })
      return result
    }
    if name == "\\times" {
      return make(.product, arguments)
    }
    if let operation = Operation.builtins[name] {
      let result = make(operation, arguments)
      result.text = name
      result.argumentLocation = expression.argumentsRange.map { syntaxLowerRange($0, module) }
      return result
    }
    if name == "\\cup" {
      return make(.union, arguments)
    }
    if name == "\\cap" {
      return make(.intersection, arguments)
    }
    if name == "\\union" {
      return make(.bigUnion, arguments)
    }
    let result = make(.name)
    let operatorEnd = location.beginColumn + max(0, rawName.count - 1)
    let operatorLocation = Location(
      module: location.module, beginLine: location.beginLine, beginColumn: location.beginColumn,
      endLine: location.beginLine, endColumn: operatorEnd)
    result.parts = [NamePart(
      name: name, arguments: arguments, location: operatorLocation,
      argumentLocation: expression.argumentsRange.map { syntaxLowerRange($0, module) })]
    return result
  case .lambda:
    if let op = expression.operatorName {
      let name = Operators.canonical(op)
      let result = make(.name)
      result.parts = [NamePart(name: name, arguments: [], location: location)]
      return result
    }
    let result = make(.lambda)
    let names = expression.params.enumerated().map { index, name in
      Identifier(
        name: name,
        location: expression.paramRanges?[safe: index].map {
          syntaxLowerRange($0, module)
        } ?? location)
    }
    result.bounds = [Bound(names: names, isTuple: false, domain: nil)]
    if let body = expression.body { result.arguments = [buildSyntaxExpression(body, module)] }
    return result
  case .and, .or:
    let operands = expression.operands.map { buildSyntaxExpression($0, module) }
    if expression.isBulleted == true {
      return make(expression.kind == .and ? .conjunctionList : .disjunctionList, operands)
    }
    let operation: Operation = expression.kind == .and ? .and : .or
    guard var result = operands.first else { return make(operation) }
    for operand in operands.dropFirst() {
      result = make(operation, [result, operand])
    }
    return result
  case .prime:
    return make(.prime, expression.expression.map { [buildSyntaxExpression($0, module)] } ?? [])
  case .unchanged:
    return make(.unchanged, expression.expression.map { [buildSyntaxExpression($0, module)] } ?? [])
  case .enabled:
    return make(.enabled, expression.expression.map { [buildSyntaxExpression($0, module)] } ?? [])
  case .always:
    return make(.always, expression.expression.map { [buildSyntaxExpression($0, module)] } ?? [])
  case .eventually:
    return make(.eventually, expression.expression.map { [buildSyntaxExpression($0, module)] } ?? [])
  case .ifThenElse:
    return make(.ifThenElse, [
      buildSyntaxExpression(expression.condition!, module),
      buildSyntaxExpression(expression.consequent!, module),
      buildSyntaxExpression(expression.alternative!, module),
    ])
  case .caseOf:
    let result = make(.caseOf)
    for arm in expression.arms {
      result.arguments.append(buildSyntaxExpression(arm.condition, module))
      result.arguments.append(buildSyntaxExpression(arm.body, module))
      if let range = arm.range { result.caseLocations.append(syntaxLowerRange(range, module)) }
    }
    if let other = expression.other {
      result.other = buildSyntaxExpression(other, module)
      if let range = expression.otherRange {
        result.caseLocations.append(syntaxLowerRange(range, module))
      }
    }
    return result
  case .letIn:
    let result = make(.letIn)
    for declaration in expression.recursive ?? [] {
      result.units.append(.recursive([syntaxLowerDeclaration(declaration, module)]))
    }
    for definition in expression.definitions {
      result.units.append(.definition(buildSyntaxDefinition(definition, module)))
    }
    for instance in expression.instances ?? [] {
      if let name = instance.name {
        let parameters = instance.params.map {
          OperatorDeclaration(
            name: Operators.canonical($0.name), arity: $0.arity,
            location: syntaxLowerLocation($0.location ?? instance.location, module))
        }
        result.units.append(.definition(DefinitionSyntax(
          name: Identifier(name: name, location: syntaxLowerLocation(instance.location, module)),
          parameters: parameters,
          body: .instance(buildSyntaxInstance(instance, module)),
          isLocal: instance.isLocal,
          location: syntaxLowerLocation(instance.location, module))))
      } else {
        result.units.append(.instance(
          buildSyntaxInstance(instance, module), isLocal: instance.isLocal))
      }
    }
    result.arguments = expression.body.map { [buildSyntaxExpression($0, module)] } ?? []
    return result
  case .forall, .exists, .unboundedQuantifier:
    let result: Expression
    let bounds = buildSyntaxBounds(expression.bounds, module)
    if expression.kind == .unboundedQuantifier {
      let isForall = expression.quantifier == .forall
      let isTemporal = expression.isTemporal == true
      let operation: Operation
      if isTemporal {
        operation = isForall ? .temporalForall : .temporalExists
      } else {
        operation = isForall ? .unboundedForall : .unboundedExists
      }
      result = make(operation)
      let names = (expression.names ?? []).enumerated().map { index, name in
        Identifier(
          name: name,
          location: expression.nameRanges?[safe: index].map { syntaxLowerRange($0, module) }
            ?? location)
      }
      result.bounds = [Bound(names: names, isTuple: false, domain: nil)]
    } else {
      result = make(expression.kind == .forall ? .boundedForall : .boundedExists)
      result.bounds = bounds
    }
    result.arguments = expression.body.map { [buildSyntaxExpression($0, module)] } ?? []
    return result
  case .choose:
    let result = make(expression.set == nil ? .unboundedChoose : .boundedChoose)
    if let pattern = expression.pattern {
      var names: [Identifier] = []
      if pattern.kind == .name, let name = pattern.name {
        let nameLocation =
          pattern.ranges?.first.map { syntaxLowerRange($0, module) } ?? location
        names = [Identifier(name: name, location: nameLocation)]
      } else {
        names = pattern.names.enumerated().map { index, name in
          Identifier(
            name: name,
            location: pattern.ranges?[safe: index].map { syntaxLowerRange($0, module) } ?? location)
        }
      }
      result.bounds = [Bound(
        names: names, isTuple: pattern.kind == .tuple,
        domain: expression.set.map { buildSyntaxExpression($0, module) })]
    }
    result.arguments = expression.body.map { [buildSyntaxExpression($0, module)] } ?? []
    return result
  case .setEnumeration:
    return make(.setEnumeration, expression.elements.map { buildSyntaxExpression($0, module) })
  case .setFilter:
    let result = make(.setFilter)
    if let bound = expression.bound { result.bounds = buildSyntaxBounds([bound], module) }
    result.arguments = expression.predicate.map { [buildSyntaxExpression($0, module)] } ?? []
    return result
  case .setMap:
    let result = make(.setMap)
    if let item = expression.expression { result.arguments = [buildSyntaxExpression(item, module)] }
    result.bounds = buildSyntaxBounds(expression.bounds, module)
    return result
  case .tuple:
    return make(.tuple, expression.elements.map { buildSyntaxExpression($0, module) })
  case .functionConstruction:
    let result = make(.function)
    result.bounds = buildSyntaxBounds(expression.bounds, module)
    result.arguments = expression.body.map { [buildSyntaxExpression($0, module)] } ?? []
    return result
  case .functionSet:
    return make(.setOfFunctions, [
      buildSyntaxExpression(expression.domain!, module),
      buildSyntaxExpression(expression.range!, module),
    ])
  case .record, .recordSet:
    let result = make(expression.kind == .record ? .record : .setOfRecords)
    for field in expression.fields {
      result.fields.append(field.name)
      result.arguments.append(buildSyntaxExpression(field.value, module))
      let fieldSpan = syntaxLowerLocation(field.location, module)
      result.fieldLocations.append(Location(
        module: fieldSpan.module, beginLine: fieldSpan.beginLine,
        beginColumn: fieldSpan.beginColumn, endLine: fieldSpan.beginLine,
        endColumn: fieldSpan.beginColumn + max(0, field.name.count - 1)))
      result.caseLocations.append(fieldSpan)
    }
    return result
  case .except:
    let result = make(.except, expression.function.map { [buildSyntaxExpression($0, module)] } ?? [])
    for update in expression.updates {
      let pathLocation = syntaxLowerRange(update.range, module)
      var path: [Expression] = []
      for step in update.path {
        switch step.kind {
        case .field:
          let field = Expression(.string, at: pathLocation)
          field.text = step.name ?? ""
          path.append(field)
        case .index:
          let args = step.args.map { buildSyntaxExpression($0, module) }
          if args.count == 1 {
            path.append(args[0])
          } else {
            path.append(Expression(
              .tuple, args,
              at: step.tupleRange.map { syntaxLowerRange($0, module) } ?? pathLocation))
          }
        }
      }
      result.updates.append(ExceptUpdate(
        path: path, value: buildSyntaxExpression(update.value, module),
        location: syntaxLowerRange(update.range, module), pathLocation: pathLocation))
    }
    return result
  case .exceptAt:
    return make(.at)
  case .functionApplication:
    let function = buildSyntaxExpression(expression.function!, module)
    let args = expression.args.map { buildSyntaxExpression($0, module) }
    let argument: Expression
    if args.count == 1 {
      argument = args[0]
    } else {
      let end = args.last?.location.endLine ?? location.endLine
      argument = Expression(
        .tuple, args,
        at: Location(
          module: module, beginLine: args.first?.location.beginLine ?? location.beginLine,
          beginColumn: args.first?.location.beginColumn ?? location.beginColumn,
          endLine: end, endColumn: args.last?.location.endColumn ?? location.endColumn))
    }
    return make(.functionApply, [function, argument])
  case .bracket:
    return make(.apply, expression.args.map { buildSyntaxExpression($0, module) })
  case .fieldAccess:
    let result = make(.recordSelect, [
      buildSyntaxExpression(expression.record!, module)
    ])
    result.text = expression.field ?? ""
    return result
  case .product:
    return make(.product, expression.factors.map { buildSyntaxExpression($0, module) })
  case .boxAction:
    return make(.squareAction, [
      buildSyntaxExpression(expression.action!, module),
      buildSyntaxExpression(expression.`subscript`!, module),
    ])
  case .angleAction:
    return make(.angleAction, [
      buildSyntaxExpression(expression.action!, module),
      buildSyntaxExpression(expression.`subscript`!, module),
    ])
  case .weakFairness:
    return make(.weakFairness, [
      buildSyntaxExpression(expression.`subscript`!, module),
      buildSyntaxExpression(expression.action!, module),
    ])
  case .strongFairness:
    return make(.strongFairness, [
      buildSyntaxExpression(expression.`subscript`!, module),
      buildSyntaxExpression(expression.action!, module),
    ])
  case .label:
    let result = make(.label)
    result.text = expression.name ?? ""
    let parameters: [Expression] = expression.params.enumerated().map { index, name in
      let parameterLocation =
        expression.paramRanges?[safe: index].map { syntaxLowerRange($0, module) } ?? location
      let parameter = Expression(.name, at: parameterLocation)
      parameter.parts = [NamePart(name: name, arguments: [], location: parameterLocation)]
      return parameter
    }
    result.parts = [
      NamePart(name: expression.name ?? "", arguments: parameters, location: location)
    ]
    result.arguments = expression.body.map { [buildSyntaxExpression($0, module)] } ?? []
    return result
  case .subexpression:
    let result = make(.name)
    let selectorRanges = expression.selectorRanges ?? []
    let argumentRanges = expression.argumentRanges ?? []
    result.parts = expression.selectors.enumerated().map { index, selector in
      let selectorName: String
      switch selector.kind {
      case .name: selectorName = selector.name ?? ""
      case .operand:
        switch selector.operand {
        case .some(.number(let value)): selectorName = String(value)
        case .some(.openTuple): selectorName = "<<"
        case .some(.closeTuple): selectorName = ">>"
        case .none: selectorName = ""
        }
      case .colon: selectorName = ":"
      case .at: selectorName = "@"
      case .bound: selectorName = "()"
      }
      let partLocation =
        selectorRanges[safe: index].map { syntaxLowerRange($0, module) } ?? location
      return NamePart(
        name: Operators.canonical(selectorName),
        arguments: selector.args.map { buildSyntaxExpression($0, module) },
        location: partLocation,
        argumentLocation: argumentRanges[safe: index].flatMap {
          $0.map { syntaxLowerRange($0, module) }
        })
    }
    return result
  case .selection:
    return expression.expression.map { buildSyntaxExpression($0, module) } ?? make(.name)
  case .enabledVariable:
    return make(.name)
  }
}
private extension Array {
  subscript(safe index: Int) -> Element? {
    indices.contains(index) ? self[index] : nil
  }
}
