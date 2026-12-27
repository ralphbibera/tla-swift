import Foundation

/// Compiles a `.swift` source file into a finite-state TLA+ contract and TLC configuration.
///
/// The compiler reads top-level `let`/`var` state variables with constant initial values,
/// top-level functions and `///` doc tags. Exported functions returning `Void` (or with no
/// return type) are actions and may take typed parameters; exported functions returning `Bool`
/// are invariants. Functions
/// declared `private` or `fileprivate` are helpers whose calls are inlined into their
/// callers.
///
/// Doc tags follow the reference tla-ts vocabulary:
/// - `@always` marks a Boolean predicate as an invariant.
/// - `@eventually`, `@alwaysEventually` and `@eventuallyAlways` make a Boolean predicate a
///   temporal property.
/// - `@fair` and `@strongFair` add weak or strong fairness for an action to the generated
///   `Spec`.
///
/// Function bodies support assignments (`=`, `+=`, `-=`, `*=`), local `let` bindings,
/// `if`/`else` branches, leading `guard ... else { return }` preconditions and leading
/// `if condition { return }` early-return preconditions. Expressions support integer,
/// boolean and string literals, state/local identifiers, arithmetic `+`, `-`, `*`,
/// comparisons, `&&`, `||`, `!`, parentheses, the ternary operator and calls to helper
/// functions. Division and remainder are rejected because Swift's integer division differs
/// from TLA+.
///
/// Generated contracts always set `CHECK_DEADLOCK FALSE`, matching tla-ts models where a
/// normal final state is not a deadlock.
public enum SwiftSourceCompiler {
  /// Compiles a `.swift` file into a `Contract`. The module name comes from the file name,
  /// without a trailing `.tla.swift` suffix.
  public static func compile(file: URL) throws -> Contract {
    let source: String
    do {
      source = try String(contentsOf: file, encoding: .utf8)
    } catch {
      throw SwiftSourceError(
        "cannot read \(file.path): \(error.localizedDescription)", line: 1, column: 1)
    }
    let stem = file.deletingPathExtension().lastPathComponent
    let fallback = stem.hasSuffix(".tla") ? String(stem.dropLast(4)) : stem
    return try compile(
      source: source, moduleName: fallback, sourceDirectory: file.deletingLastPathComponent())
  }

  /// Compiles Swift source text into a `Contract`.
  public static func compile(
    source: String, moduleName: String? = nil, sourceDirectory: URL? = nil,
    validate: Bool = true
  ) throws -> Contract {
    let program = try SwiftSourceParser.parse(source)
    guard let name = moduleName, !name.isEmpty else {
      throw SwiftSourceError("missing module name", line: 1, column: 1)
    }
    let contract = try build(
      parsedProgram: program, moduleName: name, sourceDirectory: sourceDirectory)
    if validate
      && !(contract.actions.isEmpty && !contract.skippedFunctions.isEmpty
        && contract.skippedFunctions.count == contract.exportedFunctionCount)
    {
      _ = try contract.translate()
    }
    return contract
  }

  /// Compiles Swift source text directly into a TLA+ module and TLC configuration.
  public static func translate(
    source: String, moduleName: String? = nil
  ) throws -> (module: String, config: String) {
    try compile(source: source, moduleName: moduleName).translate()
  }

  /// Compiles a `.swift` file directly into a TLA+ module and TLC configuration.
  public static func translate(file: URL) throws -> (module: String, config: String) {
    try compile(file: file).translate()
  }

  private struct Environment {
    var state: [String: SwiftSourceExpr]
    var locals: [String: SwiftSourceExpr]
    var localTypes: [String: SwiftSourceType]
    let stateTypes: [String: SwiftSourceType]
    let mutableVariables: Set<String>
    let helpers: [String: SwiftSourceFunction]
    let enums: [String: SwiftSourceEnum]
    let structs: [String: SwiftSourceStruct]
    let classes: [String: SwiftSourceClass]
    let symmetricValues: Set<String>
    var didThrow = false
  }

