import Foundation

func syntaxLowerLocation(_ location: SyntaxSourceLocation, _ module: String) -> Location {
  if let range = location.range {
    return Location(
      module: range.module, beginLine: range.start.line, beginColumn: range.start.column,
      endLine: range.end.line, endColumn: range.end.column)
  }
  return Location(
    module: module, beginLine: location.line, beginColumn: location.column,
    endLine: location.line, endColumn: location.column)
}

func syntaxLowerRange(_ range: SyntaxSourceRange, _ module: String) -> Location {
  Location(
    module: range.module.isEmpty ? module : range.module, beginLine: range.start.line,
    beginColumn: range.start.column, endLine: range.end.line, endColumn: range.end.column)
}

private func syntaxLowerIdentifier(_ name: String, _ location: SyntaxSourceLocation, _ module: String)
  -> Identifier
{
  Identifier(name: name, location: syntaxLowerLocation(location, module))
}

func syntaxLowerDeclaration(_ declaration: SyntaxDeclaration, _ module: String)
  -> OperatorDeclaration
{
  OperatorDeclaration(
    name: Operators.canonical(declaration.name), arity: declaration.arity,
    location: syntaxLowerLocation(declaration.location, module))
}

private func syntaxLowerBound(_ bound: SyntaxBound, _ module: String) -> Bound {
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
    domain: syntaxLowerExpression(bound.set, module))
}

func syntaxLowerBounds(_ bounds: [SyntaxBound], _ module: String) -> [Bound] {
  var result: [Bound] = []
  var indexBySet: [ObjectIdentifier: Int] = [:]
  for source in bounds {
    let lowered = syntaxLowerBound(source, module)
    let key = ObjectIdentifier(source.set)
    if let existingIndex = indexBySet[key], existingIndex == result.count - 1 {
      let merged = Bound(
        names: result[existingIndex].names + lowered.names,
        isTuple: result[existingIndex].isTuple || lowered.isTuple,
        domain: lowered.domain)
      result[existingIndex] = merged
    } else {
      indexBySet[key] = result.count
      result.append(lowered)
    }
  }
  return result
}

private extension Array {
  subscript(safe index: Int) -> Element? {
    indices.contains(index) ? self[index] : nil
  }
}

private func syntaxLowerNameParts(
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
      argumentLocation: expression.argumentRanges?[safe: index].flatMap {
        $0.map { syntaxLowerRange($0, module) }
      } ?? (index == names.count - 1 ? argumentLocation : nil)))
  }
  arguments = []
  return parts
}

