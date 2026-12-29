/// tla-ts src/resolve.ts, lines 3165-3428

func checkSubstitutions(
  _ instance: Instance,
  _ declarations: [Declaration],
  _ instancer: String,
  _ scope: LocalName?,
  _ unit: ResolveUnit
) throws -> OrderedMap<String, Expression> {
  func reportArity(_ declaration: Declaration, _ location: String) {
    unit.errors.push(
      SanyError(
        location: location,
        message:
          "An operator must be substituted for symbol '\(resolveSynonym(declaration.name))', and it must have arity \(declaration.arity)."
      ))
  }
  // Deviation from SANY: Generator#generateSubst checks only the arity of an operator it substitutes and skips OpDefNode#matchingOpArgOperand's check for an operator parameter, so TLC binds that parameter to a value.
  func hasOperatorParam(_ name: String) -> Bool {
    (findBinding(name, scope, unit)?.params ?? []).contains { param in param > 0 }
  }
  func resolveSubstitute(_ declaration: Declaration, _ expression: Expression) throws {
    let range = expression.location.range
    if declaration.arity == 0 {
      try resolveExpressionArgument(expression, scope, unit)
      return
    }
    let parenthesized = parenthesizedRanges.get(expression)
    let reference = parenthesized != nil ? nil : selections.get(expression)
    if parenthesized == nil && isSelectorArgumentReported(reference ?? expression, unit) {
      reportArity(declaration, builtinLocation)
      return
    }
    if let reference {
      let arity = expression.kind == .lambda ? expression.params.count : 0
      let failed = findNullError(nullSelections.get(expression))
      if expression.kind == .lambda {
        try resolveExpression(expression, scope, unit)
      } else if failed != nil {
        unit.errors.push(failed!)
      }
      if failed == nil && arity != declaration.arity && reference.location.range != nil {
        unit.errors.push(
          SanyError(
            location: formatRange(reference.location.range!),
            message: "Expected arity \(declaration.arity) but found operator of arity \(arity)."))
      }
      if failed != nil || arity != declaration.arity {
        reportArity(declaration, builtinLocation)
      } else if operatorParamSelections.has(expression) && reference.location.range != nil {
        reportArity(declaration, formatRange(reference.location.range!))
      }
      return
    }
    if expression.kind == .subexpression && parenthesized == nil {
      try resolveExpression(expression, scope, unit)
      reportArity(declaration, builtinLocation)
      return
    }
    if expression.kind == .lambda && parenthesized == nil {
      try resolveLambda(expression, scope, unit)
      if expression.params.count != declaration.arity && range != nil {
        reportArity(declaration, formatRange(range!))
      }
      return
    }
    if expression.kind == .operatorReference && parenthesized == nil {
      let arity = try getSymbolArity(expression, expression.operatorName!, scope, unit)
      if arity == nil {
        reportArity(declaration, builtinLocation)
      } else if arity != declaration.arity && range != nil {
        reportArity(declaration, formatRange(range!))
      }
      return
    }
    if expression.kind != .identifier || parenthesized != nil {
      let errorRange = parenthesized ?? range
      if errorRange != nil {
        unit.errors.push(
          SanyError(
            location: formatRange(errorRange!),
            message:
              "Arity \(declaration.arity) operator (not an expression) is expected \nto substitute for CONSTANT '\(resolveSynonym(declaration.name))'."
          ))
      }
      reportArity(declaration, builtinLocation)
      return
    }
    let name = expression.name!
    let arity = try getSymbolArity(expression, name, scope, unit, true)
    if arity != nil && arity != declaration.arity {
      unit.errors.push(
        SanyError(
          location: formatRange(getSpelledNameRange(expression, name)),
          message: "Expected arity \(declaration.arity) but found operator of arity \(arity!)."))
    }
    if arity != declaration.arity {
      reportArity(declaration, builtinLocation)
    } else if hasOperatorParam(name) {
      reportArity(declaration, formatRange(getSpelledNameRange(expression, name)))
    }
  }
  let instanceRange = instance.location.range
  var implicit: [(declaration: Declaration, symbol: Binding, expression: Expression)] = []
  for declaration in declarations {
    let name = declaration.name
    let binding = getModuleBinding(name, unit, nil)
    let symbol =
      lookupLocal(scope, name) ?? findSymbol(name, unit)
      ?? (binding?.kind == .instance ? binding : nil)
    guard let symbol else { continue }
    let expression = Expression(kind: .identifier, location: instance.location)
    expression.name = name
    implicit.append((declaration: declaration, symbol: symbol, expression: expression))
  }
  for item in implicit where item.declaration.arity == 0 {
    let symbol = item.symbol
    let arity: Int? =
      symbol.kind == .instance
      ? nil
      : try getSymbolArity(item.expression, item.declaration.name, scope, unit)
    let message: String?
    if symbol.kind == .instance {
      message = "Module instance identifier where operator should be."
    } else if arity == nil || arity == 0 || symbol.kind == .parameter || symbol.kind == .theorem {
      message = nil
    } else if symbol.kind == .definition {
      message =
        "Wrong number of arguments (0) given to operator '\(resolveSynonym(item.declaration.name))', \nwhich requires \(arity!) arguments."
    } else {
      message = "Operator used with the wrong number of arguments."
    }
    if message != nil && instanceRange != nil {
      unit.errors.push(SanyError(location: formatRange(instanceRange!), message: message!))
    }
  }
  let substitutions = OrderedMap<String, Expression>()
  for substitution in instance.substitutions {
    let name = substitution.name
    let declaration = declarations.first { item in item.name == name }
    if declaration == nil {
      unit.errors.push(
        SanyError(
          location: formatRange(substitution.nameRange),
          message:
            "Identifier '\(name)' is not a legal target of a substitution. \nA legal target must be a declared CONSTANT or VARIABLE in the module being instantiated. \n(Also, check for warnings about multiple declarations of this same identifier.)"
        ))
      continue
    }
    let expression = substitution.expression
    try resolveSubstitute(declaration!, expression)
    let range = expression.location.range
    if !substitutions.has(name) {
      substitutions.set(name, expression)
    } else if range != nil {
      unit.errors.push(
        SanyError(
          location: formatRange(range!),
          message: "Multiple substitutions for symbol '\(name)' in substitution."))
    }
  }
  let missing = implicit.filter { !substitutions.has($0.declaration.name) }
  for item in missing {
    let arity: Int? =
      item.declaration.arity == 0
      ? 0
      : item.symbol.kind == .instance
        ? item.symbol.arity
        : try getSymbolArity(item.expression, item.declaration.name, scope, unit)
    if (arity != item.declaration.arity
      || (item.declaration.arity > 0
        // Deviation from SANY: Generator#checkSubstitutionForCorrectArity accepts a module instance of the right arity, and level checking the substitute then throws a NullPointerException.
        && (hasOperatorParam(item.declaration.name) || item.symbol.kind == .instance)))
      && instanceRange != nil
    {
      reportArity(item.declaration, formatRange(instanceRange!))
    }
    substitutions.set(item.declaration.name, item.expression)
  }
  let remaining = declarations.filter { !substitutions.has($0.name) }
  for declaration in remaining {
    let declared = declaration.location.range
    if instanceRange != nil && declared != nil {
      unit.errors.push(
        SanyError(
          location: formatRange(instanceRange!),
          message:
            "Substitution missing for symbol \(resolveSynonym(declaration.name)) declared at \(formatRange(declared!)) \nand instantiated in module \(instancer)."
        ))
    }
  }
  func getOrder(_ name: String) -> Int {
    let index = implicit.firstIndex { item in item.declaration.name == name } ?? -1
    return index == -1 ? implicit.count : index
  }
  return try OrderedMap(
    ArraySort.sort(substitutions.entries) { getOrder($0.key) - getOrder($1.key) })
}