  private static func build(
    parsedProgram: SwiftSourceProgram, moduleName: String, sourceDirectory: URL?
  ) throws -> Contract {
    let enumMap = Dictionary(
      uniqueKeysWithValues: parsedProgram.enums.map { ($0.name, $0) })
    let classMap = Dictionary(
      uniqueKeysWithValues: parsedProgram.classes.map { ($0.name, $0) })
    var structMap = Dictionary(
      uniqueKeysWithValues: parsedProgram.structs.map { ($0.name, $0) })
    var mergedStructs = parsedProgram.structs
    for declaration in parsedProgram.classes {
      var fields: [SwiftSourceField] = []
      for field in declaration.fields {
        let type: SwiftSourceType
        if let declared = field.declaredType {
          type = declared
        } else if let initial = field.initial {
          type = try expressionType(
            initial, stateTypes: [:], localTypes: [:], helpers: [:], line: field.line,
            column: field.column, enums: enumMap, structs: structMap)
        } else {
          throw SwiftSourceError(
            "class field '\(field.name)' needs a type or an initial value", line: field.line,
            column: field.column)
        }
        fields.append(
          SwiftSourceField(
            name: field.name, type: type, line: field.line, column: field.column))
      }
      let synthesized = SwiftSourceStruct(
        name: declaration.name, fields: fields, line: declaration.line,
        column: declaration.column)
      mergedStructs.append(synthesized)
      structMap[declaration.name] = synthesized
    }
    var effectiveVariables = parsedProgram.variables
    var effectiveFunctions = parsedProgram.functions
    var exportedClassNames: [String] = []
    var classLimitNames: [String] = []
    let instantiatedClasses = Set(
      parsedProgram.variables.compactMap { variable -> String? in
        if case .call(let callee, let arguments) = variable.initial, arguments.isEmpty,
          classMap[callee] != nil
        {
          return callee
        }
        return nil
      })
    for declaration in parsedProgram.classes where !instantiatedClasses.contains(declaration.name) {
      exportedClassNames.append(declaration.name)
      if declaration.methods.contains(where: { containsStateMutation($0.body) }) {
        classLimitNames.append(declaration.name)
      }
      let instanceName = "\(declaration.name)_this"
      var entries: [SwiftSourceRecordField] = []
      for field in declaration.fields {
        guard let initial = field.initial else {
          throw SwiftSourceError(
            "class field '\(field.name)' needs an initial value", line: field.line,
            column: field.column)
        }
        entries.append(SwiftSourceRecordField(name: field.name, value: initial))
      }
      effectiveVariables.append(
        SwiftSourceStateVariable(
          name: instanceName, isMutable: true, declaredType: .named(declaration.name),
          initial: .record(entries), line: declaration.line, column: declaration.column))
      for method in declaration.methods {
        guard method.returnType == nil || method.returnType == .bool else { continue }
        if method.returnType == .bool && !method.parameters.isEmpty { continue }
        effectiveFunctions.append(
          SwiftSourceFunction(
            name: "\(declaration.name)_\(method.name)", parameters: method.parameters,
            returnType: method.returnType,
            body: replacingSelf(method.body, with: instanceName), tag: nil, isPrivate: false,
            line: method.line, column: method.column))
      }
    }
    let program = SwiftSourceProgram(
      variables: effectiveVariables, functions: effectiveFunctions,
      enums: parsedProgram.enums, structs: mergedStructs, classes: parsedProgram.classes)
    let symmetricEnums = program.enums.filter(\.isSymmetric)
    let symmetricValues = Set(symmetricEnums.flatMap(\.cases))
    var classInstanceNames = Set<String>()
    for variable in program.variables {
      if case .call(let callee, let arguments) = variable.initial, arguments.isEmpty,
        classMap[callee] != nil
      {
        classInstanceNames.insert(variable.name)
      } else if let declared = variable.declaredType, case .named(let typeName) = declared,
        classMap[typeName] != nil
      {
        classInstanceNames.insert(variable.name)
      }
    }
    var stateTypes: [String: SwiftSourceType] = [:]
    var stateDomains: [String: String] = [:]
    var initial: [String: ContractExpression] = [:]
    var initialDomains: [String: String] = [:]
    var initialState: [String: SwiftSourceExpr] = [:]
    var rawInitials: [String: (SwiftSourceExpr, Int, Int)] = [:]
    var variableNames = Set<String>()
    for variable in program.variables {
      guard variableNames.insert(variable.name).inserted else {
        throw SwiftSourceError(
          "duplicate state variable '\(variable.name)'", line: variable.line,
          column: variable.column)
      }
      if case .variable(let other) = variable.initial, classInstanceNames.contains(other) {
        throw SwiftSourceError(
          "aliasing class instance '\(other)' is not supported yet", line: variable.line,
          column: variable.column)
      }
      if var sourceInitial = variable.initial {
        if case .variable(let other) = sourceInitial, let otherType = stateTypes[other],
          case .named(let typeName) = otherType, classMap[typeName] != nil
        {
          throw SwiftSourceError(
            "aliasing class instance '\(other)' is not supported yet", line: variable.line,
            column: variable.column)
        }
        var classInstanceType: SwiftSourceType?
        if case .call(let callee, let arguments) = sourceInitial,
          let declaration = classMap[callee], arguments.isEmpty
        {
          var entries: [SwiftSourceRecordField] = []
          for field in declaration.fields {
            guard let initial = field.initial else {
              throw SwiftSourceError(
                "class field '\(field.name)' needs an initial value", line: field.line,
                column: field.column)
            }
            entries.append(SwiftSourceRecordField(name: field.name, value: initial))
          }
          sourceInitial = .record(entries)
          classInstanceType = .named(callee)
        } else if case .record = sourceInitial, let declared = variable.declaredType,
          case .named(let callee) = declared, classMap[callee] != nil
        {
          classInstanceType = declared
        }
        if containsHelperCall(sourceInitial, structs: structMap) {
          throw SwiftSourceError(
            "initial value of state variable '\(variable.name)' must be a constant expression",
            line: variable.line, column: variable.column)
        }
        let inferred =
          try classInstanceType
          ?? expressionType(
            sourceInitial, stateTypes: [:], localTypes: [:], helpers: [:], line: variable.line,
            column: variable.column, enums: enumMap, structs: structMap,
            expected: variable.declaredType)
        if let declared = variable.declaredType, !isAssignable(inferred, to: declared) {
          throw SwiftSourceError(
            "initial value of type \(inferred.name) does not match declared type \(declared.name)",
            line: variable.line, column: variable.column)
        }
        let stateType = variable.declaredType ?? inferred
        stateTypes[variable.name] = stateType
        stateDomains[variable.name] = try domain(
          of: stateType, in: program, line: variable.line, column: variable.column)
        rawInitials[variable.name] = (sourceInitial, variable.line, variable.column)
      } else {
        guard let declared = variable.declaredType else {
          throw SwiftSourceError(
            "state variable '\(variable.name)' needs a type or an initial value",
            line: variable.line, column: variable.column)
        }
        stateTypes[variable.name] = declared
        let variableDomain = try domain(
          of: declared, in: program, line: variable.line, column: variable.column)
        stateDomains[variable.name] = variableDomain
        initialDomains[variable.name] = variableDomain
      }
      initialState[variable.name] = .variable(variable.name)
    }
    let mutableVariables = Set(program.variables.filter(\.isMutable).map(\.name))
    let helpers = Dictionary(
      uniqueKeysWithValues: program.functions.filter(\.isPrivate).map { ($0.name, $0) })
    let initialEnvironment = Environment(
      state: initialState, locals: [:], localTypes: [:], stateTypes: stateTypes,
      mutableVariables: mutableVariables, helpers: helpers, enums: enumMap, structs: structMap,
      classes: classMap, symmetricValues: symmetricValues)
    for (name, (expression, line, column)) in rawInitials {
      var environment = initialEnvironment
      let resolved = try resolve(
        expression, in: &environment, line: line, column: column, expected: stateTypes[name])
      initial[name] = resolved.contract()
    }

    var actions: [ContractAction] = []
    var invariants: [String: ContractExpression] = [:]
    var constraints: [String: ContractExpression] = [:]
    var actionConstraints: [String: ContractExpression] = [:]
    var properties: [ContractProperty] = []
    var fairness: [ContractFairness] = []
    var view: ContractView?
    var refinements: [ContractRefinement] = []
    var externalModules: [String: String] = [:]
    var configExtras: [String] = []
    let exportedFunctions = Dictionary(
      uniqueKeysWithValues: program.functions.filter { !$0.isPrivate }.map { ($0.name, $0) })
    var leadsToTargets = Set<String>()
    for function in program.functions where function.tag?.name == "leadsTo" {
      let target = function.tag?.comment.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? ""
      guard let targetFunction = exportedFunctions[target], targetFunction.returnType == .bool else {
        throw SwiftSourceError(
          "@leadsTo names an unknown function: \(target)", line: function.line,
          column: function.column)
      }
      leadsToTargets.insert(target)
    }
    var skippedFunctions: [ContractSkippedFunction] = []
    var notes: [String] = []
    var usedNames = variableNames
    for function in program.functions where !function.isPrivate {
      usedNames.insert(function.name)
      let tagName = function.tag?.name
      if tagName == "refines" {
        guard function.parameters.isEmpty else {
          throw SwiftSourceError(
            "@refines functions can't take parameters", line: function.line,
            column: function.column)
        }
        if containsStateMutation(function.body) {
          throw SwiftSourceError(
            "function '\(function.name)' returns Bool and changes state; use a Void action or an invariant that changes no state",
            line: function.line, column: function.column)
        }
        let parts = (function.tag?.comment ?? "").split(whereSeparator: \.isWhitespace)
        guard let target = parts.first.map(String.init), !target.isEmpty else {
          throw SwiftSourceError(
            "@refines must name an abstract .tla or .tla.ts file", line: function.line,
            column: function.column)
        }
        let spec = parts.count > 1 ? String(parts[1]) : nil
        let resolvedPath: String
        if target.hasPrefix("/") {
          resolvedPath = target
        } else if let sourceDirectory {
          resolvedPath =
            sourceDirectory.appendingPathComponent(target).standardizedFileURL.path
        } else {
          resolvedPath = target
        }
        guard resolvedPath.lowercased().hasSuffix(".tla") else {
          throw SwiftSourceError(
            "@refines target \(target) must be a .tla file in Swift source contracts",
            line: function.line, column: function.column)
        }
        let targetSource: String
        do {
          targetSource = try String(contentsOfFile: resolvedPath, encoding: .utf8)
        } catch {
          throw SwiftSourceError(
            "@refines can't read \(target) (resolved to \(resolvedPath))",
            line: function.line, column: function.column)
        }
        let parsedModules: [ModuleSyntax]
        do {
          parsedModules = try parseLegacyModules(targetSource)
        } catch {
          throw SwiftSourceError(
            "@refines can't parse \(target): \(error)", line: function.line,
            column: function.column)
        }
        guard let abstractModule = parsedModules.first else {
          throw SwiftSourceError(
            "@refines can't read \(target) (resolved to \(resolvedPath))",
            line: function.line, column: function.column)
        }
        var abstractVariables: [String] = []
        var definedNames = Set<String>()
        for unit in abstractModule.units {
          switch unit {
          case .variables(let names):
            abstractVariables.append(contentsOf: names.map(\.name))
          case .definition(let definition):
            definedNames.insert(definition.name.name)
          case .instance(let instance, _):
            definedNames.insert(instance.module.name)
          default:
            break
          }
        }
        guard !abstractVariables.isEmpty else {
          throw SwiftSourceError(
            "@refines target \(target) declares no VARIABLES to map to",
            line: function.line, column: function.column)
        }
        let cfgPath = resolvedPath.replacingOccurrences(
          of: ".tla", with: ".cfg", options: [.caseInsensitive])
        var cfgText: String?
        var parsedCfg: Config?
        if FileManager.default.fileExists(atPath: cfgPath) {
          do {
            let text = try String(contentsOfFile: cfgPath, encoding: .utf8)
            cfgText = text
            parsedCfg = try Config.parse(text)
          } catch {
            throw SwiftSourceError(
              "@refines can't read \(cfgPath): \(error)", line: function.line,
              column: function.column)
          }
        }
        let initName = parsedCfg?["INIT"] ?? "Init"
        let nextName = parsedCfg?["NEXT"] ?? "Next"
        let specName =
          spec
          ?? (parsedCfg?["INIT"] == nil && parsedCfg?["NEXT"] == nil
            ? parsedCfg?["SPECIFICATION"] : nil)
        if let specName {
          guard definedNames.contains(specName) else {
            throw SwiftSourceError(
              "@refines target \(target) doesn't define \(specName)", line: function.line,
              column: function.column)
          }
        } else {
          guard definedNames.contains(initName) else {
            throw SwiftSourceError(
              "@refines target \(target) doesn't define \(initName)", line: function.line,
              column: function.column)
          }
          guard definedNames.contains(nextName) else {
            throw SwiftSourceError(
              "@refines target \(target) doesn't define \(nextName)", line: function.line,
              column: function.column)
          }
        }
        let expression = try singleReturnExpression(function)
        guard case .record(let entries) = expression else {
          throw SwiftSourceError(
            "@refines function \(function.name) must return a tuple of abstract variables",
            line: function.line, column: function.column)
        }
        var mapping: [String: ContractExpression] = [:]
        for variable in abstractVariables {
          guard let entry = entries.first(where: { $0.name == variable }) else {
            throw SwiftSourceError(
              "@refines function \(function.name) must return an object with field \(variable)",
              line: function.line, column: function.column)
          }
          var environment = initialEnvironment
          let resolvedValue = try resolve(
            entry.value, in: &environment, line: function.line, column: function.column)
          mapping[variable] = resolvedValue.contract()
        }
        for entry in entries where !abstractVariables.contains(entry.name) {
          throw SwiftSourceError(
            "@refines function \(function.name) maps unknown variable \(entry.name)",
            line: function.line, column: function.column)
        }
        var counter = refinements.count + 1
        var mapName = "RefinementMap\(counter)"
        while usedNames.contains(mapName) {
          counter += 1
          mapName = "RefinementMap\(counter)"
        }
        let instanceName = "RefinementInstance\(counter)"
        refinements.append(
          ContractRefinement(
            name: function.name, instanceName: instanceName, mapName: mapName,
            moduleName: abstractModule.name.name, variables: abstractVariables,
            spec: specName, initName: initName, nextName: nextName, mapping: mapping))
        externalModules[abstractModule.name.name] = targetSource
        if let cfgText {
          for line in cfgText.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("CONSTANT ") || trimmed.hasPrefix("CONSTANTS ") {
              if !configExtras.contains(trimmed) { configExtras.append(trimmed) }
            }
          }
        }
        continue
      }
      if tagName == "view" {
        if view != nil {
          throw SwiftSourceError(
            "A model can have only one @view function", line: function.line,
            column: function.column)
        }
        guard function.parameters.isEmpty else {
          throw SwiftSourceError(
            "@view functions can't take parameters", line: function.line,
            column: function.column)
        }
        if containsStateMutation(function.body) {
          throw SwiftSourceError(
            "function '\(function.name)' returns Bool and changes state; use a Void action or an invariant that changes no state",
            line: function.line, column: function.column)
        }
        let expression = try singleReturnExpression(function)
        _ = try expressionType(
          expression, stateTypes: stateTypes, localTypes: [:], helpers: helpers,
          line: function.line, column: function.column, enums: enumMap, structs: structMap)
        var environment = initialEnvironment
        let resolved = try resolve(
          expression, in: &environment, line: function.line, column: function.column)
        view = ContractView(function.name, condition: resolved.contract())
        continue
      }
      let isPropertyTag =
        tagName == "eventually" || tagName == "alwaysEventually"
        || tagName == "eventuallyAlways" || tagName == "constraint"
        || tagName == "actionConstraint"
      if function.returnType == .bool || isPropertyTag {
        if containsStateMutation(function.body) {
          throw SwiftSourceError(
            "function '\(function.name)' returns Bool and changes state; use a Void action or an invariant that changes no state",
            line: function.line, column: function.column)
        }
        let usesPreviousState =
          (tagName == "always" || tagName == "actionConstraint") && !function.parameters.isEmpty
        let expression: SwiftSourceExpr
        let resolved: SwiftSourceExpr
        if usesPreviousState {
          expression = try singleReturnExpression(function)
          resolved = try previousStateExpression(
            function, states: stateTypes, initialEnvironment: initialEnvironment, program: program)
        } else {
          expression = try predicateExpression(function)
          let type = try expressionType(
            expression, stateTypes: stateTypes, localTypes: [:], helpers: helpers,
            line: function.line, column: function.column, enums: enumMap, structs: structMap)
          guard type == .bool else {
            let role = isPropertyTag ? "property" : "invariant"
            throw SwiftSourceError(
              "\(role) '\(function.name)' must return Bool, found \(type.name)",
              line: function.line, column: function.column)
          }
          var environment = initialEnvironment
          if tagName == "actionConstraint" { environment = primedEnvironment(initialEnvironment) }
          resolved = try resolve(
            expression, in: &environment, line: function.line, column: function.column)
        }
        switch tagName {
        case "constraint":
          constraints[function.name] = resolved.contract()
          continue
        case "actionConstraint":
          actionConstraints[function.name] = resolved.contract()
          continue
        case "eventually":
          properties.append(
            .temporal(name: function.name, temporal: .eventually, condition: resolved.contract()))
        case "alwaysEventually":
          properties.append(
            .temporal(
              name: function.name, temporal: .alwaysEventually, condition: resolved.contract()))
        case "eventuallyAlways":
          properties.append(
            .temporal(
              name: function.name, temporal: .eventuallyAlways, condition: resolved.contract()))
        case "always":
          if usesPreviousState {
            properties.append(.action(name: function.name, condition: resolved.contract()))
          } else if !leadsToTargets.contains(function.name) {
            invariants[function.name] = resolved.contract()
          }
        case "leadsTo":
          let target = function.tag?.comment.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? ""
          let targetFunction = exportedFunctions[target]!
          let targetExpression = try predicateExpression(targetFunction)
          var targetEnvironment = initialEnvironment
          let targetResolved = try resolve(
            targetExpression, in: &targetEnvironment, line: targetFunction.line,
            column: targetFunction.column)
          properties.append(
            .leadsTo(
              name: function.name, cause: resolved.contract(),
              effect: targetResolved.contract()))
        default:
          if !leadsToTargets.contains(function.name) {
            invariants[function.name] = resolved.contract()
          }
        }
      } else if function.returnType == nil {
        var unlistable: String?
        var parameterRungs: [String: Int] = [:]
        var argumentLists = 1
        for parameter in function.parameters {
          do {
            _ = try domain(
              of: parameter.type, in: program, line: function.line, column: function.column)
          } catch let error as SwiftSourceError {
            unlistable =
              "its parameter '\(parameter.name)' takes values TLA-swift can't list: \(error.message)"
            break
          }
          guard let rung = narrowingRung(for: parameter.type, in: program) else {
            let count = valueCount(of: parameter.type, in: program, rung: 2) ?? 0
            unlistable =
              "its parameter '\(parameter.name)' takes values TLA-swift can't list: \(parameter.type.name) isn't finite: it has \(groupedNumber(count)) values with numbers as 0..1, more than the 1,000,000 TLA-swift lists"
            break
          }
          parameterRungs[parameter.name] = rung
          argumentLists = cappedProduct(
            argumentLists, valueCount(of: parameter.type, in: program, rung: rung) ?? 1)
        }
        if unlistable == nil, argumentLists > listLimit {
          unlistable =
            "its parameters make \(groupedNumber(argumentLists)) argument lists, more than the 1,000,000 it lists"
        }
        if let unlistable {
          skippedFunctions.append(
            ContractSkippedFunction(function.name, reason: unlistable))
          continue
        }
        let assumptions = function.parameters.compactMap { parameter -> String? in
          guard let rung = parameterRungs[parameter.name], rung > 0 else { return nil }
          return narrowingAssumption(for: parameter.type, in: program, rung: rung)
        }
        for assumption in assumptions {
          if let index = notes.firstIndex(where: {
            $0.hasPrefix("TLA-swift calls \(function.name) with ")
          }) {
            if !notes[index].contains(assumption) {
              notes[index] += "; \(assumption)"
            }
          } else {
            notes.append("TLA-swift calls \(function.name) with \(assumption)")
          }
        }
        let action = try compileAction(
          function, statements: function.body, initialEnvironment: initialEnvironment,
          program: program, parameterRungs: parameterRungs)
        actions.append(action)
        switch tagName {
        case "fair":
          fairness.append(ContractFairness(function.name, kind: .weak))
        case "strongFair":
          fairness.append(ContractFairness(function.name, kind: .strong))
        default:
          break
        }
      } else {
        throw SwiftSourceError(
          "exported function '\(function.name)' must return Void or Bool", line: function.line,
          column: function.column)
      }
    }