func syntaxLowerExpression(_ expression: SyntaxExpression, _ module: String) -> Expression {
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
    result.parts = syntaxLowerNameParts(name, expression, module, [], nil)
    return result
  case .operatorReference:
    let name = Operators.canonical(expression.operatorName ?? "")
    let result = make(.name)
    result.parts = [NamePart(name: name, arguments: [], location: location)]
    return result
  case .apply:
    let rawName = expression.operatorName ?? ""
    let name = Operators.canonical(rawName)
    let arguments = expression.args.map { syntaxLowerExpression($0, module) }
    if name.contains("!") {
      let result = make(.name)
      result.parts = syntaxLowerNameParts(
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
    let operatorLocation: Location
    if let operatorRange = expression.operatorRange {
      operatorLocation = syntaxLowerRange(operatorRange, module)
    } else {
      let operatorEnd = location.beginColumn + max(0, (expression.spelling ?? rawName).count - 1)
      operatorLocation = Location(
        module: location.module, beginLine: location.beginLine,
        beginColumn: location.beginColumn, endLine: location.beginLine, endColumn: operatorEnd)
    }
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
    if let body = expression.body { result.arguments = [syntaxLowerExpression(body, module)] }
    return result
  case .and, .or:
    let operands = expression.operands.map { syntaxLowerExpression($0, module) }
    if expression.isBulleted == true {
      return make(expression.kind == .and ? .conjunctionList : .disjunctionList, operands)
    }
    let operation: Operation = expression.kind == .and ? .and : .or
    guard var result = operands.first else { return make(operation) }
    for (index, operand) in operands.dropFirst().enumerated() {
      var prefixLocation = location
      if index < operands.count - 2 {
        prefixLocation.endLine = operand.location.endLine
        prefixLocation.endColumn = operand.location.endColumn
      }
      result = Expression(operation, [result, operand], at: prefixLocation)
    }
    return result
  case .prime:
    return make(.prime, expression.expression.map { [syntaxLowerExpression($0, module)] } ?? [])
  case .unchanged:
    return make(.unchanged, expression.expression.map { [syntaxLowerExpression($0, module)] } ?? [])
  case .enabled:
    return make(.enabled, expression.expression.map { [syntaxLowerExpression($0, module)] } ?? [])
  case .always:
    return make(.always, expression.expression.map { [syntaxLowerExpression($0, module)] } ?? [])
  case .eventually:
    return make(.eventually, expression.expression.map { [syntaxLowerExpression($0, module)] } ?? [])
  case .ifThenElse:
    return make(.ifThenElse, [
      syntaxLowerExpression(expression.condition!, module),
      syntaxLowerExpression(expression.consequent!, module),
      syntaxLowerExpression(expression.alternative!, module),
    ])
  case .caseOf:
    let result = make(.caseOf)
    for arm in expression.arms {
      result.arguments.append(syntaxLowerExpression(arm.condition, module))
      result.arguments.append(syntaxLowerExpression(arm.body, module))
      if let range = arm.range { result.caseLocations.append(syntaxLowerRange(range, module)) }
    }
    if let other = expression.other {
      result.other = syntaxLowerExpression(other, module)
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
      if let unit = syntaxLowerDefinitionUnit(definition, module) {
        result.units.append(.definition(unit))
      }
    }
    for instance in expression.instances ?? [] {
      if let name = instance.name {
        let parameters = instance.params.map {
          OperatorDeclaration(
            name: Operators.canonical($0.name), arity: $0.arity,
            location: syntaxLowerLocation($0.location ?? instance.location, module))
        }
        result.units.append(.definition(DefinitionSyntax(
          name: syntaxLowerIdentifier(name, instance.location, module),
          parameters: parameters,
          body: .instance(syntaxLowerInstance(instance, module)),
          isLocal: instance.isLocal,
          location: syntaxLowerLocation(instance.location, module))))
      } else {
        result.units.append(.instance(
          syntaxLowerInstance(instance, module), isLocal: instance.isLocal))
      }
    }
    result.arguments = expression.body.map { [syntaxLowerExpression($0, module)] } ?? []
    return result
  case .forall, .exists, .unboundedQuantifier:
    let result: Expression
    let bounds = syntaxLowerBounds(expression.bounds, module)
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
    result.arguments = expression.body.map { [syntaxLowerExpression($0, module)] } ?? []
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
        domain: expression.set.map { syntaxLowerExpression($0, module) })]
    }
    result.arguments = expression.body.map { [syntaxLowerExpression($0, module)] } ?? []
    return result
  case .setEnumeration:
    return make(.setEnumeration, expression.elements.map { syntaxLowerExpression($0, module) })
  case .setFilter:
    let result = make(.setFilter)
    if let bound = expression.bound { result.bounds = syntaxLowerBounds([bound], module) }
    result.arguments = expression.predicate.map { [syntaxLowerExpression($0, module)] } ?? []
    return result
  case .setMap:
    let result = make(.setMap)
    if let item = expression.expression { result.arguments = [syntaxLowerExpression(item, module)] }
    result.bounds = syntaxLowerBounds(expression.bounds, module)
    return result
  case .tuple:
    return make(.tuple, expression.elements.map { syntaxLowerExpression($0, module) })
  case .functionConstruction:
    let result = make(.function)
    result.bounds = syntaxLowerBounds(expression.bounds, module)
    result.arguments = expression.body.map { [syntaxLowerExpression($0, module)] } ?? []
    return result
  case .functionSet:
    return make(.setOfFunctions, [
      syntaxLowerExpression(expression.domain!, module),
      syntaxLowerExpression(expression.range!, module),
    ])
  case .record, .recordSet:
    let result = make(expression.kind == .record ? .record : .setOfRecords)
    for field in expression.fields {
      result.fields.append(field.name)
      result.arguments.append(syntaxLowerExpression(field.value, module))
      let fieldSpan = syntaxLowerLocation(field.location, module)
      result.fieldLocations.append(Location(
        module: fieldSpan.module, beginLine: fieldSpan.beginLine,
        beginColumn: fieldSpan.beginColumn, endLine: fieldSpan.beginLine,
        endColumn: fieldSpan.beginColumn + max(0, field.name.count - 1)))
      result.caseLocations.append(fieldSpan)
    }
    return result
  case .except:
    let result = make(.except, expression.function.map { [syntaxLowerExpression($0, module)] } ?? [])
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
          let args = step.args.map { syntaxLowerExpression($0, module) }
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
        path: path, value: syntaxLowerExpression(update.value, module),
        location: syntaxLowerRange(update.range, module), pathLocation: pathLocation))
    }
    return result
  case .exceptAt:
    return make(.at)
  case .functionApplication:
    let function = syntaxLowerExpression(expression.function!, module)
    let args = expression.args.map { syntaxLowerExpression($0, module) }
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
    return make(.apply, expression.args.map { syntaxLowerExpression($0, module) })
  case .fieldAccess:
    let result = make(.recordSelect, [
      syntaxLowerExpression(expression.record!, module)
    ])
    result.text = expression.field ?? ""
    return result
  case .product:
    return make(.product, expression.factors.map { syntaxLowerExpression($0, module) })
  case .boxAction:
    return make(.squareAction, [
      syntaxLowerExpression(expression.action!, module),
      syntaxLowerExpression(expression.`subscript`!, module),
    ])
  case .angleAction:
    return make(.angleAction, [
      syntaxLowerExpression(expression.action!, module),
      syntaxLowerExpression(expression.`subscript`!, module),
    ])
  case .weakFairness:
    return make(.weakFairness, [
      syntaxLowerExpression(expression.`subscript`!, module),
      syntaxLowerExpression(expression.action!, module),
    ])
  case .strongFairness:
    return make(.strongFairness, [
      syntaxLowerExpression(expression.`subscript`!, module),
      syntaxLowerExpression(expression.action!, module),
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
    result.arguments = expression.body.map { [syntaxLowerExpression($0, module)] } ?? []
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
        arguments: selector.args.map { syntaxLowerExpression($0, module) },
        location: partLocation,
        argumentLocation: argumentRanges[safe: index].flatMap {
          $0.map { syntaxLowerRange($0, module) }
        })
    }
    return result
  case .selection:
    return expression.expression.map { syntaxLowerExpression($0, module) } ?? make(.name)
  case .enabledVariable:
    return make(.name)
  }
}