func resolveInstance(_ instance: Instance, _ scope: LocalName?, _ unit: ResolveUnit) throws
  -> LocalName?
{
  let instanced = try unit.getInstance(instance)
  let substitutions = try checkSubstitutions(
    instance,
    instanced.declarations,
    instanced.instancer,
    bindParams(scope, instance.params, unit),
    unit)
  try instanced.setSubstitutions(substitutions)
  unit.errors.push(contentsOf: try instanced.getSubstitutionErrors(substitutions.size))
  var parent = scope
  for entry in instanced.symbols.entries {
    parent = bindName(parent, entry.key, entry.value, unit)
  }
  return parent
}

private final class SymbolBindings: ModuleBindings {
  let symbols: any Symbols

  init(_ symbols: any Symbols) {
    self.symbols = symbols
  }

  func get(_ name: String) -> ModuleBinding? {
    let symbol = symbols.get(name) ?? coreSymbols.get(name)
    guard let symbol else { return nil }
    let copy = symbol.copy()
    copy.position = moduleStart
    return copy
  }

  func set(_ name: String, _ value: ModuleBinding) {}

  func keys() -> [String] {
    var result: [String] = []
    for entry in coreSymbols.entries where !symbols.has(entry.key) {
      result.append(entry.key)
    }
    for entry in symbols.entries {
      result.append(entry.key)
    }
    return result
  }
}

func resolveSubstitutions(
  _ instance: Instance,
  _ declarations: [Declaration],
  _ symbols: any Symbols,
  _ instancer: String,
  _ unit: ModuleResolution
) throws -> OrderedMap<String, Expression> {
  let imported: SymbolLookup = { name in symbols.get(name) ?? coreSymbols.get(name) }
  let report = ModuleReport(location: instance.location)
  unit.reports.items.append(report)
  var parent: LocalName?
  for param in instance.params {
    if symbols.has(param.name) || coreSymbols.has(param.name)
      || lookupLocal(parent, param.name) != nil
    {
      continue
    }
    parent = Binding(
      kind: .parameter, arity: param.arity, range: param.location?.range, name: param.name,
      parent: parent)
  }
  return try checkSubstitutions(
    instance,
    declarations,
    instancer,
    parent,
    ResolveUnit(
      imported: imported,
      linkSymbol: unit.linkSymbol,
      getInstance: unit.getInstance,
      definitions: unit.definitions,
      getKey: unit.getKey,
      isModuleKnown: unit.isModuleKnown,
      location: instance.location,
      selfDefinition: nil,
      bindings: SymbolBindings(symbols),
      recursive: WeakSet(),
      errors: report.errors,
      warnings: report.warnings,
      goalOperands: unit.goalOperands,
      goalSelections: unit.goalSelections
    ))
}