    let usesNull =
      stateDomains.values.contains(where: { $0.contains("Null") })
      || actions.contains { action in action.parameters.contains { $0.domain.contains("Null") } }
    var modelValues = symmetricValues
    if usesNull { modelValues.insert("Null") }
    let sortedModelValues = modelValues.sorted()
    return Contract(
      name: moduleName, initial: initial, initialDomains: initialDomains, actions: actions,
      invariants: invariants, constraints: constraints, actionConstraints: actionConstraints,
      properties: properties, fairness: fairness, view: view,
      symmetricSets: symmetricEnums.map(\.cases), refinements: refinements,
      externalModules: externalModules, configExtras: configExtras,
      classLimitNames: classLimitNames,
      modelValues: sortedModelValues, skippedFunctions: skippedFunctions,
      exportedFunctionCount: exportedFunctions.count, notes: notes, checksDeadlock: false)
  }

  private static func containsStateMutation(_ statements: [SwiftSourceStatement]) -> Bool {
    for statement in statements {
      switch statement {
      case .assign, .assignPath, .assignSubscript, .methodStatement, .call:
        return true
      case .branch(_, let thenStatements, let otherwiseStatements, _, _):
        if containsStateMutation(thenStatements) || containsStateMutation(otherwiseStatements) {
          return true
        }
      case .optionalBranch(_, _, let thenStatements, let otherwiseStatements, _, _):
        if containsStateMutation(thenStatements) || containsStateMutation(otherwiseStatements) {
          return true
        }
      case .switchStatement(_, let cases, _, _):
        if cases.contains(where: { containsStateMutation($0.body) }) { return true }
      case .block(let statements), .forLoop(_, _, _, _, let statements, _, _):
        if containsStateMutation(statements) { return true }
      default:
        break
      }
    }
    return false
  }

  private static func primedEnvironment(_ environment: Environment) -> Environment {
    var primed = environment
    for (name, value) in environment.state {
      if case .variable = value { primed.state[name] = .variable("\(name)'") }
    }
    return primed
  }

  private static func predicateExpression(_ function: SwiftSourceFunction) throws -> SwiftSourceExpr {
    guard function.parameters.isEmpty else {
      throw SwiftSourceError(
        "function parameters are not supported for properties yet", line: function.line,
        column: function.column)
    }
    return try singleReturnExpression(function)
  }

  private static func singleReturnExpression(_ function: SwiftSourceFunction) throws -> SwiftSourceExpr {
    if function.body.count == 1,
      case .returnExpression(let expression, _, _) = function.body[0]
    {
      return expression
    }
    throw SwiftSourceError(
      "function '\(function.name)' must contain a single return expression",
      line: function.line, column: function.column)
  }

  private static func previousStateExpression(
    _ function: SwiftSourceFunction, states: [String: SwiftSourceType],
    initialEnvironment: Environment, program: SwiftSourceProgram
  ) throws -> SwiftSourceExpr {
    guard function.parameters.count == 1 else {
      throw SwiftSourceError(
        "Take the state before the step as one parameter", line: function.line,
        column: function.column)
    }
    let parameter = function.parameters[0]
    let fields: [(String, SwiftSourceType)]
    switch parameter.type {
    case .labeledTuple(let tupleFields):
      fields = tupleFields.map { ($0.name, $0.type) }
    case .named(let name):
      guard let declaration = program.structs.first(where: { $0.name == name }) else {
        throw SwiftSourceError(
          "Take the state before the step as one parameter", line: function.line,
          column: function.column)
      }
      fields = declaration.fields.map { ($0.name, $0.type) }
    default:
      throw SwiftSourceError(
        "Take the state before the step as one parameter", line: function.line,
        column: function.column)
    }
    let expression = try singleReturnExpression(function)
    var environment = primedEnvironment(initialEnvironment)
    for (name, type) in fields {
      guard let stateType = states[name] else {
        throw SwiftSourceError(
          "previous state field '\(name)' is not a state variable", line: function.line,
          column: function.column)
      }
      guard stateType == type else {
        throw SwiftSourceError(
          "previous state field '\(name)' has type \(type.name), expected \(stateType.name)",
          line: function.line, column: function.column)
      }
    }
    environment.localTypes[parameter.name] = parameter.type
    let type = try expressionType(
      expression, stateTypes: environment.stateTypes, localTypes: environment.localTypes,
      helpers: environment.helpers, line: function.line, column: function.column,
      enums: environment.enums, structs: environment.structs)
    guard type == .bool else {
      throw SwiftSourceError(
        "property '\(function.name)' must return Bool, found \(type.name)",
        line: function.line, column: function.column)
    }
    return try resolve(
      expression, in: &environment, line: function.line, column: function.column)
  }

  private static func compileAction(
    _ function: SwiftSourceFunction, statements: [SwiftSourceStatement],
    initialEnvironment: Environment, program: SwiftSourceProgram,
    parameterRungs: [String: Int]
  ) throws -> ContractAction {
    var environment = initialEnvironment
    var actionParameters: [ContractActionParameter] = []
    var parameterNames = Set<String>()
    for parameter in function.parameters {
      guard environment.stateTypes[parameter.name] == nil else {
        throw SwiftSourceError(
          "parameter '\(parameter.name)' shadows a state variable", line: function.line,
          column: function.column)
      }
      guard parameterNames.insert(parameter.name).inserted else {
        throw SwiftSourceError(
          "duplicate parameter '\(parameter.name)'", line: function.line,
          column: function.column)
      }
      let parameterDomain = try domain(
        of: parameter.type, in: program, line: function.line, column: function.column,
        rung: parameterRungs[parameter.name] ?? 0)
      actionParameters.append(
        ContractActionParameter(parameter.name, domain: parameterDomain))
      environment.locals[parameter.name] = .variable(parameter.name)
      environment.localTypes[parameter.name] = parameter.type
    }
    var guards: [SwiftSourceExpr] = []
    try compileStatements(
      statements, environment: &environment, allowGuards: true, guards: &guards, depth: 0)

    let conditionExpression: SwiftSourceExpr?
    if guards.isEmpty {
      conditionExpression = nil
    } else {
      conditionExpression = guards.dropFirst().reduce(guards[0]) { accumulated, next in
        .binary("&&", accumulated, next)
      }
    }
    let condition =
      conditionExpression?.contract() ?? ContractExpression(booleanLiteral: true)

    var updates: [String: ContractExpression] = [:]
    for name in environment.stateTypes.keys.sorted() {
      let finalValue = environment.state[name]!
      if finalValue != initialEnvironment.state[name] {
        updates[name] = finalValue.contract()
      }
    }

    return ContractAction(
      function.name, parameters: actionParameters, when: condition, updates: updates)
  }

  private static func compileStatements(
    _ statements: [SwiftSourceStatement], environment: inout Environment, allowGuards: Bool,
    guards: inout [SwiftSourceExpr], depth: Int
  ) throws {
    var sawStatement = false
    let startingState = environment.state
    for (statementIndex, statement) in statements.enumerated() {
      if environment.didThrow { return }
      switch statement {
      case .guardCondition(let condition, let line, let column):
        guard allowGuards, !sawStatement else {
          throw SwiftSourceError(
            "guard must appear before any other statement at the start of a function",
            line: line, column: column)
        }
        try requireBool(
          condition, role: "guard condition", environment: environment, line: line,
          column: column)
        guards.append(try resolve(condition, in: &environment, line: line, column: column))
      case .guardOptionalBind(let name, let value, let line, let column):
        guard allowGuards, !sawStatement else {
          throw SwiftSourceError(
            "guard must appear before any other statement at the start of a function",
            line: line, column: column)
        }
        guard environment.stateTypes[name] == nil else {
          throw SwiftSourceError(
            "local '\(name)' shadows a state variable", line: line, column: column)
        }
        guard environment.localTypes[name] == nil else {
          throw SwiftSourceError(
            "duplicate local binding '\(name)'", line: line, column: column)
        }
        let valueType = try expressionType(
          value, stateTypes: environment.stateTypes, localTypes: environment.localTypes,
          helpers: environment.helpers, line: line, column: column,
          enums: environment.enums, structs: environment.structs)
        guard case .optional(let innerType) = valueType else {
          throw SwiftSourceError(
            "guard let requires an optional value, found \(valueType.name)", line: line,
            column: column)
        }
        let resolvedValue = try resolve(value, in: &environment, line: line, column: column)
        guards.append(.binary("!=", resolvedValue, .modelValue("Null")))
        environment.locals[name] = resolvedValue
        environment.localTypes[name] = innerType
      case .bind(let name, let declaredType, let value, let line, let column):
        sawStatement = true
        guard environment.stateTypes[name] == nil else {
          throw SwiftSourceError(
            "local '\(name)' shadows a state variable", line: line, column: column)
        }
        guard environment.localTypes[name] == nil else {
          throw SwiftSourceError(
            "duplicate local binding '\(name)'", line: line, column: column)
        }
        let valueType = try expressionType(
          value, stateTypes: environment.stateTypes, localTypes: environment.localTypes,
          helpers: environment.helpers, line: line, column: column,
          enums: environment.enums, structs: environment.structs, expected: declaredType)
        if let declaredType, !isAssignable(valueType, to: declaredType) {
          throw SwiftSourceError(
            "local '\(name)' is declared \(declaredType.name) but assigned \(valueType.name)",
            line: line, column: column)
        }
        environment.localTypes[name] = declaredType ?? valueType
        environment.locals[name] = try resolve(
          value, in: &environment, line: line, column: column,
          expected: declaredType ?? valueType)
      case .assign(let name, let operation, let value, let line, let column):
        sawStatement = true
        let variableType: SwiftSourceType
        let isStateVariable: Bool
        if let stateType = environment.stateTypes[name] {
          guard environment.mutableVariables.contains(name) else {
            throw SwiftSourceError(
              "cannot assign to immutable state variable '\(name)'", line: line, column: column)
          }
          variableType = stateType
          isStateVariable = true
        } else if let localType = environment.localTypes[name] {
          variableType = localType
          isStateVariable = false
        } else {
          throw SwiftSourceError(
            "assignment to undeclared state variable '\(name)'", line: line, column: column)
        }
        if operation == "=", case .named(let typeName) = variableType,
          environment.classes[typeName] != nil
        {
          throw SwiftSourceError(
            "aliasing class instance '\(name)' is not supported yet", line: line, column: column)
        }
        let valueType = try expressionType(
          value, stateTypes: environment.stateTypes, localTypes: environment.localTypes,
          helpers: environment.helpers, line: line, column: column,
          enums: environment.enums, structs: environment.structs, expected: variableType)
        if operation == "=" {
          guard isAssignable(valueType, to: variableType) else {
            throw SwiftSourceError(
              "cannot assign \(valueType.name) to state variable '\(name)' of type \(variableType.name)",
              line: line, column: column)
          }
        } else {
          guard variableType == .int, valueType == .int else {
            throw SwiftSourceError(
              "operator '\(operation)' requires Int operands, found \(variableType.name) and \(valueType.name)",
              line: line, column: column)
          }
        }
        let rhs = try resolve(
          value, in: &environment, line: line, column: column, expected: variableType)
        let updated: SwiftSourceExpr
        if operation == "=" {
          updated = rhs
        } else {
          let current =
            isStateVariable ? environment.state[name]! : environment.locals[name]!
          updated = .binary(String(operation.dropLast()), current, rhs)
        }
        if isStateVariable {
          environment.state[name] = updated
        } else {
          environment.locals[name] = updated
        }
      case .assignPath(
        let base, let path, let operation, let value, let line, let column):
        sawStatement = true
        guard let baseType = environment.stateTypes[base] else {
          throw SwiftSourceError(
            "assignment to undeclared state variable '\(base)'", line: line, column: column)
        }
        guard environment.mutableVariables.contains(base) else {
          throw SwiftSourceError(
            "cannot assign to immutable state variable '\(base)'", line: line, column: column)
        }
        var targetType = baseType
        for segment in path {
          switch targetType {
          case .named(let typeName):
            guard let declaration = environment.structs[typeName],
              let field = declaration.fields.first(where: { $0.name == segment })
            else {
              throw SwiftSourceError(
                "type '\(typeName)' has no field '\(segment)'", line: line, column: column)
            }
            targetType = field.type
          case .tuple(let elements):
            guard let index = Int(segment), elements.indices.contains(index) else {
              throw SwiftSourceError(
                "tuple has no element '\(segment)'", line: line, column: column)
            }
            targetType = elements[index]
          default:
            throw SwiftSourceError(
              "cannot assign to member '\(segment)' of \(targetType.name)", line: line,
              column: column)
          }
        }
        let valueType = try expressionType(
          value, stateTypes: environment.stateTypes, localTypes: environment.localTypes,
          helpers: environment.helpers, line: line, column: column,
          enums: environment.enums, structs: environment.structs, expected: targetType)
        if operation == "=" {
          guard isAssignable(valueType, to: targetType) else {
            throw SwiftSourceError(
              "cannot assign \(valueType.name) to member '\(path.joined(separator: "."))' of type \(targetType.name)",
              line: line, column: column)
          }
        } else {
          guard targetType == .int, valueType == .int else {
            throw SwiftSourceError(
              "operator '\(operation)' requires Int operands, found \(targetType.name) and \(valueType.name)",
              line: line, column: column)
          }
        }
        let rhs: SwiftSourceExpr
        if operation == "=" {
          rhs = try resolve(
            value, in: &environment, line: line, column: column, expected: targetType)
        } else {
          var existing = environment.state[base]!
          for segment in path { existing = .member(existing, segment) }
          let resolvedValue = try resolve(
            value, in: &environment, line: line, column: column, expected: targetType)
          rhs = .binary(String(operation.dropLast()), existing, resolvedValue)
        }
        environment.state[base] = .update(environment.state[base]!, path, rhs)
      case .assignSubscript(
        let base, let index, let operation, let value, let line, let column):
        sawStatement = true
        guard let baseType = environment.stateTypes[base] else {
          throw SwiftSourceError(
            "assignment to undeclared state variable '\(base)'", line: line, column: column)
        }
        guard environment.mutableVariables.contains(base) else {
          throw SwiftSourceError(
            "cannot assign to immutable state variable '\(base)'", line: line, column: column)
        }
        switch baseType {
        case .array(let elementType):
          let indexType = try expressionType(
            index, stateTypes: environment.stateTypes, localTypes: environment.localTypes,
            helpers: environment.helpers, line: line, column: column,
            enums: environment.enums, structs: environment.structs, expected: .int)
          guard indexType == .int else {
            throw SwiftSourceError(
              "array subscript must be Int, found \(indexType.name)", line: line, column: column)
          }
          let valueType = try expressionType(
            value, stateTypes: environment.stateTypes, localTypes: environment.localTypes,
            helpers: environment.helpers, line: line, column: column,
            enums: environment.enums, structs: environment.structs, expected: elementType)
          if operation == "=" {
            guard isAssignable(valueType, to: elementType) else {
              throw SwiftSourceError(
                "cannot assign \(valueType.name) to array element of type \(elementType.name)",
                line: line, column: column)
            }
          } else {
            guard elementType == .int, valueType == .int else {
              throw SwiftSourceError(
                "operator '\(operation)' requires Int operands, found \(elementType.name) and \(valueType.name)",
                line: line, column: column)
            }
          }
          let resolvedIndex = try resolve(index, in: &environment, line: line, column: column)
          let resolvedValue = try resolve(
            value, in: &environment, line: line, column: column, expected: elementType)
          let rhs: SwiftSourceExpr
          if operation == "=" {
            rhs = resolvedValue
          } else {
            let existing = SwiftSourceExpr.subscriptAccess(
              environment.state[base]!, resolvedIndex)
            rhs = .binary(String(operation.dropLast()), existing, resolvedValue)
          }
          environment.state[base] = .arrayUpdate(
            environment.state[base]!, resolvedIndex, rhs)
        case .dictionary(let keyType, let valueType):
          let indexType = try expressionType(
            index, stateTypes: environment.stateTypes, localTypes: environment.localTypes,
            helpers: environment.helpers, line: line, column: column,
            enums: environment.enums, structs: environment.structs, expected: keyType)
          guard isAssignable(indexType, to: keyType) else {
            throw SwiftSourceError(
              "dictionary key has type \(indexType.name), expected \(keyType.name)", line: line,
              column: column)
          }
          let assignedType = try expressionType(
            value, stateTypes: environment.stateTypes, localTypes: environment.localTypes,
            helpers: environment.helpers, line: line, column: column,
            enums: environment.enums, structs: environment.structs, expected: valueType)
          if operation == "=" {
            guard isAssignable(assignedType, to: valueType) else {
              throw SwiftSourceError(
                "cannot assign \(assignedType.name) to dictionary value of type \(valueType.name)",
                line: line, column: column)
            }
          } else {
            guard valueType == .int, assignedType == .int else {
              throw SwiftSourceError(
                "operator '\(operation)' requires Int operands, found \(valueType.name) and \(assignedType.name)",
                line: line, column: column)
            }
          }
          let resolvedIndex = try resolve(
            index, in: &environment, line: line, column: column, expected: keyType)
          let resolvedValue = try resolve(
            value, in: &environment, line: line, column: column, expected: valueType)
          let rhs: SwiftSourceExpr
          if operation == "=" {
            rhs = resolvedValue
          } else {
            let existing = SwiftSourceExpr.subscriptAccess(
              environment.state[base]!, resolvedIndex)
            rhs = .binary(String(operation.dropLast()), existing, resolvedValue)
          }
          environment.state[base] = .dictionaryUpdate(
            environment.state[base]!, resolvedIndex, rhs)
        default:
          throw SwiftSourceError(
            "subscript assignment requires an array or dictionary, found \(baseType.name)",
            line: line, column: column)
        }
      case .methodStatement(
        let base, let method, let arguments, let line, let column):
        sawStatement = true
        guard let baseType = environment.stateTypes[base] else {
          throw SwiftSourceError(
            "assignment to undeclared state variable '\(base)'", line: line, column: column)
        }
        guard environment.mutableVariables.contains(base) else {
          throw SwiftSourceError(
            "cannot assign to immutable state variable '\(base)'", line: line, column: column)
        }
        func singleArgument(expected: SwiftSourceType) throws -> SwiftSourceExpr {
          guard arguments.count == 1 else {
            throw SwiftSourceError(
              "method '\(method)' takes 1 argument, found \(arguments.count)", line: line,
              column: column)
          }
          let argument = arguments[0].value
          let argumentType = try expressionType(
            argument, stateTypes: environment.stateTypes, localTypes: environment.localTypes,
            helpers: environment.helpers, line: line, column: column,
            enums: environment.enums, structs: environment.structs, expected: expected)
          guard isAssignable(argumentType, to: expected) else {
            throw SwiftSourceError(
              "argument for '\(method)' has type \(argumentType.name), expected \(expected.name)",
              line: line, column: column)
          }
          return try resolve(
            argument, in: &environment, line: line, column: column, expected: expected)
        }
        switch baseType {
        case .array(let elementType):
          switch method {
          case "append":
            let argument = try singleArgument(expected: elementType)
            environment.state[base] = .arrayAppend(environment.state[base]!, argument)
          case "removeFirst":
            guard arguments.isEmpty else {
              throw SwiftSourceError(
                "method '\(method)' takes no arguments", line: line, column: column)
            }
            environment.state[base] = .arrayTail(environment.state[base]!)
          case "removeLast":
            guard arguments.isEmpty else {
              throw SwiftSourceError(
                "method '\(method)' takes no arguments", line: line, column: column)
            }
            environment.state[base] = .arrayDropLast(environment.state[base]!)
          default:
            throw SwiftSourceError(
              "array has no mutating method '\(method)'", line: line, column: column)
          }
        case .set(let elementType):
          switch method {
          case "insert":
            let argument = try singleArgument(expected: elementType)
            environment.state[base] = .setInsert(environment.state[base]!, argument)
          case "remove":
            let argument = try singleArgument(expected: elementType)
            environment.state[base] = .setRemove(environment.state[base]!, argument)
          default:
            throw SwiftSourceError(
              "set has no mutating method '\(method)'", line: line, column: column)
          }
        case .named(let typeName):
          guard let declaration = environment.classes[typeName],
            let classMethod = declaration.methods.first(where: { $0.name == method })
          else {
            throw SwiftSourceError(
              "type \(baseType.name) has no mutating method '\(method)'", line: line,
              column: column)
          }
          try inlineClassMethod(
            classMethod, instance: base, arguments: arguments, environment: &environment,
            line: line, column: column)
        default:
          throw SwiftSourceError(
            "type \(baseType.name) has no mutating method '\(method)'", line: line,
            column: column)
        }
      case .fieldMethodStatement(
        let base, let path, let method, let arguments, let line, let column):
        sawStatement = true
        guard let baseType = environment.stateTypes[base] else {
          throw SwiftSourceError(
            "assignment to undeclared state variable '\(base)'", line: line, column: column)
        }
        guard case .named(let typeName) = baseType,
          let declaration = environment.structs[typeName]
        else {
          throw SwiftSourceError(
            "type \(baseType.name) has no mutating method '\(method)'", line: line,
            column: column)
        }
        var currentType: SwiftSourceType = .named(typeName)
        var index = 0
        for part in path {
          guard case .named(let innerName) = currentType,
            let inner = environment.structs[innerName],
            let field = inner.fields.first(where: { $0.name == part })
          else {
            throw SwiftSourceError(
              "type \(currentType.name) has no field '\(part)'", line: line, column: column)
          }
          currentType = field.type
          index += 1
        }
        guard case .array(let elementType) = currentType else {
          throw SwiftSourceError(
            "type \(currentType.name) has no mutating method '\(method)'", line: line,
            column: column)
        }
        guard let recordValue = environment.state[base] else {
          throw SwiftSourceError("unknown variable '\(base)'", line: line, column: column)
        }
        let selected = path.reduce(recordValue) { value, field in
          SwiftSourceExpr.member(value, field)
        }
        let updated: SwiftSourceExpr
        switch method {
        case "append":
          guard arguments.count == 1 else {
            throw SwiftSourceError(
              "method '\(method)' takes 1 argument, found \(arguments.count)", line: line,
              column: column)
          }
          let argument = arguments[0].value
          let argumentType = try expressionType(
            argument, stateTypes: environment.stateTypes, localTypes: environment.localTypes,
            helpers: environment.helpers, line: line, column: column,
            enums: environment.enums, structs: environment.structs, expected: elementType)
          guard isAssignable(argumentType, to: elementType) else {
            throw SwiftSourceError(
              "argument for '\(method)' has type \(argumentType.name), expected \(elementType.name)",
              line: line, column: column)
          }
          let resolved = try resolve(
            argument, in: &environment, line: line, column: column, expected: elementType)
          updated = .arrayAppend(selected, resolved)
        case "removeFirst":
          guard arguments.isEmpty else {
            throw SwiftSourceError(
              "method '\(method)' takes no arguments", line: line, column: column)
          }
          updated = .arrayTail(selected)
        case "removeLast":
          guard arguments.isEmpty else {
            throw SwiftSourceError(
              "method '\(method)' takes no arguments", line: line, column: column)
          }
          updated = .arrayDropLast(selected)
        default:
          throw SwiftSourceError(
            "array has no mutating method '\(method)'", line: line, column: column)
        }
        environment.state[base] = .update(recordValue, path, updated)
      case .branch(
        let condition, let thenStatements, let otherwiseStatements, let line, let column):
        sawStatement = true
        try requireBool(
          condition, role: "condition", environment: environment, line: line, column: column)
        let resolvedCondition = try resolve(
          condition, in: &environment, line: line, column: column)
        var thenEnvironment = environment
        try compileStatements(
          thenStatements, environment: &thenEnvironment, allowGuards: false, guards: &guards,
          depth: depth)
        var elseEnvironment = environment
        if !otherwiseStatements.isEmpty {
          try compileStatements(
            otherwiseStatements, environment: &elseEnvironment, allowGuards: false,
            guards: &guards, depth: depth)
        }
        if thenEnvironment.didThrow && !elseEnvironment.didThrow
          && thenEnvironment.state == environment.state
          && environment.state == startingState
        {
          guards.append(.not(resolvedCondition))
          continue
        }
        if !thenEnvironment.didThrow && elseEnvironment.didThrow
          && elseEnvironment.state == environment.state
          && environment.state == startingState
        {
          guards.append(resolvedCondition)
          continue
        }
        if thenEnvironment.didThrow != elseEnvironment.didThrow {
          let thenThrows = thenEnvironment.didThrow
          var continuing = thenThrows ? elseEnvironment : thenEnvironment
          let remaining = Array(statements[(statementIndex + 1)...])
          if !remaining.isEmpty {
            var remainingGuards: [SwiftSourceExpr] = []
            try compileStatements(
              remaining, environment: &continuing, allowGuards: false,
              guards: &remainingGuards, depth: depth)
            guards.append(contentsOf: remainingGuards)
          }
          environment = mergeBranches(
            environment: environment,
            then: thenThrows ? thenEnvironment : continuing,
            otherwise: thenThrows ? continuing : elseEnvironment,
            condition: resolvedCondition)
          environment.didThrow = false
          return
        }
        environment = mergeBranches(
          environment: environment, then: thenEnvironment, otherwise: elseEnvironment,
          condition: resolvedCondition)
        environment.didThrow = thenEnvironment.didThrow && elseEnvironment.didThrow
      case .optionalBranch(
        let name, let value, let thenStatements, let otherwiseStatements, let line, let column):
        sawStatement = true
        guard environment.stateTypes[name] == nil else {
          throw SwiftSourceError(
            "local '\(name)' shadows a state variable", line: line, column: column)
        }
        guard environment.localTypes[name] == nil else {
          throw SwiftSourceError(
            "duplicate local binding '\(name)'", line: line, column: column)
        }
        let valueType = try expressionType(
          value, stateTypes: environment.stateTypes, localTypes: environment.localTypes,
          helpers: environment.helpers, line: line, column: column,
          enums: environment.enums, structs: environment.structs)
        guard case .optional(let innerType) = valueType else {
          throw SwiftSourceError(
            "if let requires an optional value, found \(valueType.name)", line: line,
            column: column)
        }
        let resolvedValue = try resolve(value, in: &environment, line: line, column: column)
        let condition = SwiftSourceExpr.binary("!=", resolvedValue, .modelValue("Null"))
        var thenEnvironment = environment
        thenEnvironment.locals[name] = resolvedValue
        thenEnvironment.localTypes[name] = innerType
        try compileStatements(
          thenStatements, environment: &thenEnvironment, allowGuards: false, guards: &guards,
          depth: depth)
        var elseEnvironment = environment
        if !otherwiseStatements.isEmpty {
          try compileStatements(
            otherwiseStatements, environment: &elseEnvironment, allowGuards: false,
            guards: &guards, depth: depth)
        }
        if thenEnvironment.didThrow != elseEnvironment.didThrow {
          let thenThrows = thenEnvironment.didThrow
          var continuing = thenThrows ? elseEnvironment : thenEnvironment
          let remaining = Array(statements[(statementIndex + 1)...])
          if !remaining.isEmpty {
            var remainingGuards: [SwiftSourceExpr] = []
            try compileStatements(
              remaining, environment: &continuing, allowGuards: false,
              guards: &remainingGuards, depth: depth)
            guards.append(contentsOf: remainingGuards)
          }
          environment = mergeBranches(
            environment: environment,
            then: thenThrows ? thenEnvironment : continuing,
            otherwise: thenThrows ? continuing : elseEnvironment,
            condition: condition)
          environment.didThrow = false
          return
        }
        environment = mergeBranches(
          environment: environment, then: thenEnvironment, otherwise: elseEnvironment,
          condition: condition)
        environment.didThrow = thenEnvironment.didThrow && elseEnvironment.didThrow
      case .switchStatement(let value, let cases, let line, let column):
        sawStatement = true
        let valueType = try expressionType(
          value, stateTypes: environment.stateTypes, localTypes: environment.localTypes,
          helpers: environment.helpers, line: line, column: column,
          enums: environment.enums, structs: environment.structs)
        guard case .named(let enumName) = valueType,
          let declaration = environment.enums[enumName]
        else {
          throw SwiftSourceError(
            "switch requires an enum value, found \(valueType.name)", line: line, column: column)
        }
        for entry in cases {
          for pattern in entry.patterns where !declaration.cases.contains(pattern) {
            throw SwiftSourceError(
              "enum '\(enumName)' has no case '\(pattern)'", line: line, column: column)
          }
        }
        var nested: [SwiftSourceStatement] = []
        for entry in cases.reversed() {
          if entry.patterns.isEmpty {
            nested = entry.body
            continue
          }
          let conditions = entry.patterns.map {
            SwiftSourceExpr.binary("==", value, .enumCase(enumName, $0))
          }
          let condition = conditions.dropFirst().reduce(conditions[0]) { .binary("||", $0, $1) }
          nested = [
            .branch(
              condition: condition, then: entry.body, otherwise: nested, line: line,
              column: column)
          ]
        }
        try compileStatements(
          nested, environment: &environment, allowGuards: false, guards: &guards, depth: depth)
      case .block(let blockStatements):
        try compileStatements(
          blockStatements, environment: &environment, allowGuards: allowGuards, guards: &guards,
          depth: depth)
      case .forLoop(
        let variable, let lower, let upper, let inclusive, let body, let line, let column):
        sawStatement = true
        guard environment.stateTypes[variable] == nil else {
          throw SwiftSourceError(
            "loop variable '\(variable)' shadows a state variable", line: line, column: column)
        }
        guard environment.localTypes[variable] == nil else {
          throw SwiftSourceError(
            "duplicate local binding '\(variable)'", line: line, column: column)
        }
        let lowerValue = try constantInt(lower, line: line, column: column)
        let upperValue = try constantInt(upper, line: line, column: column)
        let end = inclusive ? upperValue : upperValue - 1
        if lowerValue <= end {
          for value in lowerValue...end {
            environment.locals[variable] = .integer(SwiftSourceInteger(String(value)))
            environment.localTypes[variable] = .int
            try compileStatements(
              body, environment: &environment, allowGuards: false, guards: &guards, depth: depth)
          }
        }
        environment.locals.removeValue(forKey: variable)
        environment.localTypes.removeValue(forKey: variable)
      case .throwStatement(_, _, _):
        environment.didThrow = true
        return
      case .tryCatch(let tryBody, let catchBody, _, _):
        sawStatement = true
        var tryEnvironment = environment
        var tryGuards: [SwiftSourceExpr] = []
        try compileStatements(
          tryBody, environment: &tryEnvironment, allowGuards: false, guards: &tryGuards,
          depth: depth + 1)
        if tryEnvironment.didThrow {
          tryEnvironment.didThrow = false
          var catchGuards: [SwiftSourceExpr] = []
          try compileStatements(
            catchBody, environment: &tryEnvironment, allowGuards: false, guards: &catchGuards,
            depth: depth + 1)
        }
        environment.state = tryEnvironment.state
        environment.didThrow = tryEnvironment.didThrow
      case .returnVoid(let line, let column):
        throw SwiftSourceError(
          "return is only supported as a guard at the start of a function", line: line,
          column: column)
      case .returnExpression(_, let line, let column):
        throw SwiftSourceError(
          "return values are only supported in helper functions", line: line, column: column)
      case .call(let name, let arguments, let line, let column):
        sawStatement = true
        try inlineHelperStatement(
          name, arguments: arguments, environment: &environment, line: line, column: column,
          depth: depth)
      }
    }
  }

  private static func mergeBranches(
    environment: Environment, then: Environment, otherwise: Environment,
    condition: SwiftSourceExpr
  ) -> Environment {
    var merged = environment
    for name in environment.stateTypes.keys {
      let before = environment.state[name]!
      let thenValue = then.state[name]!
      let elseValue = otherwise.state[name]!
      if thenValue == elseValue {
        merged.state[name] = thenValue
      } else if elseValue == before {
        merged.state[name] = .choose(condition, thenValue, before)
      } else if thenValue == before {
        merged.state[name] = .choose(condition, before, elseValue)
      } else {
        merged.state[name] = .choose(condition, thenValue, elseValue)
      }
    }
    for name in environment.localTypes.keys {
      guard let before = environment.locals[name], let thenValue = then.locals[name],
        let elseValue = otherwise.locals[name]
      else { continue }
      if thenValue == elseValue {
        merged.locals[name] = thenValue
      } else if elseValue == before {
        merged.locals[name] = .choose(condition, thenValue, before)
      } else if thenValue == before {
        merged.locals[name] = .choose(condition, before, elseValue)
      } else {
        merged.locals[name] = .choose(condition, thenValue, elseValue)
      }
    }
    return merged
  }

  private static func requireBool(
    _ expression: SwiftSourceExpr, role: String, environment: Environment, line: Int,
    column: Int
  ) throws {
    let type = try expressionType(
      expression, stateTypes: environment.stateTypes, localTypes: environment.localTypes,
      helpers: environment.helpers, line: line, column: column,
      enums: environment.enums, structs: environment.structs)
    guard type == .bool else {
      throw SwiftSourceError(
        "\(role) must be Bool, found \(type.name)", line: line, column: column)
    }
  }

  private static func expressionType(
    _ expression: SwiftSourceExpr, stateTypes: [String: SwiftSourceType],
    localTypes: [String: SwiftSourceType], helpers: [String: SwiftSourceFunction], line: Int,
    column: Int, enums: [String: SwiftSourceEnum] = [:],
    structs: [String: SwiftSourceStruct] = [:], expected: SwiftSourceType? = nil
  ) throws -> SwiftSourceType {
    switch expression {
    case .integer:
      return .int
    case .boolean:
      return .bool
    case .string:
      return .string
    case .nilLiteral:
      guard let expected, case .optional = expected else {
        throw SwiftSourceError(
          "cannot infer the type of nil; declare an optional type", line: line, column: column)
      }
      return expected
    case .variable(let name):
      if let type = localTypes[name] { return type }
      if let type = stateTypes[name] { return type }
      throw SwiftSourceError("unknown variable '\(name)'", line: line, column: column)
    case .enumCase(let enumName, let name):
      if let enumName {
        guard let declaration = enums[enumName] else {
          throw SwiftSourceError("unknown enum '\(enumName)'", line: line, column: column)
        }
        guard declaration.cases.contains(name) else {
          throw SwiftSourceError(
            "enum '\(enumName)' has no case '\(name)'", line: line, column: column)
        }
        return .named(enumName)
      }
      let matches = enums.values.filter { $0.cases.contains(name) }
      guard matches.count == 1 else {
        let message =
          matches.isEmpty
          ? "unknown enum case '\(name)'"
          : "enum case '\(name)' is ambiguous; qualify it with its enum"
        throw SwiftSourceError(message, line: line, column: column)
      }
      return .named(matches[0].name)
    case .member(let base, let field):
      if case .variable(let typeName) = base, enums[typeName] != nil {
        guard let declaration = enums[typeName] else {
          throw SwiftSourceError("unknown enum '\(typeName)'", line: line, column: column)
        }
        guard declaration.cases.contains(field) else {
          throw SwiftSourceError(
            "enum '\(typeName)' has no case '\(field)'", line: line, column: column)
        }
        return .named(typeName)
      }
      let baseType = try expressionType(
        base, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
        column: column, enums: enums, structs: structs)
      if case .labeledTuple(let fields) = baseType {
        guard let fieldType = fields.first(where: { $0.name == field })?.type else {
          throw SwiftSourceError(
            "previous state has no field '\(field)'", line: line, column: column)
        }
        return fieldType
      }
      switch baseType {
      case .named(let typeName):
        if let declaration = structs[typeName] {
          guard let fieldDeclaration = declaration.fields.first(where: { $0.name == field })
          else {
            throw SwiftSourceError(
              "struct '\(typeName)' has no field '\(field)'", line: line, column: column)
          }
          return fieldDeclaration.type
        }
        throw SwiftSourceError(
          "type '\(typeName)' has no field '\(field)'", line: line, column: column)
      case .tuple(let elements):
        guard let index = Int(field), elements.indices.contains(index) else {
          throw SwiftSourceError(
            "tuple has no element '\(field)'", line: line, column: column)
        }
        return elements[index]
      case .array, .set, .dictionary:
        if field == "count" { return .int }
        if field == "isEmpty" { return .bool }
        throw SwiftSourceError(
          "collection has no property '\(field)'", line: line, column: column)
      default:
        throw SwiftSourceError(
          "member '\(field)' is not supported on \(baseType.name)", line: line, column: column)
      }
    case .collectionLiteral(let elements):
      var target = expected
      if case .optional(let inner) = target { target = inner }
      switch target {
      case .array(let elementType):
        for element in elements {
          let elementActual = try expressionType(
            element, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers,
            line: line, column: column, enums: enums, structs: structs, expected: elementType)
          guard isAssignable(elementActual, to: elementType) else {
            throw SwiftSourceError(
              "collection element has type \(elementActual.name), expected \(elementType.name)",
              line: line, column: column)
          }
        }
        return .array(elementType)
      case .set(let elementType):
        for element in elements {
          let elementActual = try expressionType(
            element, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers,
            line: line, column: column, enums: enums, structs: structs, expected: elementType)
          guard isAssignable(elementActual, to: elementType) else {
            throw SwiftSourceError(
              "collection element has type \(elementActual.name), expected \(elementType.name)",
              line: line, column: column)
          }
        }
        return .set(elementType)
      case nil:
        guard let first = elements.first else {
          throw SwiftSourceError(
            "cannot infer the element type of an empty collection literal", line: line,
            column: column)
        }
        let firstType = try expressionType(
          first, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
          column: column, enums: enums, structs: structs)
        for element in elements.dropFirst() {
          let elementType = try expressionType(
            element, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers,
            line: line, column: column, enums: enums, structs: structs)
          guard elementType == firstType else {
            throw SwiftSourceError(
              "collection elements have mixed types \(firstType.name) and \(elementType.name)",
              line: line, column: column)
          }
        }
        return .array(firstType)
      default:
        throw SwiftSourceError(
          "collection literal cannot have type \(target!.name)", line: line, column: column)
      }
    case .dictionaryLiteral(let entries):
      var target = expected
      if case .optional(let inner) = target { target = inner }
      if case .dictionary(let keyType, let valueType) = target {
        for entry in entries {
          let actualKey = try expressionType(
            entry.key, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers,
            line: line, column: column, enums: enums, structs: structs, expected: keyType)
          guard isAssignable(actualKey, to: keyType) else {
            throw SwiftSourceError(
              "dictionary key has type \(actualKey.name), expected \(keyType.name)", line: line,
              column: column)
          }
          let actualValue = try expressionType(
            entry.value, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers,
            line: line, column: column, enums: enums, structs: structs, expected: valueType)
          guard isAssignable(actualValue, to: valueType) else {
            throw SwiftSourceError(
              "dictionary value has type \(actualValue.name), expected \(valueType.name)",
              line: line, column: column)
          }
        }
        return target!
      }
      guard let first = entries.first else {
        throw SwiftSourceError(
          "cannot infer the type of an empty dictionary literal", line: line, column: column)
      }
      if target != nil {
        throw SwiftSourceError(
          "dictionary literal cannot have type \(target!.name)", line: line, column: column)
      }
      let keyType = try expressionType(
        first.key, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
        column: column, enums: enums, structs: structs)
      let valueType = try expressionType(
        first.value, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers,
        line: line, column: column, enums: enums, structs: structs)
      for entry in entries.dropFirst() {
        let actualKey = try expressionType(
          entry.key, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers,
          line: line, column: column, enums: enums, structs: structs)
        let actualValue = try expressionType(
          entry.value, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers,
          line: line, column: column, enums: enums, structs: structs)
        guard actualKey == keyType, actualValue == valueType else {
          throw SwiftSourceError(
            "dictionary literal has mixed key or value types", line: line, column: column)
        }
      }
      return .dictionary(keyType, valueType)
    case .subscriptAccess(let base, let index):
      let baseType = try expressionType(
        base, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
        column: column, enums: enums, structs: structs)
      switch baseType {
      case .array(let elementType):
        let indexType = try expressionType(
          index, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
          column: column, enums: enums, structs: structs, expected: .int)
        guard indexType == .int else {
          throw SwiftSourceError(
            "array subscript must be Int, found \(indexType.name)", line: line, column: column)
        }
        return elementType
      case .dictionary(let keyType, let valueType):
        let indexType = try expressionType(
          index, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
          column: column, enums: enums, structs: structs, expected: keyType)
        guard isAssignable(indexType, to: keyType) else {
          throw SwiftSourceError(
            "dictionary key has type \(indexType.name), expected \(keyType.name)", line: line,
            column: column)
        }
        return valueType
      default:
        throw SwiftSourceError(
          "subscript requires an array or dictionary, found \(baseType.name)", line: line,
          column: column)
      }
    case .methodCall(let base, let method, let arguments):
      let baseType = try expressionType(
        base, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
        column: column, enums: enums, structs: structs)
      switch baseType {
      case .array(let elementType):
        switch method {
        case "removeFirst", "removeLast":
          guard arguments.isEmpty else {
            throw SwiftSourceError(
              "method '\(method)' takes no arguments", line: line, column: column)
          }
          return elementType
        case "contains":
          guard arguments.count == 1 else {
            throw SwiftSourceError(
              "method 'contains' takes 1 argument, found \(arguments.count)", line: line,
              column: column)
          }
          let argumentType = try expressionType(
            arguments[0].value, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers,
            line: line, column: column, enums: enums, structs: structs, expected: elementType)
          guard isAssignable(argumentType, to: elementType) else {
            throw SwiftSourceError(
              "argument for 'contains' has type \(argumentType.name), expected \(elementType.name)",
              line: line, column: column)
          }
          return .bool
        case "append":
          throw SwiftSourceError(
            "method 'append' does not return a value", line: line, column: column)
        default:
          throw SwiftSourceError(
            "array has no method '\(method)'", line: line, column: column)
        }
      case .set(let elementType):
        switch method {
        case "contains":
          guard arguments.count == 1 else {
            throw SwiftSourceError(
              "method 'contains' takes 1 argument, found \(arguments.count)", line: line,
              column: column)
          }
          let argumentType = try expressionType(
            arguments[0].value, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers,
            line: line, column: column, enums: enums, structs: structs, expected: elementType)
          guard isAssignable(argumentType, to: elementType) else {
            throw SwiftSourceError(
              "argument for 'contains' has type \(argumentType.name), expected \(elementType.name)",
              line: line, column: column)
          }
          return .bool
        case "insert", "remove":
          throw SwiftSourceError(
            "method '\(method)' does not return a value", line: line, column: column)
        default:
          throw SwiftSourceError(
            "set has no method '\(method)'", line: line, column: column)
        }
      default:
        throw SwiftSourceError(
          "type \(baseType.name) has no method '\(method)'", line: line, column: column)
      }
    case .tuple(let elements):
      let types = try elements.map {
        try expressionType(
          $0, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
          column: column, enums: enums, structs: structs)
      }
      return .tuple(types)
    case .not(let value):
      let type = try expressionType(
        value, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
        column: column, enums: enums, structs: structs)
      guard type == .bool else {
        throw SwiftSourceError(
          "operator '!' requires Bool, found \(type.name)", line: line, column: column)
      }
      return .bool
    case .negate(let value):
      let type = try expressionType(
        value, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
        column: column, enums: enums, structs: structs)
      guard type == .int else {
        throw SwiftSourceError(
          "unary '-' requires Int, found \(type.name)", line: line, column: column)
      }
      return .int
    case .binary(let operation, let lhs, let rhs):
      if operation == "==" || operation == "!=" {
        if case .nilLiteral = lhs {
          let right = try expressionType(
            rhs, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
            column: column, enums: enums, structs: structs)
          guard case .optional = right else {
            throw SwiftSourceError(
              "operator '\(operation)' with nil requires an optional value, found \(right.name)",
              line: line, column: column)
          }
          return .bool
        }
        if case .nilLiteral = rhs {
          let left = try expressionType(
            lhs, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
            column: column, enums: enums, structs: structs)
          guard case .optional = left else {
            throw SwiftSourceError(
              "operator '\(operation)' with nil requires an optional value, found \(left.name)",
              line: line, column: column)
          }
          return .bool
        }
      }
      let left = try expressionType(
        lhs, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
        column: column, enums: enums, structs: structs)
      let right = try expressionType(
        rhs, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
        column: column, enums: enums, structs: structs)
      switch operation {
      case "+", "-", "*", "/", "%":
        guard left == .int, right == .int else {
          throw SwiftSourceError(
            "operator '\(operation)' requires Int operands, found \(left.name) and \(right.name)",
            line: line, column: column)
        }
        return .int
      case "==", "!=":
        guard left == right || isAssignable(left, to: right) || isAssignable(right, to: left) else {
          throw SwiftSourceError(
            "operator '\(operation)' requires matching types, found \(left.name) and \(right.name)",
            line: line, column: column)
        }
        return .bool
      case "<", "<=", ">", ">=":
        guard left == .int, right == .int else {
          throw SwiftSourceError(
            "operator '\(operation)' requires Int operands, found \(left.name) and \(right.name)",
            line: line, column: column)
        }
        return .bool
      case "&&", "||":
        guard left == .bool, right == .bool else {
          throw SwiftSourceError(
            "operator '\(operation)' requires Bool operands, found \(left.name) and \(right.name)",
            line: line, column: column)
        }
        return .bool
      default:
        throw SwiftSourceError(
          "unsupported operator '\(operation)'", line: line, column: column)
      }
    case .choose(let condition, let then, let otherwise):
      let conditionType = try expressionType(
        condition, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
        column: column, enums: enums, structs: structs)
      guard conditionType == .bool else {
        throw SwiftSourceError(
          "ternary condition must be Bool, found \(conditionType.name)", line: line,
          column: column)
      }
      let thenType = try expressionType(
        then, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
        column: column, enums: enums, structs: structs, expected: expected)
      let elseType = try expressionType(
        otherwise, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
        column: column, enums: enums, structs: structs, expected: expected)
      if isAssignable(thenType, to: elseType) { return elseType }
      if isAssignable(elseType, to: thenType) { return thenType }
      throw SwiftSourceError(
        "ternary branches must have matching types, found \(thenType.name) and \(elseType.name)",
        line: line, column: column)
    case .call(let name, let arguments):
      if let declaration = structs[name] {
        let values = try mapStructArguments(
          declaration, arguments: arguments, line: line, column: column)
        for (field, value) in zip(declaration.fields, values) {
          let argumentType = try expressionType(
            value, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
            column: column, enums: enums, structs: structs, expected: field.type)
          guard isAssignable(argumentType, to: field.type) else {
            throw SwiftSourceError(
              "argument for '\(field.name)' has type \(argumentType.name), expected \(field.type.name)",
              line: line, column: column)
          }
        }
        return .named(name)
      }
      guard let helper = helpers[name] else {
        throw SwiftSourceError("unknown function '\(name)'", line: line, column: column)
      }
      guard let returnType = helper.returnType else {
        throw SwiftSourceError(
          "function '\(name)' does not return a value", line: line, column: column)
      }
      let values = try mapArguments(
        helper, arguments: arguments, line: line, column: column)
      for (parameter, value) in zip(helper.parameters, values) {
        let argumentType = try expressionType(
          value, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
          column: column, enums: enums, structs: structs, expected: parameter.type)
        guard isAssignable(argumentType, to: parameter.type) else {
          throw SwiftSourceError(
            "argument for '\(parameter.name)' has type \(argumentType.name), expected \(parameter.type.name)",
            line: line, column: column)
        }
      }
      return returnType
    case .record, .modelValue, .update, .arrayLiteral, .setLiteral, .dictionaryValueLiteral,
      .collectionCount, .collectionIsEmpty, .arrayAppend, .arrayHead, .arrayTail, .arrayLast,
      .arrayDropLast, .arrayUpdate, .dictionaryUpdate, .setInsert, .setRemove, .arrayContains,
      .setContains:
      throw SwiftSourceError(
        "this expression is only generated internally", line: line, column: column)
    }
  }

  private static func mapStructArguments(
    _ declaration: SwiftSourceStruct, arguments: [SwiftSourceCallArgument], line: Int, column: Int
  ) throws -> [SwiftSourceExpr] {
    guard arguments.count == declaration.fields.count else {
      throw SwiftSourceError(
        "struct '\(declaration.name)' takes \(declaration.fields.count) field(s), found \(arguments.count)",
        line: line, column: column)
    }
    for (index, field) in declaration.fields.enumerated() {
      if let label = arguments[index].label, label != field.name {
        throw SwiftSourceError(
          "argument \(index + 1) of '\(declaration.name)' must have label '\(field.name)'",
          line: line, column: column)
      }
    }
    return arguments.map(\.value)
  }

  private static func mapArguments(
    _ helper: SwiftSourceFunction, arguments: [SwiftSourceCallArgument], line: Int, column: Int
  ) throws -> [SwiftSourceExpr] {
    guard arguments.count == helper.parameters.count else {
      throw SwiftSourceError(
        "function '\(helper.name)' takes \(helper.parameters.count) argument(s), found \(arguments.count)",
        line: line, column: column)
    }
    for (index, argument) in arguments.enumerated() {
      let parameter = helper.parameters[index]
      if let label = parameter.label {
        guard argument.label == label else {
          throw SwiftSourceError(
            "argument \(index + 1) of '\(helper.name)' must have label '\(label)'", line: line,
            column: column)
        }
      } else if argument.label != nil {
        throw SwiftSourceError(
          "argument \(index + 1) of '\(helper.name)' must not have a label", line: line,
          column: column)
      }
    }
    return arguments.map(\.value)
  }

  private static func inlineHelperValue(
    _ name: String, arguments: [SwiftSourceCallArgument], environment: inout Environment,
    line: Int, column: Int, depth: Int
  ) throws -> SwiftSourceExpr {
    guard depth < 64 else {
      throw SwiftSourceError(
        "helper recursion is not supported (calling '\(name)')", line: line, column: column)
    }
    guard let helper = environment.helpers[name] else {
      throw SwiftSourceError("unknown function '\(name)'", line: line, column: column)
    }
    guard let returnType = helper.returnType else {
      throw SwiftSourceError(
        "function '\(name)' does not return a value", line: line, column: column)
    }
    let values = try mapArguments(helper, arguments: arguments, line: line, column: column)
    var resolvedValues: [SwiftSourceExpr] = []
    for (parameter, value) in zip(helper.parameters, values) {
      let argumentType = try expressionType(
        value, stateTypes: environment.stateTypes, localTypes: environment.localTypes,
        helpers: environment.helpers, line: line, column: column,
        enums: environment.enums, structs: environment.structs, expected: parameter.type)
      guard isAssignable(argumentType, to: parameter.type) else {
        throw SwiftSourceError(
          "argument for '\(parameter.name)' has type \(argumentType.name), expected \(parameter.type.name)",
          line: line, column: column)
      }
      resolvedValues.append(
        try resolve(
          value, in: &environment, line: line, column: column, depth: depth + 1,
          expected: parameter.type))
    }
    var helperEnvironment = Environment(
      state: environment.state, locals: [:], localTypes: [:], stateTypes: environment.stateTypes,
      mutableVariables: environment.mutableVariables, helpers: environment.helpers,
      enums: environment.enums, structs: environment.structs, classes: environment.classes,
      symmetricValues: environment.symmetricValues)
    for (parameter, value) in zip(helper.parameters, resolvedValues) {
      helperEnvironment.locals[parameter.name] = value
      helperEnvironment.localTypes[parameter.name] = parameter.type
    }
    var returned: SwiftSourceExpr?
    for statement in helper.body {
      switch statement {
      case .bind(let name, let declaredType, let value, let line, let column):
        guard helperEnvironment.stateTypes[name] == nil else {
          throw SwiftSourceError(
            "local '\(name)' shadows a state variable", line: line, column: column)
        }
        guard helperEnvironment.localTypes[name] == nil else {
          throw SwiftSourceError(
            "duplicate local binding '\(name)'", line: line, column: column)
        }
        let valueType = try expressionType(
          value, stateTypes: helperEnvironment.stateTypes,
          localTypes: helperEnvironment.localTypes, helpers: helperEnvironment.helpers,
          line: line, column: column, enums: helperEnvironment.enums,
          structs: helperEnvironment.structs, expected: declaredType)
        if let declaredType, !isAssignable(valueType, to: declaredType) {
          throw SwiftSourceError(
            "local '\(name)' is declared \(declaredType.name) but assigned \(valueType.name)",
            line: line, column: column)
        }
        helperEnvironment.localTypes[name] = declaredType ?? valueType
        helperEnvironment.locals[name] = try resolve(
          value, in: &helperEnvironment, line: line, column: column, depth: depth + 1,
          expected: declaredType ?? valueType)
      case .returnExpression(let expression, let line, let column):
        guard returned == nil else {
          throw SwiftSourceError(
            "helper '\(name)' has more than one return", line: line, column: column)
        }
        let type = try expressionType(
          expression, stateTypes: helperEnvironment.stateTypes,
          localTypes: helperEnvironment.localTypes, helpers: helperEnvironment.helpers,
          line: line, column: column, enums: helperEnvironment.enums,
          structs: helperEnvironment.structs, expected: returnType)
        guard isAssignable(type, to: returnType) else {
          throw SwiftSourceError(
            "helper '\(name)' returns \(type.name), expected \(returnType.name)", line: line,
            column: column)
        }
        returned = try resolve(
          expression, in: &helperEnvironment, line: line, column: column, depth: depth + 1,
          expected: returnType)
      default:
        throw SwiftSourceError(
          "helper '\(name)' must consist of local let bindings and a return expression",
          line: helper.line, column: helper.column)
      }
    }
    guard let result = returned else {
      throw SwiftSourceError(
        "helper '\(name)' does not return a value", line: helper.line, column: helper.column)
    }
    environment.state = helperEnvironment.state
    return result
  }

  private static func inlineHelperStatement(
    _ name: String, arguments: [SwiftSourceCallArgument], environment: inout Environment,
    line: Int, column: Int, depth: Int
  ) throws {
    guard depth < 64 else {
      throw SwiftSourceError(
        "helper recursion is not supported (calling '\(name)')", line: line, column: column)
    }
    guard let helper = environment.helpers[name] else {
      throw SwiftSourceError("unknown function '\(name)'", line: line, column: column)
    }
    let values = try mapArguments(helper, arguments: arguments, line: line, column: column)
    var resolvedValues: [SwiftSourceExpr] = []
    for (parameter, value) in zip(helper.parameters, values) {
      let argumentType = try expressionType(
        value, stateTypes: environment.stateTypes, localTypes: environment.localTypes,
        helpers: environment.helpers, line: line, column: column,
        enums: environment.enums, structs: environment.structs, expected: parameter.type)
      guard isAssignable(argumentType, to: parameter.type) else {
        throw SwiftSourceError(
          "argument for '\(parameter.name)' has type \(argumentType.name), expected \(parameter.type.name)",
          line: line, column: column)
      }
      resolvedValues.append(
        try resolve(
          value, in: &environment, line: line, column: column, depth: depth + 1,
          expected: parameter.type))
    }
    var helperEnvironment = Environment(
      state: environment.state, locals: [:], localTypes: [:], stateTypes: environment.stateTypes,
      mutableVariables: environment.mutableVariables, helpers: environment.helpers,
      enums: environment.enums, structs: environment.structs, classes: environment.classes,
      symmetricValues: environment.symmetricValues)
    for (parameter, value) in zip(helper.parameters, resolvedValues) {
      helperEnvironment.locals[parameter.name] = value
      helperEnvironment.localTypes[parameter.name] = parameter.type
    }
    var helperGuards: [SwiftSourceExpr] = []
    try compileStatements(
      helper.body, environment: &helperEnvironment, allowGuards: false, guards: &helperGuards,
      depth: depth + 1)
    environment.state = helperEnvironment.state
    environment.didThrow = environment.didThrow || helperEnvironment.didThrow
  }

  private static func inlineClassMethod(
    _ method: SwiftSourceFunction, instance: String, arguments: [SwiftSourceCallArgument],
    environment: inout Environment, line: Int, column: Int
  ) throws {
    let values = try mapArguments(method, arguments: arguments, line: line, column: column)
    var resolvedValues: [SwiftSourceExpr] = []
    for (parameter, value) in zip(method.parameters, values) {
      let argumentType = try expressionType(
        value, stateTypes: environment.stateTypes, localTypes: environment.localTypes,
        helpers: environment.helpers, line: line, column: column, enums: environment.enums,
        structs: environment.structs, expected: parameter.type)
      guard isAssignable(argumentType, to: parameter.type) else {
        throw SwiftSourceError(
          "argument for '\(parameter.name)' has type \(argumentType.name), expected \(parameter.type.name)",
          line: line, column: column)
      }
      resolvedValues.append(
        try resolve(
          value, in: &environment, line: line, column: column, expected: parameter.type))
    }
    var methodEnvironment = Environment(
      state: environment.state, locals: [:], localTypes: [:], stateTypes: environment.stateTypes,
      mutableVariables: environment.mutableVariables, helpers: environment.helpers,
      enums: environment.enums, structs: environment.structs, classes: environment.classes,
      symmetricValues: environment.symmetricValues)
    for (parameter, value) in zip(method.parameters, resolvedValues) {
      methodEnvironment.locals[parameter.name] = value
      methodEnvironment.localTypes[parameter.name] = parameter.type
    }
    var methodGuards: [SwiftSourceExpr] = []
    try compileStatements(
      replacingSelf(method.body, with: instance), environment: &methodEnvironment,
      allowGuards: false, guards: &methodGuards, depth: 1)
    environment.state = methodEnvironment.state
    environment.didThrow = environment.didThrow || methodEnvironment.didThrow
  }

  private static func replacingSelf(
    _ statements: [SwiftSourceStatement], with instance: String
  ) -> [SwiftSourceStatement] {
    statements.map { statement in
      switch statement {
      case .assign(let name, let op, let value, let line, let column):
        return .assign(
          name: name == "self" ? instance : name, operator: op,
          value: replacingSelf(value, with: instance), line: line, column: column)
      case .assignPath(let base, let path, let op, let value, let line, let column):
        return .assignPath(
          base: base == "self" ? instance : base, path: path, operator: op,
          value: replacingSelf(value, with: instance), line: line, column: column)
      case .assignSubscript(let base, let index, let op, let value, let line, let column):
        return .assignSubscript(
          base: base == "self" ? instance : base, index: replacingSelf(index, with: instance),
          operator: op, value: replacingSelf(value, with: instance), line: line, column: column)
      case .methodStatement(let base, let method, let args, let line, let column):
        return .methodStatement(
          base: base == "self" ? instance : base, method: method,
          arguments: args.map {
            SwiftSourceCallArgument(label: $0.label, value: replacingSelf($0.value, with: instance))
          }, line: line, column: column)
      case .fieldMethodStatement(let base, let path, let method, let args, let line, let column):
        return .fieldMethodStatement(
          base: base == "self" ? instance : base, path: path, method: method,
          arguments: args.map {
            SwiftSourceCallArgument(label: $0.label, value: replacingSelf($0.value, with: instance))
          }, line: line, column: column)
      case .branch(let condition, let thenStatements, let elseStatements, let line, let column):
        return .branch(
          condition: replacingSelf(condition, with: instance),
          then: replacingSelf(thenStatements, with: instance),
          otherwise: replacingSelf(elseStatements, with: instance), line: line, column: column)
      case .block(let body):
        return .block(replacingSelf(body, with: instance))
      case .throwStatement(let value, let line, let column):
        return .throwStatement(
          replacingSelf(value, with: instance), line: line, column: column)
      case .tryCatch(let tryBody, let catchBody, let line, let column):
        return .tryCatch(
          tryBody: replacingSelf(tryBody, with: instance),
          catchBody: replacingSelf(catchBody, with: instance), line: line, column: column)
      case .guardCondition(let condition, let line, let column):
        return .guardCondition(
          replacingSelf(condition, with: instance), line: line, column: column)
      case .returnExpression(let value, let line, let column):
        return .returnExpression(
          replacingSelf(value, with: instance), line: line, column: column)
      case .call(let name, let args, let line, let column):
        return .call(
          name,
          args.map {
            SwiftSourceCallArgument(label: $0.label, value: replacingSelf($0.value, with: instance))
          }, line: line, column: column)
      default:
        return statement
      }
    }
  }

  private static func replacingSelf(
    _ expression: SwiftSourceExpr, with instance: String
  ) -> SwiftSourceExpr {
    switch expression {
    case .variable(let name):
      return name == "self" ? .variable(instance) : expression
    case .not(let value):
      return .not(replacingSelf(value, with: instance))
    case .negate(let value):
      return .negate(replacingSelf(value, with: instance))
    case .binary(let op, let lhs, let rhs):
      return .binary(
        op, replacingSelf(lhs, with: instance), replacingSelf(rhs, with: instance))
    case .choose(let condition, let then, let otherwise):
      return .choose(
        replacingSelf(condition, with: instance), replacingSelf(then, with: instance),
        replacingSelf(otherwise, with: instance))
    case .call(let name, let args):
      return .call(
        name,
        args.map {
          SwiftSourceCallArgument(label: $0.label, value: replacingSelf($0.value, with: instance))
        })
    case .member(let base, let field):
      return .member(replacingSelf(base, with: instance), field)
    case .methodCall(let base, let method, let args):
      return .methodCall(
        replacingSelf(base, with: instance), method,
        args.map {
          SwiftSourceCallArgument(label: $0.label, value: replacingSelf($0.value, with: instance))
        })
    case .subscriptAccess(let base, let index):
      return .subscriptAccess(
        replacingSelf(base, with: instance), replacingSelf(index, with: instance))
    case .tuple(let elements):
      return .tuple(elements.map { replacingSelf($0, with: instance) })
    case .record(let fields):
      return .record(
        fields.map {
          SwiftSourceRecordField(name: $0.name, value: replacingSelf($0.value, with: instance))
        })
    default:
      return expression
    }
  }

  private static func resolve(
    _ expression: SwiftSourceExpr, in environment: inout Environment, line: Int, column: Int,
    depth: Int = 0, expected: SwiftSourceType? = nil
  ) throws -> SwiftSourceExpr {
    switch expression {
    case .integer, .boolean:
      return expression
    case .string(let value):
      if environment.symmetricValues.contains(value) { return .variable(value) }
      return expression
    case .variable(let name):
      if let value = environment.locals[name] { return value }
      if let value = environment.state[name] { return value }
      throw SwiftSourceError("unknown variable '\(name)'", line: line, column: column)
    case .not(let value):
      return .not(try resolve(value, in: &environment, line: line, column: column, depth: depth))
    case .negate(let value):
      return .negate(try resolve(value, in: &environment, line: line, column: column, depth: depth))
    case .binary(let operation, let lhs, let rhs):
      return .binary(
        operation, try resolve(lhs, in: &environment, line: line, column: column, depth: depth),
        try resolve(rhs, in: &environment, line: line, column: column, depth: depth))
    case .choose(let condition, let then, let otherwise):
      return .choose(
        try resolve(condition, in: &environment, line: line, column: column, depth: depth),
        try resolve(then, in: &environment, line: line, column: column, depth: depth),
        try resolve(otherwise, in: &environment, line: line, column: column, depth: depth))
    case .member(let base, let field):
      if case .variable(let baseName) = base,
        let baseType = environment.localTypes[baseName],
        case .labeledTuple = baseType
      {
        return .variable(field)
      }
      if case .variable(let typeName) = base, environment.enums[typeName] != nil {
        return .string(field)
      }
      let baseType = try expressionType(
        base, stateTypes: environment.stateTypes, localTypes: environment.localTypes,
        helpers: environment.helpers, line: line, column: column,
        enums: environment.enums, structs: environment.structs)
      let resolvedBase = try resolve(
        base, in: &environment, line: line, column: column, depth: depth)
      switch baseType {
      case .array:
        if field == "count" { return .collectionCount(resolvedBase, .array) }
        if field == "isEmpty" { return .collectionIsEmpty(resolvedBase, .array) }
      case .set:
        if field == "count" { return .collectionCount(resolvedBase, .set) }
        if field == "isEmpty" { return .collectionIsEmpty(resolvedBase, .set) }
      case .dictionary:
        if field == "count" { return .collectionCount(resolvedBase, .dictionary) }
        if field == "isEmpty" { return .collectionIsEmpty(resolvedBase, .dictionary) }
      default:
        break
      }
      return .member(resolvedBase, field)
    case .enumCase(_, let name):
      return .string(name)
    case .tuple(let elements):
      return .tuple(
        try elements.map {
          try resolve($0, in: &environment, line: line, column: column, depth: depth)
        })
    case .record(let fields):
      return .record(
        try fields.map {
          SwiftSourceRecordField(
            name: $0.name,
            value: try resolve(
              $0.value, in: &environment, line: line, column: column, depth: depth))
        })
    case .collectionLiteral(let elements):
      var target = expected
      if case .optional(let inner) = target { target = inner }
      var elementType: SwiftSourceType?
      if case .array(let element) = target { elementType = element }
      if case .set(let element) = target { elementType = element }
      let resolved = try elements.map {
        try resolve(
          $0, in: &environment, line: line, column: column, depth: depth, expected: elementType)
      }
      if case .set = target { return .setLiteral(resolved) }
      return .arrayLiteral(resolved)
    case .dictionaryLiteral(let entries):
      var target = expected
      if case .optional(let inner) = target { target = inner }
      var keyType: SwiftSourceType?
      var valueType: SwiftSourceType?
      if case .dictionary(let key, let value) = target {
        keyType = key
        valueType = value
      }
      return .dictionaryValueLiteral(
        try entries.map {
          SwiftSourceDictionaryEntry(
            key: try resolve(
              $0.key, in: &environment, line: line, column: column, depth: depth,
              expected: keyType),
            value: try resolve(
              $0.value, in: &environment, line: line, column: column, depth: depth,
              expected: valueType))
        })
    case .subscriptAccess(let base, let index):
      let baseType = try expressionType(
        base, stateTypes: environment.stateTypes, localTypes: environment.localTypes,
        helpers: environment.helpers, line: line, column: column,
        enums: environment.enums, structs: environment.structs)
      let resolvedBase = try resolve(
        base, in: &environment, line: line, column: column, depth: depth)
      switch baseType {
      case .array:
        let resolvedIndex = try resolve(
          index, in: &environment, line: line, column: column, depth: depth, expected: .int)
        let oneBased = SwiftSourceExpr.binary("+", resolvedIndex, .integer(1))
        return .subscriptAccess(resolvedBase, oneBased)
      case .dictionary(let keyType, _):
        let resolvedIndex = try resolve(
          index, in: &environment, line: line, column: column, depth: depth, expected: keyType)
        return .subscriptAccess(resolvedBase, resolvedIndex)
      default:
        throw SwiftSourceError(
          "subscript requires an array or dictionary, found \(baseType.name)", line: line,
          column: column)
      }
    case .methodCall(let base, let method, let arguments):
      let baseType = try expressionType(
        base, stateTypes: environment.stateTypes, localTypes: environment.localTypes,
        helpers: environment.helpers, line: line, column: column,
        enums: environment.enums, structs: environment.structs)
      switch baseType {
      case .array(let elementType):
        switch method {
        case "contains":
          guard arguments.count == 1 else {
            throw SwiftSourceError(
              "method 'contains' takes 1 argument, found \(arguments.count)", line: line,
              column: column)
          }
          let resolvedBase = try resolve(
            base, in: &environment, line: line, column: column, depth: depth)
          let argument = try resolve(
            arguments[0].value, in: &environment, line: line, column: column, depth: depth,
            expected: elementType)
          return .arrayContains(resolvedBase, argument)
        case "removeFirst", "removeLast":
          guard arguments.isEmpty else {
            throw SwiftSourceError(
              "method '\(method)' takes no arguments", line: line, column: column)
          }
          guard case .variable(let name) = base,
            environment.mutableVariables.contains(name),
            let old = environment.state[name]
          else {
            throw SwiftSourceError(
              "method '\(method)' requires a mutable state array", line: line, column: column)
          }
          if method == "removeFirst" {
            environment.state[name] = .arrayTail(old)
            return .arrayHead(old)
          }
          environment.state[name] = .arrayDropLast(old)
          return .arrayLast(old)
        default:
          throw SwiftSourceError(
            "array has no method '\(method)'", line: line, column: column)
        }
      case .set(let elementType):
        if method == "contains" {
          guard arguments.count == 1 else {
            throw SwiftSourceError(
              "method 'contains' takes 1 argument, found \(arguments.count)", line: line,
              column: column)
          }
          let resolvedBase = try resolve(
            base, in: &environment, line: line, column: column, depth: depth)
          let argument = try resolve(
            arguments[0].value, in: &environment, line: line, column: column, depth: depth,
            expected: elementType)
          return .setContains(resolvedBase, argument)
        }
        throw SwiftSourceError(
          "set has no method '\(method)'", line: line, column: column)
      default:
        throw SwiftSourceError(
          "type \(baseType.name) has no method '\(method)'", line: line, column: column)
      }
    case .nilLiteral:
      return .modelValue("Null")
    case .modelValue(let name):
      return .modelValue(name)
    case .update(let base, let path, let value):
      return .update(
        try resolve(base, in: &environment, line: line, column: column, depth: depth), path,
        try resolve(value, in: &environment, line: line, column: column, depth: depth))
    case .call(let name, let arguments):
      if let declaration = environment.structs[name] {
        let values = try mapStructArguments(
          declaration, arguments: arguments, line: line, column: column)
        let resolvedValues = try zip(declaration.fields, values).map { field, value in
          try resolve(
            value, in: &environment, line: line, column: column, depth: depth,
            expected: field.type)
        }
        return .record(
          zip(declaration.fields, resolvedValues).map {
            SwiftSourceRecordField(name: $0.name, value: $1)
          })
      }
      return try inlineHelperValue(
        name, arguments: arguments, environment: &environment, line: line, column: column,
        depth: depth)
    case .arrayLiteral, .setLiteral, .dictionaryValueLiteral, .collectionCount,
      .collectionIsEmpty, .arrayAppend, .arrayHead, .arrayTail, .arrayLast, .arrayDropLast,
      .arrayUpdate, .dictionaryUpdate, .setInsert, .setRemove, .arrayContains, .setContains:
      return expression
    }
  }

  private static func constantInt(
    _ expression: SwiftSourceExpr, line: Int, column: Int
  ) throws -> Int64 {
    switch expression {
    case .integer(let value):
      guard let value = value.int64Value else {
        throw SwiftSourceError("integer literal is out of range", line: line, column: column)
      }
      return value
    case .negate(let inner):
      let value = try constantInt(inner, line: line, column: column)
      guard value != Int64.min else {
        throw SwiftSourceError("integer overflow", line: line, column: column)
      }
      return -value
    case .binary(let operation, let lhs, let rhs):
      let left = try constantInt(lhs, line: line, column: column)
      let right = try constantInt(rhs, line: line, column: column)
      let result: (partialValue: Int64, overflow: Bool)
      switch operation {
      case "+": result = left.addingReportingOverflow(right)
      case "-": result = left.subtractingReportingOverflow(right)
      case "*": result = left.multipliedReportingOverflow(by: right)
      case "/", "%":
        guard right != 0 else {
          throw SwiftSourceError("division by zero", line: line, column: column)
        }
        guard !(left == Int64.min && right == -1) else {
          throw SwiftSourceError("integer overflow", line: line, column: column)
        }
        return operation == "/" ? left / right : left % right
      default:
        throw SwiftSourceError(
          "for loop bounds must be constant integer expressions", line: line, column: column)
      }
      guard !result.overflow else {
        throw SwiftSourceError("integer overflow", line: line, column: column)
      }
      return result.partialValue
    default:
      throw SwiftSourceError(
        "for loop bounds must be constant integer expressions", line: line, column: column)
    }
  }

  private static func optionalInner(_ type: SwiftSourceType) -> SwiftSourceType? {
    if case .optional(let inner) = type { return inner }
    return nil
  }

  private static func isAssignable(_ value: SwiftSourceType, to target: SwiftSourceType) -> Bool {
    value == target || optionalInner(target) == value || (value == .string && isNamedType(target))
  }

  private static func containsHelperCall(
    _ expression: SwiftSourceExpr, structs: [String: SwiftSourceStruct]
  ) -> Bool {
    switch expression {
    case .integer, .boolean, .string, .variable, .enumCase, .nilLiteral, .modelValue:
      return false
    case .not(let value), .negate(let value):
      return containsHelperCall(value, structs: structs)
    case .binary(_, let lhs, let rhs):
      return containsHelperCall(lhs, structs: structs) || containsHelperCall(rhs, structs: structs)
    case .choose(let condition, let then, let otherwise):
      return containsHelperCall(condition, structs: structs)
        || containsHelperCall(then, structs: structs)
        || containsHelperCall(otherwise, structs: structs)
    case .member(let base, _):
      return containsHelperCall(base, structs: structs)
    case .tuple(let elements):
      return elements.contains { containsHelperCall($0, structs: structs) }
    case .record(let fields):
      return fields.contains { containsHelperCall($0.value, structs: structs) }
    case .update(let base, _, let value):
      return containsHelperCall(base, structs: structs)
        || containsHelperCall(value, structs: structs)
    case .call(let name, let arguments):
      if structs[name] == nil { return true }
      return arguments.contains { containsHelperCall($0.value, structs: structs) }
    case .methodCall(let base, _, let arguments):
      return containsHelperCall(base, structs: structs)
        || arguments.contains { containsHelperCall($0.value, structs: structs) }
    case .subscriptAccess(let base, let index):
      return containsHelperCall(base, structs: structs)
        || containsHelperCall(index, structs: structs)
    case .collectionLiteral(let elements), .arrayLiteral(let elements), .setLiteral(let elements):
      return elements.contains { containsHelperCall($0, structs: structs) }
    case .dictionaryLiteral(let entries), .dictionaryValueLiteral(let entries):
      return entries.contains {
        containsHelperCall($0.key, structs: structs)
          || containsHelperCall($0.value, structs: structs)
      }
    case .collectionCount(let base, _), .collectionIsEmpty(let base, _), .arrayHead(let base),
      .arrayTail(let base), .arrayLast(let base), .arrayDropLast(let base):
      return containsHelperCall(base, structs: structs)
    case .arrayAppend(let base, let value), .setInsert(let base, let value),
      .setRemove(let base, let value), .arrayContains(let base, let value),
      .setContains(let base, let value):
      return containsHelperCall(base, structs: structs)
        || containsHelperCall(value, structs: structs)
    case .arrayUpdate(let base, let index, let value), .dictionaryUpdate(
      let base, let index, let value):
      return containsHelperCall(base, structs: structs)
        || containsHelperCall(index, structs: structs)
        || containsHelperCall(value, structs: structs)
    }
  }

  private static func isNamedType(_ type: SwiftSourceType) -> Bool {
    if case .named = type { return true }
    return false
  }

  private static let listLimit = 1_000_000
  private static let countCap = 1_000_000_000
  private static let numberRungs = ["-3..3", "-1..1", "0..1"]
  private static let arrayLengthRungs = [3, 2, 1]

  private static func cappedProduct(_ lhs: Int, _ rhs: Int) -> Int {
    guard lhs > 0, rhs > 0 else { return 0 }
    if lhs > countCap / rhs { return countCap }
    return min(countCap, lhs * rhs)
  }

  private static func cappedSum(_ lhs: Int, _ rhs: Int) -> Int {
    min(countCap, lhs + rhs)
  }

  private static func cappedPower(_ base: Int, _ exponent: Int) -> Int {
    if exponent == 0 { return 1 }
    if base == 0 { return 0 }
    if base == 1 { return 1 }
    if exponent >= 30 { return countCap }
    var result = 1
    for _ in 0..<exponent { result = cappedProduct(result, base) }
    return result
  }

  private static func valueCount(
    of type: SwiftSourceType, in program: SwiftSourceProgram, rung: Int
  ) -> Int? {
    switch type {
    case .bool:
      return 2
    case .int:
      return [7, 3, 2][rung]
    case .string:
      return 3
    case .optional(let inner):
      guard let count = valueCount(of: inner, in: program, rung: rung) else { return nil }
      return cappedSum(count, 1)
    case .array(let element):
      guard let count = valueCount(of: element, in: program, rung: rung) else { return nil }
      let maxLength = arrayLengthRungs[rung]
      var total = 1
      var power = 1
      for _ in 1...maxLength {
        power = cappedProduct(power, count)
        total = cappedSum(total, power)
      }
      return total
    case .set(let element):
      guard let count = valueCount(of: element, in: program, rung: rung) else { return nil }
      return cappedPower(2, count)
    case .dictionary(let key, let value):
      guard let keyCount = valueCount(of: key, in: program, rung: rung),
        let valueCount = valueCount(of: value, in: program, rung: rung)
      else { return nil }
      return cappedPower(cappedSum(1, valueCount), keyCount)
    case .tuple(let elements):
      var total = 1
      for element in elements {
        guard let count = valueCount(of: element, in: program, rung: rung) else { return nil }
        total = cappedProduct(total, count)
      }
      return total
    case .labeledTuple(let fields):
      var total = 1
      for field in fields {
        guard let count = valueCount(of: field.type, in: program, rung: rung) else { return nil }
        total = cappedProduct(total, count)
      }
      return total
    case .named(let name):
      if let declaration = program.enums.first(where: { $0.name == name }) {
        return declaration.cases.count
      }
      if let declaration = program.structs.first(where: { $0.name == name }) {
        var total = 1
        for field in declaration.fields {
          guard let count = valueCount(of: field.type, in: program, rung: rung) else {
            return nil
          }
          total = cappedProduct(total, count)
        }
        return total
      }
      return nil
    }
  }

  private static func narrowingRung(
    for type: SwiftSourceType, in program: SwiftSourceProgram
  ) -> Int? {
    for rung in numberRungs.indices {
      if let count = valueCount(of: type, in: program, rung: rung), count <= listLimit {
        return rung
      }
    }
    return nil
  }

  private static func narrowingAssumption(
    for type: SwiftSourceType, in program: SwiftSourceProgram, rung: Int
  ) -> String {
    let name: String
    switch type {
    case .array(.named(let base)):
      name = base
    case .named(let base):
      name = base
    default:
      name = type.name
    }
    var assumptions = ["numbers in \(name) as \(numberRungs[rung])"]
    if containsArray(type, in: program, seen: []) {
      assumptions.append("arrays up to length \(arrayLengthRungs[rung])")
    }
    return assumptions.joined(separator: "; ")
  }

  private static func containsArray(
    _ type: SwiftSourceType, in program: SwiftSourceProgram, seen: Set<String>
  ) -> Bool {
    switch type {
    case .array:
      return true
    case .optional(let inner), .set(let inner):
      return containsArray(inner, in: program, seen: seen)
    case .dictionary(let key, let value):
      return containsArray(key, in: program, seen: seen)
        || containsArray(value, in: program, seen: seen)
    case .tuple(let elements):
      return elements.contains { containsArray($0, in: program, seen: seen) }
    case .labeledTuple(let fields):
      return fields.contains { containsArray($0.type, in: program, seen: seen) }
    case .named(let name):
      guard !seen.contains(name),
        let declaration = program.structs.first(where: { $0.name == name })
      else { return false }
      var next = seen
      next.insert(name)
      return declaration.fields.contains {
        containsArray($0.type, in: program, seen: next)
      }
    case .bool, .int, .string:
      return false
    }
  }

  private static func groupedNumber(_ value: Int) -> String {
    let digits = String(value)
    var result = ""
    for (index, character) in digits.enumerated() {
      if index > 0, (digits.count - index) % 3 == 0 { result.append(",") }
      result.append(character)
    }
    return result
  }

  private static func domain(
    of type: SwiftSourceType, in program: SwiftSourceProgram, line: Int, column: Int,
    avoiding: Set<String> = [], rung: Int = 0
  ) throws -> String {
    let used =
      avoiding
      .union(program.variables.map(\.name))
      .union(program.functions.map(\.name))
      .union(program.functions.flatMap { $0.parameters.map(\.name) })
      .union(program.enums.map(\.name))
      .union(program.structs.map(\.name))
    switch type {
    case .bool:
      return "BOOLEAN"
    case .int:
      return numberRungs[rung]
    case .string:
      return "{\"\", \"a\", \"b\"}"
    case .optional(let inner):
      let value = try domain(
        of: inner, in: program, line: line, column: column, avoiding: used, rung: rung)
      return "((\(value)) \\cup {Null})"
    case .array(let element):
      let length = freshName("n", avoiding: used)
      let value = try domain(
        of: element, in: program, line: line, column: column, avoiding: used.union([length]),
        rung: rung)
      return "UNION {[1..\(length) -> (\(value))] : \(length) \\in 0..\(arrayLengthRungs[rung])}"
    case .set(let element):
      let value = try domain(
        of: element, in: program, line: line, column: column, avoiding: used, rung: rung)
      return "SUBSET (\(value))"
    case .dictionary(let key, let value):
      let keys = freshName("keys", avoiding: used)
      let keyDomain = try domain(
        of: key, in: program, line: line, column: column, avoiding: used.union([keys]),
        rung: rung)
      let valueDomain = try domain(
        of: value, in: program, line: line, column: column, avoiding: used.union([keys]),
        rung: rung)
      return "UNION {[\(keys) -> (\(valueDomain))] : \(keys) \\in SUBSET (\(keyDomain))}"
    case .tuple(let elements):
      let domains = try elements.map {
        try domain(
          of: $0, in: program, line: line, column: column, avoiding: used, rung: rung)
      }
      if domains.isEmpty { return "{<<>>}" }
      return "(" + domains.map { "(\($0))" }.joined(separator: " \\X ") + ")"
    case .labeledTuple(let fields):
      let entries = try fields.map { field -> String in
        let fieldDomain = try domain(
          of: field.type, in: program, line: line, column: column, rung: rung)
        return "\(field.name) : \(fieldDomain)"
      }
      return "[\(entries.joined(separator: ", "))]"
    case .named(let name):
      if let declaration = program.enums.first(where: { $0.name == name }) {
        if declaration.isSymmetric {
          return "{\(declaration.cases.joined(separator: ", "))}"
        }
        let cases = declaration.cases.map { "\"\($0)\"" }
        return "{\(cases.joined(separator: ", "))}"
      }
      if let declaration = program.structs.first(where: { $0.name == name }) {
        let fields = try declaration.fields.map { field -> String in
          let fieldDomain = try domain(
            of: field.type, in: program, line: field.line, column: field.column,
            avoiding: used.union(declaration.fields.map(\.name)), rung: rung)
          return "\(field.name) : \(fieldDomain)"
        }
        return "[\(fields.joined(separator: ", "))]"
      }
      throw SwiftSourceError("unsupported type '\(name)'", line: line, column: column)
    }
  }

  private static func freshName(_ base: String, avoiding used: Set<String>) -> String {
    if !used.contains(base) { return base }
    var suffix = 2
    while used.contains("\(base)\(suffix)") { suffix += 1 }
    return "\(base)\(suffix)"
  }
}