func syntaxLowerDefinitionUnit(_ definition: SyntaxDefinition, _ module: String)
  -> DefinitionSyntax?
{
  let name = syntaxLowerIdentifier(
    Operators.canonical(definition.name), definition.location, module)
  let parameters = definition.params.map {
    OperatorDeclaration(
      name: Operators.canonical($0.name), arity: $0.arity,
      location: syntaxLowerLocation($0.location ?? definition.location, module))
  }
  let body: DefinitionBody
  if definition.kind == .function {
    body = .function(
      syntaxLowerBounds(definition.bounds, module),
      syntaxLowerExpression(definition.body, module))
  } else {
    body = .expression(syntaxLowerExpression(definition.body, module))
  }
  return DefinitionSyntax(
    name: name, parameters: parameters, body: body, isLocal: definition.isLocal,
    location: syntaxLowerLocation(definition.location, module))
}

func syntaxLowerInstance(_ instance: SyntaxInstance, _ module: String) -> InstanceSyntax {
  let moduleName =
    instance.module
  let name = Identifier(
    name: moduleName, location: syntaxLowerLocation(instance.location, module))
  return InstanceSyntax(
    module: name,
    substitutions: instance.substitutions.map {
      (name: syntaxLowerIdentifier(
        Operators.canonical($0.name),
        SyntaxPoint(
          line: $0.nameRange.start.line, column: $0.nameRange.start.column,
          range: $0.nameRange), module),
       expression: syntaxLowerExpression($0.expression, module))
    },
    location: syntaxLowerLocation(instance.location, module))
}

private func syntaxLowerProofInstances(_ proof: SyntaxProof?, _ module: String) -> [InstanceSyntax] {
  guard let proof else { return [] }
  var result: [InstanceSyntax] = []
  for step in proof.steps {
    if step.body.kind == .instance, let instance = step.body.instance {
      result.append(syntaxLowerInstance(instance, module))
    }
    result.append(contentsOf: syntaxLowerProofInstances(step.proof, module))
  }
  return result
}

func syntaxLowerModule(_ syntax: SyntaxModule, _ module: String? = nil) -> ModuleSyntax {
  let moduleName = module ?? syntax.name
  var units: [Unit] = []
  var proofInstances: [InstanceSyntax] = []
  for unit in syntax.units {
    switch unit.kind {
    case .constants:
      units.append(.constants(unit.declarations.map { syntaxLowerDeclaration($0, moduleName) }))
    case .variables:
      units.append(.variables(unit.declarations.map {
        syntaxLowerIdentifier($0.name, $0.location, moduleName)
      }))
    case .recursive:
      units.append(.recursive(unit.declarations.map { syntaxLowerDeclaration($0, moduleName) }))
    case .definition:
      if let definition = unit.definition, let lowered = syntaxLowerDefinitionUnit(definition, moduleName) {
        units.append(.definition(lowered))
      }
    case .instance:
      if let instance = unit.instance {
        if let name = instance.name {
          let parameters = instance.params.map {
            OperatorDeclaration(
              name: $0.name, arity: $0.arity,
              location: syntaxLowerLocation($0.location ?? instance.location, moduleName))
          }
          let definition = DefinitionSyntax(
            name: syntaxLowerIdentifier(name, instance.location, moduleName),
            parameters: parameters,
            body: .instance(syntaxLowerInstance(instance, moduleName)),
            isLocal: instance.isLocal,
            location: syntaxLowerLocation(instance.location, moduleName))
          units.append(.definition(definition))
        } else {
          units.append(.instance(
            syntaxLowerInstance(instance, moduleName), isLocal: instance.isLocal))
        }
      }
    case .assumption:
      if let assumption = unit.assumption {
        units.append(.assumption(
          name: assumption.name.map {
            syntaxLowerIdentifier($0, assumption.location, moduleName)
          }, syntaxLowerExpression(assumption.expression, moduleName), isAxiom: assumption.isAxiom,
          syntaxLowerLocation(assumption.location, moduleName)))
      }
    case .theorem:
      if let theorem = unit.theorem {
        proofInstances += syntaxLowerProofInstances(theorem.proof, moduleName)
        func hasNewSymbol(_ assumeProve: SyntaxAssumeProve) -> Bool {
          assumeProve.assumptions.contains { assumption in
            switch assumption {
            case .newSymbol: return true
            case .assumeProve(let nested): return hasNewSymbol(nested)
            case .expression: return false
            }
          }
        }
        func clauses(_ assumeProve: SyntaxAssumeProve) -> [SyntaxExpression] {
          var result: [SyntaxExpression] = []
          for assumption in assumeProve.assumptions {
            switch assumption {
            case .expression(let expression): result.append(expression)
            case .newSymbol: break
            case .assumeProve(let nested): result.append(contentsOf: clauses(nested))
            }
          }
          result.append(assumeProve.conclusion)
          return result
        }
        let expression: Expression?
        switch theorem.statement {
        case .expression(let item):
          expression = syntaxLowerExpression(item, moduleName)
        case .assumeProve(let assume):
          expression = hasNewSymbol(assume)
            ? nil
            : Expression(
              .conjunctionList,
              clauses(assume).map { syntaxLowerExpression($0, moduleName) },
              at: syntaxLowerLocation(assume.location, moduleName))
        }
        units.append(.theorem(
          name: theorem.name.map { syntaxLowerIdentifier($0, theorem.location, moduleName) },
          expression, syntaxLowerLocation(theorem.location, moduleName)))
      }
    case .use:
      break
    case .module:
      if let nested = unit.module {
        let lowered = syntaxLowerModule(nested, moduleName)
        units.append(.module(lowered))
      }
    }
  }
  let name = Identifier(
    name: syntax.name, location: syntaxLowerLocation(syntax.location, moduleName))
  let extends = syntax.extends.enumerated().map { index, extendee in
    Identifier(
      name: extendee,
      location: syntax.extendsRanges[safe: index].map { syntaxLowerRange($0, moduleName) }
        ?? name.location)
  }
  return ModuleSyntax(
    name: name, extends: extends, units: units,
    location: syntaxLowerLocation(syntax.location, moduleName), proofInstances: proofInstances)
}