extension SwiftSourceExpr {
  var containsCall: Bool {
    switch self {
    case .integer, .boolean, .string, .variable, .enumCase, .nilLiteral, .modelValue:
      return false
    case .not(let value), .negate(let value): return value.containsCall
    case .binary(_, let lhs, let rhs): return lhs.containsCall || rhs.containsCall
    case .choose(let condition, let then, let otherwise):
      return condition.containsCall || then.containsCall || otherwise.containsCall
    case .call: return true
    case .member(let base, _): return base.containsCall
    case .tuple(let elements): return elements.contains(where: \.containsCall)
    case .record(let fields): return fields.contains(where: { $0.value.containsCall })
    case .update(let base, _, let value): return base.containsCall || value.containsCall
    case .methodCall(let base, _, let arguments):
      return base.containsCall || arguments.contains { $0.value.containsCall }
    case .subscriptAccess(let base, let index):
      return base.containsCall || index.containsCall
    case .collectionLiteral(let elements), .arrayLiteral(let elements), .setLiteral(let elements):
      return elements.contains(where: \.containsCall)
    case .dictionaryLiteral(let entries), .dictionaryValueLiteral(let entries):
      return entries.contains { $0.key.containsCall || $0.value.containsCall }
    case .collectionCount(let base, _), .collectionIsEmpty(let base, _), .arrayHead(let base),
      .arrayTail(let base), .arrayLast(let base), .arrayDropLast(let base):
      return base.containsCall
    case .arrayAppend(let base, let value), .setInsert(let base, let value),
      .setRemove(let base, let value), .arrayContains(let base, let value),
      .setContains(let base, let value):
      return base.containsCall || value.containsCall
    case .arrayUpdate(let base, let index, let value), .dictionaryUpdate(
      let base, let index, let value):
      return base.containsCall || index.containsCall || value.containsCall
    }
  }
}