func syntaxLowerUnit(_ unit: SyntaxModuleUnit, _ moduleName: String) -> Unit? {
  switch unit.kind {
    case .constants:
      return .constants(unit.declarations.map { syntaxLowerDeclaration($0, moduleName) })
    case .variables:
      return .variables(unit.declarations.map {
        syntaxLowerIdentifier($0.name, $0.location, moduleName)
      })
    case .recursive:
      return .recursive(unit.declarations.map { syntaxLowerDeclaration($0, moduleName) })
    case .definition:
      if let definition = unit.definition, let lowered = syntaxLowerDefinitionUnit(definition, moduleName) {
        return .definition(lowered)
      }
    case .instance:
      if let instance = unit.instance {
        if let name = instance.name {
          let parameters = instance.params.map {
            OperatorDeclaration(
              name: $0.name, arity: $0.arity,
              location: syntaxLowerLocation($0.location ?? instance.location, moduleName))
          }
          let definition = DefinitionSyntax(
            name: syntaxLowerIdentifier(name, instance.location, moduleName),
            parameters: parameters,
            body: .instance(syntaxLowerInstance(instance, moduleName)),
            isLocal: instance.isLocal,
            location: syntaxLowerLocation(instance.location, moduleName))
          return .definition(definition)
        } else {
          return .instance(
            syntaxLowerInstance(instance, moduleName), isLocal: instance.isLocal)
        }
      }
    case .assumption:
      if let assumption = unit.assumption {
        return .assumption(
          name: assumption.name.map {
            syntaxLowerIdentifier($0, assumption.location, moduleName)
          }, syntaxLowerExpression(assumption.expression, moduleName), isAxiom: assumption.isAxiom,
          syntaxLowerLocation(assumption.location, moduleName))
      }
    case .theorem:
      if let theorem = unit.theorem {
        let expression: Expression?
        switch theorem.statement {
        case .expression(let item): expression = syntaxLowerExpression(item, moduleName)
        case .assumeProve: expression = nil
        }
        return .theorem(
          name: theorem.name.map { syntaxLowerIdentifier($0, theorem.location, moduleName) },
          expression, syntaxLowerLocation(theorem.location, moduleName))
      }
    case .use:
      return nil
    case .module:
      if let nested = unit.module {
        let lowered = syntaxLowerModule(nested, moduleName)
        return .module(lowered)
      }
  }
  return nil
}
