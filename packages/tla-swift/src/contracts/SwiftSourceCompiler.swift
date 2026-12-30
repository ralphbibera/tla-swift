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
  public static func compile(file: URL, calls: Int = 2) throws -> Contract {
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
      source: source, moduleName: fallback, sourceDirectory: file.deletingLastPathComponent(),
      calls: calls)
  }

  /// Compiles Swift source text into a `Contract`.
  public static func compile(
    source: String, moduleName: String? = nil, sourceDirectory: URL? = nil,
    validate: Bool = true, proofLoops: Bool = false, calls: Int = 2,
    forProof: Bool = false, hiddenFunctions: Set<String> = []
  ) throws -> Contract {
    let program = try SwiftSourceParser.parse(source)
    guard let name = moduleName, !name.isEmpty else {
      throw SwiftSourceError("missing module name", line: 1, column: 1)
    }
    let contract = try build(
      parsedProgram: normalizingIntegerTypes(program), moduleName: name,
      sourceDirectory: sourceDirectory,
      proofLoops: proofLoops, calls: calls, forProof: forProof,
      hiddenFunctions: hiddenFunctions)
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

  private final class LocalClosure {
    let closure: SwiftSourceExpr
    let parameterTypes: [SwiftSourceType]
    let returnType: SwiftSourceType
    let capture: Environment

    init(
      closure: SwiftSourceExpr, parameterTypes: [SwiftSourceType], returnType: SwiftSourceType,
      capture: Environment
    ) {
      self.closure = closure
      self.parameterTypes = parameterTypes
      self.returnType = returnType
      self.capture = capture
    }
  }

  private struct Environment {
    var state: [String: SwiftSourceExpr]
    var locals: [String: SwiftSourceExpr]
    var localTypes: [String: SwiftSourceType]
    var stateTypes: [String: SwiftSourceType]
    let mutableVariables: Set<String>
    let helpers: [String: SwiftSourceFunction]
    let enums: [String: SwiftSourceEnum]
    let structs: [String: SwiftSourceStruct]
    let classes: [String: SwiftSourceClass]
    let symmetricValues: Set<String>
    let loopBuilder: SwiftLoopBuilder
    var localClosures: [String: LocalClosure] = [:]
    var referenceClasses: Set<String> = []
    var heapVariables: [String: String] = [:]
    var heapGuards: [SwiftSourceExpr] = []
    var isApplyingObserver = false
    var isInitializing = false
    var didThrow = false
    var proofLoops = false
    var didExitTry = false
    var catchBody: [SwiftSourceStatement]? = nil
    var closureSerial: Int = 0
    var controlFlowExit: String? = nil
    var sourceName: String = ""
    var loopChecks: [SwiftSourceExpr] = []
    var loopDepth: Int = 0
  }

  private static func normalizeIntegerType(_ type: SwiftSourceType) -> SwiftSourceType {
    switch type {
    case .int, .uint, .bool, .string:
      return type
    case .named(let name):
      switch name {
      case "Int", "Int8", "Int16", "Int32", "Int64": return .int
      case "UInt", "UInt8", "UInt16", "UInt32", "UInt64": return .uint
      default: return type
      }
    case .optional(let inner):
      return .optional(normalizeIntegerType(inner))
    case .array(let element):
      return .array(normalizeIntegerType(element))
    case .set(let element):
      return .set(normalizeIntegerType(element))
    case .dictionary(let key, let value):
      return .dictionary(normalizeIntegerType(key), normalizeIntegerType(value))
    case .tuple(let elements):
      return .tuple(elements.map(normalizeIntegerType))
    case .labeledTuple(let fields):
      return .labeledTuple(
        fields.map { SwiftSourceTupleField(name: $0.name, type: normalizeIntegerType($0.type)) })
    case .function(let parameters, let result):
      return .function(parameters.map(normalizeIntegerType), normalizeIntegerType(result))
    }
  }

  private static func normalizingIntegerTypes(_ statement: SwiftSourceStatement)
    -> SwiftSourceStatement
  {
    switch statement {
    case .bind(let name, let declaredType, let value, let line, let column):
      return .bind(
        name: name, declaredType: declaredType.map(normalizeIntegerType), value: value,
        line: line, column: column)
    case .asyncLet(let name, let declaredType, let value, let line, let column):
      return .asyncLet(
        name: name, declaredType: declaredType.map(normalizeIntegerType), value: value,
        line: line, column: column)
    case .branch(let condition, let then, let otherwise, let line, let column):
      return .branch(
        condition: condition, then: then.map(normalizingIntegerTypes),
        otherwise: otherwise.map(normalizingIntegerTypes), line: line, column: column)
    case .optionalBranch(let name, let value, let then, let otherwise, let line, let column):
      return .optionalBranch(
        name: name, value: value, then: then.map(normalizingIntegerTypes),
        otherwise: otherwise.map(normalizingIntegerTypes), line: line, column: column)
    case .caseBranch(let pattern, let value, let then, let otherwise, let line, let column):
      return .caseBranch(
        pattern: pattern, value: value, then: then.map(normalizingIntegerTypes),
        otherwise: otherwise.map(normalizingIntegerTypes), line: line, column: column)
    case .switchStatement(let value, let cases, let line, let column):
      return .switchStatement(
        value: value,
        cases: cases.map {
          SwiftSourceSwitchCase(
            patterns: $0.patterns, body: $0.body.map(normalizingIntegerTypes))
        }, line: line, column: column)
    case .block(let body):
      return .block(body.map(normalizingIntegerTypes))
    case .forLoop(let variable, let lower, let upper, let inclusive, let body, let line, let column):
      return .forLoop(
        variable: variable, lower: lower, upper: upper, inclusive: inclusive,
        body: body.map(normalizingIntegerTypes), line: line, column: column)
    case .forEachLoop(let variable, let collection, let body, let line, let column):
      return .forEachLoop(
        variable: variable, collection: collection, body: body.map(normalizingIntegerTypes),
        line: line, column: column)
    case .tupleForEachLoop(let names, let collection, let body, let line, let column):
      return .tupleForEachLoop(
        names: names, collection: collection, body: body.map(normalizingIntegerTypes),
        line: line, column: column)
    case .forEachCollection(let base, let parameters, let body, let line, let column):
      return .forEachCollection(
        base: base, parameters: parameters, body: body.map(normalizingIntegerTypes),
        line: line, column: column)
    case .whileLoop(let condition, let body, let line, let column):
      return .whileLoop(
        condition: condition, body: body.map(normalizingIntegerTypes), line: line, column: column)
    case .repeatWhile(let condition, let body, let line, let column):
      return .repeatWhile(
        condition: condition, body: body.map(normalizingIntegerTypes), line: line, column: column)
    case .tryCatch(let tryBody, let catchBody, let line, let column):
      return .tryCatch(
        tryBody: tryBody.map(normalizingIntegerTypes),
        catchBody: catchBody.map(normalizingIntegerTypes), line: line, column: column)
    case .labeledStatement(let label, let inner, let line, let column):
      return .labeledStatement(
        label: label, statement: normalizingIntegerTypes(inner), line: line, column: column)
    default:
      return statement
    }
  }

  private static func normalizingIntegerTypes(_ function: SwiftSourceFunction)
    -> SwiftSourceFunction
  {
    SwiftSourceFunction(
      name: function.name, genericParameters: function.genericParameters,
      genericConstraints: function.genericConstraints,
      parameters: function.parameters.map {
        SwiftSourceParameter(
          label: $0.label, name: $0.name, type: normalizeIntegerType($0.type),
          defaultValue: $0.defaultValue, isInout: $0.isInout)
      },
      returnType: function.returnType.map(normalizeIntegerType),
      body: function.body.map(normalizingIntegerTypes), tag: function.tag,
      boundTags: function.boundTags, isPrivate: function.isPrivate, line: function.line,
      column: function.column, isAsync: function.isAsync, isMainActor: function.isMainActor)
  }

  private static func normalizingIntegerTypes(_ program: SwiftSourceProgram) -> SwiftSourceProgram {
    let variables = program.variables.map {
      SwiftSourceStateVariable(
        name: $0.name, isMutable: $0.isMutable,
        declaredType: $0.declaredType.map(normalizeIntegerType),
        initial: $0.initial, line: $0.line, column: $0.column)
    }
    let functions = program.functions.map(normalizingIntegerTypes)
    let enums = program.enums.map { declaration in
      SwiftSourceEnum(
        name: declaration.name, cases: declaration.cases,
        associated: declaration.associated.mapValues { values in
          values.map {
            SwiftSourceEnumAssociatedValue(label: $0.label, type: normalizeIntegerType($0.type))
          }
        },
        isSymmetric: declaration.isSymmetric, line: declaration.line, column: declaration.column,
        rawType: declaration.rawType.map(normalizeIntegerType), rawValues: declaration.rawValues,
        isCaseIterable: declaration.isCaseIterable)
    }
    let structs = program.structs.map { declaration in
      SwiftSourceStruct(
        name: declaration.name, genericParameters: declaration.genericParameters,
        genericConstraints: declaration.genericConstraints,
        conformances: declaration.conformances,
        fields: declaration.fields.map {
          SwiftSourceField(
            name: $0.name, type: normalizeIntegerType($0.type), line: $0.line,
            column: $0.column, initial: $0.initial)
        },
        line: declaration.line, column: declaration.column,
        isClass: declaration.isClass,
        initializers: declaration.initializers.map {
          SwiftSourceClassInitializer(
            parameters: $0.parameters.map {
              SwiftSourceParameter(
                label: $0.label, name: $0.name, type: normalizeIntegerType($0.type),
                defaultValue: $0.defaultValue, isInout: $0.isInout)
            },
            body: $0.body.map(normalizingIntegerTypes), line: $0.line, column: $0.column)
        })
    }
    let classes = program.classes.map { declaration in
      SwiftSourceClass(
        name: declaration.name, conformances: declaration.conformances,
        fields: declaration.fields.map {
          SwiftSourceClassField(
            name: $0.name, declaredType: $0.declaredType.map(normalizeIntegerType),
            initial: $0.initial, isWeak: $0.isWeak,
            didSet: $0.didSet.map(normalizingIntegerTypes),
            willSet: $0.willSet.map(normalizingIntegerTypes), line: $0.line, column: $0.column)
        },
        initializers: declaration.initializers.map {
          SwiftSourceClassInitializer(
            parameters: $0.parameters.map {
              SwiftSourceParameter(
                label: $0.label, name: $0.name, type: normalizeIntegerType($0.type),
                defaultValue: $0.defaultValue, isInout: $0.isInout)
            },
            body: $0.body.map(normalizingIntegerTypes), line: $0.line, column: $0.column)
        },
        methods: declaration.methods.map(normalizingIntegerTypes),
        inheritedTypes: declaration.inheritedTypes, line: declaration.line,
        column: declaration.column, isActor: declaration.isActor,
        isMainActor: declaration.isMainActor)
    }
    let extensions = program.extensions.mapValues { $0.map(normalizingIntegerTypes) }
    return SwiftSourceProgram(
      variables: variables, functions: functions, enums: enums, structs: structs,
      classes: classes, protocols: program.protocols, extensions: extensions)
  }

  @_optimize(none)
  private static func build(
    parsedProgram: SwiftSourceProgram, moduleName: String, sourceDirectory: URL?,
    proofLoops: Bool = false, calls: Int = 2, forProof: Bool = false,
    hiddenFunctions: Set<String> = []
  ) throws -> Contract {
    let protocolNames = Set(parsedProgram.protocols)
    func rejectProtocolType(_ type: SwiftSourceType, line: Int, column: Int) throws {
      if let name = protocolTypeName(type, protocols: protocolNames) {
        throw SwiftSourceError(
          "protocol type '\(name)' is not supported; use a concrete type or a value of a concrete class",
          line: line, column: column)
      }
    }
    for variable in parsedProgram.variables {
      if let type = variable.declaredType {
        try rejectProtocolType(type, line: variable.line, column: variable.column)
      }
    }
    for function in parsedProgram.functions {
      for parameter in function.parameters {
        try rejectProtocolType(parameter.type, line: function.line, column: function.column)
      }
      if let type = function.returnType {
        try rejectProtocolType(type, line: function.line, column: function.column)
      }
    }
    let enumMap = Dictionary(
      uniqueKeysWithValues: parsedProgram.enums.map { ($0.name, $0) })
    var mergedClasses = parsedProgram.classes
    if !parsedProgram.extensions.isEmpty {
      mergedClasses = parsedProgram.classes.map { declaration in
        var methods = declaration.methods
        var names = Set(methods.map(\.name))
        func appendExtensions(_ typeName: String) {
          for method in parsedProgram.extensions[typeName] ?? []
          where names.insert(method.name).inserted {
            methods.append(method)
          }
        }
        appendExtensions(declaration.name)
        for conformance in declaration.conformances { appendExtensions(conformance) }
        return SwiftSourceClass(
          name: declaration.name, conformances: declaration.conformances,
          fields: declaration.fields, initializers: declaration.initializers, methods: methods,
          inheritedTypes: declaration.inheritedTypes, line: declaration.line,
          column: declaration.column, isActor: declaration.isActor,
          isMainActor: declaration.isMainActor)
      }
    }
    let directClasses = Dictionary(
      uniqueKeysWithValues: mergedClasses.map { ($0.name, $0) })
    func rewriteSuperCalls(_ statements: [SwiftSourceStatement]) -> [SwiftSourceStatement] {
      statements.flatMap { statement -> [SwiftSourceStatement] in
        switch statement {
        case .methodStatement(let base, let method, let arguments, let line, let column):
          if base == "super" {
            return [
              .methodStatement(
                base: "self", method: "__super_\(method)", arguments: arguments, line: line,
                column: column)
            ]
          }
          return [statement]
        case .branch(let condition, let then, let otherwise, let line, let column):
          return [
            .branch(
              condition: condition, then: rewriteSuperCalls(then),
              otherwise: rewriteSuperCalls(otherwise), line: line, column: column)
          ]
        case .optionalBranch(let name, let value, let then, let otherwise, let line, let column):
          return [
            .optionalBranch(
              name: name, value: value, then: rewriteSuperCalls(then),
              otherwise: rewriteSuperCalls(otherwise), line: line, column: column)
          ]
        case .caseBranch(let pattern, let value, let then, let otherwise, let line, let column):
          return [
            .caseBranch(
              pattern: pattern, value: value, then: rewriteSuperCalls(then),
              otherwise: rewriteSuperCalls(otherwise), line: line, column: column)
          ]
        case .switchStatement(let value, let cases, let line, let column):
          return [
            .switchStatement(
              value: value,
              cases: cases.map {
                SwiftSourceSwitchCase(
                  patterns: $0.patterns, body: rewriteSuperCalls($0.body))
              }, line: line, column: column)
          ]
        case .block(let body):
          return [.block(rewriteSuperCalls(body))]
        case .forLoop(
          let variable, let lower, let upper, let inclusive, let body, let line, let column):
          return [
            .forLoop(
              variable: variable, lower: lower, upper: upper, inclusive: inclusive,
              body: rewriteSuperCalls(body), line: line, column: column)
          ]
        case .forEachLoop(let variable, let collection, let body, let line, let column):
          return [
            .forEachLoop(
              variable: variable, collection: collection, body: rewriteSuperCalls(body),
              line: line, column: column)
          ]
        case .forEachCollection(let base, let parameters, let body, let line, let column):
          return [
            .forEachCollection(
              base: base, parameters: parameters, body: rewriteSuperCalls(body), line: line,
              column: column)
          ]
        case .whileLoop(let condition, let body, let line, let column):
          return [
            .whileLoop(
              condition: condition, body: rewriteSuperCalls(body), line: line, column: column)
          ]
        case .tryCatch(let tryBody, let catchBody, let line, let column):
          return [
            .tryCatch(
              tryBody: rewriteSuperCalls(tryBody), catchBody: rewriteSuperCalls(catchBody),
              line: line, column: column)
          ]
        default:
          return [statement]
        }
      }
    }
    var flattened: [String: SwiftSourceClass] = [:]
    func flattenClass(_ name: String, stack: Set<String>) throws -> SwiftSourceClass {
      if let existing = flattened[name] { return existing }
      guard let declaration = directClasses[name] else {
        throw SwiftSourceError("unknown class '\(name)'", line: 1, column: 1)
      }
      guard !stack.contains(name) else {
        throw SwiftSourceError(
          "class '\(name)' inherits from itself", line: declaration.line,
          column: declaration.column)
      }
      let superclass = declaration.inheritedTypes.compactMap {
        directClasses[$0.name] == nil ? nil : $0.name
      }.first
      let protocols = declaration.inheritedTypes.filter { protocolNames.contains($0.name) }
      guard let superclass else {
        let result = SwiftSourceClass(
          name: declaration.name, conformances: declaration.conformances,
          fields: declaration.fields, initializers: declaration.initializers,
          methods: declaration.methods, inheritedTypes: protocols, line: declaration.line,
          column: declaration.column, isActor: declaration.isActor,
          isMainActor: declaration.isMainActor)
        flattened[name] = result
        return result
      }
      let parent = try flattenClass(superclass, stack: stack.union([name]))
      var methods = parent.methods
      var indices = Dictionary(uniqueKeysWithValues: methods.enumerated().map { ($1.name, $0) })
      for method in parent.methods where indices["__super_\(method.name)"] == nil {
        indices["__super_\(method.name)"] = methods.count
        methods.append(
          SwiftSourceFunction(
            name: "__super_\(method.name)", genericParameters: method.genericParameters,
            genericConstraints: method.genericConstraints, parameters: method.parameters,
            returnType: method.returnType, body: method.body, tag: method.tag,
            isPrivate: method.isPrivate, line: method.line, column: method.column))
      }
      for method in declaration.methods {
        let rewritten = SwiftSourceFunction(
          name: method.name, genericParameters: method.genericParameters,
          genericConstraints: method.genericConstraints, parameters: method.parameters,
          returnType: method.returnType, body: rewriteSuperCalls(method.body), tag: method.tag,
          isPrivate: method.isPrivate, line: method.line, column: method.column)
        if let existing = indices[method.name] {
          methods[existing] = rewritten
        } else {
          indices[method.name] = methods.count
          methods.append(rewritten)
        }
      }
      let result = SwiftSourceClass(
        name: declaration.name,
        conformances: Array(Set(parent.conformances + declaration.conformances)).sorted(),
        fields: parent.fields + declaration.fields, initializers: declaration.initializers,
        methods: methods,
        inheritedTypes: protocols, line: declaration.line, column: declaration.column,
        isActor: declaration.isActor, isMainActor: declaration.isMainActor)
      flattened[name] = result
      return result
    }
    mergedClasses = try mergedClasses.map { try flattenClass($0.name, stack: []) }
    let classMap = Dictionary(
      uniqueKeysWithValues: mergedClasses.map { ($0.name, $0) })
    for declaration in mergedClasses {
      for inherited in declaration.inheritedTypes {
        let inheritedName = inherited.name
        guard protocolNames.contains(inheritedName) else {
          throw SwiftSourceError(
            "class inheritance from '\(inheritedName)' is not supported",
            line: declaration.line, column: declaration.column)
        }
      }
    }
    var structMap = Dictionary(
      uniqueKeysWithValues: parsedProgram.structs.map { ($0.name, $0) })
    var mergedStructs = parsedProgram.structs
    for declaration in mergedClasses {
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
            name: field.name, type: type, line: field.line, column: field.column,
            initial: nil))
      }
      let synthesized = SwiftSourceStruct(
        name: declaration.name, genericParameters: [], genericConstraints: [:],
        conformances: declaration.conformances, fields: fields, line: declaration.line,
        column: declaration.column, isClass: true)
      mergedStructs.append(synthesized)
      structMap[declaration.name] = synthesized
    }
    var effectiveVariables = parsedProgram.variables
    var effectiveFunctions = parsedProgram.functions
    let staticPropertyHelpers = parsedProgram.functions.filter {
      $0.tag?.name == "staticProperty"
    }
    let staticHelperNames = Set(staticPropertyHelpers.map(\.name))
    effectiveFunctions.removeAll { staticHelperNames.contains($0.name) }
    var staticVariables: [SwiftSourceStateVariable] = []
    for helper in staticPropertyHelpers {
      guard let returnType = helper.returnType,
        case .returnExpression(let initial, _, _) = helper.body.first
      else { continue }
      let variableName = staticPropertyVariableName(helper.name)
      staticVariables.append(
        SwiftSourceStateVariable(
          name: variableName, isMutable: true, declaredType: returnType,
          initial: initial, line: helper.line, column: helper.column))
    }
    effectiveVariables.insert(contentsOf: staticVariables, at: 0)
    var exportedClassNames: [String] = []
    var classLimitNames: [String] = []
    let locallyConstructedClasses = Set(
      classMap.keys.filter { name in
        parsedProgram.functions.contains {
          SwiftReferenceModel.constructsClass(name, in: $0.body)
        }
      })
    var instantiatedClasses = Set(
      effectiveVariables.compactMap { variable -> String? in
        if case .call(let callee, let arguments) = variable.initial, arguments.isEmpty,
          classMap[callee] != nil
        {
          return callee
        }
        return nil
      }
    ).union(locallyConstructedClasses)
    var addedSuperclasses = true
    while addedSuperclasses {
      addedSuperclasses = false
      for declaration in parsedProgram.classes where instantiatedClasses.contains(declaration.name)
      {
        for inherited in declaration.inheritedTypes
        where classMap[inherited.name] != nil && !instantiatedClasses.contains(inherited.name) {
          instantiatedClasses.insert(inherited.name)
          addedSuperclasses = true
        }
      }
    }
    let topLevelStateNames = Set(parsedProgram.variables.map(\.name))
    let topLevelHelpers = Dictionary(
      uniqueKeysWithValues: parsedProgram.functions.map { ($0.name, $0) })
    for declaration in mergedClasses where !instantiatedClasses.contains(declaration.name) {
      exportedClassNames.append(declaration.name)
      let fields = Set(declaration.fields.map(\.name))
      let methodNames = Set(declaration.methods.map(\.name))
      let methodHelpers = Dictionary(
        uniqueKeysWithValues: declaration.methods.map { ($0.name, $0) })
      let classStateNames = fields.union(["self"]).union(topLevelStateNames)
      if declaration.methods.contains(where: {
        containsStateMutation(
          $0.body, stateNames: classStateNames, helpers: methodHelpers,
          locals: Set($0.parameters.map(\.name)))
      }) {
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
        let methodMutates = containsStateMutation(
          method.body, stateNames: classStateNames, helpers: methodHelpers,
          locals: Set(method.parameters.map(\.name)))
        guard method.returnType == nil || method.returnType == .bool || method.isAsync
          || method.isPrivate || methodMutates
        else {
          continue
        }
        if method.returnType == .bool && !method.parameters.isEmpty && !method.isPrivate
          && !methodMutates
        {
          continue
        }
        let qualified = qualifyingClassMembers(
          method.body, fields: fields, methods: methodNames)
        effectiveFunctions.append(
          SwiftSourceFunction(
            name: "\(declaration.name)_\(method.name)", genericParameters: [],
            genericConstraints: [:], parameters: method.parameters, returnType: method.returnType,
            body: replacingSelf(qualified, with: instanceName), tag: nil,
            isPrivate: method.isPrivate,
            line: method.line, column: method.column, isAsync: method.isAsync))
      }
    }
    let hasExplicitActions = parsedProgram.functions.contains {
      !$0.isPrivate && !hiddenFunctions.contains($0.name)
        && ($0.returnType == nil
          || containsStateMutation(
            $0.body, stateNames: topLevelStateNames, helpers: topLevelHelpers,
            locals: Set($0.parameters.map(\.name))))
    }
    for variable in parsedProgram.variables where !hasExplicitActions {
      guard case .call(let callee, let arguments) = variable.initial, arguments.isEmpty,
        let declaration = classMap[callee]
      else { continue }
      if parsedProgram.functions.contains(where: {
        containsStateMutation(
          $0.body, stateNames: topLevelStateNames, helpers: topLevelHelpers,
          locals: Set($0.parameters.map(\.name)))
          && statementsReference(variable.name, $0.body)
      }) {
        continue
      }
      let fields = Set(declaration.fields.map(\.name))
      let methods = Set(declaration.methods.map(\.name))
      let methodHelpers = Dictionary(
        uniqueKeysWithValues: declaration.methods.map { ($0.name, $0) })
      let classStateNames = fields.union(["self"]).union(topLevelStateNames)
      for method in declaration.methods {
        let methodMutates = containsStateMutation(
          method.body, stateNames: classStateNames, helpers: methodHelpers,
          locals: Set(method.parameters.map(\.name)))
        guard method.returnType == nil || method.returnType == .bool || method.isAsync
          || method.isPrivate || methodMutates
        else {
          continue
        }
        if method.returnType == .bool && !method.parameters.isEmpty && !method.isPrivate
          && !methodMutates
        {
          continue
        }
        let qualified = qualifyingClassMembers(method.body, fields: fields, methods: methods)
        effectiveFunctions.append(
          SwiftSourceFunction(
            name: "\(variable.name)_\(method.name)", genericParameters: [],
            genericConstraints: [:], parameters: method.parameters,
            returnType: method.returnType, body: replacingSelf(qualified, with: variable.name),
            tag: nil, isPrivate: method.isPrivate,
            line: method.line, column: method.column, isAsync: method.isAsync))
      }
    }
    var asyncNotes: [String] = []
    var asyncTrace: SwiftAsyncTrace? = nil
    let parsedBase = SwiftSourceProgram(
      variables: effectiveVariables, functions: effectiveFunctions,
      enums: parsedProgram.enums, structs: mergedStructs, classes: mergedClasses,
      protocols: parsedProgram.protocols, extensions: parsedProgram.extensions)
    let baseProgram = try SwiftSourceAsync.lower(
      parsedBase, notes: &asyncNotes, maxCalls: max(1, calls), trace: &asyncTrace)
    structMap = Dictionary(uniqueKeysWithValues: baseProgram.structs.map { ($0.name, $0) })
    let referencePlan = try SwiftReferenceModel.plan(
      for: baseProgram, classes: classMap, structs: structMap)
    let program = SwiftSourceProgram(
      variables: referencePlan?.variables ?? baseProgram.variables,
      functions: baseProgram.functions, enums: baseProgram.enums, structs: baseProgram.structs,
      classes: baseProgram.classes, protocols: baseProgram.protocols,
      extensions: baseProgram.extensions)
    let referenceClasses = referencePlan?.classes ?? []
    let heapVariables = referencePlan?.heapVariables ?? [:]
    let stateVariableClasses = referencePlan?.stateVariableClasses ?? [:]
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
          "duplicate state variable '\(variable.name)'; rename or remove one declaration",
          line: variable.line, column: variable.column)
      }
      if let declared = variable.declaredType {
        try validateType(declared, in: program, line: variable.line, column: variable.column)
      }
      if var sourceInitial = variable.initial {
        if case .variable(let other) = sourceInitial {
          guard let otherType = stateTypes[other] else {
            throw SwiftSourceError(
              "unknown state variable '\(other)' in initial value", line: variable.line,
              column: variable.column)
          }
          let stateType = variable.declaredType ?? otherType
          guard isAssignable(otherType, to: stateType) else {
            throw SwiftSourceError(
              "initial value of type \(otherType.name) does not match declared type \(stateType.name)",
              line: variable.line, column: variable.column)
          }
          stateTypes[variable.name] = stateType
          if referencePlan == nil {
            stateDomains[variable.name] = try domain(
              of: stateType, in: program, line: variable.line, column: variable.column)
          }
          rawInitials[variable.name] = (sourceInitial, variable.line, variable.column)
          initialState[variable.name] = .variable(variable.name)
          continue
        }
        var classInstanceType: SwiftSourceType?
        if stateVariableClasses[variable.name] != nil {
          classInstanceType = stateVariableClasses[variable.name].map { .named($0) }
        } else if case .call(let callee, let arguments) = sourceInitial,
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
          if let declared = variable.declaredType,
            let protocolName = existentialProtocolName(declared)
          {
            guard
              protocolFits(
                callee, protocolName: protocolName, classes: classMap,
                structs: structMap)
            else {
              throw SwiftSourceError(
                "type '\(callee)' does not conform to protocol '\(protocolName)'",
                line: variable.line, column: variable.column)
            }
            entries.insert(
              SwiftSourceRecordField(name: "tag", value: .string(callee)), at: 0)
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
            sourceInitial,
            stateTypes: referencePlan == nil ? [:] : stateTypes,
            localTypes: [:], helpers: [:], line: variable.line,
            column: variable.column, enums: enumMap, structs: structMap,
            expected: variable.declaredType)
        if stateVariableClasses[variable.name] == nil,
          let declared = variable.declaredType, !isAssignable(inferred, to: declared)
        {
          throw SwiftSourceError(
            "initial value of type \(inferred.name) does not match declared type \(declared.name)",
            line: variable.line, column: variable.column)
        }
        let stateType =
          stateVariableClasses[variable.name].map { .named($0) }
          ?? variable.declaredType ?? inferred
        stateTypes[variable.name] = stateType
        if referencePlan == nil {
          stateDomains[variable.name] = try domain(
            of: stateType, in: program, line: variable.line, column: variable.column)
        }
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
    let mutableVariables = Set(
      program.variables.filter { $0.isMutable || classInstanceNames.contains($0.name) }.map(\.name))
    var helpers: [String: SwiftSourceFunction] = [:]
    for function in program.functions {
      if helpers[function.name] != nil {
        throw SwiftSourceError(
          "duplicate function '\(function.name)'; rename or remove one definition",
          line: function.line,
          column: function.column)
      }
      helpers[function.name] = function
    }
    for declaration in mergedClasses {
      for method in declaration.methods {
        let key = "\(declaration.name).\(method.name)"
        if helpers[key] == nil { helpers[key] = method }
      }
    }
    let loopBuilder = SwiftLoopBuilder()
    var initialEnvironment = Environment(
      state: initialState, locals: [:], localTypes: [:], stateTypes: stateTypes,
      mutableVariables: mutableVariables, helpers: helpers, enums: enumMap, structs: structMap,
      classes: classMap, symmetricValues: symmetricValues, loopBuilder: loopBuilder)
    initialEnvironment.proofLoops = proofLoops
    initialEnvironment.sourceName = moduleName + ".swift"
    initialEnvironment.referenceClasses = referenceClasses
    initialEnvironment.heapVariables = heapVariables
    for (name, (expression, line, column)) in rawInitials {
      var environment = initialEnvironment
      environment.isInitializing = true
      let resolved = try resolve(
        expression, in: &environment, line: line, column: column, expected: stateTypes[name])
      let constant =
        referencePlan?.variableIDs.isEmpty == false
        ? SwiftReferenceModel.replacingClassIDs(resolved, ids: referencePlan!.variableIDs)
        : resolved
      initial[name] = constant.contract()
    }

    var actions: [ContractAction] = []
    var invariants: [String: ContractExpression] = [:]
    var checks: [ContractCheck] = []
    var constraints: [String: ContractExpression] = [:]
    var actionConstraints: [String: ContractExpression] = [:]
    var properties: [ContractProperty] = []
    var fairness: [ContractFairness] = []
    var view: ContractView?
    var refinements: [ContractRefinement] = []
    var externalModules: [String: String] = [:]
    var configExtras: [String] = []
    let stateNameSet = Set(stateTypes.keys)
    let exportedFunctions = Dictionary(
      uniqueKeysWithValues: program.functions
        .filter { !$0.isPrivate && !hiddenFunctions.contains($0.name) }
        .map { ($0.name, $0) })
    let allFunctions = Dictionary(
      uniqueKeysWithValues: program.functions.map { ($0.name, $0) })
    var leadsToTargets = Set<String>()
    for function in program.functions where function.tag?.name == "leadsTo" {
      let target =
        function.tag?.comment.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? ""
      guard let targetFunction = allFunctions[target], targetFunction.returnType == .bool else {
        throw SwiftSourceError(
          "@leadsTo names an unknown function: \(target)", line: function.line,
          column: function.column)
      }
      leadsToTargets.insert(target)
    }
    var skippedFunctions: [ContractSkippedFunction] = []
    var notes: [String] = asyncNotes
    if programContainsLoggingCall(program) {
      notes.append("TLA-swift ignores print and logging calls")
    }
    let usedGenericTypes = genericTypeUses(in: program)
    for declaration in program.structs
    where !declaration.genericParameters.isEmpty && !usedGenericTypes.contains(declaration.name) {
      notes.append(
        "generic struct '\(declaration.name)' is skipped: it is never used with a concrete type")
    }
    var usedNames = variableNames
    for function in program.functions where !function.isPrivate && !hiddenFunctions.contains(function.name) {
      usedNames.insert(function.name)
      if !function.genericParameters.isEmpty {
        notes.append(
          "generic function '\(function.name)' is skipped: it is never used with a concrete type")
        continue
      }
      let functionMutatesState = containsStateMutation(
        function.body, stateNames: stateNameSet, helpers: helpers,
        locals: Set(function.parameters.map(\.name)))
      let tagName = function.tag?.name
      if tagName == "refines" {
        guard function.parameters.isEmpty else {
          throw SwiftSourceError(
            "@refines functions can't take parameters", line: function.line,
            column: function.column)
        }
        if functionMutatesState {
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
        let abstractModule: Module
        do {
          abstractModule = try parseModule(targetSource)
        } catch {
          throw SwiftSourceError(
            "@refines can't parse \(target): \(error)", line: function.line,
            column: function.column)
        }
        var abstractVariables: [String] = []
        var definedNames = Set<String>()
        for unit in abstractModule.units {
          switch unit.kind {
          case .variables:
            abstractVariables.append(contentsOf: unit.declarations.map(\.name))
          case .definition:
            if let definition = unit.definition {
              definedNames.insert(getCanonicalName(definition.name))
            }
          case .instance:
            if let instance = unit.instance {
              definedNames.insert(instance.name ?? instance.module)
            }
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
        var parsedCfg: ModelConfig?
        if FileManager.default.fileExists(atPath: cfgPath) {
          do {
            let text = try String(contentsOfFile: cfgPath, encoding: .utf8)
            cfgText = text
            parsedCfg = try parseConfig(text)
          } catch {
            throw SwiftSourceError(
              "@refines can't read \(cfgPath): \(error)", line: function.line,
              column: function.column)
          }
        }
        let initName = parsedCfg?.`init` ?? "Init"
        let nextName = parsedCfg?.next ?? "Next"
        let specName =
          spec
          ?? (parsedCfg?.`init` == nil && parsedCfg?.next == nil
            ? parsedCfg?.specification : nil)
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
            moduleName: abstractModule.name, variables: abstractVariables,
            spec: specName, initName: initName, nextName: nextName, mapping: mapping))
        externalModules[abstractModule.name] = targetSource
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
        if functionMutatesState {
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
      let hasValueTag = tagName.map { SwiftSourceTags.valueTags.contains($0) } ?? false
      let mutatingBool = function.returnType == .bool && functionMutatesState
      let functionBounds = try parseParameterBounds(for: function, in: program)
      if (function.returnType == .bool || isPropertyTag) && !(mutatingBool && !hasValueTag) {
        if functionMutatesState {
          throw SwiftSourceError(
            "function '\(function.name)' returns Bool and changes state; use a Void action or an invariant that changes no state",
            line: function.line, column: function.column)
        }
        let usesPreviousState =
          (tagName == "always" || tagName == "actionConstraint")
          && !function.parameters.isEmpty
          && functionBounds.isEmpty
        if !function.parameters.isEmpty && !usesPreviousState
          && (tagName == nil || tagName == "always")
        {
          let listed = try listedCheckParameters(
            function, in: program, initialEnvironment: initialEnvironment,
            bounds: functionBounds, forProof: forProof)
          if let unlistable = listed.reason {
            skippedFunctions.append(ContractSkippedFunction(function.name, reason: unlistable))
            continue
          }
          var environment = initialEnvironment
          for parameter in function.parameters {
            environment.locals[parameter.name] = .variable(parameter.name)
            environment.localTypes[parameter.name] = parameter.type
          }
          let expression = try singleReturnExpression(function)
          let type = try expressionType(
            expression, stateTypes: stateTypes, localTypes: environment.localTypes,
            helpers: helpers, line: function.line, column: function.column,
            enums: enumMap, structs: structMap)
          guard type == .bool else {
            throw SwiftSourceError(
              "invariant '\(function.name)' must return Bool, found \(type.name)",
              line: function.line, column: function.column)
          }
          let resolved = try resolve(
            expression, in: &environment, line: function.line, column: function.column)
          checks.append(
            ContractCheck(
              name: function.name, body: SwiftSourceCheckExpression.predicate(for: resolved),
              parameters: listed.parameters))
          continue
        }
        var resolvedValue: SwiftSourceExpr?
        if usesPreviousState {
          _ = try singleReturnExpression(function)
          resolvedValue = try previousStateExpression(
            function, states: stateTypes, initialEnvironment: initialEnvironment, program: program)
        } else {
          var propertyEnvironment = initialEnvironment
          for parameter in function.parameters {
            propertyEnvironment.locals[parameter.name] = .variable(parameter.name)
            propertyEnvironment.localTypes[parameter.name] = parameter.type
          }
          let simpleExpression: SwiftSourceExpr?
          if function.parameters.isEmpty {
            simpleExpression = try simplePredicateExpression(
              function, stateTypes: stateTypes, enums: enumMap)
          } else {
            simpleExpression = try singleReturnExpression(function)
          }
          if let expression = simpleExpression {
            let type = try expressionType(
              expression, stateTypes: stateTypes, localTypes: propertyEnvironment.localTypes,
              helpers: helpers, line: function.line, column: function.column, enums: enumMap,
              structs: structMap)
            guard type == .bool else {
              let role = isPropertyTag ? "property" : "invariant"
              throw SwiftSourceError(
                "\(role) '\(function.name)' must return Bool, found \(type.name)",
                line: function.line, column: function.column)
            }
            var environment = propertyEnvironment
            if tagName == "actionConstraint" {
              environment = primedEnvironment(propertyEnvironment)
            }
            resolvedValue = try resolve(
              expression, in: &environment, line: function.line, column: function.column)
          } else {
            guard function.parameters.isEmpty, tagName != "actionConstraint" else {
              _ = try singleReturnExpression(function)
              throw SwiftSourceError(
                "function '\(function.name)' must contain a single return expression; add the missing return or remove extra statements",
                line: function.line, column: function.column)
            }
            resolvedValue = try compileValueBody(
              function.name, statements: function.body, returnType: .bool,
              environment: &propertyEnvironment, depth: 0, line: function.line,
              column: function.column)
          }
        }
        guard let resolved = resolvedValue else {
          throw SwiftSourceError(
            "function '\(function.name)' must return Bool", line: function.line,
            column: function.column)
        }
        let propertyDomains = try function.parameters.map {
          try domain(
            of: $0.type, in: program, line: function.line, column: function.column,
            bounds: functionBounds.forParameter($0.name))
        }
        func appendTemporal(
          _ operatorName: ContractTemporalOperator, _ condition: ContractExpression
        ) {
          let parameters = function.parameters.map(\.name)
          if parameters.isEmpty {
            properties.append(
              .temporal(name: function.name, temporal: operatorName, condition: condition))
          } else {
            let body = ContractExpression(
              text: "\(operatorName.prefix)(\(condition.text))",
              references: condition.references)
            properties.append(
              .quantified(
                name: function.name, parameters: parameters, domains: propertyDomains,
                body: body))
          }
        }
        switch tagName {
        case "constraint":
          constraints[function.name] = resolved.contract()
          continue
        case "actionConstraint":
          actionConstraints[function.name] = resolved.contract()
          continue
        case "eventually":
          appendTemporal(.eventually, resolved.contract())
        case "alwaysEventually":
          appendTemporal(.alwaysEventually, resolved.contract())
        case "eventuallyAlways":
          appendTemporal(.eventuallyAlways, resolved.contract())
        case "always":
          if usesPreviousState {
            properties.append(.action(name: function.name, condition: resolved.contract()))
          } else if !leadsToTargets.contains(function.name) {
            invariants[function.name] = resolved.contract()
          }
        case "leadsTo":
          let target =
            function.tag?.comment.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? ""
          let targetFunction = allFunctions[target]!
          var targetEnvironment = initialEnvironment
          for parameter in targetFunction.parameters {
            targetEnvironment.locals[parameter.name] = .variable(parameter.name)
            targetEnvironment.localTypes[parameter.name] = parameter.type
          }
          let targetExpression =
            targetFunction.parameters.isEmpty
            ? try predicateExpression(targetFunction, stateTypes: stateTypes, enums: enumMap)
            : try singleReturnExpression(targetFunction)
          let targetResolved = try resolve(
            targetExpression, in: &targetEnvironment, line: targetFunction.line,
            column: targetFunction.column)
          let parameters = function.parameters.map(\.name)
          if parameters.isEmpty {
            properties.append(
              .leadsTo(
                name: function.name, cause: resolved.contract(),
                effect: targetResolved.contract()))
          } else {
            let cause = resolved.contract()
            let effect = targetResolved.contract()
            let body = ContractExpression(
              text: "(\(cause.text)) ~> (\(effect.text))",
              references: cause.references.union(effect.references))
            properties.append(
              .quantified(
                name: function.name, parameters: parameters, domains: propertyDomains,
                body: body))
          }
        default:
          if !leadsToTargets.contains(function.name) {
            invariants[function.name] = resolved.contract()
          }
        }
      } else if function.returnType != nil && !functionMutatesState
        && !containsThrow(function.body)
      {
        let listed = try listedCheckParameters(
          function, in: program, initialEnvironment: initialEnvironment,
          bounds: functionBounds, forProof: forProof)
        if let unlistable = listed.reason {
          skippedFunctions.append(ContractSkippedFunction(function.name, reason: unlistable))
          continue
        }
        var environment = initialEnvironment
        for parameter in function.parameters {
          environment.locals[parameter.name] = .variable(parameter.name)
          environment.localTypes[parameter.name] = parameter.type
        }
        if function.body.count == 1, case .throwStatement = function.body[0] {
          let variable = initialEnvironment.state.keys.sorted().first.map {
            ContractExpression.variable($0)
          }
          let failure: ContractExpression
          if let variable {
            failure = (variable == variable) && ContractExpression(booleanLiteral: false)
          } else {
            failure = ContractExpression(booleanLiteral: false)
          }
          checks.append(
            ContractCheck(
              name: function.name, body: failure,
              parameters: listed.parameters))
          continue
        }
        let resolved: SwiftSourceExpr
        if function.body.count == 1,
          case .returnExpression(let expression, _, _) = function.body[0]
        {
          let actualType = try expressionType(
            expression, stateTypes: stateTypes, localTypes: environment.localTypes,
            helpers: helpers, line: function.line, column: function.column,
            enums: enumMap, structs: structMap)
          if let declared = function.returnType, !isAssignable(actualType, to: declared) {
            throw SwiftSourceError(
              "function '\(function.name)' returns \(actualType.name), not declared \(declared.name)",
              line: function.line, column: function.column)
          }
          resolved = try resolve(
            expression, in: &environment, line: function.line, column: function.column)
        } else {
          if loopsOverUnorderedCollection(function.body, stateTypes: stateTypes) {
            throw SwiftSourceError(
              "the order of a Set is not defined; collect the elements into an array first",
              line: function.line, column: function.column)
          }
          guard let returnType = function.returnType else {
            throw SwiftSourceError(
              "function '\(function.name)' must return a value", line: function.line,
              column: function.column)
          }
          resolved = try compileValueBody(
            function.name, statements: function.body, returnType: returnType,
            environment: &environment, depth: 0, line: function.line, column: function.column)
        }
        checks.append(
          ContractCheck(
            name: function.name, body: SwiftSourceCheckExpression.assertion(for: resolved),
            parameters: listed.parameters))
      } else if function.returnType != nil && functionMutatesState {
        var statements = function.body
        var trailingReturn: SwiftSourceExpr?
        if case .returnExpression(let expression, _, _) = statements.last {
          trailingReturn = expression
          statements.removeLast()
        }
        let listed = try listedCheckParameters(
          function, in: program, initialEnvironment: initialEnvironment,
          bounds: functionBounds, forProof: forProof)
        if let unlistable = listed.reason {
          skippedFunctions.append(ContractSkippedFunction(function.name, reason: unlistable))
          continue
        }
        let action = try compileAction(
          function, statements: statements, initialEnvironment: initialEnvironment,
          program: program, parameterRungs: listed.rungs, bounds: functionBounds,
          trailingReturn: trailingReturn)
        actions.append(action)
        switch tagName {
        case "fair":
          fairness.append(ContractFairness(function.name, kind: .weak))
        case "strongFair":
          fairness.append(ContractFairness(function.name, kind: .strong))
        default:
          break
        }
      } else if function.returnType == nil {
        var unlistable: String?
        var parameterRungs: [String: Int] = [:]
        var argumentLists = 1
        for parameter in function.parameters {
          let parameterBounds = functionBounds.forParameter(parameter.name)
          do {
            _ = try domain(
              of: parameter.type, in: program, line: function.line, column: function.column,
              bounds: parameterBounds)
          } catch let error as SwiftSourceError {
            unlistable =
              "its parameter '\(parameter.name)' takes values TLA-swift can't list: \(error.message)"
            break
          }
          if forProof {
            parameterRungs[parameter.name] = 0
            continue
          }
          guard let rung = narrowingRung(
            for: parameter.type, in: program, bounds: parameterBounds)
          else {
            let count = valueCount(
              of: parameter.type, in: program, rung: 2, bounds: parameterBounds) ?? 0
            unlistable =
              "its parameter '\(parameter.name)' takes values TLA-swift can't list: \(parameter.type.name) isn't finite: it has \(groupedNumber(count)) values with numbers as 0..1, more than the 1,000,000 TLA-swift lists"
            break
          }
          parameterRungs[parameter.name] = rung
          argumentLists = cappedProduct(
            argumentLists,
            valueCount(of: parameter.type, in: program, rung: rung, bounds: parameterBounds) ?? 1)
        }
        if !forProof, unlistable == nil, argumentLists > listLimit {
          unlistable =
            "its parameters make \(groupedNumber(argumentLists)) argument lists, more than the 1,000,000 it lists"
        }
        if let unlistable {
          skippedFunctions.append(
            ContractSkippedFunction(function.name, reason: unlistable))
          continue
        }
        let assumptions = function.parameters.compactMap { parameter -> String? in
          guard let rung = parameterRungs[parameter.name] else { return nil }
          let parameterBounds = functionBounds.forParameter(parameter.name)
          if rung > 0 && parameterBounds.isEmpty {
            return narrowingAssumption(for: parameter.type, in: program, rung: rung)
          }
          return boundDescription(
            for: parameter.type, in: program, rung: rung, bounds: parameterBounds)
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
          program: program, parameterRungs: parameterRungs, bounds: functionBounds)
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

    var modelValues = symmetricValues
    modelValues.insert("Null")
    let sortedModelValues = modelValues.sorted()
    let referenceModel =
      referencePlan == nil
      ? nil
      : SwiftReferenceCanonical.model(
        variableOrder: program.variables.map(\.name), variableTypes: stateTypes,
        heapVariables: heapVariables, classes: classMap, structs: structMap)
    if referencePlan?.needsCanonicalization == true {
      notes.append(
        "TLA-swift checked for at most \(classInstanceLimit) instances of each class; a check that reaches the bound stops creating new ones"
      )
    }
    let internalHeapNames = Set(heapVariables.values)
    for variable in program.variables
    where !internalHeapNames.contains(variable.name) && !variable.name.hasPrefix("asyncFrame_")
      && variable.name != "TlaSwiftRunning" && variable.name != "TlaSwiftLoopTurns"
    {
      guard let type = stateTypes[variable.name],
        let description = boundDescription(for: type, in: program, rung: 0)
      else { continue }
      let note = "TLA-swift checked for \(variable.name) \(description)"
      if !notes.contains(note) { notes.append(note) }
    }
    let referenceTrace: SwiftReferenceTrace? = referencePlan.map { _ in
      let heapNames = Set(heapVariables.values)
      return SwiftReferenceTrace(
        variables: program.variables.compactMap { variable in
          guard !heapNames.contains(variable.name),
            !variable.name.hasPrefix("asyncFrame_"),
            variable.name != "TlaSwiftRunning", variable.name != "TlaSwiftLoopTurns",
            let type = stateTypes[variable.name]
          else { return nil }
          return SwiftReferenceTrace.Variable(name: variable.name, type: type)
        },
        heapVariables: heapVariables, classes: Set(classMap.keys), structs: structMap)
    }
    var contract = Contract(
      name: moduleName, initial: initial, initialDomains: initialDomains, actions: actions,
      invariants: invariants, constraints: constraints, actionConstraints: actionConstraints,
      properties: properties, fairness: fairness, view: view,
      symmetricSets: symmetricEnums.map(\.cases), refinements: refinements,
      externalModules: externalModules, configExtras: configExtras,
      classLimitNames: classLimitNames,
      modelValues: sortedModelValues, skippedFunctions: skippedFunctions,
      exportedFunctionCount: exportedFunctions.count, notes: notes, checks: checks,
      definitions: loopBuilder.definitions, checksDeadlock: false,
      referenceModel: referenceModel)
    contract.referenceTrace = referenceTrace
    contract.swiftAsyncTrace = asyncTrace
    return contract
  }

  private static func listedCheckParameters(
    _ function: SwiftSourceFunction, in program: SwiftSourceProgram,
    initialEnvironment: Environment, bounds: ParameterBounds = ParameterBounds(),
    forProof: Bool = false
  ) throws -> (parameters: [ContractActionParameter], rungs: [String: Int], reason: String?) {
    var names: [String: SwiftSourceType] = [:]
    for parameter in function.parameters {
      guard initialEnvironment.stateTypes[parameter.name] == nil else {
        throw SwiftSourceError(
          "parameter '\(parameter.name)' shadows a state variable", line: function.line,
          column: function.column)
      }
      guard names[parameter.name] == nil else {
        throw SwiftSourceError(
          "duplicate parameter '\(parameter.name)'", line: function.line,
          column: function.column)
      }
      names[parameter.name] = parameter.type
    }
    var parameters: [ContractActionParameter] = []
    var rungs: [String: Int] = [:]
    var argumentLists = 1
    for parameter in function.parameters {
      let parameterBounds = bounds.forParameter(parameter.name)
      if case .named(let className) = parameter.type,
        initialEnvironment.referenceClasses.contains(className),
        let heapName = initialEnvironment.heapVariables[className]
      {
        rungs[parameter.name] = 0
        parameters.append(
          ContractActionParameter(parameter.name, domain: "DOMAIN \(heapName)"))
        continue
      }
      do {
        _ = try domain(
          of: parameter.type, in: program, line: function.line, column: function.column,
          bounds: parameterBounds)
      } catch let error as SwiftSourceError {
        return (
          [], [:],
          "its parameter '\(parameter.name)' takes values TLA-swift can't list: \(error.message)"
        )
      }
      if forProof {
        rungs[parameter.name] = 0
        parameters.append(
          ContractActionParameter(
            parameter.name,
            domain: try domain(
              of: parameter.type, in: program, line: function.line, column: function.column,
              rung: 0, bounds: parameterBounds)))
        continue
      }
      guard let rung = narrowingRung(
        for: parameter.type, in: program, bounds: parameterBounds)
      else {
        let count = valueCount(
          of: parameter.type, in: program, rung: 2, bounds: parameterBounds) ?? 0
        return (
          [], [:],
          "its parameter '\(parameter.name)' takes values TLA-swift can't list: \(parameter.type.name) isn't finite: it has \(groupedNumber(count)) values with numbers as 0..1, more than the 1,000,000 TLA-swift lists"
        )
      }
      rungs[parameter.name] = rung
      argumentLists = cappedProduct(
        argumentLists,
        valueCount(of: parameter.type, in: program, rung: rung, bounds: parameterBounds) ?? 1)
      parameters.append(
        ContractActionParameter(
          parameter.name,
          domain: try domain(
            of: parameter.type, in: program, line: function.line, column: function.column,
            rung: rung, bounds: parameterBounds)))
    }
    if !forProof && argumentLists > listLimit {
      return (
        [], [:],
        "its parameters make \(groupedNumber(argumentLists)) argument lists, more than the 1,000,000 it lists"
      )
    }
    return (parameters, rungs, nil)
  }

  private static let loggingCalls: Set<String> = ["print", "debugPrint", "NSLog", "os_log"]
  private static let mutatingCollectionMethods: Set<String> = [
    "append", "insert", "remove", "removeAll", "removeFirst", "removeLast", "removeValue",
    "updateValue", "update", "popLast",
  ]

  static func containsStateMutation(
    _ statements: [SwiftSourceStatement],
    stateNames: Set<String>,
    helpers: [String: SwiftSourceFunction] = [:],
    visitedHelpers: Set<String> = [],
    locals: Set<String> = []
  ) -> Bool {
    func rootVariable(of expression: SwiftSourceExpr) -> String? {
      switch expression {
      case .variable(let name): return name
      case .member(let base, _), .subscriptAccess(let base, _), .forceUnwrap(let base):
        return rootVariable(of: base)
      default: return nil
      }
    }
    func expressionMutates(
      _ expression: SwiftSourceExpr, currentLocals: Set<String>
    ) -> Bool {
      switch expression {
      case .integer, .boolean, .string, .variable, .enumCase, .nilLiteral, .modelValue:
        return false
      case .not(let inner), .negate(let inner), .awaitExpression(let inner),
        .forceUnwrap(let inner), .enumTag(let inner), .enumPayload(let inner, _, _),
        .member(let inner, _), .collectionCount(let inner, _), .collectionIsEmpty(let inner, _),
        .arrayHead(let inner), .arrayTail(let inner), .arrayLast(let inner),
        .arrayDropLast(let inner), .setConversion(let inner, _), .stringLength(let inner),
        .stringValue(let inner), .dictionaryKeys(let inner), .dictionaryValues(let inner):
        return expressionMutates(inner, currentLocals: currentLocals)
      case .binary(_, let lhs, let rhs), .subscriptAccess(let lhs, let rhs),
        .dictionaryRead(let lhs, let rhs), .arrayAppend(let lhs, let rhs),
        .arrayConcat(let lhs, let rhs), .arrayRemoveAt(let lhs, let rhs),
        .dictionaryRemove(let lhs, let rhs), .setInsert(let lhs, let rhs),
        .setRemove(let lhs, let rhs), .arrayContains(let lhs, let rhs),
        .setContains(let lhs, let rhs), .stringHasPrefix(let lhs, let rhs),
        .stringHasSuffix(let lhs, let rhs), .stringConcat(let lhs, let rhs),
        .setUnion(let lhs, let rhs), .setIntersection(let lhs, let rhs),
        .setSubtracting(let lhs, let rhs), .setSubset(let lhs, let rhs),
        .arrayPrefix(let lhs, let rhs), .arraySuffix(let lhs, let rhs),
        .arrayDropFirst(let lhs, let rhs), .arrayDropLastCount(let lhs, let rhs),
        .intRange(let lhs, let rhs, _, _):
        return expressionMutates(lhs, currentLocals: currentLocals)
          || expressionMutates(rhs, currentLocals: currentLocals)
      case .choose(let a, let b, let c),
        .arrayInsertAt(let a, let b, let c), .arrayUpdate(let a, let b, let c),
        .dictionaryUpdate(let a, let b, let c), .mapUpdate(let a, let b, _, let c),
        .mapAdd(let a, let b, let c), .arraySlice(let a, let b, let c, _):
        return expressionMutates(a, currentLocals: currentLocals)
          || expressionMutates(b, currentLocals: currentLocals)
          || expressionMutates(c, currentLocals: currentLocals)
      case .update(let base, _, let value):
        return expressionMutates(base, currentLocals: currentLocals)
          || expressionMutates(value, currentLocals: currentLocals)
      case .tuple(let items), .collectionLiteral(let items), .arrayLiteral(let items),
        .setLiteral(let items):
        return items.contains { expressionMutates($0, currentLocals: currentLocals) }
      case .record(let fields):
        return fields.contains { expressionMutates($0.value, currentLocals: currentLocals) }
      case .dictionaryLiteral(let entries), .dictionaryValueLiteral(let entries):
        return entries.contains {
          expressionMutates($0.key, currentLocals: currentLocals)
            || expressionMutates($0.value, currentLocals: currentLocals)
        }
      case .enumCaseValue(_, _, let arguments):
        return arguments.contains { expressionMutates($0.value, currentLocals: currentLocals) }
      case .closure(let parameters, let body):
        return expressionMutates(body, currentLocals: currentLocals.union(parameters))
      case .collectionClosure(_, let base, let initial, _, let parameters, let body):
        return expressionMutates(base, currentLocals: currentLocals)
          || (initial.map { expressionMutates($0, currentLocals: currentLocals) } ?? false)
          || expressionMutates(body, currentLocals: currentLocals.union(parameters))
      case .call(let name, let arguments):
        if loggingCalls.contains(name) { return false }
        if arguments.contains(where: { expressionMutates($0.value, currentLocals: currentLocals) }) {
          return true
        }
        if let helper = helpers[name], !visitedHelpers.contains(name) {
          for (parameter, argument) in zip(helper.parameters, arguments) where parameter.isInout {
            if let root = rootVariable(of: argument.value), !currentLocals.contains(root),
              stateNames.contains(root)
            {
              return true
            }
          }
          if containsStateMutation(
            helper.body, stateNames: stateNames, helpers: helpers,
            visitedHelpers: visitedHelpers.union([name]),
            locals: Set(helper.parameters.map(\.name)))
          {
            return true
          }
        }
        return false
      case .methodCall(let base, let method, let arguments):
        if expressionMutates(base, currentLocals: currentLocals)
          || arguments.contains(where: { expressionMutates($0.value, currentLocals: currentLocals) })
        {
          return true
        }
        if let root = rootVariable(of: base), !currentLocals.contains(root),
          stateNames.contains(root), mutatingCollectionMethods.contains(method)
        {
          return true
        }
        if case .variable(let receiver) = base, receiver == "self",
          let helper = helpers[method], !visitedHelpers.contains(method),
          containsStateMutation(
            helper.body, stateNames: stateNames, helpers: helpers,
            visitedHelpers: visitedHelpers.union([method]),
            locals: Set(helper.parameters.map(\.name)))
        {
          return true
        }
        return false
      }
    }
    var scopeLocals = locals
    for statement in statements {
      switch statement {
      case .bind(let name, _, let value, _, _), .asyncLet(let name, _, let value, _, _):
        if expressionMutates(value, currentLocals: scopeLocals) { return true }
        scopeLocals.insert(name)
      case .assign(let name, _, let value, _, _),
        .assignPath(let name, _, _, let value, _, _):
        if !scopeLocals.contains(name) && stateNames.contains(name) { return true }
        if expressionMutates(value, currentLocals: scopeLocals) { return true }
      case .assignSubscript(let name, let index, _, let value, _, _),
        .fieldSubscriptStatement(let name, _, let index, _, let value, _, _):
        if !scopeLocals.contains(name) && stateNames.contains(name) { return true }
        if expressionMutates(index, currentLocals: scopeLocals)
          || expressionMutates(value, currentLocals: scopeLocals)
        {
          return true
        }
      case .methodStatement(let name, let method, let arguments, _, _):
        if arguments.contains(where: { expressionMutates($0.value, currentLocals: scopeLocals) }) {
          return true
        }
        if name == "self", let helper = helpers[method] {
          if !visitedHelpers.contains(method),
            containsStateMutation(
              helper.body, stateNames: stateNames, helpers: helpers,
              visitedHelpers: visitedHelpers.union([method]),
              locals: Set(helper.parameters.map(\.name)))
          {
            return true
          }
        } else if !scopeLocals.contains(name) && stateNames.contains(name) {
          return true
        }
      case .fieldMethodStatement(let name, _, _, let arguments, _, _):
        if !scopeLocals.contains(name) && stateNames.contains(name) { return true }
        if arguments.contains(where: { expressionMutates($0.value, currentLocals: scopeLocals) }) {
          return true
        }
      case .call(let name, let arguments, _, _):
        if loggingCalls.contains(name) { continue }
        if arguments.contains(where: { expressionMutates($0.value, currentLocals: scopeLocals) }) {
          return true
        }
        if let helper = helpers[name] {
          if !visitedHelpers.contains(name) {
            for (parameter, argument) in zip(helper.parameters, arguments) where parameter.isInout {
              if let root = rootVariable(of: argument.value), !scopeLocals.contains(root),
                stateNames.contains(root)
              {
                return true
              }
            }
            if containsStateMutation(
              helper.body, stateNames: stateNames, helpers: helpers,
              visitedHelpers: visitedHelpers.union([name]),
              locals: Set(helper.parameters.map(\.name)))
            {
              return true
            }
          }
        } else {
          return true
        }
      case .branch(let condition, let thenStatements, let otherwiseStatements, _, _):
        if expressionMutates(condition, currentLocals: scopeLocals)
          || containsStateMutation(
            thenStatements, stateNames: stateNames, helpers: helpers,
            visitedHelpers: visitedHelpers, locals: scopeLocals)
          || containsStateMutation(
            otherwiseStatements, stateNames: stateNames, helpers: helpers,
            visitedHelpers: visitedHelpers, locals: scopeLocals)
        {
          return true
        }
      case .optionalBranch(let name, let value, let thenStatements, let otherwiseStatements, _, _):
        if expressionMutates(value, currentLocals: scopeLocals)
          || containsStateMutation(
            thenStatements, stateNames: stateNames, helpers: helpers,
            visitedHelpers: visitedHelpers, locals: scopeLocals.union([name]))
          || containsStateMutation(
            otherwiseStatements, stateNames: stateNames, helpers: helpers,
            visitedHelpers: visitedHelpers, locals: scopeLocals)
        {
          return true
        }
      case .caseBranch(let pattern, let value, let thenStatements, let otherwiseStatements, _, _):
        let bound = pattern.bindings.compactMap { $0 }
        if expressionMutates(value, currentLocals: scopeLocals)
          || containsStateMutation(
            thenStatements, stateNames: stateNames, helpers: helpers,
            visitedHelpers: visitedHelpers, locals: scopeLocals.union(bound))
          || containsStateMutation(
            otherwiseStatements, stateNames: stateNames, helpers: helpers,
            visitedHelpers: visitedHelpers, locals: scopeLocals)
        {
          return true
        }
      case .guardCondition(let condition, _, _):
        if expressionMutates(condition, currentLocals: scopeLocals) { return true }
      case .guardOptionalBind(let name, let value, _, _):
        if expressionMutates(value, currentLocals: scopeLocals) { return true }
        scopeLocals.insert(name)
      case .guardCase(let pattern, let value, _, _):
        if expressionMutates(value, currentLocals: scopeLocals) { return true }
        scopeLocals.formUnion(pattern.bindings.compactMap { $0 })
      case .switchStatement(let value, let cases, _, _):
        if expressionMutates(value, currentLocals: scopeLocals) { return true }
        for entry in cases {
          let bound = entry.patterns.flatMap { $0.bindings.compactMap { $0 } }
          if containsStateMutation(
            entry.body, stateNames: stateNames, helpers: helpers,
            visitedHelpers: visitedHelpers, locals: scopeLocals.union(bound))
          {
            return true
          }
        }
      case .block(let body):
        if containsStateMutation(
          body, stateNames: stateNames, helpers: helpers,
          visitedHelpers: visitedHelpers, locals: scopeLocals)
        {
          return true
        }
      case .forLoop(let variable, let lower, let upper, _, let body, _, _):
        if expressionMutates(lower, currentLocals: scopeLocals)
          || expressionMutates(upper, currentLocals: scopeLocals)
          || containsStateMutation(
            body, stateNames: stateNames, helpers: helpers,
            visitedHelpers: visitedHelpers, locals: scopeLocals.union([variable]))
        {
          return true
        }
      case .forEachLoop(let variable, let collection, let body, _, _):
        if expressionMutates(collection, currentLocals: scopeLocals)
          || containsStateMutation(
            body, stateNames: stateNames, helpers: helpers,
            visitedHelpers: visitedHelpers, locals: scopeLocals.union([variable]))
        {
          return true
        }
      case .tupleForEachLoop(let variables, let collection, let body, _, _):
        if expressionMutates(collection, currentLocals: scopeLocals)
          || containsStateMutation(
            body, stateNames: stateNames, helpers: helpers,
            visitedHelpers: visitedHelpers, locals: scopeLocals.union(variables))
        {
          return true
        }
      case .forEachCollection(let variable, _, let body, _, _):
        if containsStateMutation(
          body, stateNames: stateNames, helpers: helpers,
          visitedHelpers: visitedHelpers, locals: scopeLocals.union([variable]))
        {
          return true
        }
      case .whileLoop(let condition, let body, _, _),
        .repeatWhile(let condition, let body, _, _):
        if expressionMutates(condition, currentLocals: scopeLocals)
          || containsStateMutation(
            body, stateNames: stateNames, helpers: helpers,
            visitedHelpers: visitedHelpers, locals: scopeLocals)
        {
          return true
        }
      case .tryCatch(let tryBody, let catchBody, _, _):
        if containsStateMutation(
          tryBody, stateNames: stateNames, helpers: helpers,
          visitedHelpers: visitedHelpers, locals: scopeLocals)
          || containsStateMutation(
            catchBody, stateNames: stateNames, helpers: helpers,
            visitedHelpers: visitedHelpers, locals: scopeLocals)
        {
          return true
        }
      case .labeledStatement(_, let inner, _, _):
        if containsStateMutation(
          [inner], stateNames: stateNames, helpers: helpers,
          visitedHelpers: visitedHelpers, locals: scopeLocals)
        {
          return true
        }
      case .returnExpression(let value, _, _), .throwStatement(let value, _, _):
        if expressionMutates(value, currentLocals: scopeLocals) { return true }
      case .returnVoid, .breakStatement, .continueStatement:
        break
      }
    }
    return false
  }

  private static func loopsOverUnorderedCollection(
    _ statements: [SwiftSourceStatement], stateTypes: [String: SwiftSourceType]
  ) -> Bool {
    for statement in statements {
      switch statement {
      case .forEachLoop(_, let collection, let body, _, _):
        if case .variable(let name) = collection,
          let type = stateTypes[name],
          case .set = type
        {
          return true
        }
        if loopsOverUnorderedCollection(body, stateTypes: stateTypes) { return true }
      case .tupleForEachLoop(_, let collection, let body, _, _):
        if case .variable(let name) = collection,
          let type = stateTypes[name],
          case .dictionary = type
        {
          return true
        }
        if loopsOverUnorderedCollection(body, stateTypes: stateTypes) { return true }
      case .branch(_, let then, let otherwise, _, _),
        .optionalBranch(_, _, let then, let otherwise, _, _),
        .caseBranch(_, _, let then, let otherwise, _, _):
        if loopsOverUnorderedCollection(then, stateTypes: stateTypes)
          || loopsOverUnorderedCollection(otherwise, stateTypes: stateTypes)
        {
          return true
        }
      case .switchStatement(_, let cases, _, _):
        if cases.contains(where: { loopsOverUnorderedCollection($0.body, stateTypes: stateTypes) })
        {
          return true
        }
      case .block(let body), .forLoop(_, _, _, _, let body, _, _),
        .forEachCollection(_, _, let body, _, _), .whileLoop(_, let body, _, _),
        .repeatWhile(_, let body, _, _):
        if loopsOverUnorderedCollection(body, stateTypes: stateTypes) { return true }
      case .tryCatch(let tryBody, let catchBody, _, _):
        if loopsOverUnorderedCollection(tryBody, stateTypes: stateTypes)
          || loopsOverUnorderedCollection(catchBody, stateTypes: stateTypes)
        {
          return true
        }
      case .labeledStatement(_, let statement, _, _):
        if loopsOverUnorderedCollection([statement], stateTypes: stateTypes) { return true }
      default:
        break
      }
    }
    return false
  }

  static func containsThrow(_ statements: [SwiftSourceStatement]) -> Bool {
    for statement in statements {
      switch statement {
      case .throwStatement:
        return true
      case .branch(_, let thenStatements, let otherwiseStatements, _, _),
        .optionalBranch(_, _, let thenStatements, let otherwiseStatements, _, _),
        .caseBranch(_, _, let thenStatements, let otherwiseStatements, _, _):
        if containsThrow(thenStatements) || containsThrow(otherwiseStatements) { return true }
      case .switchStatement(_, let cases, _, _):
        if cases.contains(where: { containsThrow($0.body) }) { return true }
      case .block(let body), .forLoop(_, _, _, _, let body, _, _),
        .forEachLoop(_, _, let body, _, _), .tupleForEachLoop(_, _, let body, _, _),
        .forEachCollection(_, _, let body, _, _), .whileLoop(_, let body, _, _),
        .repeatWhile(_, let body, _, _):
        if containsThrow(body) { return true }
      case .tryCatch(let tryBody, let catchBody, _, _):
        if containsThrow(tryBody) || containsThrow(catchBody) { return true }
      case .labeledStatement(_, let statement, _, _):
        if containsThrow([statement]) { return true }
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

  private static func simplePredicateExpression(
    _ function: SwiftSourceFunction, stateTypes: [String: SwiftSourceType],
    enums: [String: SwiftSourceEnum]
  ) throws -> SwiftSourceExpr? {
    guard function.parameters.isEmpty else {
      throw SwiftSourceError(
        "function parameters are not supported for properties yet", line: function.line,
        column: function.column)
    }
    if function.body.count == 1,
      case .switchStatement(let value, let cases, let line, let column) = function.body[0]
    {
      return try switchReturnExpression(
        value: value, cases: cases, stateTypes: stateTypes, enums: enums, line: line,
        column: column)
    }
    var replacements: [String: SwiftSourceExpr] = [:]
    for statement in function.body {
      switch statement {
      case .bind(let name, _, let value, _, _):
        replacements[name] = substitutingVariables(value, with: replacements)
      case .returnExpression(let expression, _, _):
        return substitutingVariables(expression, with: replacements)
      default:
        return nil
      }
    }
    return nil
  }

  private static func predicateExpression(
    _ function: SwiftSourceFunction, stateTypes: [String: SwiftSourceType],
    enums: [String: SwiftSourceEnum]
  ) throws -> SwiftSourceExpr {
    if let expression = try simplePredicateExpression(
      function, stateTypes: stateTypes, enums: enums)
    {
      return expression
    }
    return try singleReturnExpression(function)
  }

  private static func switchReturnExpression(
    value: SwiftSourceExpr, cases: [SwiftSourceSwitchCase],
    stateTypes: [String: SwiftSourceType], enums: [String: SwiftSourceEnum], line: Int,
    column: Int
  ) throws -> SwiftSourceExpr {
    let valueType = try expressionType(
      value, stateTypes: stateTypes, localTypes: [:], helpers: [:], line: line, column: column,
      enums: enums, structs: [:])
    guard case .named(let enumName) = valueType, let declaration = enums[enumName] else {
      throw SwiftSourceError(
        "switch requires an enum value, found \(valueType.name)", line: line, column: column)
    }
    var next: SwiftSourceExpr?
    for entry in cases.reversed() {
      let bodyExpression = try returnedExpression(entry.body, line: line, column: column)
      if entry.patterns.isEmpty {
        next = bodyExpression
        continue
      }
      var combined: SwiftSourceExpr?
      for pattern in entry.patterns.reversed() {
        let (condition, bindings) = try casePatternCondition(
          pattern, value: value, enumName: enumName, declaration: declaration, line: line,
          column: column)
        var replacements: [String: SwiftSourceExpr] = [:]
        for binding in bindings { replacements[binding.name] = binding.value }
        let substituted = substitutingVariables(bodyExpression, with: replacements)
        guard let fallback = combined ?? next else {
          throw SwiftSourceError(
            "switch must cover every enum case or have a default", line: line, column: column)
        }
        combined = .choose(condition, substituted, fallback)
      }
      next = combined
    }
    guard let result = next else {
      throw SwiftSourceError(
        "switch must cover every enum case or have a default", line: line, column: column)
    }
    return result
  }

  private static func returnedExpression(
    _ statements: [SwiftSourceStatement], line: Int, column: Int
  ) throws -> SwiftSourceExpr {
    guard statements.count == 1,
      case .returnExpression(let expression, _, _) = statements[0]
    else {
      throw SwiftSourceError(
        "switch case must contain a single return expression", line: line, column: column)
    }
    return expression
  }

  private static func singleReturnExpression(_ function: SwiftSourceFunction) throws
    -> SwiftSourceExpr
  {
    if function.body.count == 1,
      case .returnExpression(let expression, _, _) = function.body[0]
    {
      return expression
    }
    throw SwiftSourceError(
      "function '\(function.name)' must contain a single return expression; add the missing return or remove extra statements",
      line: function.line, column: function.column)
  }

  private static func existentialProtocolName(_ type: SwiftSourceType) -> String? {
    guard case .named(let name) = type, name.hasPrefix("any ") else { return nil }
    return String(name.dropFirst(4))
  }

  private static func protocolFits(
    _ typeName: String, protocolName: String, classes: [String: SwiftSourceClass],
    structs: [String: SwiftSourceStruct]
  ) -> Bool {
    if let declaration = classes[typeName] {
      return declaration.conformances.contains(protocolName)
    }
    if let declaration = structs[typeName] {
      return declaration.conformances.contains(protocolName)
    }
    return false
  }

  private static func protocolConformers(
    _ protocolName: String, classes: [String: SwiftSourceClass],
    structs: [String: SwiftSourceStruct]
  ) -> [String] {
    var names: [String] = []
    for name in classes.keys.sorted()
    where classes[name]?.conformances.contains(protocolName) == true {
      names.append(name)
    }
    var seen = Set(names)
    for name in structs.keys.sorted()
    where structs[name]?.conformances.contains(protocolName) == true && !seen.contains(name) {
      names.append(name)
      seen.insert(name)
    }
    return names
  }

  private static func packProtocolValue(
    _ value: SwiftSourceExpr, typeName: String, structs: [String: SwiftSourceStruct]
  ) throws -> SwiftSourceExpr {
    guard structDeclaration(named: typeName, in: structs) != nil else {
      throw SwiftSourceError("unknown concrete type '\(typeName)'", line: 1, column: 1)
    }
    var fields: [SwiftSourceRecordField] = [
      SwiftSourceRecordField(name: "tag", value: .string(typeName))
    ]
    if case .record(let existing) = value {
      fields.append(contentsOf: existing)
    } else {
      if let declaration = structDeclaration(named: typeName, in: structs) {
        for field in declaration.fields where field.name != "tag" {
          fields.append(SwiftSourceRecordField(name: field.name, value: .member(value, field.name)))
        }
      }
    }
    return .record(fields)
  }

  private static func enumHasAssociatedValues(_ declaration: SwiftSourceEnum) -> Bool {
    declaration.associated.values.contains { !$0.isEmpty }
  }

  private static func enumAssociatedValues(
    _ declaration: SwiftSourceEnum, _ caseName: String
  ) -> [SwiftSourceEnumAssociatedValue] {
    declaration.associated[caseName] ?? []
  }

  private static func enumFieldName(
    _ values: [SwiftSourceEnumAssociatedValue], _ index: Int
  ) -> String {
    values[index].label ?? "value\(index)"
  }

  private static func enumCaseLookup(
    _ enumName: String?, _ caseName: String, in enums: [String: SwiftSourceEnum],
    line: Int, column: Int
  ) throws -> (SwiftSourceEnum, [SwiftSourceEnumAssociatedValue]) {
    let declaration: SwiftSourceEnum
    if let enumName {
      guard let found = enums[enumName] else {
        throw SwiftSourceError("unknown enum '\(enumName)'", line: line, column: column)
      }
      declaration = found
    } else {
      let matches = enums.values.filter { $0.cases.contains(caseName) }
      guard matches.count == 1 else {
        let message =
          matches.isEmpty
          ? "unknown enum case '\(caseName)'"
          : "enum case '\(caseName)' is ambiguous; qualify it with its enum"
        throw SwiftSourceError(message, line: line, column: column)
      }
      declaration = matches[0]
    }
    guard declaration.cases.contains(caseName) else {
      throw SwiftSourceError(
        "enum '\(declaration.name)' has no case '\(caseName)'", line: line, column: column)
    }
    return (declaration, enumAssociatedValues(declaration, caseName))
  }

  private static func enumValueType(
    enumName: String?, caseName: String, arguments: [SwiftSourceCallArgument],
    stateTypes: [String: SwiftSourceType], localTypes: [String: SwiftSourceType],
    helpers: [String: SwiftSourceFunction], enums: [String: SwiftSourceEnum],
    structs: [String: SwiftSourceStruct], line: Int, column: Int
  ) throws -> SwiftSourceType {
    let (declaration, values) = try enumCaseLookup(
      enumName, caseName, in: enums, line: line, column: column)
    guard arguments.count == values.count else {
      throw SwiftSourceError(
        "enum case '\(caseName)' takes \(values.count) associated value(s), found \(arguments.count)",
        line: line, column: column)
    }
    for (index, value) in values.enumerated() {
      let argument = arguments[index]
      if let label = value.label {
        guard argument.label == label else {
          throw SwiftSourceError(
            "argument \(index + 1) of '\(caseName)' must have label '\(label)'",
            line: line, column: column)
        }
      } else if argument.label != nil {
        throw SwiftSourceError(
          "argument \(index + 1) of '\(caseName)' must not have a label",
          line: line, column: column)
      }
      let type = try expressionType(
        argument.value, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers,
        line: line, column: column, enums: enums, structs: structs, expected: value.type)
      guard isAssignable(type, to: value.type) else {
        throw SwiftSourceError(
          "associated value \(index + 1) of '\(caseName)' has type \(type.name), expected \(value.type.name)",
          line: line, column: column)
      }
    }
    return .named(declaration.name)
  }

  private static func resolveEnumValue(
    enumName: String?, caseName: String, arguments: [SwiftSourceCallArgument],
    environment: inout Environment, line: Int, column: Int, depth: Int
  ) throws -> SwiftSourceExpr {
    let (declaration, values) = try enumCaseLookup(
      enumName, caseName, in: environment.enums, line: line, column: column)
    guard arguments.count == values.count else {
      throw SwiftSourceError(
        "enum case '\(caseName)' takes \(values.count) associated value(s), found \(arguments.count)",
        line: line, column: column)
    }
    if values.isEmpty {
      return .record([SwiftSourceRecordField(name: "tag", value: .string(caseName))])
    }
    var fields = [SwiftSourceRecordField(name: "tag", value: .string(caseName))]
    for (index, value) in values.enumerated() {
      let argument = arguments[index]
      let resolved = try resolve(
        argument.value, in: &environment, line: line, column: column, depth: depth,
        expected: value.type)
      fields.append(
        SwiftSourceRecordField(
          name: enumFieldName(values, index), value: resolved))
    }
    _ = declaration
    return .record(fields)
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

  private static func lowerGuardReturns(
    _ statements: [SwiftSourceStatement]
  ) -> [SwiftSourceStatement] {
    statements.map { statement in
      guard
        case .branch(
          let condition, let thenBody, let otherwiseBody, let line, let column) = statement,
        otherwiseBody.isEmpty, thenBody.count == 1,
        case .returnExpression(let value, _, _) = thenBody[0],
        case .boolean(false) = value,
        case .not(let originalCondition) = condition
      else { return statement }
      return .guardCondition(originalCondition, line: line, column: column)
    }
  }

  private static func lowerEarlyReturnBlock(
    _ statements: [SwiftSourceStatement], continuation: [SwiftSourceStatement]
  ) -> [SwiftSourceStatement] {
    guard let first = statements.first else { return continuation }
    let rest = Array(statements.dropFirst())
    switch first {
    case .guardCondition(let condition, let line, let column):
      return [
        .branch(
          condition: condition, then: lowerEarlyReturnBlock(rest, continuation: continuation),
          otherwise: [], line: line, column: column)
      ]
    case .guardOptionalBind(let name, let value, let line, let column):
      return [
        .optionalBranch(
          name: name, value: value, then: lowerEarlyReturnBlock(rest, continuation: continuation),
          otherwise: [], line: line, column: column)
      ]
    case .guardCase(let pattern, let value, let line, let column):
      return [
        .caseBranch(
          pattern: pattern, value: value,
          then: lowerEarlyReturnBlock(rest, continuation: continuation),
          otherwise: [], line: line, column: column)
      ]
    case .returnVoid:
      return []
    case .branch(let condition, let thenBody, let otherwiseBody, let line, let column):
      let following = lowerEarlyReturnBlock(rest, continuation: continuation)
      return [
        .branch(
          condition: condition,
          then: lowerEarlyReturnBlock(thenBody, continuation: following),
          otherwise: lowerEarlyReturnBlock(otherwiseBody, continuation: following),
          line: line, column: column)
      ]
    case .optionalBranch(let name, let value, let thenBody, let otherwiseBody, let line, let column):
      let following = lowerEarlyReturnBlock(rest, continuation: continuation)
      return [
        .optionalBranch(
          name: name, value: value,
          then: lowerEarlyReturnBlock(thenBody, continuation: following),
          otherwise: lowerEarlyReturnBlock(otherwiseBody, continuation: following),
          line: line, column: column)
      ]
    case .caseBranch(let pattern, let value, let thenBody, let otherwiseBody, let line, let column):
      let following = lowerEarlyReturnBlock(rest, continuation: continuation)
      return [
        .caseBranch(
          pattern: pattern, value: value,
          then: lowerEarlyReturnBlock(thenBody, continuation: following),
          otherwise: lowerEarlyReturnBlock(otherwiseBody, continuation: following),
          line: line, column: column)
      ]
    default:
      return [first] + lowerEarlyReturnBlock(rest, continuation: continuation)
    }
  }

  private static func containsEarlyReturn(_ statements: [SwiftSourceStatement]) -> Bool {
    for statement in statements {
      switch statement {
      case .guardCondition, .guardOptionalBind, .guardCase, .returnVoid:
        return true
      case .branch(_, let thenBody, let otherwiseBody, _, _),
        .optionalBranch(_, _, let thenBody, let otherwiseBody, _, _),
        .caseBranch(_, _, let thenBody, let otherwiseBody, _, _):
        if containsEarlyReturn(thenBody) || containsEarlyReturn(otherwiseBody) { return true }
      default:
        continue
      }
    }
    return false
  }

  private static func lowerActionEarlyReturns(
    _ statements: [SwiftSourceStatement]
  ) -> [SwiftSourceStatement] {
    for (index, statement) in statements.enumerated() {
      guard
        case .branch(
          _, let thenBody, let otherwiseBody, _, _) = statement
      else { continue }
      guard containsEarlyReturn(thenBody) || containsEarlyReturn(otherwiseBody) else {
        continue
      }
      return Array(statements[..<index])
        + lowerEarlyReturnBlock(
          Array(statements[index...]), continuation: [])
    }
    return statements
  }

  private static func compileAction(
    _ function: SwiftSourceFunction, statements: [SwiftSourceStatement],
    initialEnvironment: Environment, program: SwiftSourceProgram,
    parameterRungs: [String: Int], bounds: ParameterBounds = ParameterBounds(),
    trailingReturn: SwiftSourceExpr? = nil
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
      let parameterDomain: String
      if case .named(let className) = parameter.type,
        environment.referenceClasses.contains(className),
        let heapName = environment.heapVariables[className]
      {
        parameterDomain = "DOMAIN \(heapName)"
      } else {
        parameterDomain = try domain(
          of: parameter.type, in: program, line: function.line, column: function.column,
          rung: parameterRungs[parameter.name] ?? 0,
          bounds: bounds.forParameter(parameter.name))
      }
      actionParameters.append(
        ContractActionParameter(parameter.name, domain: parameterDomain))
      environment.locals[parameter.name] = .variable(parameter.name)
      environment.localTypes[parameter.name] = parameter.type
    }
    var guards: [SwiftSourceExpr] = []
    var compiledStatements = lowerActionEarlyReturns(lowerGuardReturns(statements))
    if function.returnType == nil {
      let reserved = Set(environment.localTypes.keys)
        .union(environment.stateTypes.keys)
        .union(environment.locals.keys)
        .union(environment.state.keys)
      let controlFlow = try SwiftControlFlow.lower(
        statements, returnType: nil, preserveLeadingActionGuards: true,
        reservedNames: reserved, enums: environment.enums, structs: environment.structs,
        canPreserveGuard: { statement in
          !containsStateMutation(
            [statement], stateNames: Set(environment.stateTypes.keys),
            helpers: environment.helpers, locals: Set(environment.localTypes.keys))
        })
      if let exitVariable = controlFlow.exitVariable {
        environment.controlFlowExit = exitVariable
      }
      compiledStatements = controlFlow.statements
    }
    try compileStatements(
      compiledStatements, environment: &environment,
      allowGuards: true, guards: &guards, depth: 0)
    if let trailingReturn {
      let resolvedReturn = try resolve(
        trailingReturn, in: &environment, line: function.line, column: function.column)
      if expressionCanTrap(resolvedReturn) {
        environment.loopChecks.append(.modelValue("_TlaSwiftKeep(\(resolvedReturn.contract().tlaText))"))
      }
    }

    guards.append(contentsOf: environment.heapGuards)
    guards.append(contentsOf: environment.loopChecks)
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

  private enum ProofLoopMutation {
    case add(String)
    case assign(String, String?)
    case setInsert(String, String?)
    case setRemove(String, String?)
    case append(String)
    case boolSet(Bool, String?)
  }

  private static func compileProofLoop(
    variable: String, collection: SwiftSourceExpr, body: [SwiftSourceStatement],
    environment: inout Environment, line: Int, column: Int
  ) throws {
    let collectionType = try expressionType(
      collection, stateTypes: environment.stateTypes, localTypes: environment.localTypes,
      helpers: environment.helpers, line: line, column: column, enums: environment.enums,
      structs: environment.structs)
    guard case .array(let elementType) = collectionType else {
      throw SwiftSourceError(
        "tla-swift can't prove a loop over \(collectionType.name): only an array loop has a summary",
        line: line, column: column)
    }
    var probe = environment
    let resolvedCollection = try resolve(
      collection, in: &probe, line: line, column: column, expected: .array(elementType))
    let collectionText = resolvedCollection.contract().tlaText
    let domainText =
      "{ (\(collectionText))[swiftLoopIndex] : swiftLoopIndex \\in DOMAIN (\(collectionText)) }"
    let sizeText = "Len(\(collectionText))"
    let elementForIndex = "(\(collectionText))[swiftLoopIndex]"
    func sequenceText(_ valueText: String) -> String {
      if valueText == "swiftLoopElement" { return "(\(collectionText))" }
      let mapped = valueText.replacingOccurrences(
        of: "swiftLoopElement", with: elementForIndex)
      return "[swiftLoopIndex \\in 1..\(sizeText) |-> \(mapped)]"
    }
    try compileProofLoopSummary(
      variable: variable, elementType: elementType, domainText: domainText,
      sizeText: sizeText, sequenceText: sequenceText, body: body, environment: &environment,
      line: line, column: column)
  }

  private static func compileProofRangeLoop(
    variable: String, lower: SwiftSourceExpr, upper: SwiftSourceExpr, inclusive: Bool,
    body: [SwiftSourceStatement], environment: inout Environment, line: Int, column: Int
  ) throws {
    var probe = environment
    let resolvedLower = try resolve(
      lower, in: &probe, line: line, column: column, expected: .int)
    let resolvedUpper = try resolve(
      upper, in: &probe, line: line, column: column, expected: .int)
    let lowerText = resolvedLower.contract().tlaText
    let upperText = resolvedUpper.contract().tlaText
    let domainText: String
    let sizeText: String
    if inclusive {
      domainText = "(\(lowerText))..(\(upperText))"
      sizeText =
        "(IF (\(upperText)) >= (\(lowerText)) THEN ((\(upperText)) - (\(lowerText))) + 1 ELSE 0)"
    } else {
      domainText = "(\(lowerText))..((\(upperText)) - 1)"
      sizeText = "(IF (\(upperText)) > (\(lowerText)) THEN (\(upperText)) - (\(lowerText)) ELSE 0)"
    }
    let elementForIndex = "(\(lowerText)) + (swiftLoopIndex - 1)"
    func sequenceText(_ valueText: String) -> String {
      let mapped = valueText.replacingOccurrences(
        of: "swiftLoopElement", with: elementForIndex)
      return "[swiftLoopIndex \\in 1..\(sizeText) |-> \(mapped)]"
    }
    try compileProofLoopSummary(
      variable: variable, elementType: .int, domainText: domainText, sizeText: sizeText,
      sequenceText: sequenceText, body: body, environment: &environment, line: line,
      column: column)
  }

  private static func compileProofLoopSummary(
    variable: String, elementType: SwiftSourceType, domainText: String, sizeText: String,
    sequenceText: @escaping (String) -> String, body: [SwiftSourceStatement],
    environment: inout Environment, line: Int, column: Int
  ) throws {
    func refuse(_ reason: String) -> SwiftSourceError {
      SwiftSourceError(
        "tla-swift can't prove this loop: \(reason)", line: line, column: column)
    }
    var probe = environment
    probe.locals[variable] = .variable("swiftLoopElement")
    probe.localTypes[variable] = elementType
    func resolveText(
      _ expression: SwiftSourceExpr, expected: SwiftSourceType? = nil
    ) throws -> String {
      var local = probe
      let resolved = try resolve(
        expression, in: &local, line: line, column: column, expected: expected)
      return resolved.contract().tlaText
    }
    func combine(_ first: String?, _ second: String) -> String {
      guard let first else { return second }
      return "(\(first)) /\\ (\(second))"
    }
    var effects: [String: [ProofLoopMutation]] = [:]
    func record(_ name: String, _ mutation: ProofLoopMutation) {
      effects[name, default: []].append(mutation)
    }
    func mentionsElement(_ text: String) -> Bool {
      text.contains("swiftLoopElement")
    }
    func walk(_ statements: [SwiftSourceStatement], condition: String?) throws {
      for statement in statements {
        switch statement {
        case .assign(let name, let operation, let value, _, _):
          guard let targetType = environment.stateTypes[name] else {
            throw refuse("the loop must change a state variable")
          }
          let valueText = try resolveText(value, expected: targetType)
          switch operation {
          case "+=":
            guard targetType.isInteger else {
              throw refuse("only an Int state variable can be added to in a summarized loop")
            }
            guard condition == nil else {
              throw refuse(
                "it can't count or add on only some iterations over a collection of unknown size; use a literal range"
              )
            }
            guard !mentionsElement(valueText) else {
              throw refuse(
                "it can't add a value that changes with each element to \(name); TLAPS has no sum over a collection, so use a literal range"
              )
            }
            record(name, .add(valueText))
          case "-=":
            guard targetType.isInteger else {
              throw refuse("only an Int state variable can be subtracted from in a summarized loop")
            }
            guard condition == nil else {
              throw refuse(
                "it can't count or subtract on only some iterations over a collection of unknown size; use a literal range"
              )
            }
            guard !mentionsElement(valueText) else {
              throw refuse(
                "it can't subtract a value that changes with each element from \(name); TLAPS has no sum over a collection, so use a literal range"
              )
            }
            record(name, .add("-(\(valueText))"))
          case "=":
            if mentionsElement(valueText) {
              throw refuse(
                "it assigns \(name) a value that changes from one iteration to the next; the last assignment wins, so use a literal range"
              )
            }
            if targetType == .bool, valueText == "TRUE" || valueText == "FALSE" {
              record(name, .boolSet(valueText == "TRUE", condition))
            } else {
              record(name, .assign(valueText, condition))
            }
          default:
            throw refuse("it only summarizes =, += and -= assignments in a loop")
          }
        case .methodStatement(let base, let method, let arguments, _, _):
          guard environment.stateTypes[base] != nil else {
            throw refuse("the loop must change a state variable")
          }
          guard arguments.count == 1 else {
            throw refuse("it only summarizes insert, remove and append calls with one argument")
          }
          let valueText = try resolveText(arguments[0].value)
          switch method {
          case "insert":
            record(base, .setInsert(valueText, condition))
          case "remove":
            record(base, .setRemove(valueText, condition))
          case "append":
            guard condition == nil else {
              throw refuse(
                "it can't push on only some iterations over a collection of unknown size; push on every iteration, or use a literal range"
              )
            }
            record(base, .append(valueText))
          default:
            throw refuse("it only summarizes insert, remove and append calls in a loop")
          }
        case .branch(let branchCondition, let then, let otherwise, _, _):
          let conditionText = try resolveText(branchCondition, expected: .bool)
          try walk(then, condition: combine(condition, conditionText))
          if !otherwise.isEmpty {
            try walk(otherwise, condition: combine(condition, "~(\(conditionText))"))
          }
        case .block(let inner):
          try walk(inner, condition: condition)
        default:
          throw refuse("write a loop with assignments or insert, remove and append calls")
        }
      }
    }

    try walk(body, condition: nil)
    guard !effects.isEmpty else { return }

    func setImage(_ valueText: String, _ condition: String?) -> String {
      if let condition {
        let filtered = "{ swiftLoopElement \\in \(domainText) : \(condition) }"
        if valueText == "swiftLoopElement" { return filtered }
        return "{ \(valueText) : swiftLoopElement \\in \(filtered) }"
      }
      if valueText == "swiftLoopElement" { return domainText }
      return "{ \(valueText) : swiftLoopElement \\in \(domainText) }"
    }

    for name in effects.keys.sorted() {
      guard environment.stateTypes[name] != nil else { continue }
      var value = environment.state[name]!
      for effect in effects[name]! {
        let oldText = value.contract().tlaText
        let replacement: String
        switch effect {
        case .add(let amount):
          let scale = amount == "1" ? sizeText : "(\(amount)) * (\(sizeText))"
          replacement = "(\(oldText) + \(scale))"
        case .assign(let assigned, let condition):
          let when = condition ?? "\(domainText) /= {}"
          replacement = "(IF \(when) THEN \(assigned) ELSE \(oldText))"
        case .setInsert(let image, let condition):
          let elements = setImage(image, condition)
          replacement = "(\(oldText) \\cup \(elements))"
        case .setRemove(let image, let condition):
          let elements = setImage(image, condition)
          replacement = "(\(oldText) \\ \(elements))"
        case .append(let appended):
          replacement = "(\(oldText) \\o \(sequenceText(appended)))"
        case .boolSet(let flag, let condition):
          let test = condition ?? "TRUE"
          if flag {
            replacement =
              "((\(oldText)) \\/ (\\E swiftLoopElement \\in \(domainText) : \(test)))"
          } else {
            replacement =
              "((\(oldText)) /\\ (\\A swiftLoopElement \\in \(domainText) : ~(\(test))))"
          }
        }
        value = .modelValue(replacement)
      }
      environment.state[name] = value
    }
  }

  private static func compileRecursiveLoop(
    body: [SwiftSourceStatement], variable: String, source: SwiftLoopSource,
    environment: inout Environment, depth: Int, line: Int, column: Int,
    tupleBindings: [(name: String, type: SwiftSourceType)] = []
  ) throws {
    let stateNames = environment.state.keys.sorted()
    let localNames = environment.locals.keys.sorted()
    let indexParameter = "swiftLoopIndex"
    let stateParameters = Dictionary(
      uniqueKeysWithValues: stateNames.map { ($0, "swiftLoopState_\($0)") })
    let localParameters = Dictionary(
      uniqueKeysWithValues: localNames.map { ($0, "swiftLoopLocal_\($0)") })
    var bodyEnvironment = Environment(
      state: Dictionary(
        uniqueKeysWithValues: stateNames.map {
          ($0, SwiftSourceExpr.variable(stateParameters[$0]!))
        }),
      locals: Dictionary(
        uniqueKeysWithValues: localNames.map {
          ($0, SwiftSourceExpr.variable(localParameters[$0]!))
        }),
      localTypes: environment.localTypes, stateTypes: environment.stateTypes,
      mutableVariables: environment.mutableVariables, helpers: environment.helpers,
      enums: environment.enums, structs: environment.structs, classes: environment.classes,
      symmetricValues: environment.symmetricValues, loopBuilder: environment.loopBuilder,
      proofLoops: environment.proofLoops)
    bodyEnvironment.referenceClasses = environment.referenceClasses
    bodyEnvironment.sourceName = environment.sourceName
    bodyEnvironment.loopChecks = environment.loopChecks
    bodyEnvironment.heapVariables = environment.heapVariables
    bodyEnvironment.heapGuards = environment.heapGuards
    bodyEnvironment.didThrow = false
    bodyEnvironment.loopDepth = environment.loopDepth + 1
    bodyEnvironment.controlFlowExit = environment.controlFlowExit
    var initialEnvironment = environment
    let termination: SwiftSourceExpr
    let initialIndex: SwiftSourceExpr
    let nextIndex: SwiftSourceExpr
    var whileTurnLimit: SwiftLoopTurnLimit? = nil
    var postConditionState: [String: SwiftSourceExpr]? = nil
    var postConditionLocals: [String: SwiftSourceExpr]? = nil
    switch source {
    case .range(let lower, let upper, let inclusive):
      initialIndex = try resolve(
        lower, in: &initialEnvironment, line: line, column: column, expected: .int)
      let resolvedUpper = try resolve(
        upper, in: &bodyEnvironment, line: line, column: column, expected: .int)
      termination = .binary(
        inclusive ? ">" : ">=", .variable(indexParameter), resolvedUpper)
      nextIndex = .binary("+", .variable(indexParameter), .integer(1))
      bodyEnvironment.locals[variable] = .variable(indexParameter)
      bodyEnvironment.localTypes[variable] = .int
    case .stride(let from, let to, let through, let by):
      initialIndex = try resolve(
        from, in: &initialEnvironment, line: line, column: column, expected: .int)
      let resolvedTo = try resolve(
        to, in: &bodyEnvironment, line: line, column: column, expected: .int)
      let resolvedBy = try resolve(
        by, in: &bodyEnvironment, line: line, column: column, expected: .int)
      let positive: SwiftSourceExpr =
        through
        ? .binary(">", .variable(indexParameter), resolvedTo)
        : .binary(">=", .variable(indexParameter), resolvedTo)
      let negative: SwiftSourceExpr =
        through
        ? .binary("<", .variable(indexParameter), resolvedTo)
        : .binary("<=", .variable(indexParameter), resolvedTo)
      termination = .choose(
        .binary(">", resolvedBy, .integer(0)), positive, negative)
      nextIndex = .binary("+", .variable(indexParameter), resolvedBy)
      bodyEnvironment.locals[variable] = .variable(indexParameter)
      bodyEnvironment.localTypes[variable] = .int
    case .set(let collection, let elementType):
      let resolvedCollection = try resolve(
        collection, in: &bodyEnvironment, line: line, column: column,
        expected: .set(elementType))
      let sequence = SwiftSourceExpr.collectionClosure(
        operation: .map, base: resolvedCollection, initial: nil, kind: .set,
        parameters: ["swiftSetElement"], body: .variable("swiftSetElement"))
      initialIndex = .integer(1)
      termination = .binary(
        ">", .variable(indexParameter), .collectionCount(sequence, .array))
      nextIndex = .binary("+", .variable(indexParameter), .integer(1))
      bodyEnvironment.locals[variable] = .subscriptAccess(
        sequence, .variable(indexParameter))
      bodyEnvironment.localTypes[variable] = elementType
    case .array(let collection, let elementType),
      .arrayReverse(
        let collection, let elementType):
      let resolvedCollection = try resolve(
        collection, in: &bodyEnvironment, line: line, column: column,
        expected: .array(elementType))
      let reverse: Bool
      if case .arrayReverse = source { reverse = true } else { reverse = false }
      if reverse {
        let outerCollection = try resolve(
          collection, in: &initialEnvironment, line: line, column: column,
          expected: .array(elementType))
        initialIndex = .collectionCount(outerCollection, .array)
        termination = .binary("<", .variable(indexParameter), .integer(1))
        nextIndex = .binary("-", .variable(indexParameter), .integer(1))
      } else {
        initialIndex = .integer(1)
        termination = .binary(
          ">", .variable(indexParameter),
          .collectionCount(resolvedCollection, .array))
        nextIndex = .binary("+", .variable(indexParameter), .integer(1))
      }
      bodyEnvironment.locals[variable] = .subscriptAccess(
        resolvedCollection, .variable(indexParameter))
      bodyEnvironment.localTypes[variable] = elementType
    case .arrayIndices(let collection):
      let resolvedCollection = try resolve(
        collection, in: &bodyEnvironment, line: line, column: column)
      initialIndex = .integer(0)
      termination = .binary(
        ">=", .variable(indexParameter),
        .collectionCount(resolvedCollection, .array))
      nextIndex = .binary("+", .variable(indexParameter), .integer(1))
      bodyEnvironment.locals[variable] = .variable(indexParameter)
      bodyEnvironment.localTypes[variable] = .int
    case .whileLoop(let condition):
      let preCondState = bodyEnvironment.state
      let preCondLocals = bodyEnvironment.locals
      let resolvedCondition = try resolve(
        condition, in: &bodyEnvironment, line: line, column: column, expected: .bool)
      initialIndex = .integer(0)
      termination = .binary("==", resolvedCondition, .boolean(false))
      nextIndex = .binary("+", .variable(indexParameter), .integer(1))
      if bodyEnvironment.state != preCondState || bodyEnvironment.locals != preCondLocals {
        postConditionState = bodyEnvironment.state
        postConditionLocals = bodyEnvironment.locals
      }
      whileTurnLimit = SwiftLoopTurnLimit(
        turns: 10000,
        source: environment.sourceName.isEmpty ? "Swift" : environment.sourceName,
        line: line)
    case .enumerated(let collection, let elementType):
      let resolvedCollection = try resolve(
        collection, in: &bodyEnvironment, line: line, column: column,
        expected: .array(elementType))
      initialIndex = .integer(1)
      termination = .binary(
        ">", .variable(indexParameter),
        .collectionCount(resolvedCollection, .array))
      nextIndex = .binary("+", .variable(indexParameter), .integer(1))
      bodyEnvironment.locals[variable] = .tuple([
        .binary("-", .variable(indexParameter), .integer(1)),
        .subscriptAccess(resolvedCollection, .variable(indexParameter)),
      ])
      bodyEnvironment.localTypes[variable] = .tuple([.int, elementType])
    case .zip(let collections, let elementTypes):
      var resolved: [SwiftSourceExpr] = []
      for (collection, elementType) in zip(collections, elementTypes) {
        resolved.append(
          try resolve(
            collection, in: &bodyEnvironment, line: line, column: column,
            expected: .array(elementType)))
      }
      initialIndex = .integer(1)
      var minimum = SwiftSourceExpr.collectionCount(resolved[0], .array)
      for other in resolved.dropFirst() {
        let count = SwiftSourceExpr.collectionCount(other, .array)
        minimum = .choose(.binary("<=", count, minimum), count, minimum)
      }
      termination = .binary(">", .variable(indexParameter), minimum)
      nextIndex = .binary("+", .variable(indexParameter), .integer(1))
      bodyEnvironment.locals[variable] = .tuple(
        resolved.map { .subscriptAccess($0, .variable(indexParameter)) })
      bodyEnvironment.localTypes[variable] = .tuple(elementTypes)
    case .dictionary(let collection, let keyType, let valueType):
      let resolvedCollection = try resolve(
        collection, in: &bodyEnvironment, line: line, column: column,
        expected: .dictionary(keyType, valueType))
      let keys = SwiftSourceExpr.dictionaryKeys(resolvedCollection)
      let sequence = SwiftSourceExpr.collectionClosure(
        operation: .map, base: keys, initial: nil, kind: .set,
        parameters: ["swiftDictKey"], body: .variable("swiftDictKey"))
      initialIndex = .integer(1)
      termination = .binary(
        ">", .variable(indexParameter), .collectionCount(sequence, .array))
      nextIndex = .binary("+", .variable(indexParameter), .integer(1))
      let key = SwiftSourceExpr.subscriptAccess(sequence, .variable(indexParameter))
      bodyEnvironment.locals[variable] = .tuple([
        key,
        .subscriptAccess(resolvedCollection, key),
      ])
      bodyEnvironment.localTypes[variable] = .tuple([keyType, valueType])
    }
    if !tupleBindings.isEmpty {
      guard let element = bodyEnvironment.locals[variable],
        case .tuple(let types)? = bodyEnvironment.localTypes[variable],
        types.count == tupleBindings.count
      else {
        throw SwiftSourceError(
          "for loop tuple pattern needs \(tupleBindings.count) names", line: line,
          column: column)
      }
      bodyEnvironment.locals.removeValue(forKey: variable)
      bodyEnvironment.localTypes.removeValue(forKey: variable)
      for (index, binding) in tupleBindings.enumerated() {
        bodyEnvironment.locals[binding.name] = .subscriptAccess(
          element, .integer(SwiftSourceInteger(String(index + 1))))
        bodyEnvironment.localTypes[binding.name] = binding.type
      }
    }
    var ignoredGuards: [SwiftSourceExpr] = []
    try compileStatements(
      body, environment: &bodyEnvironment, allowGuards: false, guards: &ignoredGuards,
      depth: depth + 1)
    if bodyEnvironment.didThrow {
      throw SwiftSourceError(
        "throw inside a loop is not supported yet", line: line, column: column)
    }
    var referenced = Set<String>()
    referenced.formUnion(termination.contract().references)
    referenced.formUnion(nextIndex.contract().references)
    let parameterNames = Array(stateParameters.values) + Array(localParameters.values)
    func mentionParameters(in text: String, into set: inout Set<String>) {
      for parameter in parameterNames {
        let pattern = "\\b" + NSRegularExpression.escapedPattern(for: parameter) + "\\b"
        if text.range(of: pattern, options: .regularExpression) != nil {
          set.insert(parameter)
        }
      }
    }
    mentionParameters(in: termination.contract().tlaText, into: &referenced)
    mentionParameters(in: nextIndex.contract().tlaText, into: &referenced)
    for name in stateNames {
      let initial = SwiftSourceExpr.variable(stateParameters[name]!)
      if let post = postConditionState?[name], post != initial {
        let expression = post.contract()
        referenced.formUnion(expression.references)
        mentionParameters(in: expression.tlaText, into: &referenced)
      }
      if bodyEnvironment.state[name]! != initial {
        let expression = bodyEnvironment.state[name]!.contract()
        referenced.formUnion(expression.references)
        mentionParameters(in: expression.tlaText, into: &referenced)
      }
    }
    for name in localNames {
      let initial = SwiftSourceExpr.variable(localParameters[name]!)
      if let post = postConditionLocals?[name], post != initial {
        let expression = post.contract()
        referenced.formUnion(expression.references)
        mentionParameters(in: expression.tlaText, into: &referenced)
      }
      if bodyEnvironment.locals[name]! != initial {
        let expression = bodyEnvironment.locals[name]!.contract()
        referenced.formUnion(expression.references)
        mentionParameters(in: expression.tlaText, into: &referenced)
      }
    }
    if let exitName = environment.controlFlowExit {
      referenced.insert(localParameters[exitName] ?? exitName)
    }
    func isStateChanged(_ name: String) -> Bool {
      let initial = SwiftSourceExpr.variable(stateParameters[name]!)
      return bodyEnvironment.state[name]! != initial
        || (postConditionState?[name].map { $0 != initial } ?? false)
    }
    func isLocalChanged(_ name: String) -> Bool {
      let initial = SwiftSourceExpr.variable(localParameters[name]!)
      return bodyEnvironment.locals[name]! != initial
        || (postConditionLocals?[name].map { $0 != initial } ?? false)
    }
    func carriedStateNames() -> [String] {
      stateNames.filter { name in
        isStateChanged(name) || referenced.contains(stateParameters[name]!)
      }
    }
    func carriedLocalNames() -> [String] {
      localNames.filter { name in
        isLocalChanged(name) || referenced.contains(localParameters[name]!)
      }
    }
    let selectedStateNames = carriedStateNames()
    let selectedLocalNames = carriedLocalNames()
    var carried: [SwiftLoopCarriedVariable] = []
    var terminationValues: [String: ContractExpression] = [:]
    for name in selectedStateNames {
      let parameter = stateParameters[name]!
      let finalValue = bodyEnvironment.state[name]!
      carried.append(
        SwiftLoopCarriedVariable(
          name: name, parameter: parameter, next: finalValue.contract()))
      if let post = postConditionState?[name], post != .variable(parameter) {
        terminationValues[name] = post.contract()
      }
    }
    for name in selectedLocalNames {
      let parameter = localParameters[name]!
      let finalValue = bodyEnvironment.locals[name]!
      carried.append(
        SwiftLoopCarriedVariable(
          name: name, parameter: parameter, next: finalValue.contract()))
      if let post = postConditionLocals?[name], post != .variable(parameter) {
        terminationValues[name] = post.contract()
      }
    }
    var effectiveCarried = carried
    let syntheticDummy: Bool
    if carried.isEmpty {
      if case .whileLoop = source {
        syntheticDummy = true
        effectiveCarried = [
          SwiftLoopCarriedVariable(
            name: "swiftLoopDummy", parameter: "swiftLoopDummy",
            next: ContractExpression(integerLiteral: 0))
        ]
      } else {
        return
      }
    } else {
      syntheticDummy = false
    }
    let loopName = environment.loopBuilder.freshName()
    let definition = SwiftLoopDefinition(
      name: loopName, indexParameter: indexParameter,
      termination: termination.contract(),
      nextIndex: nextIndex.contract(),
      carried: effectiveCarried, exitName: environment.controlFlowExit,
      turnLimit: whileTurnLimit,
      terminationValues: terminationValues.isEmpty ? nil : terminationValues)
    environment.loopBuilder.add(definition.rendered())
    var initialArgumentList =
      [initialIndex.contract().tlaText]
      + selectedStateNames.map { environment.state[$0]!.contract().tlaText }
      + selectedLocalNames.map { environment.locals[$0]!.contract().tlaText }
    if syntheticDummy { initialArgumentList.append("0") }
    let initialArguments = initialArgumentList
    let call = "\(loopName)(\(initialArguments.joined(separator: ", ")))"
    for name in stateNames where isStateChanged(name) {
      environment.state[name] = .modelValue("\(call).\(name)")
    }
    for name in localNames where isLocalChanged(name) {
      environment.locals[name] = .modelValue("\(call).\(name)")
    }
    if let exitName = environment.controlFlowExit, localParameters[exitName] != nil,
      let exitValue = environment.locals[exitName]
    {
      environment.locals[exitName] = .choose(
        .binary(">=", exitValue, .integer(3)), exitValue, .integer(0))
    }
    if whileTurnLimit != nil {
      let field = effectiveCarried.first?.name ?? "swiftLoopDummy"
      environment.loopChecks.append(.modelValue("_TlaSwiftKeep(\(call).\(field))"))
    }
  }

  private static func casePatternCondition(
    _ pattern: SwiftSourceCasePattern, value: SwiftSourceExpr, enumName: String,
    declaration: SwiftSourceEnum, line: Int, column: Int
  ) throws -> (
    condition: SwiftSourceExpr,
    bindings: [(name: String, value: SwiftSourceExpr, type: SwiftSourceType)]
  ) {
    guard declaration.cases.contains(pattern.caseName) else {
      throw SwiftSourceError(
        "enum '\(enumName)' has no case '\(pattern.caseName)'", line: line, column: column)
    }
    let values = enumAssociatedValues(declaration, pattern.caseName)
    if !enumHasAssociatedValues(declaration) {
      guard pattern.bindings.isEmpty else {
        throw SwiftSourceError(
          "enum case '\(pattern.caseName)' has no associated values", line: line, column: column)
      }
      return (
        .binary("==", value, .enumCase(enumName, pattern.caseName)),
        []
      )
    }
    let condition = SwiftSourceExpr.binary(
      "==", .enumTag(value), .string(pattern.caseName))
    if pattern.bindings.isEmpty {
      return (condition, [])
    }
    guard pattern.bindings.count == values.count else {
      throw SwiftSourceError(
        "pattern for '\(pattern.caseName)' needs \(values.count) binding(s), found \(pattern.bindings.count)",
        line: line, column: column)
    }
    var bindings: [(name: String, value: SwiftSourceExpr, type: SwiftSourceType)] = []
    for (index, name) in pattern.bindings.enumerated() {
      guard let name else { continue }
      let field = enumFieldName(values, index)
      bindings.append(
        (name, .enumPayload(value, pattern.caseName, field), values[index].type))
    }
    return (condition, bindings)
  }

  @_optimize(none)
  private static func compileStatements(
    _ statements: [SwiftSourceStatement], environment: inout Environment, allowGuards: Bool,
    guards: inout [SwiftSourceExpr], depth: Int
  ) throws {
    let startingState = environment.state
    for (statementIndex, statement) in statements.enumerated() {
      if environment.didThrow || environment.didExitTry { return }
      switch statement {
      case .asyncLet(_, _, _, let line, let column):
        throw SwiftSourceError(
          "async let is only supported inside an async function", line: line, column: column)
      case .guardCondition(let condition, let line, let column):
        guard allowGuards, environment.state == startingState else {
          throw SwiftSourceError(
            "guard must appear before any other statement at the start of a function",
            line: line, column: column)
        }
        try requireBool(
          condition, role: "guard condition", environment: environment, line: line,
          column: column)
        guards.append(try resolve(condition, in: &environment, line: line, column: column))
      case .guardOptionalBind(let name, let value, let line, let column):
        guard allowGuards, environment.state == startingState else {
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
      case .guardCase(let pattern, let value, let line, let column):
        guard allowGuards, environment.state == startingState else {
          throw SwiftSourceError(
            "guard must appear before any other statement at the start of a function",
            line: line, column: column)
        }
        let valueType = try expressionType(
          value, stateTypes: environment.stateTypes, localTypes: environment.localTypes,
          helpers: environment.helpers, line: line, column: column,
          enums: environment.enums, structs: environment.structs)
        guard case .named(let enumName) = valueType,
          let declaration = environment.enums[enumName]
        else {
          throw SwiftSourceError(
            "guard case requires an enum value, found \(valueType.name)", line: line,
            column: column)
        }
        let (condition, bindings) = try casePatternCondition(
          pattern, value: value, enumName: enumName, declaration: declaration, line: line,
          column: column)
        try requireBool(
          condition, role: "guard condition", environment: environment, line: line,
          column: column)
        guards.append(try resolve(condition, in: &environment, line: line, column: column))
        for binding in bindings {
          guard environment.stateTypes[binding.name] == nil else {
            throw SwiftSourceError(
              "local '\(binding.name)' shadows a state variable", line: line, column: column)
          }
          guard environment.localTypes[binding.name] == nil else {
            throw SwiftSourceError(
              "duplicate local binding '\(binding.name)'", line: line, column: column)
          }
          environment.localTypes[binding.name] = binding.type
          environment.locals[binding.name] = try resolve(
            binding.value, in: &environment, line: line, column: column)
        }
      case .bind(let name, let declaredType, let value, let line, let column):
        guard environment.localTypes[name] == nil else {
          throw SwiftSourceError(
            "duplicate local binding '\(name)'", line: line, column: column)
        }
        if let className = classConstructorName(value, in: environment) {
          if let declaredType, declaredType != .named(className) {
            throw SwiftSourceError(
              "local '\(name)' is declared \(declaredType.name) but assigned \(className)",
              line: line, column: column)
          }
          environment.locals[name] = try allocateClassInstance(
            className, environment: &environment, line: line, column: column)
          environment.localTypes[name] = .named(className)
          continue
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
        let resolvedValue = try resolve(
          value, in: &environment, line: line, column: column,
          expected: declaredType ?? valueType)
        environment.locals[name] = resolvedValue
        if expressionCanTrap(resolvedValue) {
          environment.loopChecks.append(
            .modelValue("_TlaSwiftKeep(\(resolvedValue.contract().tlaText))"))
        }
      case .assign(let name, let operation, let value, let line, let column):
        if name == "_", operation == "=" {
          _ = try resolve(value, in: &environment, line: line, column: column)
          continue
        }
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
        if operation == "=", let className = classConstructorName(value, in: environment),
          case .named(let typeName) = variableType, typeName == className
        {
          let instance = try allocateClassInstance(
            className, environment: &environment, line: line, column: column)
          if isStateVariable {
            environment.state[name] = instance
          } else {
            environment.locals[name] = instance
          }
          continue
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
          guard variableType.isInteger, valueType == variableType else {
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
        let stateBase = environment.stateTypes[base] != nil
        guard let baseType = environment.stateTypes[base] ?? environment.localTypes[base] else {
          throw SwiftSourceError(
            "assignment to undeclared state variable '\(base)'", line: line, column: column)
        }
        let heapClassBase: String?
        if case .named(let typeName) = baseType, environment.referenceClasses.contains(typeName) {
          heapClassBase = typeName
        } else {
          heapClassBase = nil
        }
        if stateBase && heapClassBase == nil && !environment.mutableVariables.contains(base) {
          throw SwiftSourceError(
            "cannot assign to immutable state variable '\(base)'", line: line, column: column)
        }
        var targetType = baseType
        for segment in path {
          while case .optional(let inner) = targetType { targetType = inner }
          switch targetType {
          case .named(let typeName):
            guard let declaration = structDeclaration(named: typeName, in: environment.structs),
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
          guard targetType.isInteger, valueType == targetType else {
            throw SwiftSourceError(
              "operator '\(operation)' requires Int operands, found \(targetType.name) and \(valueType.name)",
              line: line, column: column)
          }
        }
        func updatedPathExpression(
          _ container: SwiftSourceExpr, _ type: SwiftSourceType, _ segments: [String],
          _ value: SwiftSourceExpr
        ) -> SwiftSourceExpr? {
          guard let head = segments.first else { return value }
          var fieldType = type
          while case .optional(let inner) = fieldType { fieldType = inner }
          guard case .named(let typeName) = fieldType,
            let declaration = structDeclaration(named: typeName, in: environment.structs),
            let field = declaration.fields.first(where: { $0.name == head })
          else { return nil }
          let rest = Array(segments.dropFirst())
          if rest.isEmpty {
            return .update(container, [head], value)
          }
          let fieldValue = SwiftSourceExpr.member(container, head)
          let newValue: SwiftSourceExpr
          if case .optional = field.type {
            guard
              let nested = updatedPathExpression(
                .forceUnwrap(fieldValue), field.type, rest, value)
            else { return nil }
            newValue = nested
          } else {
            guard let nested = updatedPathExpression(fieldValue, field.type, rest, value)
            else { return nil }
            newValue = nested
          }
          if case .optional = field.type {
            return .choose(
              .binary("!=", fieldValue, .modelValue("Null")),
              .update(container, [head], newValue), container)
          }
          return .update(container, [head], newValue)
        }
        func readPathExpression(
          _ container: SwiftSourceExpr, _ type: SwiftSourceType, _ segments: [String]
        ) -> SwiftSourceExpr? {
          var current = container
          var currentType = type
          for segment in segments {
            if case .optional(let inner) = currentType {
              current = .forceUnwrap(current)
              currentType = inner
            }
            guard case .named(let typeName) = currentType,
              let declaration = structDeclaration(named: typeName, in: environment.structs),
              let field = declaration.fields.first(where: { $0.name == segment })
            else { return nil }
            current = .member(current, segment)
            currentType = field.type
          }
          return current
        }
        if operation == "=", case .optional(.named(let className)) = targetType,
          let constructorClass = classConstructorName(value, in: environment),
          constructorClass == className
        {
          let instance = try allocateClassInstance(
            className, environment: &environment, line: line, column: column)
          if stateBase,
            let updated = updatedPathExpression(
              environment.state[base]!, baseType, path, instance)
          {
            environment.state[base] = updated
            continue
          }
          if !stateBase,
            let updated = updatedPathExpression(
              environment.locals[base]!, baseType, path, instance)
          {
            environment.locals[base] = updated
            continue
          }
        }
        var heapClassName: String?
        var heapPrefix: [String] = []
        var heapSuffix: [String] = []
        if case .named(let className) = baseType,
          environment.referenceClasses.contains(className)
        {
          heapClassName = className
          heapSuffix = path
        } else {
          var scanType = baseType
          for (index, segment) in path.enumerated() {
            while case .optional(let inner) = scanType { scanType = inner }
            if case .named(let typeName) = scanType,
              environment.referenceClasses.contains(typeName)
            {
              heapClassName = typeName
              heapPrefix = Array(path.prefix(index))
              heapSuffix = Array(path.dropFirst(index))
              break
            }
            if case .named(let typeName) = scanType,
              let declaration = structDeclaration(named: typeName, in: environment.structs),
              let field = declaration.fields.first(where: { $0.name == segment })
            {
              scanType = field.type
            } else {
              break
            }
          }
        }
        let observerPath = heapClassName == nil ? path : heapSuffix
        let directObservedField: SwiftSourceClassField? = {
          guard !environment.isApplyingObserver, observerPath.count == 1,
            let fieldName = observerPath.first,
            case .named(let typeName) = baseType, let declaration = environment.classes[typeName]
          else { return nil }
          return declaration.fields.first(where: { $0.name == fieldName })
        }()
        if let className = heapClassName,
          let heapName = environment.heapVariables[className]
        {
          var idExpression = environment.locals[base] ?? environment.state[base]!
          for segment in heapPrefix { idExpression = .member(idExpression, segment) }
          let observedField = directObservedField
          func runObserver(_ statements: [SwiftSourceStatement]) throws {
            guard !statements.isEmpty else { return }
            var observerEnvironment = environment
            observerEnvironment.isApplyingObserver = true
            observerEnvironment.locals["self"] = idExpression
            observerEnvironment.localTypes["self"] = .named(className)
            var ignored: [SwiftSourceExpr] = []
            try compileStatements(
              statements, environment: &observerEnvironment, allowGuards: false,
              guards: &ignored, depth: 1)
            environment.state = observerEnvironment.state
          }
          if let observedField { try runObserver(observedField.willSet) }
          guard let heapValue = environment.state[heapName] else {
            throw SwiftSourceError("unknown class heap '\(heapName)'", line: line, column: column)
          }
          var existing = SwiftSourceExpr.subscriptAccess(heapValue, idExpression)
          for segment in heapSuffix { existing = .member(existing, segment) }
          let rhs: SwiftSourceExpr
          if operation == "=" {
            rhs = try resolve(
              value, in: &environment, line: line, column: column, expected: targetType)
          } else {
            let resolvedValue = try resolve(
              value, in: &environment, line: line, column: column, expected: targetType)
            rhs = .binary(String(operation.dropLast()), existing, resolvedValue)
          }
          environment.state[heapName] = .mapUpdate(heapValue, idExpression, heapSuffix, rhs)
          if let observedField { try runObserver(observedField.didSet) }
        } else if stateBase {
          func runLegacyObserver(_ statements: [SwiftSourceStatement]) throws {
            guard !statements.isEmpty else { return }
            var observed: [SwiftSourceExpr] = []
            let saved = environment.isApplyingObserver
            environment.isApplyingObserver = true
            defer { environment.isApplyingObserver = saved }
            try compileStatements(
              replacingSelf(statements, with: base), environment: &environment,
              allowGuards: false, guards: &observed, depth: 1)
          }
          if let directObservedField { try runLegacyObserver(directObservedField.willSet) }
          let rhs: SwiftSourceExpr
          if operation == "=" {
            rhs = try resolve(
              value, in: &environment, line: line, column: column, expected: targetType)
          } else {
            let existing = readPathExpression(environment.state[base]!, baseType, path)!
            let resolvedValue = try resolve(
              value, in: &environment, line: line, column: column, expected: targetType)
            rhs = .binary(String(operation.dropLast()), existing, resolvedValue)
          }
          environment.state[base] =
            updatedPathExpression(
              environment.state[base]!, baseType, path, rhs)
            ?? .update(environment.state[base]!, path, rhs)
          if let directObservedField { try runLegacyObserver(directObservedField.didSet) }
        } else {
          guard let localValue = environment.locals[base] else {
            throw SwiftSourceError(
              "assignment to undeclared state variable '\(base)'", line: line, column: column)
          }
          let rhs: SwiftSourceExpr
          if operation == "=" {
            rhs = try resolve(
              value, in: &environment, line: line, column: column, expected: targetType)
          } else {
            var existing = localValue
            for segment in path { existing = .member(existing, segment) }
            let resolvedValue = try resolve(
              value, in: &environment, line: line, column: column, expected: targetType)
            rhs = .binary(String(operation.dropLast()), existing, resolvedValue)
          }
          environment.locals[base] = .update(localValue, path, rhs)
        }
      case .assignSubscript(
        let base, let index, let operation, let value, let line, let column):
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
          guard indexType.isInteger else {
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
            guard elementType.isInteger, valueType == elementType else {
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
            guard valueType.isInteger, assignedType == valueType else {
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
      case .fieldSubscriptStatement(
        let base, let path, let index, let operation, let value, let line, let column):
        guard let baseType = environment.stateTypes[base] ?? environment.localTypes[base] else {
          throw SwiftSourceError(
            "assignment to undeclared state variable '\(base)'", line: line, column: column)
        }
        var fieldType = baseType
        for segment in path {
          guard case .named(let typeName) = fieldType,
            let declaration = structDeclaration(named: typeName, in: environment.structs),
            let field = declaration.fields.first(where: { $0.name == segment })
          else {
            throw SwiftSourceError(
              "type \(fieldType.name) has no field '\(segment)'", line: line, column: column)
          }
          fieldType = field.type
        }
        let recordValue: SwiftSourceExpr
        if let stateValue = environment.state[base] {
          recordValue = stateValue
        } else if let localValue = environment.locals[base] {
          recordValue = localValue
        } else {
          throw SwiftSourceError(
            "assignment to undeclared state variable '\(base)'", line: line, column: column)
        }
        let selected = path.reduce(recordValue) { value, field in
          SwiftSourceExpr.member(value, field)
        }
        let updated: SwiftSourceExpr
        switch fieldType {
        case .array(let elementType):
          let indexType = try expressionType(
            index, stateTypes: environment.stateTypes, localTypes: environment.localTypes,
            helpers: environment.helpers, line: line, column: column,
            enums: environment.enums, structs: environment.structs, expected: .int)
          guard indexType.isInteger else {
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
            guard elementType.isInteger, valueType == elementType else {
              throw SwiftSourceError(
                "operator '\(operation)' requires Int operands, found \(elementType.name) and \(valueType.name)",
                line: line, column: column)
            }
          }
          let resolvedIndex = try resolve(
            index, in: &environment, line: line, column: column, expected: .int)
          let resolvedValue = try resolve(
            value, in: &environment, line: line, column: column, expected: elementType)
          let rhs: SwiftSourceExpr
          if operation == "=" {
            rhs = resolvedValue
          } else {
            let existing = SwiftSourceExpr.subscriptAccess(selected, resolvedIndex)
            rhs = .binary(String(operation.dropLast()), existing, resolvedValue)
          }
          updated = .arrayUpdate(selected, resolvedIndex, rhs)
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
            guard valueType.isInteger, assignedType == valueType else {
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
            let existing = SwiftSourceExpr.subscriptAccess(selected, resolvedIndex)
            rhs = .binary(String(operation.dropLast()), existing, resolvedValue)
          }
          updated = .dictionaryUpdate(selected, resolvedIndex, rhs)
        default:
          throw SwiftSourceError(
            "subscript assignment requires an array or dictionary, found \(fieldType.name)",
            line: line, column: column)
        }
        if environment.stateTypes[base] != nil {
          environment.state[base] = .update(recordValue, path, updated)
        } else {
          environment.locals[base] = .update(recordValue, path, updated)
        }
      case .methodStatement(
        let base, let method, let arguments, let line, let column):
        if base.lowercased().contains("log"),
          ["info", "debug", "warning", "error", "log", "notice", "trace", "print"].contains(method)
        {
          continue
        }
        guard let baseType = environment.stateTypes[base] ?? environment.localTypes[base] else {
          throw SwiftSourceError(
            "assignment to undeclared state variable '\(base)'", line: line, column: column)
        }
        let isHeapBase: Bool
        if case .named(let typeName) = baseType, environment.referenceClasses.contains(typeName) {
          isHeapBase = true
        } else {
          isHeapBase = false
        }
        if !isHeapBase && environment.stateTypes[base] != nil
          && !environment.mutableVariables.contains(base)
        {
          throw SwiftSourceError(
            "cannot assign to immutable state variable '\(base)'", line: line, column: column)
        }
        if let protocolName = existentialProtocolName(baseType) {
          let conformers = protocolConformers(
            protocolName, classes: environment.classes, structs: environment.structs)
          var branches: [(condition: SwiftSourceExpr, state: [String: SwiftSourceExpr])] = []
          for conformer in conformers {
            guard let declaration = environment.classes[conformer],
              let classMethod = declaration.methods.first(where: { $0.name == method })
            else { continue }
            var branch = environment
            if case .record(let fields)? = branch.state[base] {
              branch.state[base] = .record(fields.filter { $0.name != "tag" })
            }
            branch.stateTypes[base] = .named(conformer)
            branch.referenceClasses.remove(conformer)
            try inlineClassMethod(
              classMethod, instance: base, arguments: arguments, environment: &branch,
              line: line, column: column)
            if case .record(var fields)? = branch.state[base] {
              if !fields.contains(where: { $0.name == "tag" }) {
                fields.insert(
                  SwiftSourceRecordField(name: "tag", value: .string(conformer)), at: 0)
              }
              branch.state[base] = .record(fields)
            }
            let condition = SwiftSourceExpr.binary(
              "==", .member(.variable(base), "tag"), .string(conformer))
            branches.append((condition, branch.state))
          }
          guard !branches.isEmpty else {
            throw SwiftSourceError(
              "no conforming class implements method '\(method)'", line: line, column: column)
          }
          for name in environment.stateTypes.keys {
            var value = environment.state[name]!
            for branch in branches.reversed() {
              let thenValue = branch.state[name]!
              if thenValue != value {
                value = .choose(branch.condition, thenValue, value)
              }
            }
            environment.state[name] = value
          }
          break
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
        let baseIsState = environment.stateTypes[base] != nil
        func currentBase() -> SwiftSourceExpr {
          baseIsState ? environment.state[base]! : environment.locals[base]!
        }
        func storeBase(_ value: SwiftSourceExpr) {
          if baseIsState {
            environment.state[base] = value
          } else {
            environment.locals[base] = value
          }
        }
        switch baseType {
        case .array(let elementType):
          switch method {
          case "append":
            if arguments.count == 1, arguments[0].label == "contentsOf" {
              let argumentType = try expressionType(
                arguments[0].value, stateTypes: environment.stateTypes,
                localTypes: environment.localTypes, helpers: environment.helpers, line: line,
                column: column, enums: environment.enums, structs: environment.structs,
                expected: .array(elementType))
              guard argumentType == .array(elementType) else {
                throw SwiftSourceError(
                  "append(contentsOf:) expects [\(elementType.name)], found \(argumentType.name)",
                  line: line, column: column)
              }
              let resolved = try resolve(
                arguments[0].value, in: &environment, line: line, column: column,
                expected: .array(elementType))
              storeBase(.arrayConcat(currentBase(), resolved))
            } else {
              let argument = try singleArgument(expected: elementType)
              storeBase(.arrayAppend(currentBase(), argument))
            }
          case "remove", "removeAt":
            guard arguments.count == 1,
              let indexArgument = arguments.first(where: { $0.label == "at" }) ?? arguments.first
            else {
              throw SwiftSourceError(
                "method 'remove' takes an 'at' index", line: line, column: column)
            }
            let indexType = try expressionType(
              indexArgument.value, stateTypes: environment.stateTypes,
              localTypes: environment.localTypes, helpers: environment.helpers, line: line,
              column: column, enums: environment.enums, structs: environment.structs,
              expected: .int)
            guard indexType.isInteger else {
              throw SwiftSourceError(
                "remove index must be Int, found \(indexType.name)", line: line, column: column)
            }
            let resolvedIndex = try resolve(
              indexArgument.value, in: &environment, line: line, column: column, expected: .int)
            storeBase(.arrayRemoveAt(currentBase(), resolvedIndex))
          case "swapAt":
            guard arguments.count == 2 else {
              throw SwiftSourceError(
                "swapAt takes 2 indices", line: line, column: column)
            }
            var indices: [SwiftSourceExpr] = []
            for argument in arguments {
              let type = try expressionType(
                argument.value, stateTypes: environment.stateTypes,
                localTypes: environment.localTypes, helpers: environment.helpers, line: line,
                column: column, enums: environment.enums, structs: environment.structs,
                expected: .int)
              guard type.isInteger else {
                throw SwiftSourceError(
                  "swapAt index must be Int, found \(type.name)", line: line, column: column)
              }
              indices.append(
                try resolve(
                  argument.value, in: &environment, line: line, column: column, expected: .int))
            }
            let old = currentBase()
            let first = SwiftSourceExpr.subscriptAccess(
              old, .binary("+", indices[0], .integer(1)))
            let second = SwiftSourceExpr.subscriptAccess(
              old, .binary("+", indices[1], .integer(1)))
            let updated = SwiftSourceExpr.arrayUpdate(
              old, indices[0], second)
            storeBase(.arrayUpdate(updated, indices[1], first))
          case "popLast":
            guard arguments.isEmpty else {
              throw SwiftSourceError(
                "method 'popLast' takes no arguments", line: line, column: column)
            }
            storeBase(.arrayDropLast(currentBase()))
          case "insert":
            guard arguments.count == 2,
              let atArgument = arguments.first(where: { $0.label == "at" }),
              let valueArgument =
                arguments.first(where: { $0.label == nil })
                ?? arguments.first(where: { $0.label != "at" })
            else {
              throw SwiftSourceError(
                "method 'insert' takes a value and an 'at' index", line: line, column: column)
            }
            let valueType = try expressionType(
              valueArgument.value, stateTypes: environment.stateTypes,
              localTypes: environment.localTypes, helpers: environment.helpers, line: line,
              column: column, enums: environment.enums, structs: environment.structs,
              expected: elementType)
            guard isAssignable(valueType, to: elementType) else {
              throw SwiftSourceError(
                "argument for 'insert' has type \(valueType.name), expected \(elementType.name)",
                line: line, column: column)
            }
            let indexType = try expressionType(
              atArgument.value, stateTypes: environment.stateTypes,
              localTypes: environment.localTypes, helpers: environment.helpers, line: line,
              column: column, enums: environment.enums, structs: environment.structs,
              expected: .int)
            guard indexType.isInteger else {
              throw SwiftSourceError(
                "insert index must be Int, found \(indexType.name)", line: line, column: column)
            }
            let resolvedValue = try resolve(
              valueArgument.value, in: &environment, line: line, column: column,
              expected: elementType)
            let resolvedIndex = try resolve(
              atArgument.value, in: &environment, line: line, column: column, expected: .int)
            storeBase(.arrayInsertAt(currentBase(), resolvedIndex, resolvedValue))
          case "removeFirst":
            guard arguments.isEmpty else {
              throw SwiftSourceError(
                "method '\(method)' takes no arguments", line: line, column: column)
            }
            storeBase(.arrayTail(currentBase()))
          case "removeLast":
            guard arguments.isEmpty else {
              throw SwiftSourceError(
                "method '\(method)' takes no arguments", line: line, column: column)
            }
            storeBase(.arrayDropLast(currentBase()))
          case "removeAll":
            if arguments.isEmpty {
              storeBase(.arrayLiteral([]))
              break
            }
            guard arguments.count == 1,
              case .closure(let parameters, let body) = arguments[0].value
            else {
              throw SwiftSourceError(
                "method 'removeAll' takes a closure", line: line, column: column)
            }
            let predicate = SwiftSourceExpr.closure(
              parameters: parameters, body: .not(body))
            let filtered = SwiftSourceExpr.methodCall(
              .variable(base), "filter",
              [SwiftSourceCallArgument(label: nil, value: predicate)])
            storeBase(
              try resolve(filtered, in: &environment, line: line, column: column))
          default:
            throw SwiftSourceError(
              "array has no mutating method '\(method)'", line: line, column: column)
          }
        case .set(let elementType):
          switch method {
          case "insert":
            let argument = try singleArgument(expected: elementType)
            storeBase(.setInsert(currentBase(), argument))
          case "remove":
            let argument = try singleArgument(expected: elementType)
            storeBase(.setRemove(currentBase(), argument))
          case "update":
            guard arguments.count == 1,
              arguments[0].label == "with" || arguments[0].label == nil
            else {
              throw SwiftSourceError(
                "method 'update' takes a 'with:' argument", line: line, column: column)
            }
            let argument = arguments[0].value
            let argumentType = try expressionType(
              argument, stateTypes: environment.stateTypes, localTypes: environment.localTypes,
              helpers: environment.helpers, line: line, column: column,
              enums: environment.enums, structs: environment.structs, expected: elementType)
            guard isAssignable(argumentType, to: elementType) else {
              throw SwiftSourceError(
                "argument for 'update' has type \(argumentType.name), expected \(elementType.name)",
                line: line, column: column)
            }
            let resolved = try resolve(
              argument, in: &environment, line: line, column: column, expected: elementType)
            storeBase(.setInsert(currentBase(), resolved))
          case "formUnion":
            let argument = try singleArgument(expected: .set(elementType))
            storeBase(.setUnion(currentBase(), argument))
          case "formIntersection":
            let argument = try singleArgument(expected: .set(elementType))
            storeBase(.setIntersection(currentBase(), argument))
          case "subtract":
            let argument = try singleArgument(expected: .set(elementType))
            storeBase(.setSubtracting(currentBase(), argument))
          case "formSymmetricDifference":
            let argument = try singleArgument(expected: .set(elementType))
            let old = currentBase()
            storeBase(.setUnion(.setSubtracting(old, argument), .setSubtracting(argument, old)))
          default:
            throw SwiftSourceError(
              "set has no mutating method '\(method)'", line: line, column: column)
          }
        case .dictionary(let keyType, let valueType):
          switch method {
          case "updateValue":
            guard arguments.count == 2,
              let keyArgument = arguments.first(where: { $0.label == "forKey" }),
              let valueArgument = arguments.first(where: { $0.label == nil })
            else {
              throw SwiftSourceError(
                "method 'updateValue' takes a value and a 'forKey:' argument",
                line: line, column: column)
            }
            let valueTypeActual = try expressionType(
              valueArgument.value, stateTypes: environment.stateTypes,
              localTypes: environment.localTypes, helpers: environment.helpers, line: line,
              column: column, enums: environment.enums, structs: environment.structs,
              expected: valueType)
            guard isAssignable(valueTypeActual, to: valueType) else {
              throw SwiftSourceError(
                "argument for 'updateValue' has type \(valueTypeActual.name), expected \(valueType.name)",
                line: line, column: column)
            }
            let keyTypeActual = try expressionType(
              keyArgument.value, stateTypes: environment.stateTypes,
              localTypes: environment.localTypes, helpers: environment.helpers, line: line,
              column: column, enums: environment.enums, structs: environment.structs,
              expected: keyType)
            guard isAssignable(keyTypeActual, to: keyType) else {
              throw SwiftSourceError(
                "key for 'updateValue' has type \(keyTypeActual.name), expected \(keyType.name)",
                line: line, column: column)
            }
            let resolvedValue = try resolve(
              valueArgument.value, in: &environment, line: line, column: column,
              expected: valueType)
            let resolvedKey = try resolve(
              keyArgument.value, in: &environment, line: line, column: column, expected: keyType)
            storeBase(.dictionaryUpdate(currentBase(), resolvedKey, resolvedValue))
          case "removeValue":
            guard arguments.count == 1,
              let keyArgument = arguments.first,
              keyArgument.label == "forKey"
            else {
              throw SwiftSourceError(
                "method 'removeValue' takes a 'forKey:' argument", line: line, column: column)
            }
            let keyTypeActual = try expressionType(
              keyArgument.value, stateTypes: environment.stateTypes,
              localTypes: environment.localTypes, helpers: environment.helpers, line: line,
              column: column, enums: environment.enums, structs: environment.structs,
              expected: keyType)
            guard isAssignable(keyTypeActual, to: keyType) else {
              throw SwiftSourceError(
                "key for 'removeValue' has type \(keyTypeActual.name), expected \(keyType.name)",
                line: line, column: column)
            }
            let resolvedKey = try resolve(
              keyArgument.value, in: &environment, line: line, column: column, expected: keyType)
            storeBase(.dictionaryRemove(currentBase(), resolvedKey))
          default:
            throw SwiftSourceError(
              "dictionary has no mutating method '\(method)'", line: line, column: column)
          }
        case .named(let typeName):
          if let declaration = environment.classes[typeName],
            environment.referenceClasses.contains(typeName),
            let classMethod = declaration.methods.first(where: { $0.name == method })
          {
            let instanceValue = environment.locals[base] ?? environment.state[base]!
            try inlineHeapClassMethod(
              classMethod, className: typeName, instance: instanceValue,
              arguments: arguments, environment: &environment, line: line, column: column)
            break
          }
          let methodKey: String? = {
            if environment.helpers["\(typeName).\(method)"] != nil {
              return "\(typeName).\(method)"
            }
            if let (genericBase, _) = parseGenericName(typeName),
              environment.helpers["\(genericBase).\(method)"] != nil
            {
              return "\(genericBase).\(method)"
            }
            return nil
          }()
          if let methodKey, let methodFunction = environment.helpers[methodKey] {
            try inlineClassMethod(
              methodFunction, instance: base, arguments: arguments, environment: &environment,
              line: line, column: column)
            break
          }
          guard let declaration = environment.classes[typeName],
            let classMethod = declaration.methods.first(where: { $0.name == method })
          else {
            throw SwiftSourceError(
              "type \(baseType.name) has no mutating method '\(method)'", line: line,
              column: column)
          }
          if environment.referenceClasses.contains(typeName) {
            let instanceValue = environment.locals[base] ?? environment.state[base]!
            try inlineHeapClassMethod(
              classMethod, className: typeName, instance: instanceValue,
              arguments: arguments, environment: &environment, line: line, column: column)
          } else {
            try inlineClassMethod(
              classMethod, instance: base, arguments: arguments, environment: &environment,
              line: line, column: column)
          }
        default:
          throw SwiftSourceError(
            "type \(baseType.name) has no mutating method '\(method)'", line: line,
            column: column)
        }
      case .fieldMethodStatement(
        let base, let path, let method, let arguments, let line, let column):
        guard let baseType = environment.stateTypes[base] ?? environment.localTypes[base] else {
          throw SwiftSourceError(
            "assignment to undeclared state variable '\(base)'", line: line, column: column)
        }
        guard case .named(let typeName) = baseType,
          structDeclaration(named: typeName, in: environment.structs) != nil
        else {
          throw SwiftSourceError(
            "type \(baseType.name) has no mutating method '\(method)'", line: line,
            column: column)
        }
        var currentType: SwiftSourceType = .named(typeName)
        var index = 0
        for part in path {
          guard case .named(let innerName) = currentType,
            let inner = structDeclaration(named: innerName, in: environment.structs),
            let field = inner.fields.first(where: { $0.name == part })
          else {
            throw SwiftSourceError(
              "type \(currentType.name) has no field '\(part)'", line: line, column: column)
          }
          currentType = field.type
          index += 1
        }
        let recordValue: SwiftSourceExpr
        if let stateValue = environment.state[base] {
          recordValue = stateValue
        } else if let localValue = environment.locals[base] {
          recordValue = localValue
        } else {
          throw SwiftSourceError(
            "unknown variable '\(base)'; declare it with var or let, or fix the spelling",
            line: line, column: column)
        }
        let selected = path.reduce(recordValue) { value, field in
          SwiftSourceExpr.member(value, field)
        }
        let updated: SwiftSourceExpr
        switch currentType {
        case .array(let elementType):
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
          case "remove":
            guard arguments.count == 1,
              let indexArgument = arguments.first(where: { $0.label == "at" }) ?? arguments.first
            else {
              throw SwiftSourceError(
                "method 'remove' takes an 'at' index", line: line, column: column)
            }
            let indexType = try expressionType(
              indexArgument.value, stateTypes: environment.stateTypes,
              localTypes: environment.localTypes, helpers: environment.helpers, line: line,
              column: column, enums: environment.enums, structs: environment.structs,
              expected: .int)
            guard indexType.isInteger else {
              throw SwiftSourceError(
                "remove index must be Int, found \(indexType.name)", line: line, column: column)
            }
            let resolvedIndex = try resolve(
              indexArgument.value, in: &environment, line: line, column: column, expected: .int)
            updated = .arrayRemoveAt(selected, resolvedIndex)
          case "insert":
            guard arguments.count == 2,
              let atArgument = arguments.first(where: { $0.label == "at" }),
              let valueArgument =
                arguments.first(where: { $0.label == nil })
                ?? arguments.first(where: { $0.label != "at" })
            else {
              throw SwiftSourceError(
                "method 'insert' takes a value and an 'at' index", line: line, column: column)
            }
            let valueType = try expressionType(
              valueArgument.value, stateTypes: environment.stateTypes,
              localTypes: environment.localTypes, helpers: environment.helpers, line: line,
              column: column, enums: environment.enums, structs: environment.structs,
              expected: elementType)
            guard isAssignable(valueType, to: elementType) else {
              throw SwiftSourceError(
                "argument for 'insert' has type \(valueType.name), expected \(elementType.name)",
                line: line, column: column)
            }
            let resolvedValue = try resolve(
              valueArgument.value, in: &environment, line: line, column: column,
              expected: elementType)
            let resolvedIndex = try resolve(
              atArgument.value, in: &environment, line: line, column: column, expected: .int)
            updated = .arrayInsertAt(selected, resolvedIndex, resolvedValue)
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
          case "removeAll":
            if arguments.isEmpty {
              updated = .arrayLiteral([])
              break
            }
            guard arguments.count == 1,
              case .closure(let parameters, let body) = arguments[0].value
            else {
              throw SwiftSourceError(
                "method 'removeAll' takes a closure", line: line, column: column)
            }
            let predicate = SwiftSourceExpr.closure(parameters: parameters, body: .not(body))
            updated = try resolve(
              .methodCall(
                selected, "filter",
                [SwiftSourceCallArgument(label: nil, value: predicate)]),
              in: &environment, line: line, column: column, expected: currentType)
          default:
            throw SwiftSourceError(
              "array has no mutating method '\(method)'", line: line, column: column)
          }
        case .set(let elementType):
          switch method {
          case "insert", "remove":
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
            updated =
              method == "insert" ? .setInsert(selected, resolved) : .setRemove(selected, resolved)
          case "update":
            guard arguments.count == 1,
              arguments[0].label == "with" || arguments[0].label == nil
            else {
              throw SwiftSourceError(
                "method 'update' takes a 'with:' argument", line: line, column: column)
            }
            let argument = arguments[0].value
            let argumentType = try expressionType(
              argument, stateTypes: environment.stateTypes, localTypes: environment.localTypes,
              helpers: environment.helpers, line: line, column: column,
              enums: environment.enums, structs: environment.structs, expected: elementType)
            guard isAssignable(argumentType, to: elementType) else {
              throw SwiftSourceError(
                "argument for 'update' has type \(argumentType.name), expected \(elementType.name)",
                line: line, column: column)
            }
            let resolved = try resolve(
              argument, in: &environment, line: line, column: column, expected: elementType)
            updated = .setInsert(selected, resolved)
          case "formUnion", "formIntersection", "subtract", "formSymmetricDifference":
            guard arguments.count == 1 else {
              throw SwiftSourceError(
                "method '\(method)' takes 1 argument, found \(arguments.count)", line: line,
                column: column)
            }
            let argument = arguments[0].value
            let argumentType = try expressionType(
              argument, stateTypes: environment.stateTypes, localTypes: environment.localTypes,
              helpers: environment.helpers, line: line, column: column,
              enums: environment.enums, structs: environment.structs,
              expected: .set(elementType))
            guard isAssignable(argumentType, to: .set(elementType)) else {
              throw SwiftSourceError(
                "argument for '\(method)' has type \(argumentType.name), expected Set<\(elementType.name)>",
                line: line, column: column)
            }
            let resolved = try resolve(
              argument, in: &environment, line: line, column: column,
              expected: .set(elementType))
            switch method {
            case "formUnion": updated = .setUnion(selected, resolved)
            case "formIntersection": updated = .setIntersection(selected, resolved)
            case "subtract": updated = .setSubtracting(selected, resolved)
            default:
              updated = .setUnion(
                .setSubtracting(selected, resolved), .setSubtracting(resolved, selected))
            }
          case "removeAll":
            guard arguments.isEmpty else {
              throw SwiftSourceError(
                "method '\(method)' takes no arguments", line: line, column: column)
            }
            updated = .setLiteral([])
          default:
            throw SwiftSourceError(
              "set has no mutating method '\(method)'", line: line, column: column)
          }
        case .dictionary(let keyType, let valueType):
          switch method {
          case "updateValue":
            guard arguments.count == 2,
              let keyArgument = arguments.first(where: { $0.label == "forKey" }),
              let valueArgument = arguments.first(where: { $0.label == nil })
            else {
              throw SwiftSourceError(
                "method 'updateValue' takes a value and a 'forKey:' argument",
                line: line, column: column)
            }
            let valueTypeActual = try expressionType(
              valueArgument.value, stateTypes: environment.stateTypes,
              localTypes: environment.localTypes, helpers: environment.helpers, line: line,
              column: column, enums: environment.enums, structs: environment.structs,
              expected: valueType)
            guard isAssignable(valueTypeActual, to: valueType) else {
              throw SwiftSourceError(
                "argument for 'updateValue' has type \(valueTypeActual.name), expected \(valueType.name)",
                line: line, column: column)
            }
            let keyTypeActual = try expressionType(
              keyArgument.value, stateTypes: environment.stateTypes,
              localTypes: environment.localTypes, helpers: environment.helpers, line: line,
              column: column, enums: environment.enums, structs: environment.structs,
              expected: keyType)
            guard isAssignable(keyTypeActual, to: keyType) else {
              throw SwiftSourceError(
                "key for 'updateValue' has type \(keyTypeActual.name), expected \(keyType.name)",
                line: line, column: column)
            }
            let resolvedValue = try resolve(
              valueArgument.value, in: &environment, line: line, column: column,
              expected: valueType)
            let resolvedKey = try resolve(
              keyArgument.value, in: &environment, line: line, column: column, expected: keyType)
            updated = .dictionaryUpdate(selected, resolvedKey, resolvedValue)
          case "removeValue":
            guard arguments.count == 1,
              let keyArgument = arguments.first,
              keyArgument.label == "forKey"
            else {
              throw SwiftSourceError(
                "method 'removeValue' takes a 'forKey:' argument", line: line, column: column)
            }
            let keyTypeActual = try expressionType(
              keyArgument.value, stateTypes: environment.stateTypes,
              localTypes: environment.localTypes, helpers: environment.helpers, line: line,
              column: column, enums: environment.enums, structs: environment.structs,
              expected: keyType)
            guard isAssignable(keyTypeActual, to: keyType) else {
              throw SwiftSourceError(
                "key for 'removeValue' has type \(keyTypeActual.name), expected \(keyType.name)",
                line: line, column: column)
            }
            let resolvedKey = try resolve(
              keyArgument.value, in: &environment, line: line, column: column, expected: keyType)
            updated = .dictionaryRemove(selected, resolvedKey)
          default:
            throw SwiftSourceError(
              "dictionary has no mutating method '\(method)'", line: line, column: column)
          }
        default:
          throw SwiftSourceError(
            "type \(currentType.name) has no mutating method '\(method)'", line: line,
            column: column)
        }
        if environment.state[base] != nil {
          environment.state[base] = .update(recordValue, path, updated)
        } else {
          environment.locals[base] = .update(recordValue, path, updated)
        }
      case .branch(
        let condition, let thenStatements, let otherwiseStatements, let line, let column):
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
        let thenEnds = thenEnvironment.didThrow || thenEnvironment.didExitTry
        let elseEnds = elseEnvironment.didThrow || elseEnvironment.didExitTry
        if thenEnds != elseEnds {
          let thenEndsBranch = thenEnds
          var continuing = thenEndsBranch ? elseEnvironment : thenEnvironment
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
            then: thenEndsBranch ? thenEnvironment : continuing,
            otherwise: thenEndsBranch ? continuing : elseEnvironment,
            condition: resolvedCondition)
          environment.didThrow = false
          environment.didExitTry = false
          return
        }
        environment = mergeBranches(
          environment: environment, then: thenEnvironment, otherwise: elseEnvironment,
          condition: resolvedCondition)
        environment.didThrow = thenEnvironment.didThrow && elseEnvironment.didThrow
        environment.didExitTry = thenEnvironment.didExitTry && elseEnvironment.didExitTry
      case .optionalBranch(
        let name, let value, let thenStatements, let otherwiseStatements, let line, let column):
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
      case .caseBranch(
        let pattern, let value, let thenStatements, let otherwiseStatements, let line,
        let column):
        let valueType = try expressionType(
          value, stateTypes: environment.stateTypes, localTypes: environment.localTypes,
          helpers: environment.helpers, line: line, column: column,
          enums: environment.enums, structs: environment.structs)
        guard case .named(let enumName) = valueType,
          let declaration = environment.enums[enumName]
        else {
          throw SwiftSourceError(
            "if case requires an enum value, found \(valueType.name)", line: line,
            column: column)
        }
        let (condition, bindings) = try casePatternCondition(
          pattern, value: value, enumName: enumName, declaration: declaration, line: line,
          column: column)
        let bindingStatements = bindings.map {
          SwiftSourceStatement.bind(
            name: $0.name, declaredType: $0.type, value: $0.value, line: line, column: column)
        }
        let synthetic = SwiftSourceStatement.branch(
          condition: condition, then: bindingStatements + thenStatements,
          otherwise: otherwiseStatements, line: line, column: column)
        try compileStatements(
          [synthetic], environment: &environment, allowGuards: false, guards: &guards,
          depth: depth)
      case .switchStatement(let value, let cases, let line, let column):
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
          for pattern in entry.patterns where !declaration.cases.contains(pattern.caseName) {
            throw SwiftSourceError(
              "enum '\(enumName)' has no case '\(pattern.caseName)'", line: line,
              column: column)
          }
        }
        var nested: [SwiftSourceStatement] = []
        for entry in cases.reversed() {
          if entry.patterns.isEmpty {
            nested = entry.body
            continue
          }
          for pattern in entry.patterns.reversed() {
            let (condition, bindings) = try casePatternCondition(
              pattern, value: value, enumName: enumName, declaration: declaration, line: line,
              column: column)
            let bindingStatements = bindings.map {
              SwiftSourceStatement.bind(
                name: $0.name, declaredType: $0.type, value: $0.value, line: line,
                column: column)
            }
            nested = [
              .branch(
                condition: condition, then: bindingStatements + entry.body,
                otherwise: nested, line: line, column: column)
            ]
          }
        }
        try compileStatements(
          nested, environment: &environment, allowGuards: false, guards: &guards, depth: depth)
      case .block(let blockStatements):
        try compileStatements(
          blockStatements, environment: &environment, allowGuards: allowGuards, guards: &guards,
          depth: depth)
      case .forEachLoop(let variable, let collection, let body, let line, let column):
        if environment.proofLoops {
          guard environment.stateTypes[variable] == nil else {
            throw SwiftSourceError(
              "loop variable '\(variable)' shadows a state variable", line: line, column: column)
          }
          guard environment.localTypes[variable] == nil else {
            throw SwiftSourceError(
              "duplicate local binding '\(variable)'", line: line, column: column)
          }
          try compileProofLoop(
            variable: variable, collection: collection, body: body, environment: &environment,
            line: line, column: column)
          continue
        }
        guard environment.stateTypes[variable] == nil else {
          throw SwiftSourceError(
            "loop variable '\(variable)' shadows a state variable", line: line, column: column)
        }
        guard environment.localTypes[variable] == nil else {
          throw SwiftSourceError(
            "duplicate local binding '\(variable)'", line: line, column: column)
        }
        if case .call("stride", let arguments) = collection,
          arguments.count == 3
        {
          func argument(_ label: String, _ index: Int) -> SwiftSourceExpr {
            arguments.first(where: { $0.label == label })?.value ?? arguments[index].value
          }
          let from = argument("from", 0)
          let by = argument("by", 2)
          let through = arguments.contains(where: { $0.label == "through" })
          let to = argument(through ? "through" : "to", 1)
          for (expression, role) in [(from, "from"), (to, "to"), (by, "by")] {
            let type = try expressionType(
              expression, stateTypes: environment.stateTypes,
              localTypes: environment.localTypes, helpers: environment.helpers, line: line,
              column: column, enums: environment.enums, structs: environment.structs,
              expected: .int)
            guard type.isInteger else {
              throw SwiftSourceError(
                "stride \(role) must be Int, found \(type.name)", line: line, column: column)
            }
          }
          try compileRecursiveLoop(
            body: body, variable: variable,
            source: .stride(from: from, to: to, through: through, by: by),
            environment: &environment, depth: depth, line: line, column: column)
          continue
        }
        if case .methodCall(let base, "reversed", let arguments) = collection,
          arguments.isEmpty
        {
          let baseType = try expressionType(
            base, stateTypes: environment.stateTypes, localTypes: environment.localTypes,
            helpers: environment.helpers, line: line, column: column, enums: environment.enums,
            structs: environment.structs)
          guard case .array(let elementType) = baseType else {
            throw SwiftSourceError(
              "reversed() requires an array, found \(baseType.name)", line: line, column: column)
          }
          try compileRecursiveLoop(
            body: body, variable: variable,
            source: .arrayReverse(collection: base, elementType: elementType),
            environment: &environment, depth: depth, line: line, column: column)
          continue
        }
        if case .member(let base, "indices") = collection {
          let baseType = try expressionType(
            base, stateTypes: environment.stateTypes, localTypes: environment.localTypes,
            helpers: environment.helpers, line: line, column: column, enums: environment.enums,
            structs: environment.structs)
          guard case .array = baseType else {
            throw SwiftSourceError(
              "indices requires an array, found \(baseType.name)", line: line, column: column)
          }
          try compileRecursiveLoop(
            body: body, variable: variable, source: .arrayIndices(collection: base),
            environment: &environment, depth: depth, line: line, column: column)
          continue
        }
        let collectionType = try expressionType(
          collection, stateTypes: environment.stateTypes, localTypes: environment.localTypes,
          helpers: environment.helpers, line: line, column: column, enums: environment.enums,
          structs: environment.structs)
        switch collectionType {
        case .array(let elementType):
          try compileRecursiveLoop(
            body: body, variable: variable,
            source: .array(
              collection: collection, elementType: elementType),
            environment: &environment, depth: depth, line: line, column: column)
        case .set(let elementType):
          if containsStateMutation(
            body, stateNames: Set(environment.stateTypes.keys), helpers: environment.helpers,
            locals: Set(environment.localTypes.keys).union([variable]))
          {
            throw SwiftSourceError(
              "set iteration order is unspecified; collect the elements into an array before changing state",
              line: line, column: column)
          }
          try compileRecursiveLoop(
            body: body, variable: variable,
            source: .set(
              collection: collection, elementType: elementType),
            environment: &environment, depth: depth, line: line, column: column)
        default:
          throw SwiftSourceError(
            "for-in loop requires an array or set, found \(collectionType.name)", line: line,
            column: column)
        }
      case .tupleForEachLoop(
        let names, let collection, let body, let line, let column):
        let synthetic = "__swiftTupleElement"
        var source: SwiftLoopSource
        var bindings: [(name: String, type: SwiftSourceType)] = []
        if case .methodCall(let base, "enumerated", let arguments) = collection,
          arguments.isEmpty
        {
          let baseType = try expressionType(
            base, stateTypes: environment.stateTypes, localTypes: environment.localTypes,
            helpers: environment.helpers, line: line, column: column,
            enums: environment.enums, structs: environment.structs)
          guard case .array(let elementType) = baseType else {
            throw SwiftSourceError(
              "enumerated() requires an array, found \(baseType.name)", line: line,
              column: column)
          }
          guard names.count == 2 else {
            throw SwiftSourceError(
              "for (offset, element) needs 2 names", line: line, column: column)
          }
          source = .enumerated(collection: base, elementType: elementType)
          bindings = [(names[0], .int), (names[1], elementType)]
        } else if case .call("zip", let arguments) = collection, arguments.count >= 2 {
          var elementTypes: [SwiftSourceType] = []
          var collections: [SwiftSourceExpr] = []
          for argument in arguments {
            let argumentType = try expressionType(
              argument.value, stateTypes: environment.stateTypes,
              localTypes: environment.localTypes, helpers: environment.helpers, line: line,
              column: column, enums: environment.enums, structs: environment.structs)
            guard case .array(let elementType) = argumentType else {
              throw SwiftSourceError(
                "zip requires arrays, found \(argumentType.name)", line: line, column: column)
            }
            elementTypes.append(elementType)
            collections.append(argument.value)
          }
          guard names.count == elementTypes.count else {
            throw SwiftSourceError(
              "zip loop needs \(elementTypes.count) names", line: line, column: column)
          }
          source = .zip(collections: collections, elementTypes: elementTypes)
          bindings = Array(zip(names, elementTypes)).map { (name: $0, type: $1) }
        } else {
          let collectionType = try expressionType(
            collection, stateTypes: environment.stateTypes, localTypes: environment.localTypes,
            helpers: environment.helpers, line: line, column: column,
            enums: environment.enums, structs: environment.structs)
          switch collectionType {
          case .array(.tuple(let elementTypes)):
            guard names.count == elementTypes.count else {
              throw SwiftSourceError(
                "for loop tuple pattern needs \(elementTypes.count) names", line: line,
                column: column)
            }
            source = .array(
              collection: collection, elementType: .tuple(elementTypes))
            bindings = Array(zip(names, elementTypes)).map { (name: $0, type: $1) }
          case .dictionary(let keyType, let valueType):
            guard names.count == 2 else {
              throw SwiftSourceError(
                "for (key, value) needs 2 names", line: line, column: column)
            }
            if containsStateMutation(
              body, stateNames: Set(environment.stateTypes.keys), helpers: environment.helpers,
              locals: Set(environment.localTypes.keys).union(names))
            {
              throw SwiftSourceError(
                "dictionary iteration order is not preserved; collect the entries into an array before changing state",
                line: line, column: column)
            }
            source = .dictionary(
              collection: collection, keyType: keyType, valueType: valueType)
            bindings = [(names[0], keyType), (names[1], valueType)]
          default:
            throw SwiftSourceError(
              "for loop tuple pattern requires an array of tuples, a dictionary, enumerated() or zip(), found \(collectionType.name)",
              line: line, column: column)
          }
        }
        try compileRecursiveLoop(
          body: body, variable: synthetic, source: source, environment: &environment,
          depth: depth, line: line, column: column, tupleBindings: bindings)
      case .forEachCollection(
        let base, let parameters, let body, let line, let column):
        let baseType: SwiftSourceType
        let resolvedBase: SwiftSourceExpr
        if let type = environment.stateTypes[base] {
          baseType = type
          resolvedBase = environment.state[base]!
        } else if let type = environment.localTypes[base], let value = environment.locals[base] {
          baseType = type
          resolvedBase = value
        } else {
          throw SwiftSourceError(
            "unknown variable '\(base)'; declare it with var or let, or fix the spelling",
            line: line, column: column)
        }
        let kind: SwiftSourceCollectionKind
        let elementType: SwiftSourceType
        switch baseType {
        case .array(let element):
          kind = .array
          elementType = element
        case .set(let element):
          kind = .set
          elementType = element
        case .dictionary(let key, let value):
          kind = .dictionary
          elementType = .tuple([key, value])
        default:
          throw SwiftSourceError(
            "forEach requires an array, set or dictionary, found \(baseType.name)", line: line,
            column: column)
        }
        let parts = parameters.isEmpty ? ["$0"] : parameters
        guard parts.count == 1 else {
          throw SwiftSourceError(
            "forEach closure takes 1 parameter, found \(parts.count)", line: line, column: column)
        }
        guard body.count == 1,
          case .assign(let target, let operation, let value, let targetLine, let targetColumn) =
            body[0]
        else {
          throw SwiftSourceError(
            "forEach body must be a single assignment to a state variable", line: line,
            column: column)
        }
        guard let targetType = environment.stateTypes[target] else {
          throw SwiftSourceError(
            "forEach body must assign to a state variable, found '\(target)'", line: targetLine,
            column: targetColumn)
        }
        guard environment.mutableVariables.contains(target) else {
          throw SwiftSourceError(
            "cannot assign to immutable state variable '\(target)'", line: targetLine,
            column: targetColumn)
        }
        let prefix = "TlaSwiftForEach\(line)_\(column)"
        let accVar = prefix + "_acc"
        let elemVar = prefix + "_elem"
        var temp = environment
        temp.locals[parts[0]] = .variable(elemVar)
        temp.localTypes[parts[0]] = elementType
        temp.localTypes[elemVar] = elementType
        temp.localTypes[accVar] = targetType
        temp.state[target] = .variable(accVar)
        let valueType = try expressionType(
          value, stateTypes: temp.stateTypes, localTypes: temp.localTypes, helpers: temp.helpers,
          line: targetLine, column: targetColumn, enums: temp.enums, structs: temp.structs,
          expected: targetType)
        let resolvedValue = try resolve(
          value, in: &temp, line: targetLine, column: targetColumn, depth: depth,
          expected: targetType)
        let update: SwiftSourceExpr
        if operation == "=" {
          guard isAssignable(valueType, to: targetType) else {
            throw SwiftSourceError(
              "cannot assign \(valueType.name) to \(targetType.name)", line: targetLine,
              column: targetColumn)
          }
          update = resolvedValue
        } else {
          let operatorText = String(operation.dropLast())
          let expression = SwiftSourceExpr.binary(
            operatorText, .variable(accVar), resolvedValue)
          let resultType = try expressionType(
            expression, stateTypes: temp.stateTypes, localTypes: temp.localTypes,
            helpers: temp.helpers, line: targetLine, column: targetColumn, enums: temp.enums,
            structs: temp.structs)
          guard isAssignable(resultType, to: targetType) else {
            throw SwiftSourceError(
              "forEach assignment produces \(resultType.name), expected \(targetType.name)",
              line: targetLine, column: targetColumn)
          }
          update = expression
        }
        let initial = environment.state[target]!
        environment.state[target] = .collectionClosure(
          operation: .reduce, base: resolvedBase, initial: initial, kind: kind,
          parameters: [accVar, elemVar], body: update)
      case .whileLoop(let condition, let body, let line, let column):
        try compileRecursiveLoop(
          body: body, variable: "", source: .whileLoop(condition: condition),
          environment: &environment, depth: depth, line: line, column: column)
      case .repeatWhile(let condition, let body, let line, let column):
        try compileStatements(
          body, environment: &environment, allowGuards: false, guards: &guards, depth: depth)
        try compileRecursiveLoop(
          body: body, variable: "", source: .whileLoop(condition: condition),
          environment: &environment, depth: depth, line: line, column: column)
      case .forLoop(
        let variable, let lower, let upper, let inclusive, let body, let line, let column):
        guard environment.stateTypes[variable] == nil else {
          throw SwiftSourceError(
            "loop variable '\(variable)' shadows a state variable", line: line, column: column)
        }
        guard environment.localTypes[variable] == nil else {
          throw SwiftSourceError(
            "duplicate local binding '\(variable)'", line: line, column: column)
        }
        if environment.controlFlowExit == nil,
          let lowerValue = try? constantInt(lower, line: line, column: column),
          let upperValue = try? constantInt(upper, line: line, column: column)
        {
          guard lowerValue <= upperValue else {
            throw SwiftSourceError(
              "range from \(lowerValue) to \(upperValue) traps in Swift; the lower bound must not exceed the upper bound",
              line: line, column: column)
          }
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
          continue
        }
        let lowerType = try expressionType(
          lower, stateTypes: environment.stateTypes, localTypes: environment.localTypes,
          helpers: environment.helpers, line: line, column: column, enums: environment.enums,
          structs: environment.structs, expected: .int)
        let upperType = try expressionType(
          upper, stateTypes: environment.stateTypes, localTypes: environment.localTypes,
          helpers: environment.helpers, line: line, column: column, enums: environment.enums,
          structs: environment.structs, expected: .int)
        guard lowerType.isInteger, upperType.isInteger else {
          throw SwiftSourceError(
            "for loop bounds must be Int", line: line, column: column)
        }
        if environment.proofLoops {
          try compileProofRangeLoop(
            variable: variable, lower: lower, upper: upper, inclusive: inclusive, body: body,
            environment: &environment, line: line, column: column)
          continue
        }
        let resolvedLower = try resolve(
          lower, in: &environment, line: line, column: column, expected: .int)
        let resolvedUpper = try resolve(
          upper, in: &environment, line: line, column: column, expected: .int)
        let lowerName = "swiftRangeLower\(line)_\(column)"
        let upperName = "swiftRangeUpper\(line)_\(column)"
        environment.locals[lowerName] = resolvedLower
        environment.localTypes[lowerName] = .int
        environment.locals[upperName] = .choose(
          .binary("<=", resolvedLower, resolvedUpper), resolvedUpper, .modelValue("<<>>[1]"))
        environment.localTypes[upperName] = .int
        try compileRecursiveLoop(
          body: body, variable: variable,
          source: .range(
            lower: .variable(lowerName), upper: .variable(upperName), inclusive: inclusive),
          environment: &environment, depth: depth, line: line, column: column)
        for name in [lowerName, upperName] {
          environment.locals.removeValue(forKey: name)
          environment.localTypes.removeValue(forKey: name)
        }
      case .throwStatement(_, _, _):
        if let catchBody = environment.catchBody {
          var catchEnvironment = environment
          catchEnvironment.catchBody = nil
          catchEnvironment.didThrow = false
          catchEnvironment.didExitTry = false
          var catchGuards: [SwiftSourceExpr] = []
          try compileStatements(
            catchBody, environment: &catchEnvironment, allowGuards: false,
            guards: &catchGuards, depth: depth)
          environment.state = catchEnvironment.state
          environment.locals = catchEnvironment.locals
          environment.localTypes = catchEnvironment.localTypes
          environment.didThrow = catchEnvironment.didThrow
          environment.didExitTry = true
          return
        }
        environment.didThrow = true
        return
      case .tryCatch(let tryBody, let catchBody, _, _):
        let outerCatch = environment.catchBody
        var tryEnvironment = environment
        tryEnvironment.catchBody = catchBody
        tryEnvironment.didThrow = false
        tryEnvironment.didExitTry = false
        var tryGuards: [SwiftSourceExpr] = []
        try compileStatements(
          tryBody, environment: &tryEnvironment, allowGuards: false, guards: &tryGuards,
          depth: depth + 1)
        tryEnvironment.catchBody = outerCatch
        tryEnvironment.didExitTry = false
        if environment.loopDepth == 0, let exitName = environment.controlFlowExit,
          let exitValue = tryEnvironment.locals[exitName]
        {
          let reset = SwiftSourceStatement.assign(
            name: exitName, operator: "=",
            value: .integer(SwiftSourceInteger("0")), line: 0, column: 0)
          let catchBranch = SwiftSourceStatement.branch(
            condition: .binary("==", exitValue, .integer(SwiftSourceInteger("4"))),
            then: catchBody + [reset], otherwise: [], line: 0, column: 0)
          var catchGuards: [SwiftSourceExpr] = []
          try compileStatements(
            [catchBranch], environment: &tryEnvironment, allowGuards: false,
            guards: &catchGuards, depth: depth + 1)
        }
        environment.state = tryEnvironment.state
        environment.locals = tryEnvironment.locals
        environment.localTypes = tryEnvironment.localTypes
        environment.didThrow = tryEnvironment.didThrow
        environment.didExitTry = false
      case .returnVoid(let line, let column):
        throw SwiftSourceError(
          "return is only supported as a guard at the start of a function", line: line,
          column: column)
      case .returnExpression(_, let line, let column):
        throw SwiftSourceError(
          "return values are only supported in helper functions", line: line, column: column)
      case .breakStatement, .continueStatement:
        throw SwiftSourceError(
          "break and continue are only supported inside a loop", line: 0, column: 0)
      case .labeledStatement(_, let statement, _, _):
        try compileStatements(
          [statement], environment: &environment, allowGuards: allowGuards, guards: &guards,
          depth: depth)
      case .call(let name, let arguments, let line, let column):
        if ["print", "debugPrint", "NSLog", "os_log"].contains(name) { continue }
        try inlineHelperStatement(
          name, arguments: arguments, environment: &environment, line: line, column: column,
          depth: depth)
      }
    }
  }

  private static func expressionCanTrap(_ expression: SwiftSourceExpr) -> Bool {
    switch expression {
    case .subscriptAccess, .forceUnwrap, .arrayHead, .arrayLast, .arrayTail, .arrayDropLast,
      .arrayRemoveAt, .arrayInsertAt, .arrayUpdate, .arrayPrefix, .arraySuffix,
      .arrayDropFirst, .arrayDropLastCount:
      return true
    case .binary(let operation, let lhs, let rhs):
      if operation == "/" || operation == "%" { return true }
      return expressionCanTrap(lhs) || expressionCanTrap(rhs)
    case .integer, .boolean, .string, .variable, .enumCase, .nilLiteral, .modelValue:
      return false
    case .not(let inner), .negate(let inner), .awaitExpression(let inner),
      .member(let inner, _), .enumTag(let inner), .enumPayload(let inner, _, _),
      .collectionCount(let inner, _), .collectionIsEmpty(let inner, _),
      .setConversion(let inner, _), .stringLength(let inner), .stringValue(let inner),
      .dictionaryKeys(let inner), .dictionaryValues(let inner):
      return expressionCanTrap(inner)
    case .dictionaryRead(let lhs, let rhs), .arrayAppend(let lhs, let rhs),
      .arrayConcat(let lhs, let rhs), .dictionaryRemove(let lhs, let rhs),
      .setInsert(let lhs, let rhs), .setRemove(let lhs, let rhs),
      .arrayContains(let lhs, let rhs), .setContains(let lhs, let rhs),
      .stringHasPrefix(let lhs, let rhs), .stringHasSuffix(let lhs, let rhs),
      .stringConcat(let lhs, let rhs), .setUnion(let lhs, let rhs),
      .setIntersection(let lhs, let rhs), .setSubtracting(let lhs, let rhs),
      .setSubset(let lhs, let rhs), .intRange(let lhs, let rhs, _, _):
      return expressionCanTrap(lhs) || expressionCanTrap(rhs)
    case .choose(let a, let b, let c), .dictionaryUpdate(let a, let b, let c),
      .mapUpdate(let a, let b, _, let c), .mapAdd(let a, let b, let c),
      .arraySlice(let a, let b, let c, _):
      return expressionCanTrap(a) || expressionCanTrap(b) || expressionCanTrap(c)
    case .update(let base, _, let value):
      return expressionCanTrap(base) || expressionCanTrap(value)
    case .tuple(let items), .collectionLiteral(let items), .arrayLiteral(let items),
      .setLiteral(let items):
      return items.contains(where: expressionCanTrap)
    case .record(let fields):
      return fields.contains { expressionCanTrap($0.value) }
    case .dictionaryLiteral(let entries), .dictionaryValueLiteral(let entries):
      return entries.contains { expressionCanTrap($0.key) || expressionCanTrap($0.value) }
    case .call(_, let arguments), .enumCaseValue(_, _, let arguments):
      return arguments.contains { expressionCanTrap($0.value) }
    case .methodCall(let base, _, let arguments):
      return expressionCanTrap(base) || arguments.contains { expressionCanTrap($0.value) }
    case .closure(_, let body):
      return expressionCanTrap(body)
    case .collectionClosure(_, let base, let initial, _, _, let body):
      return expressionCanTrap(base) || (initial.map(expressionCanTrap) ?? false)
        || expressionCanTrap(body)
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
      if condition == .boolean(true) {
        merged.state[name] = thenValue
      } else if condition == .boolean(false) {
        merged.state[name] = elseValue
      } else if thenValue == elseValue {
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
      if condition == .boolean(true) {
        merged.locals[name] = thenValue
      } else if condition == .boolean(false) {
        merged.locals[name] = elseValue
      } else if thenValue == elseValue {
        merged.locals[name] = thenValue
      } else if elseValue == before {
        merged.locals[name] = .choose(condition, thenValue, before)
      } else if thenValue == before {
        merged.locals[name] = .choose(condition, before, elseValue)
      } else {
        merged.locals[name] = .choose(condition, thenValue, elseValue)
      }
    }
    func mergeGuardList(
      _ base: [SwiftSourceExpr], _ thenAll: [SwiftSourceExpr], _ elseAll: [SwiftSourceExpr]
    ) -> [SwiftSourceExpr] {
      let thenExtra = Array(thenAll.dropFirst(base.count))
      let elseExtra = Array(elseAll.dropFirst(base.count))
      if condition == .boolean(true) {
        return base + thenExtra
      }
      if condition == .boolean(false) {
        return base + elseExtra
      }
      if !thenExtra.isEmpty || !elseExtra.isEmpty {
        let thenGuard = thenExtra.dropFirst().reduce(thenExtra.first ?? .boolean(true)) {
          .binary("&&", $0, $1)
        }
        let elseGuard = elseExtra.dropFirst().reduce(elseExtra.first ?? .boolean(true)) {
          .binary("&&", $0, $1)
        }
        return base + [.choose(condition, thenGuard, elseGuard)]
      }
      return base
    }
    merged.loopChecks = mergeGuardList(
      environment.loopChecks, then.loopChecks, otherwise.loopChecks)
    merged.heapGuards = mergeGuardList(
      environment.heapGuards, then.heapGuards, otherwise.heapGuards)
    merged.closureSerial = max(then.closureSerial, otherwise.closureSerial)
    return merged
  }

  private static func propagateShortCircuitFlags(
    into environment: inout Environment, condition: SwiftSourceExpr,
    then: Environment, otherwise: Environment, line: Int, column: Int
  ) throws {
    if condition == .boolean(true) {
      environment.didThrow = then.didThrow
      environment.didExitTry = then.didExitTry
    } else if condition == .boolean(false) {
      environment.didThrow = otherwise.didThrow
      environment.didExitTry = otherwise.didExitTry
    } else if then.didThrow == otherwise.didThrow && then.didExitTry == otherwise.didExitTry {
      environment.didThrow = then.didThrow
      environment.didExitTry = then.didExitTry
    } else {
      throw SwiftSourceError(
        "throwing inside a short-circuiting or ternary branch is not supported",
        line: line, column: column)
    }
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

  @_optimize(none)
  private static func memberType(
    _ baseType: SwiftSourceType, field: String, helpers: [String: SwiftSourceFunction],
    structs: [String: SwiftSourceStruct], line: Int, column: Int
  ) throws -> SwiftSourceType {
    if case .labeledTuple(let fields) = baseType {
      guard let fieldType = fields.first(where: { $0.name == field })?.type else {
        throw SwiftSourceError(
          "previous state has no field '\(field)'", line: line, column: column)
      }
      return fieldType
    }
    switch baseType {
    case .named(let typeName):
      if let helper = helpers["\(typeName).\(field)"], let returnType = helper.returnType {
        return returnType
      }
      if let (base, _) = parseGenericName(typeName),
        let helper = helpers["\(base).\(field)"], let returnType = helper.returnType
      {
        return returnType
      }
      if let declaration = structDeclaration(named: typeName, in: structs) {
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
    case .dictionary(let keyType, let valueType):
      if field == "count" { return .int }
      if field == "isEmpty" { return .bool }
      if field == "keys" { return .set(keyType) }
      if field == "values" { return .set(valueType) }
      throw SwiftSourceError(
        "dictionary has no property '\(field)'", line: line, column: column)
    case .array(let elementType):
      if field == "count" { return .int }
      if field == "isEmpty" { return .bool }
      if field == "first" || field == "last" { return .optional(elementType) }
      throw SwiftSourceError(
        "array has no property '\(field)'", line: line, column: column)
    case .set:
      if field == "count" { return .int }
      if field == "isEmpty" { return .bool }
      throw SwiftSourceError(
        "set has no property '\(field)'", line: line, column: column)
    case .string:
      if field == "count" { return .int }
      if field == "isEmpty" { return .bool }
      throw SwiftSourceError(
        "String has no property '\(field)'", line: line, column: column)
    default:
      throw SwiftSourceError(
        "member '\(field)' is not supported on \(baseType.name)", line: line, column: column)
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
      return expected == .uint ? .uint : .int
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
    case .modelValue(let name):
      if name.hasPrefix("Assert(") { return expected ?? .int }
      if let dot = name.lastIndex(of: ".") {
        let field = String(name[name.index(after: dot)...])
        if field == "swiftControlExit" { return .int }
        if let type = localTypes[field] { return type }
        if let type = stateTypes[field] { return type }
      }
      throw SwiftSourceError(
        "this expression is only generated internally", line: line, column: column)
    case .variable(let name):
      if let type = localTypes[name] { return type }
      if let type = stateTypes[name] { return type }
      if case .function = expected, let helper = helpers[name], let returnType = helper.returnType {
        return .function(helper.parameters.map(\.type), returnType)
      }
      throw SwiftSourceError(
        "unknown variable '\(name)'; declare it with var or let, or fix the spelling", line: line,
        column: column)
    case .enumCase(let enumName, let name):
      let contextualName: String?
      if let enumName {
        contextualName = enumName
      } else if case .named(let candidate) = expected,
        enums[candidate]?.cases.contains(name) == true
      {
        contextualName = candidate
      } else {
        contextualName = nil
      }
      let (declaration, values) = try enumCaseLookup(
        contextualName, name, in: enums, line: line, column: column)
      guard values.isEmpty else {
        throw SwiftSourceError(
          "enum case '\(name)' has associated values; construct it with arguments",
          line: line, column: column)
      }
      return .named(declaration.name)
    case .enumCaseValue(let enumName, let name, let arguments):
      return try enumValueType(
        enumName: enumName, caseName: name, arguments: arguments, stateTypes: stateTypes,
        localTypes: localTypes, helpers: helpers, enums: enums, structs: structs, line: line,
        column: column)
    case .enumTag(let base):
      let baseType = try expressionType(
        base, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
        column: column, enums: enums, structs: structs)
      guard case .named(let enumName) = baseType, enums[enumName] != nil else {
        throw SwiftSourceError(
          "enum tag requires an enum value, found \(baseType.name)", line: line, column: column)
      }
      return .string
    case .enumPayload(let base, let caseName, let field):
      let baseType = try expressionType(
        base, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
        column: column, enums: enums, structs: structs)
      guard case .named(let enumName) = baseType, let declaration = enums[enumName] else {
        throw SwiftSourceError(
          "enum payload requires an enum value, found \(baseType.name)", line: line,
          column: column)
      }
      let values = enumAssociatedValues(declaration, caseName)
      guard let index = values.indices.first(where: { enumFieldName(values, $0) == field }) else {
        throw SwiftSourceError(
          "enum case '\(caseName)' has no associated value '\(field)'", line: line,
          column: column)
      }
      return values[index].type
    case .member(let base, let field):
      if case .variable(let typeName) = base,
        let staticType = stateTypes[staticPropertyVariableName("\(typeName).\(field)")]
      {
        return staticType
      }
      if case .variable(let typeName) = base, stateTypes[typeName] == nil,
        localTypes[typeName] == nil, let helper = helpers["\(typeName).\(field)"],
        let returnType = helper.returnType
      {
        return returnType
      }
      if case .variable(let typeName) = base, let declaration = enums[typeName] {
        if field == "allCases" {
          guard declaration.isCaseIterable else {
            throw SwiftSourceError(
              "enum '\(typeName)' does not conform to CaseIterable; add ': CaseIterable' to its declaration",
              line: line, column: column)
          }
          guard !enumHasAssociatedValues(declaration) else {
            throw SwiftSourceError(
              "CaseIterable.allCases is not supported for enum '\(typeName)' with associated values",
              line: line, column: column)
          }
          return .array(.named(typeName))
        }
        guard declaration.cases.contains(field) else {
          throw SwiftSourceError(
            "enum '\(typeName)' has no case '\(field)'; add that case or use one of: \(declaration.cases.joined(separator: ", "))",
            line: line, column: column)
        }
        let values = enumAssociatedValues(declaration, field)
        guard values.isEmpty else {
          throw SwiftSourceError(
            "enum case '\(field)' has associated values; construct it with arguments",
            line: line, column: column)
        }
        return .named(typeName)
      }
      let rawBaseType = try expressionType(
        base, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
        column: column, enums: enums, structs: structs)
      var baseType = rawBaseType
      var isOptional = false
      if case .optional(let inner) = rawBaseType {
        baseType = inner
        isOptional = true
      }
      if case .named(let enumName) = baseType, let declaration = enums[enumName],
        field == "rawValue", let rawType = declaration.rawType
      {
        return rawType
      }
      let member = try memberType(
        baseType, field: field, helpers: helpers, structs: structs, line: line, column: column)
      if isOptional {
        if case .optional = member { return member }
        return .optional(member)
      }
      return member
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
        if case .binary(let operation, let lower, let upper) = index,
          operation == "..<" || operation == "..."
        {
          for bound in [lower, upper] {
            let boundType = try expressionType(
              bound, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
              column: column, enums: enums, structs: structs, expected: .int)
            guard boundType.isInteger else {
              throw SwiftSourceError(
                "array slice bound must be Int, found \(boundType.name)", line: line,
                column: column)
            }
          }
          return .array(elementType)
        }
        let indexType = try expressionType(
          index, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
          column: column, enums: enums, structs: structs, expected: .int)
        guard indexType.isInteger else {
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
        return .optional(valueType)
      default:
        throw SwiftSourceError(
          "subscript requires an array or dictionary, found \(baseType.name)", line: line,
          column: column)
      }
    case .dictionaryRead(let base, let index):
      let baseType = try expressionType(
        base, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
        column: column, enums: enums, structs: structs)
      guard case .dictionary(let keyType, let valueType) = baseType else {
        throw SwiftSourceError(
          "dictionary read requires a dictionary, found \(baseType.name)", line: line,
          column: column)
      }
      let indexType = try expressionType(
        index, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
        column: column, enums: enums, structs: structs, expected: keyType)
      guard isAssignable(indexType, to: keyType) else {
        throw SwiftSourceError(
          "dictionary key has type \(indexType.name), expected \(keyType.name)", line: line,
          column: column)
      }
      return .optional(valueType)
    case .forceUnwrap(let value):
      let type = try expressionType(
        value, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
        column: column, enums: enums, structs: structs, expected: expected)
      guard case .optional(let inner) = type else {
        throw SwiftSourceError(
          "cannot force unwrap non-optional \(type.name)", line: line, column: column)
      }
      return inner
    case .methodCall(let base, let method, let arguments):
      if case .variable(let typeName) = base, helpers["\(typeName).\(method)"] != nil {
        return try expressionType(
          .call("\(typeName).\(method)", arguments), stateTypes: stateTypes,
          localTypes: localTypes, helpers: helpers, line: line, column: column, enums: enums,
          structs: structs)
      }
      if case .variable(let typeName) = base, let declaration = enums[typeName],
        declaration.cases.contains(method)
      {
        return try enumValueType(
          enumName: typeName, caseName: method, arguments: arguments, stateTypes: stateTypes,
          localTypes: localTypes, helpers: helpers, enums: enums, structs: structs, line: line,
          column: column)
      }
      let baseType = try expressionType(
        base, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
        column: column, enums: enums, structs: structs)
      if let helperName = classMethodHelperName(
        for: baseType, method: method, structs: structs, helpers: helpers)
      {
        return try expressionType(
          .call(helperName, arguments), stateTypes: stateTypes, localTypes: localTypes,
          helpers: helpers, line: line, column: column, enums: enums, structs: structs)
      }
      if let closure = closureArgument(arguments, helpers: helpers, localTypes: localTypes) {
        if case .variable(let name) = closure,
          case .function(let parameterTypes, let resultType) = localTypes[name]
        {
          return try expressionTypeKnownClosureMethod(
            baseType: baseType, method: method, parameterTypes: parameterTypes,
            resultType: resultType, arguments: arguments, stateTypes: stateTypes,
            localTypes: localTypes, helpers: helpers, enums: enums, structs: structs,
            line: line, column: column)
        }
        let normalized = try normalizedClosure(
          closure, helpers: helpers, line: line, column: column)
        return try expressionTypeClosureMethod(
          baseType: baseType, method: method, arguments: arguments, closure: normalized,
          stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, enums: enums,
          structs: structs, line: line, column: column)
      }
      switch baseType {
      case .array(let elementType):
        switch method {
        case "dropFirst", "dropLast":
          guard arguments.count <= 1 else {
            throw SwiftSourceError(
              "method '\(method)' takes at most 1 argument, found \(arguments.count)",
              line: line, column: column)
          }
          if let argument = arguments.first {
            let argumentType = try expressionType(
              argument.value, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers,
              line: line, column: column, enums: enums, structs: structs, expected: .int)
            guard argumentType.isInteger else {
              throw SwiftSourceError(
                "argument for '\(method)' must be Int, found \(argumentType.name)", line: line,
                column: column)
            }
          }
          return .array(elementType)
        case "prefix", "suffix":
          guard arguments.count == 1 else {
            throw SwiftSourceError(
              "method '\(method)' takes 1 argument, found \(arguments.count)", line: line,
              column: column)
          }
          let argumentType = try expressionType(
            arguments[0].value, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers,
            line: line, column: column, enums: enums, structs: structs, expected: .int)
          guard argumentType.isInteger else {
            throw SwiftSourceError(
              "argument for '\(method)' must be Int, found \(argumentType.name)", line: line,
              column: column)
          }
          return .array(elementType)
        case "removeFirst", "removeLast":
          guard arguments.isEmpty else {
            throw SwiftSourceError(
              "method '\(method)' takes no arguments", line: line, column: column)
          }
          return elementType
        case "remove":
          guard arguments.count == 1,
            let indexArgument = arguments.first(where: { $0.label == "at" }) ?? arguments.first
          else {
            throw SwiftSourceError(
              "method 'remove' takes an 'at' index", line: line, column: column)
          }
          let indexType = try expressionType(
            indexArgument.value, stateTypes: stateTypes, localTypes: localTypes,
            helpers: helpers, line: line, column: column, enums: enums, structs: structs,
            expected: .int)
          guard indexType == .int else {
            throw SwiftSourceError(
              "remove index must be Int, found \(indexType.name)", line: line, column: column)
          }
          return elementType
        case "popLast":
          guard arguments.isEmpty else {
            throw SwiftSourceError(
              "method 'popLast' takes no arguments", line: line, column: column)
          }
          return .optional(elementType)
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
        case "union", "intersection", "subtracting":
          guard arguments.count == 1 else {
            throw SwiftSourceError(
              "method '\(method)' takes 1 argument, found \(arguments.count)", line: line,
              column: column)
          }
          let argumentType = try expressionType(
            arguments[0].value, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers,
            line: line, column: column, enums: enums, structs: structs,
            expected: .set(elementType))
          guard isAssignable(argumentType, to: .set(elementType)) else {
            throw SwiftSourceError(
              "argument for '\(method)' has type \(argumentType.name), expected Set<\(elementType.name)>",
              line: line, column: column)
          }
          return .set(elementType)
        case "isSubset", "isSuperset":
          guard arguments.count == 1 else {
            throw SwiftSourceError(
              "method '\(method)' takes 1 argument, found \(arguments.count)", line: line,
              column: column)
          }
          let argumentType = try expressionType(
            arguments[0].value, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers,
            line: line, column: column, enums: enums, structs: structs,
            expected: .set(elementType))
          guard isAssignable(argumentType, to: .set(elementType)) else {
            throw SwiftSourceError(
              "argument for '\(method)' has type \(argumentType.name), expected Set<\(elementType.name)>",
              line: line, column: column)
          }
          return .bool
        case "symmetricDifference":
          guard arguments.count == 1 else {
            throw SwiftSourceError(
              "method 'symmetricDifference' takes 1 argument", line: line, column: column)
          }
          let argumentType = try expressionType(
            arguments[0].value, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers,
            line: line, column: column, enums: enums, structs: structs,
            expected: .set(elementType))
          guard isAssignable(argumentType, to: .set(elementType)) else {
            throw SwiftSourceError(
              "argument for 'symmetricDifference' has type \(argumentType.name), expected Set<\(elementType.name)>",
              line: line, column: column)
          }
          return .set(elementType)
        case "insert":
          guard arguments.count == 1 else {
            throw SwiftSourceError(
              "method 'insert' takes 1 argument", line: line, column: column)
          }
          let argumentType = try expressionType(
            arguments[0].value, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers,
            line: line, column: column, enums: enums, structs: structs, expected: elementType)
          guard isAssignable(argumentType, to: elementType) else {
            throw SwiftSourceError(
              "argument for 'insert' has type \(argumentType.name), expected \(elementType.name)",
              line: line, column: column)
          }
          return .tuple([.bool, elementType])
        case "remove":
          guard arguments.count == 1 else {
            throw SwiftSourceError(
              "method 'remove' takes 1 argument", line: line, column: column)
          }
          let argumentType = try expressionType(
            arguments[0].value, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers,
            line: line, column: column, enums: enums, structs: structs, expected: elementType)
          guard isAssignable(argumentType, to: elementType) else {
            throw SwiftSourceError(
              "argument for 'remove' has type \(argumentType.name), expected \(elementType.name)",
              line: line, column: column)
          }
          return .optional(elementType)
        case "update":
          guard arguments.count == 1,
            arguments[0].label == "with" || arguments[0].label == nil
          else {
            throw SwiftSourceError(
              "method 'update' takes a 'with:' argument", line: line, column: column)
          }
          let argumentType = try expressionType(
            arguments[0].value, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers,
            line: line, column: column, enums: enums, structs: structs, expected: elementType)
          guard isAssignable(argumentType, to: elementType) else {
            throw SwiftSourceError(
              "argument for 'update' has type \(argumentType.name), expected \(elementType.name)",
              line: line, column: column)
          }
          return .optional(elementType)
        default:
          throw SwiftSourceError(
            "set has no method '\(method)'", line: line, column: column)
        }
      case .dictionary(let keyType, let valueType):
        switch method {
        case "updateValue":
          guard arguments.count == 2,
            let keyArgument = arguments.first(where: { $0.label == "forKey" }),
            let valueArgument = arguments.first(where: { $0.label == nil })
          else {
            throw SwiftSourceError(
              "method 'updateValue' takes a value and a 'forKey:' argument",
              line: line, column: column)
          }
          let valueActual = try expressionType(
            valueArgument.value, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers,
            line: line, column: column, enums: enums, structs: structs, expected: valueType)
          guard isAssignable(valueActual, to: valueType) else {
            throw SwiftSourceError(
              "argument for 'updateValue' has type \(valueActual.name), expected \(valueType.name)",
              line: line, column: column)
          }
          let keyActual = try expressionType(
            keyArgument.value, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers,
            line: line, column: column, enums: enums, structs: structs, expected: keyType)
          guard isAssignable(keyActual, to: keyType) else {
            throw SwiftSourceError(
              "key for 'updateValue' has type \(keyActual.name), expected \(keyType.name)",
              line: line, column: column)
          }
          return .optional(valueType)
        case "removeValue":
          guard arguments.count == 1,
            let keyArgument = arguments.first,
            keyArgument.label == "forKey"
          else {
            throw SwiftSourceError(
              "method 'removeValue' takes a 'forKey:' argument", line: line, column: column)
          }
          let keyActual = try expressionType(
            keyArgument.value, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers,
            line: line, column: column, enums: enums, structs: structs, expected: keyType)
          guard isAssignable(keyActual, to: keyType) else {
            throw SwiftSourceError(
              "key for 'removeValue' has type \(keyActual.name), expected \(keyType.name)",
              line: line, column: column)
          }
          return .optional(valueType)
        default:
          throw SwiftSourceError(
            "dictionary has no method '\(method)'", line: line, column: column)
        }
      case .string:
        if method == "hasPrefix" || method == "hasSuffix" {
          guard arguments.count == 1 else {
            throw SwiftSourceError(
              "method '\(method)' takes 1 argument", line: line, column: column)
          }
          let argumentType = try expressionType(
            arguments[0].value, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers,
            line: line, column: column, enums: enums, structs: structs, expected: .string)
          guard argumentType == .string else {
            throw SwiftSourceError(
              "argument for '\(method)' has type \(argumentType.name), expected String",
              line: line, column: column)
          }
          return .bool
        }
        throw SwiftSourceError(
          "String has no method '\(method)'", line: line, column: column)
      case .int, .uint:
        if method == "isMultiple" {
          guard arguments.count == 1 else {
            throw SwiftSourceError(
              "method 'isMultiple' takes 1 argument", line: line, column: column)
          }
          let argumentType = try expressionType(
            arguments[0].value, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers,
            line: line, column: column, enums: enums, structs: structs, expected: baseType)
          guard argumentType == baseType else {
            throw SwiftSourceError(
              "argument for 'isMultiple' has type \(argumentType.name), expected \(baseType.name)",
              line: line, column: column)
          }
          return .bool
        }
        if method == "quotientAndRemainder" {
          guard arguments.count == 1,
            arguments[0].label == "dividingBy"
          else {
            throw SwiftSourceError(
              "method 'quotientAndRemainder' takes a 'dividingBy:' argument",
              line: line, column: column)
          }
          let argumentType = try expressionType(
            arguments[0].value, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers,
            line: line, column: column, enums: enums, structs: structs, expected: baseType)
          guard argumentType == baseType else {
            throw SwiftSourceError(
              "argument for 'quotientAndRemainder' has type \(argumentType.name), expected \(baseType.name)",
              line: line, column: column)
          }
          return .labeledTuple([
            SwiftSourceTupleField(name: "quotient", type: baseType),
            SwiftSourceTupleField(name: "remainder", type: baseType),
          ])
        }
        throw SwiftSourceError(
          "\(baseType.name) has no method '\(method)'", line: line, column: column)
      default:
        throw SwiftSourceError(
          "type \(baseType.name) has no method '\(method)'", line: line, column: column)
      }
    case .record(let fields):
      guard let expected, case .named(let typeName) = expected,
        let declaration = structDeclaration(named: typeName, in: structs)
      else {
        throw SwiftSourceError(
          "record literal needs an expected struct or class type", line: line, column: column)
      }
      for field in fields {
        guard let declaredField = declaration.fields.first(where: { $0.name == field.name }) else {
          throw SwiftSourceError(
            "struct '\(typeName)' has no field '\(field.name)'", line: line, column: column)
        }
        let actual = try expressionType(
          field.value, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers,
          line: line, column: column, enums: enums, structs: structs,
          expected: declaredField.type)
        guard isAssignable(actual, to: declaredField.type) else {
          throw SwiftSourceError(
            "field '\(field.name)' has type \(actual.name), expected \(declaredField.type.name)",
            line: line, column: column)
        }
      }
      return expected
    case .tuple(let elements):
      let types = try elements.map {
        try expressionType(
          $0, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
          column: column, enums: enums, structs: structs)
      }
      return .tuple(types)
    case .awaitExpression(let value):
      return try expressionType(
        value, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
        column: column, enums: enums, structs: structs, expected: expected)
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
      if operation == "??" {
        let left = try expressionType(
          lhs, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
          column: column, enums: enums, structs: structs)
        guard case .optional(let inner) = left else {
          throw SwiftSourceError(
            "operator '??' requires an optional left operand, found \(left.name)", line: line,
            column: column)
        }
        let right = try expressionType(
          rhs, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
          column: column, enums: enums, structs: structs, expected: inner)
        guard isAssignable(right, to: inner) else {
          throw SwiftSourceError(
            "operator '??' right operand has type \(right.name), expected \(inner.name)",
            line: line, column: column)
        }
        return inner
      }
      if operation == "==" || operation == "!=" {
        if case .subscriptAccess(let base, let key) = lhs, case .nilLiteral = rhs {
          let baseType = try expressionType(
            base, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
            column: column, enums: enums, structs: structs)
          guard case .dictionary(let keyType, _) = baseType else {
            throw SwiftSourceError(
              "operator '\(operation)' with nil requires a dictionary subscript", line: line,
              column: column)
          }
          let keyActual = try expressionType(
            key, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
            column: column, enums: enums, structs: structs, expected: keyType)
          guard isAssignable(keyActual, to: keyType) else {
            throw SwiftSourceError(
              "dictionary key has type \(keyActual.name), expected \(keyType.name)", line: line,
              column: column)
          }
          return .bool
        }
        if case .nilLiteral = lhs, case .subscriptAccess(let base, let key) = rhs {
          let baseType = try expressionType(
            base, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
            column: column, enums: enums, structs: structs)
          guard case .dictionary(let keyType, _) = baseType else {
            throw SwiftSourceError(
              "operator '\(operation)' with nil requires a dictionary subscript", line: line,
              column: column)
          }
          let keyActual = try expressionType(
            key, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
            column: column, enums: enums, structs: structs, expected: keyType)
          guard isAssignable(keyActual, to: keyType) else {
            throw SwiftSourceError(
              "dictionary key has type \(keyActual.name), expected \(keyType.name)", line: line,
              column: column)
          }
          return .bool
        }
      }
      if operation == "..." || operation == "..<" {
        let leftType = try expressionType(
          lhs, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
          column: column, enums: enums, structs: structs, expected: .int)
        let rightType = try expressionType(
          rhs, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
          column: column, enums: enums, structs: structs, expected: leftType)
        guard leftType.isInteger, rightType.isInteger else {
          throw SwiftSourceError(
            "range bounds must be Int, found \(leftType.name) and \(rightType.name)", line: line,
            column: column)
        }
        return .array(leftType)
      }
      if operation == "==" || operation == "!=" || operation == "===" || operation == "!==" {
        func isClassOrOptionalClass(_ type: SwiftSourceType) -> Bool {
          switch type {
          case .named(let name): return structs[name]?.isClass == true
          case .optional(let inner): return isClassOrOptionalClass(inner)
          default: return false
          }
        }
        if case .nilLiteral = lhs {
          let right = try expressionType(
            rhs, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
            column: column, enums: enums, structs: structs)
          guard case .optional = right else {
            throw SwiftSourceError(
              "operator '\(operation)' with nil requires an optional value, found \(right.name)",
              line: line, column: column)
          }
          if operation == "===" || operation == "!==" {
            guard isClassOrOptionalClass(right) else {
              throw SwiftSourceError(
                "operator '\(operation)' requires class instances, found nil and \(right.name)",
                line: line, column: column)
            }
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
          if operation == "===" || operation == "!==" {
            guard isClassOrOptionalClass(left) else {
              throw SwiftSourceError(
                "operator '\(operation)' requires class instances, found \(left.name) and nil",
                line: line, column: column)
            }
          }
          return .bool
        }
      }
      let leftInitial = try expressionType(
        lhs, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
        column: column, enums: enums, structs: structs)
      let right = try expressionType(
        rhs, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
        column: column, enums: enums, structs: structs, expected: leftInitial)
      let left: SwiftSourceType
      if case .integer = lhs, right == .uint {
        left = .uint
      } else {
        left = leftInitial
      }
      if operation == "+" {
        if left == .string, right == .string { return .string }
        if case .array(let leftElement) = left, left == right { return .array(leftElement) }
      }
      switch operation {
      case "+", "-", "*", "/", "%", "&+", "&-", "&*", "&", "|", "^", "~", "<<", ">>":
        guard left.isInteger, right == left else {
          throw SwiftSourceError(
            "operator '\(operation)' requires Int operands, found \(left.name) and \(right.name)",
            line: line, column: column)
        }
        return left
      case "==", "!=":
        guard left == right || isAssignable(left, to: right) || isAssignable(right, to: left) else {
          throw SwiftSourceError(
            "operator '\(operation)' requires matching types, found \(left.name) and \(right.name)",
            line: line, column: column)
        }
        return .bool
      case "===", "!==":
        func isClassOrOptionalClass(_ type: SwiftSourceType) -> Bool {
          switch type {
          case .named(let name): return structs[name]?.isClass == true
          case .optional(let inner): return isClassOrOptionalClass(inner)
          default: return false
          }
        }
        guard isClassOrOptionalClass(left), isClassOrOptionalClass(right) else {
          throw SwiftSourceError(
            "operator '\(operation)' requires class instances, found \(left.name) and \(right.name)",
            line: line, column: column)
        }
        guard left == right || isAssignable(left, to: right) || isAssignable(right, to: left) else {
          throw SwiftSourceError(
            "operator '\(operation)' requires matching types, found \(left.name) and \(right.name)",
            line: line, column: column)
        }
        return .bool
      case "<", "<=", ">", ">=":
        guard left.isInteger, right == left else {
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
      if name == "min" || name == "max" {
        guard arguments.count == 2 else {
          throw SwiftSourceError(
            "function '\(name)' takes 2 arguments, found \(arguments.count)", line: line,
            column: column)
        }
        for argument in arguments {
          let type = try expressionType(
            argument.value, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers,
            line: line, column: column, enums: enums, structs: structs, expected: .int)
          guard type == .int else {
            throw SwiftSourceError(
              "function '\(name)' requires Int arguments, found \(type.name)", line: line,
              column: column)
          }
        }
        return .int
      }
      if name == "abs" {
        guard arguments.count == 1 else {
          throw SwiftSourceError(
            "function 'abs' takes 1 argument, found \(arguments.count)", line: line,
            column: column)
        }
        let type = try expressionType(
          arguments[0].value, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers,
          line: line, column: column, enums: enums, structs: structs, expected: .int)
        guard type == .int else {
          throw SwiftSourceError(
            "function 'abs' requires Int, found \(type.name)", line: line, column: column)
        }
        return .int
      }
      if name == "Array" {
        guard arguments.count == 1 else {
          throw SwiftSourceError(
            "Array initializer takes 1 argument, found \(arguments.count)", line: line,
            column: column)
        }
        let argument = arguments[0].value
        let argumentType = try expressionType(
          argument, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers,
          line: line, column: column, enums: enums, structs: structs)
        guard case .array(let elementType) = argumentType else {
          throw SwiftSourceError(
            "Array initializer requires an array, found \(argumentType.name)", line: line,
            column: column)
        }
        return .array(elementType)
      }
      if name == "Set" || name.hasPrefix("Set<") {
        guard arguments.count == 1 else {
          throw SwiftSourceError(
            "Set initializer takes 1 argument, found \(arguments.count)", line: line,
            column: column)
        }
        let argumentType = try expressionType(
          arguments[0].value, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers,
          line: line, column: column, enums: enums, structs: structs)
        switch argumentType {
        case .array(let element), .set(let element): return .set(element)
        case .dictionary(let key, let value): return .set(.tuple([key, value]))
        default:
          throw SwiftSourceError(
            "Set initializer requires a sequence, found \(argumentType.name)", line: line,
            column: column)
        }
      }
      if let closureType = localTypes[name],
        case .function(let parameterTypes, let returnType) = closureType
      {
        guard arguments.count == parameterTypes.count else {
          throw SwiftSourceError(
            "closure '\(name)' takes \(parameterTypes.count) argument(s), found \(arguments.count)",
            line: line, column: column)
        }
        for (parameterType, argument) in zip(parameterTypes, arguments) {
          let argumentType = try expressionType(
            argument.value, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers,
            line: line, column: column, enums: enums, structs: structs,
            expected: parameterType)
          guard isAssignable(argumentType, to: parameterType) else {
            throw SwiftSourceError(
              "argument for closure '\(name)' has type \(argumentType.name), expected \(parameterType.name)",
              line: line, column: column)
          }
        }
        return returnType
      }
      if let (base, arguments) = parseGenericName(name),
        let genericDeclaration = structs[base],
        genericDeclaration.genericParameters.count == arguments.count
      {
        let mapping = Dictionary(
          uniqueKeysWithValues: zip(genericDeclaration.genericParameters, arguments))
        try validateGenericConstraints(
          genericDeclaration.genericConstraints, mapping: mapping, structs: structs,
          enums: enums, line: line, column: column)
      }
      if let baseDeclaration = structDeclaration(named: name, in: structs) {
        let specialized = specializedStructDeclaration(
          named: name, expected: expected, in: structs)
        let declaration = specialized ?? baseDeclaration
        if declaration.isClass && arguments.isEmpty {
          return .named(name)
        }
        if let initializer = declaration.initializers.first {
          let values = try mapStructInitializerArguments(
            initializer, owner: declaration.name, arguments: arguments, line: line,
            column: column)
          for (parameter, value) in zip(initializer.parameters, values) {
            let argumentType = try expressionType(
              value, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers,
              line: line, column: column, enums: enums, structs: structs,
              expected: parameter.type)
            guard isAssignable(argumentType, to: parameter.type) else {
              throw SwiftSourceError(
                "argument for '\(parameter.name)' has type \(argumentType.name), expected \(parameter.type.name)",
                line: line, column: column)
            }
          }
          if specialized != nil, let expected { return expected }
          return .named(name)
        }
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
        if specialized != nil, let expected { return expected }
        return .named(name)
      }
      guard
        let helper = try resolveGenericHelper(
          name, arguments: arguments, stateTypes: stateTypes, localTypes: localTypes,
          helpers: helpers, enums: enums, structs: structs, line: line, column: column)
      else {
        throw SwiftSourceError(
          "unknown function '\(name)'; define it or fix the spelling", line: line, column: column)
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
    case .closure(let parameters, let body):
      guard case .function(let parameterTypes, let resultType) = expected else {
        throw SwiftSourceError(
          "escaping closures are not supported; pass a closure directly to map, filter, reduce, contains(where:), allSatisfy, first(where:), sorted(by:) or a function type parameter",
          line: line, column: column)
      }
      let defaultParameters = (0..<parameterTypes.count).map { "$" + String($0) }
      let parts = (parameters.isEmpty ? defaultParameters : parameters, body)
      guard parts.0.count == parameterTypes.count else {
        throw SwiftSourceError(
          "closure takes \(parts.0.count) parameter(s), expected \(parameterTypes.count)",
          line: line, column: column)
      }
      let bodyType = try closureBodyType(
        parts.1, parameters: parts.0, types: parameterTypes, stateTypes: stateTypes,
        localTypes: localTypes, helpers: helpers, enums: enums, structs: structs, line: line,
        column: column)
      guard isAssignable(bodyType, to: resultType) else {
        throw SwiftSourceError(
          "closure returns \(bodyType.name), expected \(resultType.name)", line: line,
          column: column)
      }
      return .function(parameterTypes, resultType)
    case .collectionClosure(_, let base, _, let kind, _, _):
      if kind == .set {
        let baseType = try expressionType(
          base, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
          column: column, enums: enums, structs: structs)
        if case .set(let element) = baseType { return .array(element) }
      }
      throw SwiftSourceError(
        "this expression is only generated internally", line: line, column: column)
    case .update(let base, let path, let value):
      var type = try expressionType(
        base, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
        column: column, enums: enums, structs: structs)
      for segment in path {
        switch type {
        case .named(let typeName):
          guard let declaration = structDeclaration(named: typeName, in: structs),
            let field = declaration.fields.first(where: { $0.name == segment })
          else {
            throw SwiftSourceError(
              "type '\(typeName)' has no field '\(segment)'", line: line, column: column)
          }
          type = field.type
        case .tuple(let elements):
          guard let index = Int(segment), elements.indices.contains(index) else {
            throw SwiftSourceError(
              "tuple has no element '\(segment)'", line: line, column: column)
          }
          type = elements[index]
        default:
          throw SwiftSourceError(
            "cannot access member '\(segment)' of \(type.name)", line: line, column: column)
        }
      }
      let valueType = try expressionType(
        value, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
        column: column, enums: enums, structs: structs, expected: type)
      guard isAssignable(valueType, to: type) else {
        throw SwiftSourceError(
          "cannot assign \(valueType.name) to member of type \(type.name)", line: line,
          column: column)
      }
      return try expressionType(
        base, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
        column: column, enums: enums, structs: structs)
    case .dictionaryKeys(let base):
      let baseType = try expressionType(
        base, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
        column: column, enums: enums, structs: structs)
      guard case .dictionary(let keyType, _) = baseType else {
        throw SwiftSourceError(
          "keys requires a dictionary, found \(baseType.name)", line: line, column: column)
      }
      return .set(keyType)
    case .intRange(let lower, _, _, _):
      return .array(
        try expressionType(
          lower, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
          column: column, enums: enums, structs: structs, expected: .int))
    case .dictionaryValues(let base):
      let baseType = try expressionType(
        base, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
        column: column, enums: enums, structs: structs)
      guard case .dictionary(_, let valueType) = baseType else {
        throw SwiftSourceError(
          "values requires a dictionary, found \(baseType.name)", line: line, column: column)
      }
      return .set(valueType)
    case .arraySlice(let base, _, _, _), .arrayPrefix(let base, _),
      .arraySuffix(let base, _), .arrayDropFirst(let base, _),
      .arrayDropLastCount(let base, _):
      return try expressionType(
        base, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
        column: column, enums: enums, structs: structs)
    case .stringValue(let value):
      let valueType = try expressionType(
        value, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
        column: column, enums: enums, structs: structs)
      if valueType == .string || valueType.isInteger || valueType == .bool {
        return .string
      }
      if case .named(let enumName) = valueType, let declaration = enums[enumName],
        !enumHasAssociatedValues(declaration)
      {
        return .string
      }
      throw SwiftSourceError(
        "string interpolation does not support type \(valueType.name)",
        line: line, column: column)
    case .arrayLiteral(let elements):
      if elements.isEmpty, let expected, case .array = expected { return expected }
      if let first = elements.first {
        let elementType = try expressionType(
          first, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
          column: column, enums: enums, structs: structs)
        return .array(elementType)
      }
      return .array(.int)
    case .setLiteral(let elements):
      if elements.isEmpty, let expected, case .set = expected { return expected }
      if let first = elements.first {
        let elementType = try expressionType(
          first, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
          column: column, enums: enums, structs: structs)
        return .set(elementType)
      }
      return .set(.int)
    case .dictionaryValueLiteral(let entries):
      if entries.isEmpty, let expected, case .dictionary = expected { return expected }
      if let first = entries.first {
        let keyType = try expressionType(
          first.key, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
          column: column, enums: enums, structs: structs)
        let valueType = try expressionType(
          first.value, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers,
          line: line, column: column, enums: enums, structs: structs)
        return .dictionary(keyType, valueType)
      }
      return .dictionary(.int, .int)
    case .collectionCount(let base, _):
      _ = try expressionType(
        base, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
        column: column, enums: enums, structs: structs)
      return .int
    case .collectionIsEmpty(let base, _):
      _ = try expressionType(
        base, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
        column: column, enums: enums, structs: structs)
      return .bool
    case .stringConcat(let lhs, let rhs):
      let leftType = try expressionType(
        lhs, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
        column: column, enums: enums, structs: structs, expected: .string)
      let rightType = try expressionType(
        rhs, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
        column: column, enums: enums, structs: structs, expected: .string)
      guard leftType == .string, rightType == .string else {
        throw SwiftSourceError(
          "string concatenation requires String operands, found \(leftType.name) and \(rightType.name)",
          line: line, column: column)
      }
      return .string
    case .mapUpdate, .mapAdd, .arrayAppend,
      .arrayInsertAt, .arrayHead, .arrayTail, .arrayLast, .arrayDropLast, .arrayUpdate,
      .dictionaryUpdate, .dictionaryRemove, .setInsert, .setRemove, .arrayContains, .setContains,
      .setConversion, .setUnion, .setIntersection, .setSubtracting, .setSubset, .arrayConcat,
      .arrayRemoveAt, .stringLength, .stringHasPrefix, .stringHasSuffix:
      throw SwiftSourceError(
        "this expression is only generated internally", line: line, column: column)
    }
  }

  private static func mapStructArguments(
    _ declaration: SwiftSourceStruct, arguments: [SwiftSourceCallArgument], line: Int, column: Int
  ) throws -> [SwiftSourceExpr] {
    var provided = [SwiftSourceExpr?](repeating: nil, count: declaration.fields.count)
    var position = 0
    for argument in arguments {
      if let label = argument.label {
        guard let index = declaration.fields.firstIndex(where: { $0.name == label }) else {
          throw SwiftSourceError(
            "struct '\(declaration.name)' has no field '\(label)'", line: line, column: column)
        }
        guard provided[index] == nil else {
          throw SwiftSourceError(
            "argument '\(label)' of '\(declaration.name)' is given twice", line: line,
            column: column)
        }
        provided[index] = argument.value
      } else {
        while position < declaration.fields.count && provided[position] != nil { position += 1 }
        guard position < declaration.fields.count else {
          throw SwiftSourceError(
            "struct '\(declaration.name)' takes \(declaration.fields.count) field(s), found \(arguments.count)",
            line: line, column: column)
        }
        provided[position] = argument.value
        position += 1
      }
    }
    var values: [SwiftSourceExpr] = []
    for (index, field) in declaration.fields.enumerated() {
      if let value = provided[index] {
        values.append(value)
      } else if let initial = field.initial {
        values.append(initial)
      } else {
        throw SwiftSourceError(
          "struct '\(declaration.name)' needs a value for field '\(field.name)'", line: line,
          column: column)
      }
    }
    return values
  }

  private static func mapStructInitializerArguments(
    _ initializer: SwiftSourceClassInitializer, owner: String,
    arguments: [SwiftSourceCallArgument], line: Int, column: Int
  ) throws -> [SwiftSourceExpr] {
    guard arguments.count <= initializer.parameters.count else {
      throw SwiftSourceError(
        "initializer of '\(owner)' takes \(initializer.parameters.count) argument(s), found \(arguments.count)",
        line: line, column: column)
    }
    var values: [SwiftSourceExpr] = []
    for (index, parameter) in initializer.parameters.enumerated() {
      if index < arguments.count {
        let argument = arguments[index]
        if let label = parameter.label {
          guard argument.label == label else {
            throw SwiftSourceError(
              "argument \(index + 1) of '\(owner)' initializer must have label '\(label)'",
              line: line, column: column)
          }
        } else if argument.label != nil {
          throw SwiftSourceError(
            "argument \(index + 1) of '\(owner)' initializer must not have a label",
            line: line, column: column)
        }
        values.append(argument.value)
      } else if let defaultValue = parameter.defaultValue {
        values.append(defaultValue)
      } else {
        throw SwiftSourceError(
          "initializer of '\(owner)' takes \(initializer.parameters.count) argument(s), found \(arguments.count)",
          line: line, column: column)
      }
    }
    return values
  }

  private static func placeholderValue(for type: SwiftSourceType) -> SwiftSourceExpr {
    switch type {
    case .int, .uint: return .integer(0)
    case .bool: return .boolean(false)
    case .string: return .string("")
    case .array, .set, .dictionary: return .arrayLiteral([])
    default: return .modelValue("Null")
    }
  }

  private static func mapArguments(
    _ helper: SwiftSourceFunction, arguments: [SwiftSourceCallArgument], line: Int, column: Int
  ) throws -> [SwiftSourceExpr] {
    guard arguments.count <= helper.parameters.count else {
      throw SwiftSourceError(
        "function '\(helper.name)' takes \(helper.parameters.count) argument(s), found \(arguments.count)",
        line: line, column: column)
    }
    var values: [SwiftSourceExpr] = []
    for (index, parameter) in helper.parameters.enumerated() {
      if index < arguments.count {
        let argument = arguments[index]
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
        values.append(argument.value)
      } else if let defaultValue = parameter.defaultValue {
        values.append(defaultValue)
      } else {
        throw SwiftSourceError(
          "function '\(helper.name)' takes \(helper.parameters.count) argument(s), found \(arguments.count)",
          line: line, column: column)
      }
    }
    return values
  }

  private static func inlineHelperValue(
    _ name: String, arguments: [SwiftSourceCallArgument], environment: inout Environment,
    line: Int, column: Int, depth: Int,
    selfValue: (SwiftSourceExpr, SwiftSourceType)? = nil
  ) throws -> SwiftSourceExpr {
    guard depth < 64 else {
      throw SwiftSourceError(
        "helper recursion is not supported (calling '\(name)')", line: line, column: column)
    }
    guard
      let helper = try resolveGenericHelper(
        name, arguments: arguments, stateTypes: environment.stateTypes,
        localTypes: environment.localTypes, helpers: environment.helpers,
        enums: environment.enums, structs: environment.structs, line: line, column: column)
    else {
      throw SwiftSourceError(
        "unknown function '\(name)'; define it or fix the spelling", line: line, column: column)
    }
    guard let returnType = helper.returnType else {
      throw SwiftSourceError(
        "function '\(name)' does not return a value", line: line, column: column)
    }
    let values = try mapArguments(helper, arguments: arguments, line: line, column: column)
    var resolvedValues: [SwiftSourceExpr] = []
    var localClosures: [String: LocalClosure] = [:]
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
      if case .function = parameter.type {
        localClosures[parameter.name] = try makeLocalClosure(
          value, expected: parameter.type, environment: environment, line: line, column: column)
        continue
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
      symmetricValues: environment.symmetricValues, loopBuilder: environment.loopBuilder,
      proofLoops: environment.proofLoops, catchBody: environment.catchBody)
    helperEnvironment.referenceClasses = environment.referenceClasses
    helperEnvironment.sourceName = environment.sourceName
    helperEnvironment.loopChecks = []
    helperEnvironment.heapVariables = environment.heapVariables
    helperEnvironment.heapGuards = environment.heapGuards
    if let selfValue {
      helperEnvironment.locals["self"] = selfValue.0
      helperEnvironment.localTypes["self"] = selfValue.1
      if case .named(let typeName) = selfValue.1 {
        var fieldTypes: [(String, SwiftSourceType)] = []
        if let declaration = structDeclaration(named: typeName, in: environment.structs) {
          fieldTypes = declaration.fields.map { ($0.name, $0.type) }
        } else if let declaration = environment.classes[typeName] {
          fieldTypes = declaration.fields.compactMap { field in
            field.declaredType.map { (field.name, $0) }
          }
        }
        for (fieldName, fieldType) in fieldTypes where helperEnvironment.locals[fieldName] == nil {
          helperEnvironment.locals[fieldName] = .member(selfValue.0, fieldName)
          helperEnvironment.localTypes[fieldName] = fieldType
        }
      }
    }
    var valueIndex = 0
    for parameter in helper.parameters {
      if let closure = localClosures[parameter.name] {
        helperEnvironment.localClosures[parameter.name] = closure
        helperEnvironment.localTypes[parameter.name] = parameter.type
        continue
      }
      guard valueIndex < resolvedValues.count else { continue }
      helperEnvironment.locals[parameter.name] = resolvedValues[valueIndex]
      helperEnvironment.localTypes[parameter.name] = parameter.type
      valueIndex += 1
    }
    let result = try compileValueBody(
      name, statements: helper.body, returnType: returnType, environment: &helperEnvironment,
      depth: depth, line: helper.line, column: helper.column)
    environment.state = helperEnvironment.state
    environment.heapGuards = helperEnvironment.heapGuards
    environment.loopChecks.append(contentsOf: helperEnvironment.loopChecks)
    environment.didThrow = environment.didThrow || helperEnvironment.didThrow
    environment.didExitTry = environment.didExitTry || helperEnvironment.didExitTry
    return result
  }

  private static func compileValueBody(
    _ name: String, statements: [SwiftSourceStatement], returnType: SwiftSourceType,
    environment: inout Environment, depth: Int, line: Int, column: Int
  ) throws -> SwiftSourceExpr {
    let reserved = Set(environment.localTypes.keys)
      .union(environment.locals.keys)
      .union(environment.stateTypes.keys)
      .union(environment.state.keys)
    let controlFlow = try SwiftControlFlow.lower(
      statements, returnType: returnType, preserveLeadingActionGuards: false,
      reservedNames: reserved, enums: environment.enums, structs: environment.structs)
    guard let valueVariable = controlFlow.valueVariable,
      let exitVariable = controlFlow.exitVariable
    else {
      guard
        let result = try helperValue(
          name: name, statements: statements, environment: &environment, returnType: returnType,
          depth: depth, line: line, column: column)
      else {
        throw SwiftSourceError(
          "helper '\(name)' does not return a value", line: line, column: column)
      }
      return result
    }
    let savedExit = environment.controlFlowExit
    environment.controlFlowExit = exitVariable
    var ignoredGuards: [SwiftSourceExpr] = []
    try compileStatements(
      controlFlow.statements, environment: &environment, allowGuards: false,
      guards: &ignoredGuards, depth: depth + 1)
    environment.controlFlowExit = savedExit
    guard var result = environment.locals[valueVariable] else {
      throw SwiftSourceError(
        "helper '\(name)' does not return a value", line: line, column: column)
    }
    for check in environment.loopChecks {
      result = .choose(check, result, result)
    }
    environment.loopChecks.removeAll()
    return result
  }

  private static func helperValue(
    name: String, statements: [SwiftSourceStatement], environment: inout Environment,
    returnType: SwiftSourceType, depth: Int, line: Int, column: Int
  ) throws -> SwiftSourceExpr? {
    if statements.count > 1,
      case .branch(let condition, let thenBody, let otherwiseBody, let line, let column) =
        statements[0],
      otherwiseBody.isEmpty, thenBody.count == 1,
      case .returnExpression = thenBody[0]
    {
      return try helperValue(
        name: name,
        statements: [
          .branch(
            condition: condition, then: thenBody, otherwise: Array(statements.dropFirst()),
            line: line, column: column)
        ],
        environment: &environment, returnType: returnType, depth: depth, line: line,
        column: column)
    }
    var returned: SwiftSourceExpr?
    for (index, statement) in statements.enumerated() {
      switch statement {
      case .bind(let localName, let declaredType, let value, let line, let column):
        guard environment.localTypes[localName] == nil else {
          throw SwiftSourceError(
            "duplicate local binding '\(localName)'", line: line, column: column)
        }
        let valueType = try expressionType(
          value, stateTypes: environment.stateTypes, localTypes: environment.localTypes,
          helpers: environment.helpers, line: line, column: column, enums: environment.enums,
          structs: environment.structs, expected: declaredType)
        if let declaredType, !isAssignable(valueType, to: declaredType) {
          throw SwiftSourceError(
            "local '\(localName)' is declared \(declaredType.name) but assigned \(valueType.name)",
            line: line, column: column)
        }
        environment.localTypes[localName] = declaredType ?? valueType
        environment.locals[localName] = try resolve(
          value, in: &environment, line: line, column: column, depth: depth + 1,
          expected: declaredType ?? valueType)
      case .returnExpression(let expression, let line, let column):
        guard returned == nil else {
          throw SwiftSourceError(
            "helper '\(name)' has more than one return", line: line, column: column)
        }
        let type = try expressionType(
          expression, stateTypes: environment.stateTypes, localTypes: environment.localTypes,
          helpers: environment.helpers, line: line, column: column, enums: environment.enums,
          structs: environment.structs, expected: returnType)
        guard isAssignable(type, to: returnType) else {
          throw SwiftSourceError(
            "helper '\(name)' returns \(type.name), expected \(returnType.name)", line: line,
            column: column)
        }
        returned = try resolve(
          expression, in: &environment, line: line, column: column, depth: depth + 1,
          expected: returnType)
      case .branch(let condition, let thenBody, let otherwiseBody, let line, let column):
        guard returned == nil else {
          throw SwiftSourceError(
            "helper '\(name)' has more than one return", line: line, column: column)
        }
        let conditionType = try expressionType(
          condition, stateTypes: environment.stateTypes, localTypes: environment.localTypes,
          helpers: environment.helpers, line: line, column: column, enums: environment.enums,
          structs: environment.structs, expected: .bool)
        guard conditionType == .bool else {
          throw SwiftSourceError(
            "helper condition must be Bool, found \(conditionType.name)", line: line,
            column: column)
        }
        let resolvedCondition = try resolve(
          condition, in: &environment, line: line, column: column, depth: depth + 1, expected: .bool
        )
        let beforeBranch = environment
        var thenEnvironment = environment
        var elseEnvironment = environment
        let thenValue = try helperValue(
          name: name, statements: thenBody, environment: &thenEnvironment, returnType: returnType,
          depth: depth + 1, line: line, column: column)
        let elseValue = try helperValue(
          name: name, statements: otherwiseBody, environment: &elseEnvironment,
          returnType: returnType, depth: depth + 1, line: line, column: column)
        let remaining = Array(statements[(index + 1)...])
        switch (thenValue, elseValue) {
        case (let thenResult?, let elseResult?):
          environment = mergeBranches(
            environment: beforeBranch, then: thenEnvironment, otherwise: elseEnvironment,
            condition: resolvedCondition)
          return .choose(resolvedCondition, thenResult, elseResult)
        case (let thenResult?, nil):
          guard
            let elseResult = try helperValue(
              name: name, statements: remaining, environment: &elseEnvironment,
              returnType: returnType, depth: depth + 1, line: line, column: column)
          else {
            throw SwiftSourceError(
              "helper '\(name)' must return a value from both branches of an if", line: line,
              column: column)
          }
          environment = mergeBranches(
            environment: beforeBranch, then: thenEnvironment, otherwise: elseEnvironment,
            condition: resolvedCondition)
          return .choose(resolvedCondition, thenResult, elseResult)
        case (nil, let elseResult?):
          guard
            let thenResult = try helperValue(
              name: name, statements: remaining, environment: &thenEnvironment,
              returnType: returnType, depth: depth + 1, line: line, column: column)
          else {
            throw SwiftSourceError(
              "helper '\(name)' must return a value from both branches of an if", line: line,
              column: column)
          }
          environment = mergeBranches(
            environment: beforeBranch, then: thenEnvironment, otherwise: elseEnvironment,
            condition: resolvedCondition)
          return .choose(resolvedCondition, thenResult, elseResult)
        case (nil, nil):
          environment = mergeBranches(
            environment: beforeBranch, then: thenEnvironment, otherwise: elseEnvironment,
            condition: resolvedCondition)
        }
      case .switchStatement(let value, let cases, let line, let column):
        guard returned == nil else {
          throw SwiftSourceError(
            "helper '\(name)' has more than one return", line: line, column: column)
        }
        let valueType = try expressionType(
          value, stateTypes: environment.stateTypes, localTypes: environment.localTypes,
          helpers: environment.helpers, line: line, column: column, enums: environment.enums,
          structs: environment.structs)
        guard case .named(let enumName) = valueType,
          let declaration = environment.enums[enumName]
        else {
          throw SwiftSourceError(
            "switch requires an enum value, found \(valueType.name)", line: line, column: column)
        }
        for entry in cases {
          for pattern in entry.patterns where !declaration.cases.contains(pattern.caseName) {
            throw SwiftSourceError(
              "enum '\(enumName)' has no case '\(pattern.caseName)'", line: line,
              column: column)
          }
        }
        var nested: [SwiftSourceStatement] = []
        for entry in cases.reversed() {
          if entry.patterns.isEmpty {
            nested = entry.body
            continue
          }
          if nested.isEmpty {
            nested = entry.body
            continue
          }
          let conditions = entry.patterns.map {
            SwiftSourceExpr.binary("==", value, .enumCase(enumName, $0.caseName))
          }
          let condition = conditions.dropFirst().reduce(conditions[0]) {
            SwiftSourceExpr.binary("||", $0, $1)
          }
          nested = [
            .branch(
              condition: condition, then: entry.body, otherwise: nested, line: line,
              column: column)
          ]
        }
        returned = try helperValue(
          name: name, statements: nested, environment: &environment, returnType: returnType,
          depth: depth + 1, line: line, column: column)
      case .block(let blockStatements):
        returned = try helperValue(
          name: name, statements: blockStatements, environment: &environment,
          returnType: returnType, depth: depth + 1, line: line, column: column)
      case .assign, .assignPath, .assignSubscript, .methodStatement, .fieldMethodStatement,
        .call:
        var ignoredGuards: [SwiftSourceExpr] = []
        try compileStatements(
          [statement], environment: &environment, allowGuards: false, guards: &ignoredGuards,
          depth: depth + 1)
      default:
        throw SwiftSourceError(
          "helper '\(name)' must consist of local let bindings and a return expression",
          line: line, column: column)
      }
    }
    return returned
  }

  private static func inlineHelperStatement(
    _ name: String, arguments: [SwiftSourceCallArgument], environment: inout Environment,
    line: Int, column: Int, depth: Int
  ) throws {
    guard depth < 64 else {
      throw SwiftSourceError(
        "helper recursion is not supported (calling '\(name)')", line: line, column: column)
    }
    guard
      let helper = try resolveGenericHelper(
        name, arguments: arguments, stateTypes: environment.stateTypes,
        localTypes: environment.localTypes, helpers: environment.helpers,
        enums: environment.enums, structs: environment.structs, line: line, column: column)
    else {
      throw SwiftSourceError(
        "unknown function '\(name)'; define it or fix the spelling", line: line, column: column)
    }
    let values = try mapArguments(helper, arguments: arguments, line: line, column: column)
    var resolvedValues: [SwiftSourceExpr] = []
    var localClosures: [String: LocalClosure] = [:]
    var inoutBindings: [(parameter: String, target: String, isState: Bool)] = []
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
      if parameter.isInout {
        guard case .variable(let target) = value else {
          throw SwiftSourceError(
            "inout argument for '\(parameter.name)' must be a variable", line: line,
            column: column)
        }
        if let targetType = environment.stateTypes[target] {
          guard environment.mutableVariables.contains(target) else {
            throw SwiftSourceError(
              "cannot pass immutable state variable '\(target)' as inout", line: line,
              column: column)
          }
          guard targetType == parameter.type else {
            throw SwiftSourceError(
              "inout argument for '\(parameter.name)' has type \(targetType.name), expected \(parameter.type.name)",
              line: line, column: column)
          }
          inoutBindings.append((parameter.name, target, true))
          resolvedValues.append(environment.state[target]!)
          continue
        }
        if let targetType = environment.localTypes[target], let local = environment.locals[target] {
          guard targetType == parameter.type else {
            throw SwiftSourceError(
              "inout argument for '\(parameter.name)' has type \(targetType.name), expected \(parameter.type.name)",
              line: line, column: column)
          }
          inoutBindings.append((parameter.name, target, false))
          resolvedValues.append(local)
          continue
        }
        throw SwiftSourceError("unknown variable '\(target)'", line: line, column: column)
      }
      if case .function = parameter.type {
        localClosures[parameter.name] = try makeLocalClosure(
          value, expected: parameter.type, environment: environment, line: line, column: column)
        continue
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
      symmetricValues: environment.symmetricValues, loopBuilder: environment.loopBuilder,
      proofLoops: environment.proofLoops, catchBody: environment.catchBody)
    helperEnvironment.referenceClasses = environment.referenceClasses
    helperEnvironment.sourceName = environment.sourceName
    helperEnvironment.loopChecks = []
    helperEnvironment.heapVariables = environment.heapVariables
    helperEnvironment.heapGuards = environment.heapGuards
    var valueIndex = 0
    for parameter in helper.parameters {
      if let closure = localClosures[parameter.name] {
        helperEnvironment.localClosures[parameter.name] = closure
        helperEnvironment.localTypes[parameter.name] = parameter.type
        continue
      }
      guard valueIndex < resolvedValues.count else { continue }
      helperEnvironment.locals[parameter.name] = resolvedValues[valueIndex]
      helperEnvironment.localTypes[parameter.name] = parameter.type
      valueIndex += 1
    }
    var helperGuards: [SwiftSourceExpr] = []
    try compileStatements(
      helper.body, environment: &helperEnvironment, allowGuards: false, guards: &helperGuards,
      depth: depth + 1)
    environment.state = helperEnvironment.state
    environment.heapGuards = helperEnvironment.heapGuards
    for binding in inoutBindings {
      guard let updated = helperEnvironment.locals[binding.parameter] else { continue }
      if binding.isState {
        environment.state[binding.target] = updated
      } else {
        environment.locals[binding.target] = updated
      }
    }
    environment.didThrow = environment.didThrow || helperEnvironment.didThrow
    environment.didExitTry = environment.didExitTry || helperEnvironment.didExitTry
    environment.loopChecks.append(contentsOf: helperEnvironment.loopChecks)
  }

  private static func statementsReference(
    _ name: String, _ statements: [SwiftSourceStatement]
  ) -> Bool {
    for statement in statements {
      switch statement {
      case .bind(_, _, let value, _, _), .assign(_, _, let value, _, _),
        .assignPath(_, _, _, let value, _, _), .assignSubscript(_, _, _, let value, _, _),
        .returnExpression(let value, _, _), .throwStatement(let value, _, _):
        if value.references.contains(name) { return true }
      case .methodStatement(let base, _, let arguments, _, _):
        if base == name { return true }
        if arguments.contains(where: { $0.value.references.contains(name) }) { return true }
      case .fieldMethodStatement(let base, _, _, let arguments, _, _):
        if base == name { return true }
        if arguments.contains(where: { $0.value.references.contains(name) }) { return true }
      case .branch(let condition, let then, let otherwise, _, _),
        .optionalBranch(_, let condition, let then, let otherwise, _, _),
        .caseBranch(_, let condition, let then, let otherwise, _, _):
        if condition.references.contains(name) { return true }
        if statementsReference(name, then) || statementsReference(name, otherwise) { return true }
      case .guardCondition(let condition, _, _):
        if condition.references.contains(name) { return true }
      case .guardOptionalBind(_, let value, _, _), .guardCase(_, let value, _, _):
        if value.references.contains(name) { return true }
      case .switchStatement(let value, let cases, _, _):
        if value.references.contains(name) { return true }
        if cases.contains(where: { statementsReference(name, $0.body) }) { return true }
      case .block(let body), .forEachCollection(_, _, let body, _, _):
        if statementsReference(name, body) { return true }
      case .forLoop(_, let lower, let upper, _, let body, _, _):
        if lower.references.contains(name) || upper.references.contains(name) { return true }
        if statementsReference(name, body) { return true }
      case .forEachLoop(_, let collection, let body, _, _):
        if collection.references.contains(name) || statementsReference(name, body) { return true }
      case .whileLoop(let condition, let body, _, _):
        if condition.references.contains(name) || statementsReference(name, body) { return true }
      case .tryCatch(let tryBody, let catchBody, _, _):
        if statementsReference(name, tryBody) || statementsReference(name, catchBody) {
          return true
        }
      case .call(_, let arguments, _, _):
        if arguments.contains(where: { $0.value.references.contains(name) }) { return true }
      default:
        break
      }
    }
    return false
  }

  private static func classMethodHelperName(
    for baseType: SwiftSourceType, method: String, structs: [String: SwiftSourceStruct],
    helpers: [String: SwiftSourceFunction]
  ) -> String? {
    if let protocolName = existentialProtocolName(baseType) {
      return protocolMethodHelperName(
        protocolName: protocolName, method: method, structs: structs, helpers: helpers)
    }
    if case .named(let typeName) = baseType, helpers["\(typeName).\(method)"] != nil {
      return "\(typeName).\(method)"
    }
    return nil
  }

  private static func protocolMethodHelperName(
    protocolName: String, method: String, structs: [String: SwiftSourceStruct],
    helpers: [String: SwiftSourceFunction]
  ) -> String? {
    for declaration in structs.values.sorted(by: { $0.name < $1.name })
    where declaration.conformances.contains(protocolName) {
      let key = "\(declaration.name).\(method)"
      if helpers[key] != nil { return key }
    }
    return nil
  }

  private static func resolveProtocolMethodCall(
    protocolName: String, method: String, base: SwiftSourceExpr, baseType: SwiftSourceType,
    arguments: [SwiftSourceCallArgument], environment: inout Environment, line: Int,
    column: Int, depth: Int
  ) throws -> SwiftSourceExpr {
    let conformers = environment.structs.values
      .filter { $0.conformances.contains(protocolName) }
      .map(\.name).sorted()
    let resolvedBase = try resolve(
      base, in: &environment, line: line, column: column, depth: depth)
    var branches: [(String, SwiftSourceExpr)] = []
    for conformer in conformers {
      guard let methodFunction = environment.helpers["\(conformer).\(method)"] else { continue }
      let value = try inlineClassMethodValue(
        methodFunction, className: conformer, baseType: .named(conformer),
        resolvedBase: resolvedBase, arguments: arguments, environment: &environment, line: line,
        column: column, depth: depth)
      branches.append((conformer, value))
    }
    guard let first = branches.first else {
      throw SwiftSourceError(
        "no conforming class implements method '\(method)'", line: line, column: column)
    }
    guard let last = branches.last else { return first.1 }
    var result = last.1
    for branch in branches.dropLast().reversed() {
      result = .choose(
        .binary("==", .member(resolvedBase, "tag"), .string(branch.0)), branch.1, result)
    }
    return result
  }

  private static func specializedMethod(
    _ method: SwiftSourceFunction, typeName: String,
    structs: [String: SwiftSourceStruct]
  ) -> SwiftSourceFunction {
    guard let (base, arguments) = parseGenericName(typeName),
      let declaration = structs[base], !declaration.genericParameters.isEmpty,
      declaration.genericParameters.count == arguments.count
    else { return method }
    let mapping = Dictionary(
      uniqueKeysWithValues: zip(declaration.genericParameters, arguments))
    let parameters = method.parameters.map { parameter in
      SwiftSourceParameter(
        label: parameter.label, name: parameter.name,
        type: substituteType(parameter.type, mapping), defaultValue: parameter.defaultValue,
        isInout: parameter.isInout)
    }
    return SwiftSourceFunction(
      name: method.name, genericParameters: method.genericParameters,
      genericConstraints: method.genericConstraints, parameters: parameters,
      returnType: method.returnType.map { substituteType($0, mapping) }, body: method.body,
      tag: method.tag, isPrivate: method.isPrivate, line: method.line, column: method.column)
  }

  private static func inlineClassMethodValue(
    _ method: SwiftSourceFunction, className: String, baseType: SwiftSourceType,
    resolvedBase: SwiftSourceExpr, arguments: [SwiftSourceCallArgument],
    environment: inout Environment, line: Int, column: Int, depth: Int,
    instanceName: String? = nil
  ) throws -> SwiftSourceExpr {
    let method = specializedMethod(
      method, typeName: baseType.name, structs: environment.structs)
    guard let returnType = method.returnType else {
      throw SwiftSourceError(
        "method '\(method.name)' does not return a value", line: line, column: column)
    }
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
      state: environment.state, locals: environment.locals, localTypes: environment.localTypes,
      stateTypes: environment.stateTypes, mutableVariables: environment.mutableVariables,
      helpers: environment.helpers, enums: environment.enums, structs: environment.structs,
      classes: environment.classes, symmetricValues: environment.symmetricValues,
      loopBuilder: environment.loopBuilder, proofLoops: environment.proofLoops,
      catchBody: environment.catchBody)
    methodEnvironment.referenceClasses = environment.referenceClasses
    methodEnvironment.sourceName = environment.sourceName
    methodEnvironment.loopChecks = []
    methodEnvironment.heapVariables = environment.heapVariables
    methodEnvironment.heapGuards = environment.heapGuards
    methodEnvironment.locals["self"] = resolvedBase
    methodEnvironment.localTypes["self"] = baseType
    let baseName: String = {
      if case .named(let name) = baseType, let (genericBase, _) = parseGenericName(name) {
        return genericBase
      }
      if case .named(let name) = baseType { return name }
      return className
    }()
    for (key, helper) in environment.helpers where key.hasPrefix("\(baseName).") {
      let suffix = String(key.dropFirst(baseName.count + 1))
      guard methodEnvironment.locals[suffix] == nil, helper.tag?.name == "computedProperty",
        let helperType = helper.returnType
      else { continue }
      let value = try inlineHelperValue(
        key, arguments: [], environment: &methodEnvironment, line: line, column: column,
        depth: depth + 1, selfValue: (resolvedBase, baseType))
      methodEnvironment.locals[suffix] = value
      methodEnvironment.localTypes[suffix] = helperType
    }
    for (parameter, value) in zip(method.parameters, resolvedValues) {
      methodEnvironment.locals[parameter.name] = value
      methodEnvironment.localTypes[parameter.name] = parameter.type
    }
    var classFields = Set(environment.classes[className]?.fields.map(\.name) ?? [])
    if let declaration = environment.structs[className] {
      classFields.formUnion(declaration.fields.map(\.name))
    }
    let classMethods = Set(environment.classes[className]?.methods.map(\.name) ?? [])
    let qualified = qualifyingClassMembers(
      method.body, fields: classFields, methods: classMethods)
    let instanceBody =
      environment.referenceClasses.contains(className)
      ? qualified
      : (instanceName.map { replacingSelf(qualified, with: $0) } ?? qualified)
    let result = try compileValueBody(
      "\(className).\(method.name)", statements: instanceBody, returnType: returnType,
      environment: &methodEnvironment, depth: depth + 1, line: line, column: column)
    environment.state = methodEnvironment.state
    environment.heapGuards = methodEnvironment.heapGuards
    environment.loopChecks.append(contentsOf: methodEnvironment.loopChecks)
    environment.didThrow = environment.didThrow || methodEnvironment.didThrow
    environment.didExitTry = environment.didExitTry || methodEnvironment.didExitTry
    return result
  }

  private static func inlineClassMethod(
    _ method: SwiftSourceFunction, instance: String, arguments: [SwiftSourceCallArgument],
    environment: inout Environment, line: Int, column: Int
  ) throws {
    let methodTypeName: String? = {
      if case .named(let name)? = environment.stateTypes[instance] { return name }
      if case .named(let name)? = environment.localTypes[instance] { return name }
      return nil
    }()
    let method = specializedMethod(
      method, typeName: methodTypeName ?? "", structs: environment.structs)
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
      state: environment.state, locals: environment.locals, localTypes: environment.localTypes,
      stateTypes: environment.stateTypes, mutableVariables: environment.mutableVariables,
      helpers: environment.helpers, enums: environment.enums, structs: environment.structs,
      classes: environment.classes, symmetricValues: environment.symmetricValues,
      loopBuilder: environment.loopBuilder, proofLoops: environment.proofLoops,
      catchBody: environment.catchBody)
    methodEnvironment.referenceClasses = environment.referenceClasses
    methodEnvironment.sourceName = environment.sourceName
    methodEnvironment.loopChecks = environment.loopChecks
    methodEnvironment.heapVariables = environment.heapVariables
    for (parameter, value) in zip(method.parameters, resolvedValues) {
      methodEnvironment.locals[parameter.name] = value
      methodEnvironment.localTypes[parameter.name] = parameter.type
    }
    if let typeName = methodTypeName {
      let baseName: String = {
        if let (genericBase, _) = parseGenericName(typeName) { return genericBase }
        return typeName
      }()
      for (key, helper) in environment.helpers where key.hasPrefix("\(baseName).") {
        let suffix = String(key.dropFirst(baseName.count + 1))
        guard methodEnvironment.locals[suffix] == nil, helper.tag?.name == "computedProperty",
          let helperType = helper.returnType
        else { continue }
        let selfType: SwiftSourceType = .named(typeName)
        let value = try inlineHelperValue(
          key, arguments: [], environment: &methodEnvironment, line: line, column: column,
          depth: 2, selfValue: (.variable(instance), selfType))
        methodEnvironment.locals[suffix] = value
        methodEnvironment.localTypes[suffix] = helperType
      }
    }
    var methodGuards: [SwiftSourceExpr] = []
    var classFields = Set<String>()
    var classMethods = Set<String>()
    if let baseType = environment.stateTypes[instance] ?? environment.localTypes[instance],
      case .named(let className) = baseType
    {
      if let declaration = structDeclaration(named: className, in: environment.structs) {
        classFields = Set(declaration.fields.map(\.name))
      }
      classMethods = Set(environment.classes[className]?.methods.map(\.name) ?? [])
    }
    let qualified = qualifyingClassMembers(
      method.body, fields: classFields, methods: classMethods)
    let replaced = replacingSelf(qualified, with: instance)
    let reserved = Set(methodEnvironment.localTypes.keys)
      .union(methodEnvironment.locals.keys)
      .union(methodEnvironment.stateTypes.keys)
    let controlFlow = try SwiftControlFlow.lower(
      replaced, returnType: nil, preserveLeadingActionGuards: false,
      reservedNames: reserved, enums: methodEnvironment.enums,
      structs: methodEnvironment.structs)
    methodEnvironment.controlFlowExit = controlFlow.exitVariable
    try compileStatements(
      controlFlow.statements,
      environment: &methodEnvironment, allowGuards: false, guards: &methodGuards, depth: 1)
    environment.state = methodEnvironment.state
    environment.locals = methodEnvironment.locals
    environment.localTypes = methodEnvironment.localTypes
    environment.didThrow = environment.didThrow || methodEnvironment.didThrow
  }

  private static func staticPropertyVariableName(_ helperName: String) -> String {
    "TlaSwiftStatic_" + helperName.replacingOccurrences(of: ".", with: "_")
  }

  private static let classInstanceLimit = 3

  private static func classConstructorName(
    _ expression: SwiftSourceExpr, in environment: Environment
  ) -> String? {
    guard case .call(let name, let arguments) = expression, arguments.isEmpty,
      environment.classes[name] != nil, environment.referenceClasses.contains(name)
    else { return nil }
    return name
  }

  private static func allocateClassInstance(
    _ className: String, environment: inout Environment, line: Int, column: Int
  ) throws -> SwiftSourceExpr {
    guard let heapName = environment.heapVariables[className],
      let heap = environment.state[heapName],
      let declaration = environment.classes[className]
    else {
      throw SwiftSourceError(
        "class '\(className)' cannot be created here", line: line, column: column)
    }
    let nextID = SwiftSourceExpr.binary(
      "+", .collectionCount(heap, .dictionary), .integer(1))
    environment.heapGuards.append(
      .binary("<=", nextID, .integer(SwiftSourceInteger(String(classInstanceLimit)))))
    var fields: [SwiftSourceRecordField] = []
    for field in declaration.fields {
      if let initial = field.initial {
        let expected = field.declaredType
        let value = try resolve(
          initial, in: &environment, line: line, column: column, expected: expected)
        fields.append(SwiftSourceRecordField(name: field.name, value: value))
      } else if let type = field.declaredType, case .optional = type {
        fields.append(SwiftSourceRecordField(name: field.name, value: .modelValue("Null")))
      } else {
        throw SwiftSourceError(
          "class field '\(field.name)' needs an initial value", line: field.line,
          column: field.column)
      }
    }
    environment.state[heapName] = .mapAdd(heap, nextID, .record(fields))
    return nextID
  }

  private static func inlineHeapClassMethod(
    _ method: SwiftSourceFunction, className: String, instance: SwiftSourceExpr,
    arguments: [SwiftSourceCallArgument], environment: inout Environment, line: Int, column: Int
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
      symmetricValues: environment.symmetricValues, loopBuilder: environment.loopBuilder)
    methodEnvironment.referenceClasses = environment.referenceClasses
    methodEnvironment.sourceName = environment.sourceName
    methodEnvironment.loopChecks = []
    methodEnvironment.heapVariables = environment.heapVariables
    methodEnvironment.heapGuards = environment.heapGuards
    methodEnvironment.locals["self"] = instance
    methodEnvironment.localTypes["self"] = .named(className)
    let baseName: String = {
      if let (genericBase, _) = parseGenericName(className) { return genericBase }
      return className
    }()
    for (key, helper) in environment.helpers where key.hasPrefix("\(baseName).") {
      let suffix = String(key.dropFirst(baseName.count + 1))
      guard methodEnvironment.locals[suffix] == nil, helper.tag?.name == "computedProperty",
        let helperType = helper.returnType
      else { continue }
      let value = try inlineHelperValue(
        key, arguments: [], environment: &methodEnvironment, line: line, column: column,
        depth: 2, selfValue: (instance, .named(className)))
      methodEnvironment.locals[suffix] = value
      methodEnvironment.localTypes[suffix] = helperType
    }
    for (parameter, value) in zip(method.parameters, resolvedValues) {
      methodEnvironment.locals[parameter.name] = value
      methodEnvironment.localTypes[parameter.name] = parameter.type
    }
    var classFields = Set(environment.classes[className]?.fields.map(\.name) ?? [])
    if let declaration = environment.structs[className] {
      classFields.formUnion(declaration.fields.map(\.name))
    }
    let classMethods = Set(environment.classes[className]?.methods.map(\.name) ?? [])
    let qualified = qualifyingClassMembers(
      method.body, fields: classFields, methods: classMethods)
    var methodGuards: [SwiftSourceExpr] = []
    let reserved = Set(methodEnvironment.localTypes.keys)
      .union(methodEnvironment.locals.keys)
      .union(methodEnvironment.stateTypes.keys)
    let controlFlow = try SwiftControlFlow.lower(
      qualified, returnType: nil, preserveLeadingActionGuards: false,
      reservedNames: reserved, enums: methodEnvironment.enums,
      structs: methodEnvironment.structs)
    methodEnvironment.controlFlowExit = controlFlow.exitVariable
    try compileStatements(
      controlFlow.statements, environment: &methodEnvironment,
      allowGuards: false, guards: &methodGuards, depth: 1)
    environment.state = methodEnvironment.state
    environment.heapGuards = methodEnvironment.heapGuards
    environment.loopChecks.append(contentsOf: methodEnvironment.loopChecks)
    environment.didThrow = environment.didThrow || methodEnvironment.didThrow
  }

  private static func qualifyingImplicitSelfCalls(
    _ expression: SwiftSourceExpr, methods: Set<String>
  ) -> SwiftSourceExpr {
    if methods.isEmpty { return expression }
    func transform(_ value: SwiftSourceExpr) -> SwiftSourceExpr {
      qualifyingImplicitSelfCalls(value, methods: methods)
    }
    switch expression {
    case .call(let name, let arguments) where methods.contains(name):
      return .methodCall(
        .variable("self"), name,
        arguments.map { SwiftSourceCallArgument(label: $0.label, value: transform($0.value)) })
    case .not(let value):
      return .not(transform(value))
    case .negate(let value):
      return .negate(transform(value))
    case .binary(let operation, let lhs, let rhs):
      return .binary(operation, transform(lhs), transform(rhs))
    case .choose(let condition, let then, let otherwise):
      return .choose(transform(condition), transform(then), transform(otherwise))
    case .member(let base, let field):
      return .member(transform(base), field)
    case .methodCall(let base, let method, let arguments):
      return .methodCall(
        transform(base), method,
        arguments.map { SwiftSourceCallArgument(label: $0.label, value: transform($0.value)) })
    case .subscriptAccess(let base, let index):
      return .subscriptAccess(transform(base), transform(index))
    case .call(let name, let arguments):
      return .call(
        name,
        arguments.map { SwiftSourceCallArgument(label: $0.label, value: transform($0.value)) })
    case .tuple(let elements):
      return .tuple(elements.map(transform))
    case .record(let fields):
      return .record(
        fields.map { SwiftSourceRecordField(name: $0.name, value: transform($0.value)) })
    case .arrayLiteral(let elements), .collectionLiteral(let elements),
      .setLiteral(let elements):
      return .collectionLiteral(elements.map(transform))
    case .dictionaryLiteral(let entries), .dictionaryValueLiteral(let entries):
      return .dictionaryLiteral(
        entries.map {
          SwiftSourceDictionaryEntry(key: transform($0.key), value: transform($0.value))
        })
    case .enumCaseValue(let enumName, let caseName, let arguments):
      return .enumCaseValue(
        enumName, caseName,
        arguments.map { SwiftSourceCallArgument(label: $0.label, value: transform($0.value)) })
    case .enumTag(let base):
      return .enumTag(transform(base))
    case .enumPayload(let base, let caseName, let field):
      return .enumPayload(transform(base), caseName, field)
    case .collectionCount(let base, let kind):
      return .collectionCount(transform(base), kind)
    case .collectionIsEmpty(let base, let kind):
      return .collectionIsEmpty(transform(base), kind)
    case .arrayAppend(let base, let value):
      return .arrayAppend(transform(base), transform(value))
    case .arrayContains(let base, let value):
      return .arrayContains(transform(base), transform(value))
    case .setContains(let base, let value):
      return .setContains(transform(base), transform(value))
    case .setInsert(let base, let value):
      return .setInsert(transform(base), transform(value))
    case .setRemove(let base, let value):
      return .setRemove(transform(base), transform(value))
    case .closure(let parameters, let body):
      return .closure(parameters: parameters, body: transform(body))
    case .collectionClosure(
      let operation, let base, let initial, let kind, let parameters, let body):
      return .collectionClosure(
        operation: operation, base: transform(base),
        initial: initial.map(transform), kind: kind, parameters: parameters, body: transform(body))
    default:
      return expression
    }
  }

  private static func qualifyingClassMembers(
    _ statements: [SwiftSourceStatement], fields: Set<String>,
    methods: Set<String> = []
  ) -> [SwiftSourceStatement] {
    if fields.isEmpty && methods.isEmpty { return statements }
    let replacements = Dictionary(
      uniqueKeysWithValues: fields.map { ($0, SwiftSourceExpr.member(.variable("self"), $0)) })
    func value(_ expression: SwiftSourceExpr) -> SwiftSourceExpr {
      let substituted = substitutingVariables(expression, with: replacements)
      return qualifyingImplicitSelfCalls(substituted, methods: methods)
    }
    return statements.map { statement in
      switch statement {
      case .bind(let name, let declaredType, let expression, let line, let column):
        return .bind(
          name: name, declaredType: declaredType, value: value(expression), line: line,
          column: column)
      case .assign(let name, let op, let expression, let line, let column):
        if fields.contains(name) {
          return .assignPath(
            base: "self", path: [name], operator: op, value: value(expression), line: line,
            column: column)
        }
        return .assign(
          name: name, operator: op, value: value(expression), line: line, column: column)
      case .assignPath(let base, let path, let op, let expression, let line, let column):
        return .assignPath(
          base: base, path: path, operator: op, value: value(expression), line: line,
          column: column)
      case .assignSubscript(let base, let index, let op, let expression, let line, let column):
        if fields.contains(base) {
          return .fieldSubscriptStatement(
            base: "self", path: [base], index: value(index), operator: op,
            value: value(expression), line: line, column: column)
        }
        return .assignSubscript(
          base: base, index: value(index), operator: op, value: value(expression), line: line,
          column: column)
      case .fieldSubscriptStatement(
        let base, let path, let index, let op, let expression,
        let line, let column):
        return .fieldSubscriptStatement(
          base: base, path: path, index: value(index), operator: op, value: value(expression),
          line: line, column: column)
      case .branch(let condition, let then, let otherwise, let line, let column):
        return .branch(
          condition: value(condition),
          then: qualifyingClassMembers(then, fields: fields, methods: methods),
          otherwise: qualifyingClassMembers(otherwise, fields: fields, methods: methods),
          line: line,
          column: column)
      case .optionalBranch(
        let name, let expression, let then, let otherwise, let line,
        let column):
        return .optionalBranch(
          name: name, value: value(expression),
          then: qualifyingClassMembers(then, fields: fields, methods: methods),
          otherwise: qualifyingClassMembers(otherwise, fields: fields, methods: methods),
          line: line,
          column: column)
      case .caseBranch(
        let pattern, let expression, let then, let otherwise, let line,
        let column):
        return .caseBranch(
          pattern: pattern, value: value(expression),
          then: qualifyingClassMembers(then, fields: fields, methods: methods),
          otherwise: qualifyingClassMembers(otherwise, fields: fields, methods: methods),
          line: line,
          column: column)
      case .guardCondition(let condition, let line, let column):
        return .guardCondition(value(condition), line: line, column: column)
      case .guardOptionalBind(let name, let expression, let line, let column):
        return .guardOptionalBind(name: name, value: value(expression), line: line, column: column)
      case .guardCase(let pattern, let expression, let line, let column):
        return .guardCase(pattern: pattern, value: value(expression), line: line, column: column)
      case .switchStatement(let expression, let cases, let line, let column):
        return .switchStatement(
          value: value(expression),
          cases: cases.map {
            SwiftSourceSwitchCase(
              patterns: $0.patterns,
              body: qualifyingClassMembers($0.body, fields: fields, methods: methods))
          }, line: line, column: column)
      case .block(let body):
        return .block(qualifyingClassMembers(body, fields: fields, methods: methods))
      case .returnExpression(let expression, let line, let column):
        return .returnExpression(value(expression), line: line, column: column)
      case .throwStatement(let expression, let line, let column):
        return .throwStatement(value(expression), line: line, column: column)
      case .methodStatement(let base, let method, let arguments, let line, let column):
        let resolvedBase = fields.contains(base) ? "self" : base
        if fields.contains(base) {
          return .fieldMethodStatement(
            base: "self", path: [base], method: method,
            arguments: arguments.map {
              SwiftSourceCallArgument(label: $0.label, value: value($0.value))
            }, line: line, column: column)
        }
        return .methodStatement(
          base: resolvedBase, method: method,
          arguments: arguments.map {
            SwiftSourceCallArgument(label: $0.label, value: value($0.value))
          }, line: line, column: column)
      case .call(let name, let arguments, let line, let column):
        let mapped = arguments.map {
          SwiftSourceCallArgument(label: $0.label, value: value($0.value))
        }
        if methods.contains(name) {
          return .methodStatement(
            base: "self", method: name, arguments: mapped, line: line, column: column)
        }
        return .call(name, mapped, line: line, column: column)
      case .forEachCollection(let base, let parameters, let body, let line, let column):
        return .forEachCollection(
          base: base, parameters: parameters,
          body: qualifyingClassMembers(body, fields: fields, methods: methods), line: line,
          column: column)
      case .forLoop(
        let variable, let lower, let upper, let inclusive, let body, let line,
        let column):
        return .forLoop(
          variable: variable, lower: value(lower), upper: value(upper), inclusive: inclusive,
          body: qualifyingClassMembers(body, fields: fields, methods: methods), line: line,
          column: column)
      case .forEachLoop(let variable, let collection, let body, let line, let column):
        return .forEachLoop(
          variable: variable, collection: value(collection),
          body: qualifyingClassMembers(body, fields: fields, methods: methods), line: line,
          column: column)
      case .whileLoop(let condition, let body, let line, let column):
        return .whileLoop(
          condition: value(condition),
          body: qualifyingClassMembers(body, fields: fields, methods: methods), line: line,
          column: column)
      case .tryCatch(let tryBody, let catchBody, let line, let column):
        return .tryCatch(
          tryBody: qualifyingClassMembers(tryBody, fields: fields, methods: methods),
          catchBody: qualifyingClassMembers(catchBody, fields: fields, methods: methods),
          line: line, column: column)
      default:
        return statement
      }
    }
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
      case .fieldSubscriptStatement(
        let base, let path, let index, let op, let value,
        let line, let column):
        return .fieldSubscriptStatement(
          base: base == "self" ? instance : base, path: path,
          index: replacingSelf(index, with: instance), operator: op,
          value: replacingSelf(value, with: instance), line: line, column: column)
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
      case .forEachCollection(let base, let parameters, let body, let line, let column):
        return .forEachCollection(
          base: base == "self" ? instance : base, parameters: parameters,
          body: replacingSelf(body, with: instance), line: line, column: column)
      case .forLoop(
        let variable, let lower, let upper, let inclusive, let body, let line,
        let column):
        return .forLoop(
          variable: variable, lower: replacingSelf(lower, with: instance),
          upper: replacingSelf(upper, with: instance), inclusive: inclusive,
          body: replacingSelf(body, with: instance), line: line, column: column)
      case .forEachLoop(let variable, let collection, let body, let line, let column):
        return .forEachLoop(
          variable: variable, collection: replacingSelf(collection, with: instance),
          body: replacingSelf(body, with: instance), line: line, column: column)
      case .whileLoop(let condition, let body, let line, let column):
        return .whileLoop(
          condition: replacingSelf(condition, with: instance),
          body: replacingSelf(body, with: instance), line: line, column: column)
      case .branch(let condition, let thenStatements, let elseStatements, let line, let column):
        return .branch(
          condition: replacingSelf(condition, with: instance),
          then: replacingSelf(thenStatements, with: instance),
          otherwise: replacingSelf(elseStatements, with: instance), line: line, column: column)
      case .block(let body):
        return .block(replacingSelf(body, with: instance))
      case .bind(let name, let declaredType, let value, let line, let column):
        return .bind(
          name: name, declaredType: declaredType,
          value: replacingSelf(value, with: instance), line: line, column: column)
      case .optionalBranch(let name, let value, let then, let otherwise, let line, let column):
        return .optionalBranch(
          name: name, value: replacingSelf(value, with: instance),
          then: replacingSelf(then, with: instance),
          otherwise: replacingSelf(otherwise, with: instance), line: line, column: column)
      case .caseBranch(let pattern, let value, let then, let otherwise, let line, let column):
        return .caseBranch(
          pattern: pattern, value: replacingSelf(value, with: instance),
          then: replacingSelf(then, with: instance),
          otherwise: replacingSelf(otherwise, with: instance), line: line, column: column)
      case .guardOptionalBind(let name, let value, let line, let column):
        return .guardOptionalBind(
          name: name, value: replacingSelf(value, with: instance), line: line, column: column)
      case .guardCase(let pattern, let value, let line, let column):
        return .guardCase(
          pattern: pattern, value: replacingSelf(value, with: instance), line: line, column: column)
      case .switchStatement(let value, let cases, let line, let column):
        return .switchStatement(
          value: replacingSelf(value, with: instance),
          cases: cases.map {
            SwiftSourceSwitchCase(
              patterns: $0.patterns, body: replacingSelf($0.body, with: instance))
          }, line: line, column: column)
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

  private static func substitutingVariables(
    _ expression: SwiftSourceExpr, with replacements: [String: SwiftSourceExpr]
  ) -> SwiftSourceExpr {
    if replacements.isEmpty { return expression }
    switch expression {
    case .variable(let name):
      return replacements[name] ?? expression
    case .not(let value):
      return .not(substitutingVariables(value, with: replacements))
    case .negate(let value):
      return .negate(substitutingVariables(value, with: replacements))
    case .binary(let op, let lhs, let rhs):
      return .binary(
        op, substitutingVariables(lhs, with: replacements),
        substitutingVariables(rhs, with: replacements))
    case .choose(let condition, let then, let otherwise):
      return .choose(
        substitutingVariables(condition, with: replacements),
        substitutingVariables(then, with: replacements),
        substitutingVariables(otherwise, with: replacements))
    case .call(let name, let arguments):
      return .call(
        name,
        arguments.map {
          SwiftSourceCallArgument(
            label: $0.label, value: substitutingVariables($0.value, with: replacements))
        })
    case .member(let base, let field):
      return .member(substitutingVariables(base, with: replacements), field)
    case .methodCall(let base, let method, let arguments):
      return .methodCall(
        substitutingVariables(base, with: replacements), method,
        arguments.map {
          SwiftSourceCallArgument(
            label: $0.label, value: substitutingVariables($0.value, with: replacements))
        })
    case .subscriptAccess(let base, let index):
      return .subscriptAccess(
        substitutingVariables(base, with: replacements),
        substitutingVariables(index, with: replacements))
    case .tuple(let elements):
      return .tuple(elements.map { substitutingVariables($0, with: replacements) })
    case .record(let fields):
      return .record(
        fields.map {
          SwiftSourceRecordField(
            name: $0.name, value: substitutingVariables($0.value, with: replacements))
        })
    case .update(let base, let path, let value):
      return .update(
        substitutingVariables(base, with: replacements), path,
        substitutingVariables(value, with: replacements))
    case .closure(let parameters, let body):
      return .closure(
        parameters: parameters,
        body: substitutingVariables(body, with: replacements))
    case .collectionClosure(
      let operation, let base, let initial, let kind, let parameters, let body):
      return .collectionClosure(
        operation: operation, base: substitutingVariables(base, with: replacements),
        initial: initial.map { substitutingVariables($0, with: replacements) }, kind: kind,
        parameters: parameters, body: substitutingVariables(body, with: replacements))
    case .collectionLiteral(let elements), .arrayLiteral(let elements), .setLiteral(let elements):
      return .collectionLiteral(elements.map { substitutingVariables($0, with: replacements) })
    case .dictionaryLiteral(let entries), .dictionaryValueLiteral(let entries):
      return .dictionaryLiteral(
        entries.map {
          SwiftSourceDictionaryEntry(
            key: substitutingVariables($0.key, with: replacements),
            value: substitutingVariables($0.value, with: replacements))
        })
    case .enumCaseValue(let enumName, let caseName, let arguments):
      return .enumCaseValue(
        enumName, caseName,
        arguments.map {
          SwiftSourceCallArgument(
            label: $0.label, value: substitutingVariables($0.value, with: replacements))
        })
    case .enumTag(let base):
      return .enumTag(substitutingVariables(base, with: replacements))
    case .enumPayload(let base, let caseName, let field):
      return .enumPayload(
        substitutingVariables(base, with: replacements), caseName, field)
    case .collectionCount(let base, let kind):
      return .collectionCount(substitutingVariables(base, with: replacements), kind)
    case .collectionIsEmpty(let base, let kind):
      return .collectionIsEmpty(substitutingVariables(base, with: replacements), kind)
    case .arrayAppend(let base, let value):
      return .arrayAppend(
        substitutingVariables(base, with: replacements),
        substitutingVariables(value, with: replacements))
    case .arrayConcat(let lhs, let rhs):
      return .arrayConcat(
        substitutingVariables(lhs, with: replacements),
        substitutingVariables(rhs, with: replacements))
    case .intRange(let lower, let upper, let inclusive, let indexName):
      return .intRange(
        lower: substitutingVariables(lower, with: replacements),
        upper: substitutingVariables(upper, with: replacements),
        inclusive: inclusive, indexName: indexName)
    case .arrayRemoveAt(let base, let index):
      return .arrayRemoveAt(
        substitutingVariables(base, with: replacements),
        substitutingVariables(index, with: replacements))
    case .stringLength(let base):
      return .stringLength(substitutingVariables(base, with: replacements))
    case .stringHasPrefix(let base, let value):
      return .stringHasPrefix(
        substitutingVariables(base, with: replacements),
        substitutingVariables(value, with: replacements))
    case .stringHasSuffix(let base, let value):
      return .stringHasSuffix(
        substitutingVariables(base, with: replacements),
        substitutingVariables(value, with: replacements))
    case .stringConcat(let lhs, let rhs):
      return .stringConcat(
        substitutingVariables(lhs, with: replacements),
        substitutingVariables(rhs, with: replacements))
    case .stringValue(let value):
      return .stringValue(substitutingVariables(value, with: replacements))
    case .dictionaryRemove(let base, let key):
      return .dictionaryRemove(
        substitutingVariables(base, with: replacements),
        substitutingVariables(key, with: replacements))
    case .arrayInsertAt(let base, let index, let value):
      return .arrayInsertAt(
        substitutingVariables(base, with: replacements),
        substitutingVariables(index, with: replacements),
        substitutingVariables(value, with: replacements))
    case .dictionaryKeys(let base):
      return .dictionaryKeys(substitutingVariables(base, with: replacements))
    case .dictionaryValues(let base):
      return .dictionaryValues(substitutingVariables(base, with: replacements))
    case .arrayUpdate(let base, let index, let value):
      return .arrayUpdate(
        substitutingVariables(base, with: replacements),
        substitutingVariables(index, with: replacements),
        substitutingVariables(value, with: replacements))
    case .dictionaryUpdate(let base, let key, let value):
      return .dictionaryUpdate(
        substitutingVariables(base, with: replacements),
        substitutingVariables(key, with: replacements),
        substitutingVariables(value, with: replacements))
    case .setInsert(let base, let value):
      return .setInsert(
        substitutingVariables(base, with: replacements),
        substitutingVariables(value, with: replacements))
    case .setRemove(let base, let value):
      return .setRemove(
        substitutingVariables(base, with: replacements),
        substitutingVariables(value, with: replacements))
    case .arrayContains(let base, let value):
      return .arrayContains(
        substitutingVariables(base, with: replacements),
        substitutingVariables(value, with: replacements))
    case .setContains(let base, let value):
      return .setContains(
        substitutingVariables(base, with: replacements),
        substitutingVariables(value, with: replacements))
    case .setConversion(let base, let kind):
      return .setConversion(substitutingVariables(base, with: replacements), kind)
    case .arrayHead(let base):
      return .arrayHead(substitutingVariables(base, with: replacements))
    case .arrayTail(let base):
      return .arrayTail(substitutingVariables(base, with: replacements))
    case .arrayLast(let base):
      return .arrayLast(substitutingVariables(base, with: replacements))
    case .arrayDropLast(let base):
      return .arrayDropLast(substitutingVariables(base, with: replacements))
    default:
      return expression
    }
  }

  private static func replacingSelf(
    _ expression: SwiftSourceExpr, with instance: String
  ) -> SwiftSourceExpr {
    substitutingVariables(expression, with: ["self": .variable(instance)])
  }

  @_optimize(none)
  private static func resolve(
    _ expression: SwiftSourceExpr, in environment: inout Environment, line: Int, column: Int,
    depth: Int = 0, expected: SwiftSourceType? = nil
  ) throws -> SwiftSourceExpr {
    if let expected, let protocolName = existentialProtocolName(expected) {
      if case .record = expression {
        return try resolve(
          expression, in: &environment, line: line, column: column, depth: depth)
      }
      let actualType = try expressionType(
        expression, stateTypes: environment.stateTypes, localTypes: environment.localTypes,
        helpers: environment.helpers, line: line, column: column, enums: environment.enums,
        structs: environment.structs)
      if case .named(let actualName) = actualType, actualName != expected.name,
        !actualName.hasPrefix("any ")
      {
        guard
          protocolFits(
            actualName, protocolName: protocolName, classes: environment.classes,
            structs: environment.structs)
        else {
          throw SwiftSourceError(
            "type '\(actualName)' does not conform to protocol '\(protocolName)'",
            line: line, column: column)
        }
        let resolved: SwiftSourceExpr
        if case .call(actualName, let arguments) = expression, arguments.isEmpty,
          let declaration = environment.classes[actualName]
        {
          var fields: [SwiftSourceRecordField] = []
          for field in declaration.fields {
            guard let initial = field.initial else {
              throw SwiftSourceError(
                "class field '\(field.name)' needs an initial value", line: field.line,
                column: field.column)
            }
            fields.append(
              SwiftSourceRecordField(
                name: field.name,
                value: try resolve(
                  initial, in: &environment, line: line, column: column, depth: depth)))
          }
          resolved = .record(fields)
        } else {
          resolved = try resolve(
            expression, in: &environment, line: line, column: column, depth: depth,
            expected: actualType)
        }
        return try packProtocolValue(resolved, typeName: actualName, structs: environment.structs)
      }
    }
    switch expression {
    case .integer, .boolean:
      return expression
    case .string(let value):
      if environment.symmetricValues.contains(value) { return .variable(value) }
      return expression
    case .variable(let name):
      if let value = environment.locals[name] { return value }
      if let value = environment.state[name] { return value }
      throw SwiftSourceError(
        "unknown variable '\(name)'; declare it with var or let, or fix the spelling", line: line,
        column: column)
    case .awaitExpression(let value):
      return try resolve(
        value, in: &environment, line: line, column: column, depth: depth, expected: expected)
    case .not(let value):
      return .not(try resolve(value, in: &environment, line: line, column: column, depth: depth))
    case .negate(let value):
      return .negate(try resolve(value, in: &environment, line: line, column: column, depth: depth))
    case .binary(let operation, let lhs, let rhs):
      if operation == "==" || operation == "!=", !environment.referenceClasses.isEmpty {
        let leftType = try expressionType(
          lhs, stateTypes: environment.stateTypes, localTypes: environment.localTypes,
          helpers: environment.helpers, line: line, column: column, enums: environment.enums,
          structs: environment.structs)
        if case .named(let typeName) = leftType,
          environment.referenceClasses.contains(typeName)
        {
          throw SwiftSourceError(
            "class instances can only be compared with === or a user-defined == function",
            line: line, column: column)
        }
      }
      if operation == "..." || operation == "..<" {
        let leftType = try expressionType(
          lhs, stateTypes: environment.stateTypes, localTypes: environment.localTypes,
          helpers: environment.helpers, line: line, column: column, enums: environment.enums,
          structs: environment.structs, expected: .int)
        let rightType = try expressionType(
          rhs, stateTypes: environment.stateTypes, localTypes: environment.localTypes,
          helpers: environment.helpers, line: line, column: column, enums: environment.enums,
          structs: environment.structs, expected: leftType)
        guard leftType.isInteger, rightType.isInteger else {
          throw SwiftSourceError(
            "range bounds must be Int, found \(leftType.name) and \(rightType.name)", line: line,
            column: column)
        }
        let resolvedLower = try resolve(
          lhs, in: &environment, line: line, column: column, depth: depth, expected: leftType)
        let resolvedUpper = try resolve(
          rhs, in: &environment, line: line, column: column, depth: depth, expected: leftType)
        environment.closureSerial += 1
        let indexName = "TlaSwiftRangeIdx\(line)_\(column)_\(environment.closureSerial)"
        return .intRange(
          lower: resolvedLower, upper: resolvedUpper, inclusive: operation == "...",
          indexName: indexName)
      }
      if operation == "??" {
        let left = try resolve(
          lhs, in: &environment, line: line, column: column, depth: depth)
        let isNil = SwiftSourceExpr.binary("==", left, .modelValue("Null"))
        var rhsEnvironment = environment
        let right = try resolve(
          rhs, in: &rhsEnvironment, line: line, column: column, depth: depth)
        let before = environment
        environment = mergeBranches(
          environment: before, then: rhsEnvironment, otherwise: before, condition: isNil)
        try propagateShortCircuitFlags(
          into: &environment, condition: isNil, then: rhsEnvironment, otherwise: before,
          line: line, column: column)
        return .choose(isNil, right, left)
      }
      if operation == "&&" {
        let left = try resolve(
          lhs, in: &environment, line: line, column: column, depth: depth)
        var rhsEnvironment = environment
        let right = try resolve(
          rhs, in: &rhsEnvironment, line: line, column: column, depth: depth)
        let before = environment
        environment = mergeBranches(
          environment: before, then: rhsEnvironment, otherwise: before, condition: left)
        try propagateShortCircuitFlags(
          into: &environment, condition: left, then: rhsEnvironment, otherwise: before,
          line: line, column: column)
        return .binary("&&", left, right)
      }
      if operation == "||" {
        let left = try resolve(
          lhs, in: &environment, line: line, column: column, depth: depth)
        var rhsEnvironment = environment
        let right = try resolve(
          rhs, in: &rhsEnvironment, line: line, column: column, depth: depth)
        let before = environment
        environment = mergeBranches(
          environment: before, then: before, otherwise: rhsEnvironment, condition: left)
        try propagateShortCircuitFlags(
          into: &environment, condition: left, then: before, otherwise: rhsEnvironment,
          line: line, column: column)
        return .binary("||", left, right)
      }
      if operation == "===" || operation == "!==" {
        func unwrapOptional(_ type: SwiftSourceType) -> SwiftSourceType {
          if case .optional(let inner) = type { return unwrapOptional(inner) }
          return type
        }
        for operand in [lhs, rhs] {
          if case .nilLiteral = operand { continue }
          let type = try expressionType(
            operand, stateTypes: environment.stateTypes, localTypes: environment.localTypes,
            helpers: environment.helpers, line: line, column: column, enums: environment.enums,
            structs: environment.structs)
          if case .named(let typeName) = unwrapOptional(type),
            environment.referenceClasses.contains(typeName)
          {
            continue
          }
          throw SwiftSourceError(
            "operator '\(operation)' requires heap-modeled class instances",
            line: line, column: column)
        }
      }
      let resolvedOperation: String
      switch operation {
      case "===": resolvedOperation = "=="
      case "!==": resolvedOperation = "!="
      case "&+", "&-", "&*": resolvedOperation = String(operation.dropFirst())
      default: resolvedOperation = operation
      }
      if operation == "==" || operation == "!=" {
        if case .nilLiteral = rhs, case .subscriptAccess(let base, let key) = lhs {
          let resolvedBase = try resolve(
            base, in: &environment, line: line, column: column, depth: depth)
          let resolvedKey = try resolve(
            key, in: &environment, line: line, column: column, depth: depth)
          let present = SwiftSourceExpr.setContains(
            .dictionaryKeys(resolvedBase), resolvedKey)
          return operation == "!=" ? present : .not(present)
        }
        if case .nilLiteral = lhs, case .subscriptAccess(let base, let key) = rhs {
          let resolvedBase = try resolve(
            base, in: &environment, line: line, column: column, depth: depth)
          let resolvedKey = try resolve(
            key, in: &environment, line: line, column: column, depth: depth)
          let present = SwiftSourceExpr.setContains(
            .dictionaryKeys(resolvedBase), resolvedKey)
          return operation == "!=" ? present : .not(present)
        }
      }
      if operation == "+" {
        let leftType = try expressionType(
          lhs, stateTypes: environment.stateTypes, localTypes: environment.localTypes,
          helpers: environment.helpers, line: line, column: column, enums: environment.enums,
          structs: environment.structs)
        if leftType == .string {
          let left = try resolve(
            lhs, in: &environment, line: line, column: column, depth: depth)
          let right = try resolve(
            rhs, in: &environment, line: line, column: column, depth: depth)
          return .stringConcat(left, right)
        }
        if case .array = leftType {
          let left = try resolve(
            lhs, in: &environment, line: line, column: column, depth: depth)
          let right = try resolve(
            rhs, in: &environment, line: line, column: column, depth: depth)
          return .arrayConcat(left, right)
        }
      }
      switch resolvedOperation {
      case "+", "-", "*", "/", "%", "&", "|", "^", "~", "<<", ">>",
        "==", "!=", "<", ">", "<=", ">=", "&&", "||":
        break
      default:
        throw SwiftSourceError(
          "unsupported operator '\(operation)'", line: line, column: column)
      }
      return .binary(
        resolvedOperation,
        try resolve(lhs, in: &environment, line: line, column: column, depth: depth),
        try resolve(rhs, in: &environment, line: line, column: column, depth: depth))
    case .choose(let condition, let then, let otherwise):
      let resolvedCondition = try resolve(
        condition, in: &environment, line: line, column: column, depth: depth)
      var thenEnvironment = environment
      let resolvedThen = try resolve(
        then, in: &thenEnvironment, line: line, column: column, depth: depth, expected: expected)
      var elseEnvironment = environment
      let resolvedElse = try resolve(
        otherwise, in: &elseEnvironment, line: line, column: column, depth: depth,
        expected: expected)
      let before = environment
      environment = mergeBranches(
        environment: before, then: thenEnvironment, otherwise: elseEnvironment,
        condition: resolvedCondition)
      try propagateShortCircuitFlags(
        into: &environment, condition: resolvedCondition, then: thenEnvironment,
        otherwise: elseEnvironment, line: line, column: column)
      return .choose(resolvedCondition, resolvedThen, resolvedElse)
    case .member(let base, let field):
      if case .variable(let typeName) = base,
        let staticValue = environment.state[
          staticPropertyVariableName("\(typeName).\(field)")]
      {
        return staticValue
      }
      if case .variable(let typeName) = base, environment.stateTypes[typeName] == nil,
        environment.localTypes[typeName] == nil,
        environment.helpers["\(typeName).\(field)"] != nil
      {
        return try inlineHelperValue(
          "\(typeName).\(field)", arguments: [], environment: &environment, line: line,
          column: column, depth: depth)
      }
      if case .variable(let baseName) = base,
        environment.locals[baseName] == nil,
        let baseType = environment.localTypes[baseName],
        case .labeledTuple = baseType
      {
        return .variable(field)
      }
      if case .variable(let typeName) = base, let declaration = environment.enums[typeName],
        field == "allCases"
      {
        guard declaration.isCaseIterable else {
          throw SwiftSourceError(
            "enum '\(typeName)' does not conform to CaseIterable; add ': CaseIterable' to its declaration",
            line: line, column: column)
        }
        guard !enumHasAssociatedValues(declaration) else {
          throw SwiftSourceError(
            "CaseIterable.allCases is not supported for enum '\(typeName)' with associated values",
            line: line, column: column)
        }
        return .arrayLiteral(
          declaration.cases.map { declaration.isSymmetric ? .modelValue($0) : .string($0) })
      }
      if case .variable(let typeName) = base, let declaration = environment.enums[typeName],
        declaration.cases.contains(field)
      {
        if enumHasAssociatedValues(declaration) {
          return .record([SwiftSourceRecordField(name: "tag", value: .string(field))])
        }
        return .string(field)
      }
      let baseType = try expressionType(
        base, stateTypes: environment.stateTypes, localTypes: environment.localTypes,
        helpers: environment.helpers, line: line, column: column,
        enums: environment.enums, structs: environment.structs)
      let resolvedBase = try resolve(
        base, in: &environment, line: line, column: column, depth: depth)
      if case .optional(let innerType) = baseType {
        let present = SwiftSourceExpr.binary("!=", resolvedBase, .modelValue("Null"))
        let memberValue: SwiftSourceExpr
        switch innerType {
        case .named(let typeName):
          if environment.referenceClasses.contains(typeName),
            let heapName = environment.heapVariables[typeName],
            let heapValue = environment.state[heapName]
          {
            memberValue = .member(.subscriptAccess(heapValue, resolvedBase), field)
          } else {
            memberValue = .member(resolvedBase, field)
          }
        case .array:
          if field == "count" {
            memberValue = .collectionCount(resolvedBase, .array)
          } else if field == "isEmpty" {
            memberValue = .collectionIsEmpty(resolvedBase, .array)
          } else {
            memberValue = .member(resolvedBase, field)
          }
        case .dictionary:
          if field == "count" {
            memberValue = .collectionCount(resolvedBase, .dictionary)
          } else if field == "isEmpty" {
            memberValue = .collectionIsEmpty(resolvedBase, .dictionary)
          } else if field == "keys" {
            memberValue = .dictionaryKeys(resolvedBase)
          } else if field == "values" {
            memberValue = .dictionaryValues(resolvedBase)
          } else {
            memberValue = .member(resolvedBase, field)
          }
        case .string:
          if field == "count" {
            memberValue = .stringLength(resolvedBase)
          } else if field == "isEmpty" {
            memberValue = .binary("==", .stringLength(resolvedBase), .integer(0))
          } else {
            memberValue = .member(resolvedBase, field)
          }
        default:
          memberValue = .member(resolvedBase, field)
        }
        return .choose(present, memberValue, .modelValue("Null"))
      }
      if case .named(let typeName) = baseType {
        let helperKey: String? = {
          if environment.helpers["\(typeName).\(field)"] != nil {
            return "\(typeName).\(field)"
          }
          if let (base, _) = parseGenericName(typeName),
            environment.helpers["\(base).\(field)"] != nil
          {
            return "\(base).\(field)"
          }
          return nil
        }()
        if let helperKey {
          return try inlineHelperValue(
            helperKey, arguments: [], environment: &environment, line: line,
            column: column, depth: depth, selfValue: (resolvedBase, baseType))
        }
        if environment.referenceClasses.contains(typeName),
          let heapName = environment.heapVariables[typeName],
          let heapValue = environment.state[heapName]
        {
          return .member(.subscriptAccess(heapValue, resolvedBase), field)
        }
      }
      if case .named(let enumName) = baseType, let declaration = environment.enums[enumName],
        field == "rawValue"
      {
        guard let rawType = declaration.rawType else {
          throw SwiftSourceError(
            "enum '\(enumName)' has no raw type", line: line, column: column)
        }
        var result: SwiftSourceExpr? = nil
        for caseName in declaration.cases.reversed() {
          guard let rawExpression = declaration.rawValues[caseName] else { continue }
          let rawValue = try resolve(
            rawExpression, in: &environment, line: line, column: column, depth: depth,
            expected: rawType)
          let condition = SwiftSourceExpr.binary(
            "==", resolvedBase, .enumCase(enumName, caseName))
          result = result.map { .choose(condition, rawValue, $0) } ?? rawValue
        }
        guard let result else {
          throw SwiftSourceError(
            "enum '\(enumName)' has no raw values", line: line, column: column)
        }
        return result
      }
      switch baseType {
      case .array:
        if field == "count" { return .collectionCount(resolvedBase, .array) }
        if field == "isEmpty" { return .collectionIsEmpty(resolvedBase, .array) }
        if field == "first" {
          return .choose(
            .collectionIsEmpty(resolvedBase, .array), .modelValue("Null"),
            .arrayHead(resolvedBase))
        }
        if field == "last" {
          return .choose(
            .collectionIsEmpty(resolvedBase, .array), .modelValue("Null"),
            .arrayLast(resolvedBase))
        }
      case .set:
        if field == "count" { return .collectionCount(resolvedBase, .set) }
        if field == "isEmpty" { return .collectionIsEmpty(resolvedBase, .set) }
      case .dictionary:
        if field == "count" { return .collectionCount(resolvedBase, .dictionary) }
        if field == "isEmpty" { return .collectionIsEmpty(resolvedBase, .dictionary) }
        if field == "keys" { return .dictionaryKeys(resolvedBase) }
        if field == "values" { return .dictionaryValues(resolvedBase) }
      case .string:
        if field == "count" { return .stringLength(resolvedBase) }
        if field == "isEmpty" {
          return .binary("==", .stringLength(resolvedBase), .integer(0))
        }
      default:
        break
      }
      return .member(resolvedBase, field)
    case .enumCase(let enumName, let name):
      let contextualName: String?
      if let enumName {
        contextualName = enumName
      } else if case .named(let candidate) = expected,
        environment.enums[candidate]?.cases.contains(name) == true
      {
        contextualName = candidate
      } else {
        contextualName = nil
      }
      let (declaration, _) = try enumCaseLookup(
        contextualName, name, in: environment.enums, line: line, column: column)
      if enumHasAssociatedValues(declaration) {
        return .record([SwiftSourceRecordField(name: "tag", value: .string(name))])
      }
      return .string(name)
    case .enumCaseValue(let enumName, let name, let arguments):
      return try resolveEnumValue(
        enumName: enumName, caseName: name, arguments: arguments, environment: &environment,
        line: line, column: column, depth: depth)
    case .enumTag(let base):
      return .member(
        try resolve(base, in: &environment, line: line, column: column, depth: depth), "tag")
    case .enumPayload(let base, _, let field):
      return .member(
        try resolve(base, in: &environment, line: line, column: column, depth: depth), field)
    case .tuple(let elements):
      return .tuple(
        try elements.map {
          try resolve($0, in: &environment, line: line, column: column, depth: depth)
        })
    case .closure:
      throw SwiftSourceError(
        "escaping closures are not supported; pass a closure directly to map, filter, reduce, contains(where:), allSatisfy, first(where:) or sorted(by:)",
        line: line, column: column)
    case .collectionClosure(
      let operation, let base, let initial, let kind, let parameters, let body):
      return .collectionClosure(
        operation: operation,
        base: try resolve(base, in: &environment, line: line, column: column, depth: depth),
        initial: initial, kind: kind, parameters: parameters, body: body)
    case .dictionaryValues(let base):
      return .dictionaryValues(
        try resolve(base, in: &environment, line: line, column: column, depth: depth))
    case .setUnion(let lhs, let rhs):
      return .setUnion(
        try resolve(lhs, in: &environment, line: line, column: column, depth: depth),
        try resolve(rhs, in: &environment, line: line, column: column, depth: depth))
    case .setIntersection(let lhs, let rhs):
      return .setIntersection(
        try resolve(lhs, in: &environment, line: line, column: column, depth: depth),
        try resolve(rhs, in: &environment, line: line, column: column, depth: depth))
    case .setSubtracting(let lhs, let rhs):
      return .setSubtracting(
        try resolve(lhs, in: &environment, line: line, column: column, depth: depth),
        try resolve(rhs, in: &environment, line: line, column: column, depth: depth))
    case .setSubset(let lhs, let rhs):
      return .setSubset(
        try resolve(lhs, in: &environment, line: line, column: column, depth: depth),
        try resolve(rhs, in: &environment, line: line, column: column, depth: depth))
    case .arraySlice(let base, let lower, let upper, let inclusive):
      return .arraySlice(
        try resolve(base, in: &environment, line: line, column: column, depth: depth),
        try resolve(
          lower, in: &environment, line: line, column: column, depth: depth,
          expected: .int),
        try resolve(
          upper, in: &environment, line: line, column: column, depth: depth,
          expected: .int),
        inclusive)
    case .arrayPrefix(let base, let length):
      return .arrayPrefix(
        try resolve(base, in: &environment, line: line, column: column, depth: depth),
        try resolve(
          length, in: &environment, line: line, column: column, depth: depth,
          expected: .int))
    case .arraySuffix(let base, let length):
      return .arraySuffix(
        try resolve(base, in: &environment, line: line, column: column, depth: depth),
        try resolve(
          length, in: &environment, line: line, column: column, depth: depth,
          expected: .int))
    case .arrayDropFirst(let base, let length):
      return .arrayDropFirst(
        try resolve(base, in: &environment, line: line, column: column, depth: depth),
        try resolve(
          length, in: &environment, line: line, column: column, depth: depth,
          expected: .int))
    case .arrayDropLastCount(let base, let length):
      return .arrayDropLastCount(
        try resolve(base, in: &environment, line: line, column: column, depth: depth),
        try resolve(
          length, in: &environment, line: line, column: column, depth: depth,
          expected: .int))
    case .intRange(let lower, let upper, let inclusive, let indexName):
      return .intRange(
        lower: try resolve(
          lower, in: &environment, line: line, column: column, depth: depth, expected: .int),
        upper: try resolve(
          upper, in: &environment, line: line, column: column, depth: depth, expected: .int),
        inclusive: inclusive, indexName: indexName)
    case .dictionaryRemove(let base, let key):
      return .dictionaryRemove(
        try resolve(base, in: &environment, line: line, column: column, depth: depth),
        try resolve(key, in: &environment, line: line, column: column, depth: depth))
    case .stringConcat(let lhs, let rhs):
      return .stringConcat(
        try resolve(lhs, in: &environment, line: line, column: column, depth: depth),
        try resolve(rhs, in: &environment, line: line, column: column, depth: depth))
    case .stringValue(let value):
      let valueType = try expressionType(
        value, stateTypes: environment.stateTypes, localTypes: environment.localTypes,
        helpers: environment.helpers, line: line, column: column,
        enums: environment.enums, structs: environment.structs)
      let resolved = try resolve(
        value, in: &environment, line: line, column: column, depth: depth)
      if valueType == .string { return resolved }
      if valueType == .bool {
        return .choose(resolved, .string("true"), .string("false"))
      }
      if valueType.isInteger {
        return .stringValue(resolved)
      }
      if case .named(let enumName) = valueType, let declaration = environment.enums[enumName],
        !enumHasAssociatedValues(declaration)
      {
        return declaration.isSymmetric ? .stringValue(resolved) : resolved
      }
      throw SwiftSourceError(
        "string interpolation does not support type \(valueType.name)",
        line: line, column: column)
    case .record(let fields):
      var fieldTypes: [String: SwiftSourceType] = [:]
      if let expected, case .named(let typeName) = expected,
        let declaration = structDeclaration(named: typeName, in: environment.structs)
      {
        for field in declaration.fields { fieldTypes[field.name] = field.type }
      }
      return .record(
        try fields.map {
          SwiftSourceRecordField(
            name: $0.name,
            value: try resolve(
              $0.value, in: &environment, line: line, column: column, depth: depth,
              expected: fieldTypes[$0.name]))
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
        if case .binary(let operation, let lower, let upper) = index,
          operation == "..<" || operation == "..."
        {
          let resolvedLower = try resolve(
            lower, in: &environment, line: line, column: column, depth: depth, expected: .int)
          let resolvedUpper = try resolve(
            upper, in: &environment, line: line, column: column, depth: depth, expected: .int)
          return .arraySlice(
            resolvedBase, resolvedLower, resolvedUpper, operation == "...")
        }
        let resolvedIndex = try resolve(
          index, in: &environment, line: line, column: column, depth: depth, expected: .int)
        let oneBased = SwiftSourceExpr.binary("+", resolvedIndex, .integer(1))
        return .subscriptAccess(resolvedBase, oneBased)
      case .dictionary(let keyType, _):
        let resolvedIndex = try resolve(
          index, in: &environment, line: line, column: column, depth: depth, expected: keyType)
        return .dictionaryRead(resolvedBase, resolvedIndex)
      default:
        throw SwiftSourceError(
          "subscript requires an array or dictionary, found \(baseType.name)", line: line,
          column: column)
      }
    case .dictionaryRead(let base, let key):
      let baseType = try expressionType(
        base, stateTypes: environment.stateTypes, localTypes: environment.localTypes,
        helpers: environment.helpers, line: line, column: column, enums: environment.enums,
        structs: environment.structs)
      guard case .dictionary(let keyType, _) = baseType else {
        throw SwiftSourceError(
          "dictionary read requires a dictionary, found \(baseType.name)", line: line,
          column: column)
      }
      return .dictionaryRead(
        try resolve(base, in: &environment, line: line, column: column, depth: depth),
        try resolve(
          key, in: &environment, line: line, column: column, depth: depth, expected: keyType))
    case .forceUnwrap(let value):
      return .forceUnwrap(
        try resolve(value, in: &environment, line: line, column: column, depth: depth))
    case .methodCall(let base, let method, let arguments):
      if case .binary(let operation, let lower, let upper) = base,
        operation == "..." || operation == "..<", method == "contains", arguments.count == 1
      {
        for expression in [lower, upper] {
          let type = try expressionType(
            expression, stateTypes: environment.stateTypes, localTypes: environment.localTypes,
            helpers: environment.helpers, line: line, column: column, enums: environment.enums,
            structs: environment.structs, expected: .int)
          guard type == .int else {
            throw SwiftSourceError(
              "range bounds must be Int, found \(type.name)", line: line, column: column)
          }
        }
        let argumentType = try expressionType(
          arguments[0].value, stateTypes: environment.stateTypes,
          localTypes: environment.localTypes, helpers: environment.helpers, line: line,
          column: column, enums: environment.enums, structs: environment.structs,
          expected: .int)
        guard argumentType == .int else {
          throw SwiftSourceError(
            "range contains requires Int, found \(argumentType.name)", line: line,
            column: column)
        }
        let resolvedLower = try resolve(
          lower, in: &environment, line: line, column: column, depth: depth, expected: .int)
        let resolvedUpper = try resolve(
          upper, in: &environment, line: line, column: column, depth: depth, expected: .int)
        let resolvedArgument = try resolve(
          arguments[0].value, in: &environment, line: line, column: column, depth: depth,
          expected: .int)
        let upperComparison = operation == "..." ? "<=" : "<"
        return .binary(
          "&&", .binary(">=", resolvedArgument, resolvedLower),
          .binary(upperComparison, resolvedArgument, resolvedUpper))
      }
      if case .variable(let typeName) = base,
        environment.helpers["\(typeName).\(method)"] != nil
      {
        return try inlineHelperValue(
          "\(typeName).\(method)", arguments: arguments, environment: &environment, line: line,
          column: column, depth: depth)
      }
      if case .variable(let typeName) = base, let declaration = environment.enums[typeName],
        declaration.cases.contains(method)
      {
        return try resolveEnumValue(
          enumName: typeName, caseName: method, arguments: arguments, environment: &environment,
          line: line, column: column, depth: depth)
      }
      let baseType = try expressionType(
        base, stateTypes: environment.stateTypes, localTypes: environment.localTypes,
        helpers: environment.helpers, line: line, column: column,
        enums: environment.enums, structs: environment.structs)
      if let protocolName = existentialProtocolName(baseType) {
        return try resolveProtocolMethodCall(
          protocolName: protocolName, method: method, base: base, baseType: baseType,
          arguments: arguments, environment: &environment, line: line, column: column,
          depth: depth)
      }
      if case .named(let typeName) = baseType,
        let methodFunction = environment.helpers["\(typeName).\(method)"]
      {
        let resolvedBase = try resolve(
          base, in: &environment, line: line, column: column, depth: depth)
        let instanceName: String? = {
          guard case .variable(let name) = base, environment.stateTypes[name] != nil else {
            return nil
          }
          return name
        }()
        return try inlineClassMethodValue(
          methodFunction, className: typeName, baseType: baseType, resolvedBase: resolvedBase,
          arguments: arguments, environment: &environment, line: line, column: column,
          depth: depth, instanceName: instanceName)
      }
      if let closure = closureArgument(
        arguments, helpers: environment.helpers, localTypes: environment.localTypes)
      {
        var localEnvironment = environment
        let closureExpression: SwiftSourceExpr
        if case .variable(let name) = closure,
          case .function? = environment.localTypes[name]
        {
          guard let localClosure = environment.localClosures[name] else {
            throw SwiftSourceError("expected a closure", line: line, column: column)
          }
          for (key, value) in localClosure.capture.locals where localEnvironment.locals[key] == nil
          {
            localEnvironment.locals[key] = value
          }
          for (key, value) in localClosure.capture.localTypes
          where localEnvironment.localTypes[key] == nil {
            localEnvironment.localTypes[key] = value
          }
          for (key, value) in localClosure.capture.localClosures
          where localEnvironment.localClosures[key] == nil {
            localEnvironment.localClosures[key] = value
          }
          closureExpression = try normalizedClosure(
            localClosure.closure, helpers: environment.helpers, line: line, column: column)
        } else {
          closureExpression = try normalizedClosure(
            closure, helpers: environment.helpers, line: line, column: column)
        }
        return try resolveClosureMethod(
          baseType: baseType, base: base, method: method, arguments: arguments,
          closure: closureExpression, environment: &localEnvironment, line: line,
          column: column, depth: depth)
      }
      switch baseType {
      case .array(let elementType):
        switch method {
        case "dropFirst", "dropLast":
          guard arguments.count <= 1 else {
            throw SwiftSourceError(
              "method '\(method)' takes at most 1 argument, found \(arguments.count)",
              line: line, column: column)
          }
          let resolvedBase = try resolve(
            base, in: &environment, line: line, column: column, depth: depth)
          let length: SwiftSourceExpr
          if let argument = arguments.first {
            length = try resolve(
              argument.value, in: &environment, line: line, column: column, depth: depth,
              expected: .int)
          } else {
            length = .integer(1)
          }
          return method == "dropFirst"
            ? .arrayDropFirst(resolvedBase, length)
            : .arrayDropLastCount(resolvedBase, length)
        case "prefix", "suffix":
          guard arguments.count == 1 else {
            throw SwiftSourceError(
              "method '\(method)' takes 1 argument, found \(arguments.count)", line: line,
              column: column)
          }
          let resolvedBase = try resolve(
            base, in: &environment, line: line, column: column, depth: depth)
          let length = try resolve(
            arguments[0].value, in: &environment, line: line, column: column, depth: depth,
            expected: .int)
          return method == "prefix"
            ? .arrayPrefix(resolvedBase, length)
            : .arraySuffix(resolvedBase, length)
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
        case "remove":
          guard arguments.count == 1,
            let indexArgument = arguments.first(where: { $0.label == "at" }) ?? arguments.first
          else {
            throw SwiftSourceError(
              "method 'remove' takes an 'at' index", line: line, column: column)
          }
          let resolvedIndex = try resolve(
            indexArgument.value, in: &environment, line: line, column: column, depth: depth,
            expected: .int)
          let old: SwiftSourceExpr
          let stateName: String
          let fieldName: String?
          let record: SwiftSourceExpr
          if case .variable(let name) = base,
            environment.mutableVariables.contains(name),
            let value = environment.state[name]
          {
            old = value
            stateName = name
            fieldName = nil
            record = value
          } else if case .member(.variable(let name), let field) = base,
            let value = environment.state[name]
          {
            old = .member(value, field)
            stateName = name
            fieldName = field
            record = value
          } else {
            throw SwiftSourceError(
              "method 'remove' requires a mutable state array", line: line, column: column)
          }
          if let fieldName {
            environment.state[stateName] = .update(
              record, [fieldName], .arrayRemoveAt(old, resolvedIndex))
          } else {
            environment.state[stateName] = .arrayRemoveAt(old, resolvedIndex)
          }
          return .subscriptAccess(old, .binary("+", resolvedIndex, .integer(1)))
        case "removeFirst", "removeLast", "popLast":
          guard arguments.isEmpty else {
            throw SwiftSourceError(
              "method '\(method)' takes no arguments", line: line, column: column)
          }
          let old: SwiftSourceExpr
          let stateName: String
          let fieldName: String?
          let record: SwiftSourceExpr
          if case .variable(let name) = base,
            environment.mutableVariables.contains(name),
            let value = environment.state[name]
          {
            old = value
            stateName = name
            fieldName = nil
            record = value
          } else if case .member(.variable(let name), let field) = base,
            let value = environment.state[name]
          {
            old = .member(value, field)
            stateName = name
            fieldName = field
            record = value
          } else {
            throw SwiftSourceError(
              "method '\(method)' requires a mutable state array", line: line, column: column)
          }
          func store(_ value: SwiftSourceExpr) {
            if let fieldName {
              environment.state[stateName] = .update(record, [fieldName], value)
            } else {
              environment.state[stateName] = value
            }
          }
          if method == "removeFirst" {
            store(.arrayTail(old))
            return .arrayHead(old)
          }
          if method == "popLast" {
            store(.choose(.collectionIsEmpty(old, .array), old, .arrayDropLast(old)))
            return .choose(
              .collectionIsEmpty(old, .array), .modelValue("Null"), .arrayLast(old))
          }
          store(.arrayDropLast(old))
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
        if method == "symmetricDifference" {
          guard arguments.count == 1 else {
            throw SwiftSourceError(
              "method 'symmetricDifference' takes 1 argument", line: line, column: column)
          }
          let resolvedBase = try resolve(
            base, in: &environment, line: line, column: column, depth: depth)
          let argument = try resolve(
            arguments[0].value, in: &environment, line: line, column: column, depth: depth,
            expected: .set(elementType))
          return .setUnion(
            .setSubtracting(resolvedBase, argument),
            .setSubtracting(argument, resolvedBase))
        }
        if method == "insert" || method == "remove" || method == "update" {
          guard arguments.count == 1 else {
            throw SwiftSourceError(
              "method '\(method)' takes 1 argument", line: line, column: column)
          }
          let old: SwiftSourceExpr
          let targetName: String
          let targetField: String?
          let targetRecord: SwiftSourceExpr?
          let isLocal: Bool
          if case .variable(let name) = base,
            environment.mutableVariables.contains(name),
            let value = environment.state[name]
          {
            old = value
            targetName = name
            targetField = nil
            targetRecord = nil
            isLocal = false
          } else if case .member(.variable(let name), let field) = base,
            let record = environment.state[name]
          {
            old = .member(record, field)
            targetName = name
            targetField = field
            targetRecord = record
            isLocal = false
          } else if case .variable(let name) = base,
            let value = environment.locals[name]
          {
            old = value
            targetName = name
            targetField = nil
            targetRecord = nil
            isLocal = true
          } else {
            throw SwiftSourceError(
              "method '\(method)' requires a mutable state set", line: line, column: column)
          }
          func store(_ updated: SwiftSourceExpr) {
            if isLocal {
              environment.locals[targetName] = updated
            } else if let targetField, let targetRecord {
              environment.state[targetName] = .update(targetRecord, [targetField], updated)
            } else {
              environment.state[targetName] = updated
            }
          }
          let argument = try resolve(
            arguments[0].value, in: &environment, line: line, column: column, depth: depth,
            expected: elementType)
          let contained = SwiftSourceExpr.setContains(old, argument)
          if method == "insert" {
            store(.setInsert(old, argument))
            return .tuple([.not(contained), argument])
          }
          if method == "update" {
            store(.setInsert(old, argument))
            return .choose(contained, argument, .modelValue("Null"))
          }
          store(.setRemove(old, argument))
          return .choose(contained, argument, .modelValue("Null"))
        }
        if ["union", "intersection", "subtracting", "isSubset", "isSuperset"].contains(method) {
          guard arguments.count == 1 else {
            throw SwiftSourceError(
              "method '\(method)' takes 1 argument, found \(arguments.count)", line: line,
              column: column)
          }
          let resolvedBase = try resolve(
            base, in: &environment, line: line, column: column, depth: depth)
          let argument = try resolve(
            arguments[0].value, in: &environment, line: line, column: column, depth: depth,
            expected: .set(elementType))
          switch method {
          case "union": return .setUnion(resolvedBase, argument)
          case "intersection": return .setIntersection(resolvedBase, argument)
          case "subtracting": return .setSubtracting(resolvedBase, argument)
          case "isSubset": return .setSubset(resolvedBase, argument)
          default: return .setSubset(argument, resolvedBase)
          }
        }
        throw SwiftSourceError(
          "set has no method '\(method)'", line: line, column: column)
      case .dictionary(let keyType, let valueType):
        if method == "updateValue" || method == "removeValue" {
          let old: SwiftSourceExpr
          let targetName: String
          let targetField: String?
          let targetRecord: SwiftSourceExpr?
          let isLocal: Bool
          if case .variable(let name) = base,
            environment.mutableVariables.contains(name),
            let value = environment.state[name]
          {
            old = value
            targetName = name
            targetField = nil
            targetRecord = nil
            isLocal = false
          } else if case .member(.variable(let name), let field) = base,
            let record = environment.state[name]
          {
            old = .member(record, field)
            targetName = name
            targetField = field
            targetRecord = record
            isLocal = false
          } else if case .variable(let name) = base,
            let value = environment.locals[name]
          {
            old = value
            targetName = name
            targetField = nil
            targetRecord = nil
            isLocal = true
          } else {
            throw SwiftSourceError(
              "method '\(method)' requires a mutable dictionary", line: line, column: column)
          }
          func store(_ updated: SwiftSourceExpr) {
            if isLocal {
              environment.locals[targetName] = updated
            } else if let targetField, let targetRecord {
              environment.state[targetName] = .update(targetRecord, [targetField], updated)
            } else {
              environment.state[targetName] = updated
            }
          }
          if method == "updateValue" {
            guard arguments.count == 2,
              let keyArgument = arguments.first(where: { $0.label == "forKey" }),
              let valueArgument = arguments.first(where: { $0.label == nil })
            else {
              throw SwiftSourceError(
                "method 'updateValue' takes a value and a 'forKey:' argument",
                line: line, column: column)
            }
            let resolvedValue = try resolve(
              valueArgument.value, in: &environment, line: line, column: column, depth: depth,
              expected: valueType)
            let resolvedKey = try resolve(
              keyArgument.value, in: &environment, line: line, column: column, depth: depth,
              expected: keyType)
            store(.dictionaryUpdate(old, resolvedKey, resolvedValue))
            return .dictionaryRead(old, resolvedKey)
          }
          guard arguments.count == 1,
            let keyArgument = arguments.first,
            keyArgument.label == "forKey"
          else {
            throw SwiftSourceError(
              "method 'removeValue' takes a 'forKey:' argument", line: line, column: column)
          }
          let resolvedKey = try resolve(
            keyArgument.value, in: &environment, line: line, column: column, depth: depth,
            expected: keyType)
          store(.dictionaryRemove(old, resolvedKey))
          return .dictionaryRead(old, resolvedKey)
        }
        throw SwiftSourceError(
          "dictionary has no method '\(method)'", line: line, column: column)
      case .string:
        if method == "hasPrefix" || method == "hasSuffix" {
          guard arguments.count == 1 else {
            throw SwiftSourceError(
              "method '\(method)' takes 1 argument", line: line, column: column)
          }
          let resolvedBase = try resolve(
            base, in: &environment, line: line, column: column, depth: depth)
          let argument = try resolve(
            arguments[0].value, in: &environment, line: line, column: column, depth: depth,
            expected: .string)
          return method == "hasPrefix"
            ? .stringHasPrefix(resolvedBase, argument)
            : .stringHasSuffix(resolvedBase, argument)
        }
        throw SwiftSourceError(
          "String has no method '\(method)'", line: line, column: column)
      case .int, .uint:
        if method == "isMultiple" {
          guard arguments.count == 1 else {
            throw SwiftSourceError(
              "method 'isMultiple' takes 1 argument", line: line, column: column)
          }
          let resolvedBase = try resolve(
            base, in: &environment, line: line, column: column, depth: depth, expected: baseType)
          let argument = try resolve(
            arguments[0].value, in: &environment, line: line, column: column, depth: depth,
            expected: baseType)
          return .binary("==", .binary("%", resolvedBase, argument), .integer(0))
        }
        if method == "quotientAndRemainder" {
          guard arguments.count == 1, arguments[0].label == "dividingBy" else {
            throw SwiftSourceError(
              "method 'quotientAndRemainder' takes a 'dividingBy:' argument",
              line: line, column: column)
          }
          let resolvedBase = try resolve(
            base, in: &environment, line: line, column: column, depth: depth, expected: baseType)
          let argument = try resolve(
            arguments[0].value, in: &environment, line: line, column: column, depth: depth,
            expected: baseType)
          return .record([
            SwiftSourceRecordField(name: "quotient", value: .binary("/", resolvedBase, argument)),
            SwiftSourceRecordField(name: "remainder", value: .binary("%", resolvedBase, argument)),
          ])
        }
        throw SwiftSourceError(
          "\(baseType.name) has no method '\(method)'", line: line, column: column)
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
    case .mapUpdate(let base, let key, let path, let value):
      return .mapUpdate(
        try resolve(base, in: &environment, line: line, column: column, depth: depth),
        try resolve(key, in: &environment, line: line, column: column, depth: depth), path,
        try resolve(value, in: &environment, line: line, column: column, depth: depth))
    case .mapAdd(let base, let key, let value):
      return .mapAdd(
        try resolve(base, in: &environment, line: line, column: column, depth: depth),
        try resolve(key, in: &environment, line: line, column: column, depth: depth),
        try resolve(value, in: &environment, line: line, column: column, depth: depth))
    case .call(let name, let arguments):
      if name == "min" || name == "max" {
        guard arguments.count == 2 else {
          throw SwiftSourceError(
            "function '\(name)' takes 2 arguments, found \(arguments.count)", line: line,
            column: column)
        }
        let lhs = try resolve(
          arguments[0].value, in: &environment, line: line, column: column, depth: depth,
          expected: .int)
        let rhs = try resolve(
          arguments[1].value, in: &environment, line: line, column: column, depth: depth,
          expected: .int)
        let condition = SwiftSourceExpr.binary(name == "min" ? "<=" : ">=", lhs, rhs)
        return .choose(condition, lhs, rhs)
      }
      if name == "abs" {
        guard arguments.count == 1 else {
          throw SwiftSourceError(
            "function 'abs' takes 1 argument, found \(arguments.count)", line: line,
            column: column)
        }
        let value = try resolve(
          arguments[0].value, in: &environment, line: line, column: column, depth: depth,
          expected: .int)
        return .choose(.binary("<", value, .integer(0)), .negate(value), value)
      }
      if name == "Array" {
        guard arguments.count == 1 else {
          throw SwiftSourceError(
            "Array initializer takes 1 argument, found \(arguments.count)", line: line,
            column: column)
        }
        let argument = arguments[0].value
        let argumentType = try expressionType(
          argument, stateTypes: environment.stateTypes, localTypes: environment.localTypes,
          helpers: environment.helpers, line: line, column: column,
          enums: environment.enums, structs: environment.structs)
        guard case .array = argumentType else {
          throw SwiftSourceError(
            "Array initializer requires an array, found \(argumentType.name)", line: line,
            column: column)
        }
        return try resolve(
          argument, in: &environment, line: line, column: column, depth: depth)
      }
      if name == "Array" {
        guard arguments.count == 1 else {
          throw SwiftSourceError(
            "Array initializer takes 1 argument, found \(arguments.count)", line: line,
            column: column)
        }
        let argument = arguments[0].value
        let argumentType = try expressionType(
          argument, stateTypes: environment.stateTypes, localTypes: environment.localTypes,
          helpers: environment.helpers, line: line, column: column,
          enums: environment.enums, structs: environment.structs)
        guard case .array = argumentType else {
          throw SwiftSourceError(
            "Array initializer requires an array, found \(argumentType.name)", line: line,
            column: column)
        }
        return try resolve(
          argument, in: &environment, line: line, column: column, depth: depth)
      }
      if name == "Set" || name.hasPrefix("Set<") {
        guard arguments.count == 1 else {
          throw SwiftSourceError(
            "Set initializer takes 1 argument, found \(arguments.count)", line: line,
            column: column)
        }
        let argument = arguments[0].value
        let argumentType = try expressionType(
          argument, stateTypes: environment.stateTypes, localTypes: environment.localTypes,
          helpers: environment.helpers, line: line, column: column,
          enums: environment.enums, structs: environment.structs)
        let kind: SwiftSourceCollectionKind
        switch argumentType {
        case .array: kind = .array
        case .set: kind = .set
        case .dictionary: kind = .dictionary
        default:
          throw SwiftSourceError(
            "Set initializer requires a sequence, found \(argumentType.name)", line: line,
            column: column)
        }
        let resolved = try resolve(
          argument, in: &environment, line: line, column: column, depth: depth)
        return .setConversion(resolved, kind)
      }
      if let closure = environment.localClosures[name] {
        return try resolveLocalClosureCall(
          closure, name: name, arguments: arguments, environment: &environment, line: line,
          column: column, depth: depth)
      }
      if let declaration = environment.classes[name], arguments.isEmpty {
        if environment.referenceClasses.contains(name) {
          if environment.isInitializing {
            throw SwiftSourceError(
              "bind class instance '\(name)()' to its own state variable first",
              line: line, column: column)
          }
          return try allocateClassInstance(
            name, environment: &environment, line: line, column: column)
        }
        var fields: [SwiftSourceRecordField] = []
        for field in declaration.fields {
          guard let initial = field.initial else {
            throw SwiftSourceError(
              "class field '\(field.name)' needs an initial value", line: field.line,
              column: field.column)
          }
          fields.append(
            SwiftSourceRecordField(
              name: field.name,
              value: try resolve(
                initial, in: &environment, line: line, column: column, depth: depth)))
        }
        return .record(fields)
      }
      if let baseDeclaration = structDeclaration(named: name, in: environment.structs) {
        let declaration =
          specializedStructDeclaration(
            named: name, expected: expected, in: environment.structs) ?? baseDeclaration
        if let initializer = declaration.initializers.first {
          let rawValues = try mapStructInitializerArguments(
            initializer, owner: declaration.name, arguments: arguments, line: line,
            column: column)
          var initEnvironment = environment
          var initialFields: [SwiftSourceRecordField] = []
          for field in declaration.fields {
            let initialExpression: SwiftSourceExpr
            if let declaredInitial = field.initial {
              initialExpression = declaredInitial
            } else {
              initialExpression = placeholderValue(for: field.type)
            }
            let resolvedInitial =
              field.initial == nil
              ? initialExpression
              : try resolve(
                initialExpression, in: &environment, line: line, column: column, depth: depth,
                expected: field.type)
            initialFields.append(
              SwiftSourceRecordField(name: field.name, value: resolvedInitial))
          }
          initEnvironment.locals["self"] = .record(initialFields)
          initEnvironment.localTypes["self"] = .named(declaration.name)
          for (parameter, rawValue) in zip(initializer.parameters, rawValues) {
            let resolvedValue = try resolve(
              rawValue, in: &environment, line: line, column: column, depth: depth + 1,
              expected: parameter.type)
            initEnvironment.locals[parameter.name] = resolvedValue
            initEnvironment.localTypes[parameter.name] = parameter.type
          }
          var initGuards: [SwiftSourceExpr] = []
          try compileStatements(
            initializer.body, environment: &initEnvironment, allowGuards: false,
            guards: &initGuards, depth: depth + 1)
          let selfValue = initEnvironment.locals["self"] ?? .record(initialFields)
          return .record(
            declaration.fields.map {
              SwiftSourceRecordField(name: $0.name, value: .member(selfValue, $0.name))
            })
        }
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
      .collectionIsEmpty, .arrayAppend, .arrayConcat, .arrayInsertAt, .arrayRemoveAt,
      .arrayHead, .arrayTail, .arrayLast, .arrayDropLast, .arrayUpdate, .dictionaryUpdate,
      .dictionaryKeys, .stringLength, .stringHasPrefix, .stringHasSuffix,
      .setInsert, .setRemove, .arrayContains, .setContains, .setConversion:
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

  private static func closureParts(
    _ closure: SwiftSourceExpr, defaultParameters: [String]
  ) -> (parameters: [String], body: SwiftSourceExpr)? {
    guard case .closure(let parameters, let body) = closure else { return nil }
    return (parameters.isEmpty ? defaultParameters : parameters, body)
  }

  private static func closureArgument(
    _ arguments: [SwiftSourceCallArgument], helpers: [String: SwiftSourceFunction],
    localTypes: [String: SwiftSourceType] = [:]
  ) -> SwiftSourceExpr? {
    for argument in arguments {
      if case .closure = argument.value { return argument.value }
      if case .variable(let name) = argument.value {
        if helpers[name] != nil { return argument.value }
        if case .function? = localTypes[name] { return argument.value }
      }
    }
    return nil
  }

  private static func normalizedClosure(
    _ closure: SwiftSourceExpr, helpers: [String: SwiftSourceFunction], line: Int, column: Int
  ) throws -> SwiftSourceExpr {
    switch closure {
    case .closure:
      return closure
    case .variable(let name):
      guard let helper = helpers[name], let returnType = helper.returnType else {
        throw SwiftSourceError("expected a closure", line: line, column: column)
      }
      _ = returnType
      let body = try singleReturnExpression(helper)
      return .closure(parameters: helper.parameters.map(\.name), body: body)
    default:
      throw SwiftSourceError("expected a closure", line: line, column: column)
    }
  }

  private static func makeLocalClosure(
    _ value: SwiftSourceExpr, expected: SwiftSourceType, environment: Environment, line: Int,
    column: Int
  ) throws -> LocalClosure {
    guard case .function(let parameterTypes, let returnType) = expected else {
      throw SwiftSourceError("expected a function type", line: line, column: column)
    }
    let normalized = try normalizedClosure(
      value, helpers: environment.helpers, line: line, column: column)
    if case .closure(let parameters, _) = normalized, !parameters.isEmpty,
      parameters.count != parameterTypes.count
    {
      throw SwiftSourceError(
        "closure takes \(parameters.count) parameter(s), expected \(parameterTypes.count)",
        line: line, column: column)
    }
    return LocalClosure(
      closure: normalized, parameterTypes: parameterTypes, returnType: returnType,
      capture: environment)
  }

  private static func resolveLocalClosureCall(
    _ closure: LocalClosure, name: String, arguments: [SwiftSourceCallArgument],
    environment: inout Environment, line: Int, column: Int, depth: Int
  ) throws -> SwiftSourceExpr {
    guard arguments.count == closure.parameterTypes.count else {
      throw SwiftSourceError(
        "closure '\(name)' takes \(closure.parameterTypes.count) argument(s), found \(arguments.count)",
        line: line, column: column)
    }
    var resolvedValues: [SwiftSourceExpr] = []
    for (type, argument) in zip(closure.parameterTypes, arguments) {
      let argumentType = try expressionType(
        argument.value, stateTypes: environment.stateTypes, localTypes: environment.localTypes,
        helpers: environment.helpers, line: line, column: column, enums: environment.enums,
        structs: environment.structs, expected: type)
      guard isAssignable(argumentType, to: type) else {
        throw SwiftSourceError(
          "argument for closure '\(name)' has type \(argumentType.name), expected \(type.name)",
          line: line, column: column)
      }
      resolvedValues.append(
        try resolve(
          argument.value, in: &environment, line: line, column: column, depth: depth + 1,
          expected: type))
    }
    let defaultParameters = (0..<closure.parameterTypes.count).map { "$" + String($0) }
    guard let parts = closureParts(closure.closure, defaultParameters: defaultParameters) else {
      throw SwiftSourceError("expected a closure", line: line, column: column)
    }
    guard parts.parameters.count == closure.parameterTypes.count else {
      throw SwiftSourceError(
        "closure takes \(parts.parameters.count) parameter(s), expected \(closure.parameterTypes.count)",
        line: line, column: column)
    }
    var captured = closure.capture
    captured.state = environment.state
    captured.stateTypes = environment.stateTypes
    return try resolveClosureBody(
      closure.closure, parameters: parts.parameters, types: closure.parameterTypes,
      values: resolvedValues, environment: captured, line: line, column: column)
  }

  private static func closureBodyType(
    _ body: SwiftSourceExpr, parameters: [String], types: [SwiftSourceType],
    stateTypes: [String: SwiftSourceType], localTypes: [String: SwiftSourceType],
    helpers: [String: SwiftSourceFunction], enums: [String: SwiftSourceEnum],
    structs: [String: SwiftSourceStruct], line: Int, column: Int
  ) throws -> SwiftSourceType {
    var locals = localTypes
    for (name, type) in zip(parameters, types) { locals[name] = type }
    return try expressionType(
      body, stateTypes: stateTypes, localTypes: locals, helpers: helpers, line: line,
      column: column, enums: enums, structs: structs)
  }

  private static func expressionTypeKnownClosureMethod(
    baseType: SwiftSourceType, method: String, parameterTypes: [SwiftSourceType],
    resultType: SwiftSourceType, arguments: [SwiftSourceCallArgument],
    stateTypes: [String: SwiftSourceType], localTypes: [String: SwiftSourceType],
    helpers: [String: SwiftSourceFunction], enums: [String: SwiftSourceEnum],
    structs: [String: SwiftSourceStruct], line: Int, column: Int
  ) throws -> SwiftSourceType {
    let kind: SwiftSourceCollectionKind
    let elementType: SwiftSourceType
    switch baseType {
    case .array(let element):
      kind = .array
      elementType = element
    case .set(let element):
      kind = .set
      elementType = element
    case .dictionary(let key, let value):
      kind = .dictionary
      elementType = .tuple([key, value])
    case .optional(let inner):
      guard method == "map" || method == "flatMap" else {
        throw SwiftSourceError(
          "Optional has no closure method '\(method)'", line: line, column: column)
      }
      guard parameterTypes.count == 1, isAssignable(inner, to: parameterTypes[0]) else {
        throw SwiftSourceError(
          "closure for '\(method)' takes 1 parameter of type \(inner.name)",
          line: line, column: column)
      }
      if method == "flatMap" {
        guard case .optional = resultType else {
          throw SwiftSourceError(
            "flatMap closure must return an optional, found \(resultType.name)",
            line: line, column: column)
        }
        return resultType
      }
      return .optional(resultType)
    default:
      throw SwiftSourceError(
        "type \(baseType.name) has no method '\(method)' with a closure", line: line,
        column: column)
    }
    func requireBoolResult(_ role: String) throws {
      guard resultType == .bool else {
        throw SwiftSourceError(
          "\(role) closure must return Bool, found \(resultType.name)", line: line,
          column: column)
      }
    }
    func requireParameterCount(_ count: Int) throws {
      guard parameterTypes.count == count else {
        throw SwiftSourceError(
          "closure for '\(method)' takes \(count) parameter(s)", line: line, column: column)
      }
    }
    switch method {
    case "map":
      if kind == .dictionary {
        try requireParameterCount(parameterTypes.count)
      } else {
        try requireParameterCount(1)
      }
      return .array(resultType)
    case "filter":
      try requireBoolResult("filter")
      return baseType
    case "contains", "allSatisfy":
      try requireBoolResult(method)
      return .bool
    case "first":
      try requireBoolResult("first")
      return .optional(elementType)
    case "firstIndex":
      guard kind == .array else {
        throw SwiftSourceError(
          "type \(baseType.name) has no closure method 'firstIndex'", line: line,
          column: column)
      }
      try requireBoolResult("firstIndex")
      return .optional(.int)
    case "count":
      try requireBoolResult("count")
      return .int
    case "min", "max":
      try requireParameterCount(2)
      try requireBoolResult(method)
      return .optional(elementType)
    case "sorted":
      try requireParameterCount(2)
      try requireBoolResult("sorted")
      return .array(elementType)
    case "reduce":
      guard parameterTypes.count == 2 else {
        throw SwiftSourceError(
          "method 'reduce' takes a closure with 2 parameters", line: line, column: column)
      }
      guard isAssignable(resultType, to: parameterTypes[0]) else {
        throw SwiftSourceError(
          "reduce closure returns \(resultType.name), expected \(parameterTypes[0].name)",
          line: line, column: column)
      }
      return parameterTypes[0]
    default:
      throw SwiftSourceError(
        "type \(baseType.name) has no closure method '\(method)'", line: line, column: column)
    }
  }

  private static func expressionTypeClosureMethod(
    baseType: SwiftSourceType, method: String, arguments: [SwiftSourceCallArgument],
    closure: SwiftSourceExpr, stateTypes: [String: SwiftSourceType],
    localTypes: [String: SwiftSourceType], helpers: [String: SwiftSourceFunction],
    enums: [String: SwiftSourceEnum], structs: [String: SwiftSourceStruct], line: Int,
    column: Int
  ) throws -> SwiftSourceType {
    let kind: SwiftSourceCollectionKind
    let elementType: SwiftSourceType
    let keyType: SwiftSourceType?
    let valueType: SwiftSourceType?
    switch baseType {
    case .array(let element):
      kind = .array
      elementType = element
      keyType = nil
      valueType = nil
    case .set(let element):
      kind = .set
      elementType = element
      keyType = nil
      valueType = nil
    case .dictionary(let key, let value):
      kind = .dictionary
      elementType = .tuple([key, value])
      keyType = key
      valueType = value
    case .optional(let inner):
      guard method == "map" || method == "flatMap" else {
        throw SwiftSourceError(
          "Optional has no closure method '\(method)'", line: line, column: column)
      }
      guard let parts = closureParts(closure, defaultParameters: ["$0"]),
        parts.parameters.count == 1
      else {
        throw SwiftSourceError(
          "closure for '\(method)' takes 1 parameter", line: line, column: column)
      }
      let result = try closureBodyType(
        parts.body, parameters: parts.parameters, types: [inner], stateTypes: stateTypes,
        localTypes: localTypes, helpers: helpers, enums: enums, structs: structs, line: line,
        column: column)
      if method == "flatMap" {
        guard case .optional = result else {
          throw SwiftSourceError(
            "flatMap closure must return an optional, found \(result.name)",
            line: line, column: column)
        }
        return result
      }
      return .optional(result)
    default:
      throw SwiftSourceError(
        "type \(baseType.name) has no method '\(method)' with a closure", line: line,
        column: column)
    }
    func checkedBody(
      _ parts: (parameters: [String], body: SwiftSourceExpr), _ types: [SwiftSourceType]
    ) throws -> SwiftSourceType {
      try closureBodyType(
        parts.body, parameters: parts.parameters, types: types, stateTypes: stateTypes,
        localTypes: localTypes, helpers: helpers, enums: enums, structs: structs, line: line,
        column: column)
    }
    func requireBool(_ type: SwiftSourceType, role: String) throws {
      guard type == .bool else {
        throw SwiftSourceError(
          "\(role) closure must return Bool, found \(type.name)", line: line, column: column)
      }
    }
    if kind == .dictionary {
      let key = keyType!
      let value = valueType!
      let twoParameters: Bool
      if case .closure(let given, let body) = closure {
        twoParameters = given.count >= 2 || body.references.contains("$1")
      } else {
        twoParameters = false
      }
      let defaultParameters = twoParameters ? ["$0", "$1"] : ["$0"]
      switch method {
      case "map":
        guard let parts = closureParts(closure, defaultParameters: defaultParameters) else {
          return .bool
        }
        let types = twoParameters ? [key, value] : [.tuple([key, value])]
        let result = try checkedBody(parts, types)
        return .array(result)
      case "mapValues":
        guard let parts = closureParts(closure, defaultParameters: ["$0"]),
          parts.parameters.count == 1
        else {
          throw SwiftSourceError(
            "closure for 'mapValues' takes 1 parameter", line: line, column: column)
        }
        let result = try checkedBody(parts, [value])
        return .dictionary(key, result)
      case "filter":
        guard let parts = closureParts(closure, defaultParameters: defaultParameters) else {
          return .bool
        }
        let types = twoParameters ? [key, value] : [.tuple([key, value])]
        try requireBool(try checkedBody(parts, types), role: "filter")
        return baseType
      case "contains", "allSatisfy":
        guard let parts = closureParts(closure, defaultParameters: defaultParameters) else {
          return .bool
        }
        let types = twoParameters ? [key, value] : [.tuple([key, value])]
        try requireBool(try checkedBody(parts, types), role: method)
        return .bool
      case "first":
        guard let parts = closureParts(closure, defaultParameters: defaultParameters) else {
          return .bool
        }
        let types = twoParameters ? [key, value] : [.tuple([key, value])]
        try requireBool(try checkedBody(parts, types), role: "first")
        return .optional(.tuple([key, value]))
      case "count":
        guard let parts = closureParts(closure, defaultParameters: defaultParameters) else {
          return .bool
        }
        let types = twoParameters ? [key, value] : [.tuple([key, value])]
        try requireBool(try checkedBody(parts, types), role: "count")
        return .int
      case "firstIndex":
        throw SwiftSourceError(
          "dictionary has no closure method 'firstIndex'", line: line, column: column)
      case "min", "max":
        guard let parts = closureParts(closure, defaultParameters: ["$0", "$1"]),
          parts.parameters.count == 2
        else {
          throw SwiftSourceError(
            "method '\(method)' needs a closure with 2 parameters", line: line, column: column)
        }
        let tuple = SwiftSourceType.tuple([key, value])
        try requireBool(try checkedBody(parts, [tuple, tuple]), role: method)
        return .optional(tuple)
      case "reduce":
        guard
          let initial = arguments.first(where: {
            if case .closure = $0.value { return false }
            return true
          })
        else {
          throw SwiftSourceError(
            "method 'reduce' needs an initial value", line: line, column: column)
        }
        let accumulator = try expressionType(
          initial.value, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers,
          line: line, column: column, enums: enums, structs: structs)
        guard let parts = closureParts(closure, defaultParameters: ["$0", "$1"]) else {
          return .bool
        }
        guard parts.parameters.count == 2 else {
          throw SwiftSourceError(
            "method 'reduce' takes a closure with 2 parameters, found \(parts.parameters.count)",
            line: line, column: column)
        }
        let result = try checkedBody(parts, [accumulator, .tuple([key, value])])
        guard isAssignable(result, to: accumulator) else {
          throw SwiftSourceError(
            "reduce closure returns \(result.name), expected \(accumulator.name)", line: line,
            column: column)
        }
        return accumulator
      case "sorted":
        guard let parts = closureParts(closure, defaultParameters: ["$0", "$1"]),
          parts.parameters.count == 2
        else {
          throw SwiftSourceError(
            "method 'sorted' needs a closure with 2 parameters", line: line, column: column)
        }
        let tuple = SwiftSourceType.tuple([key, value])
        try requireBool(try checkedBody(parts, [tuple, tuple]), role: "sorted")
        return .array(tuple)
      default:
        throw SwiftSourceError(
          "dictionary has no closure method '\(method)'", line: line, column: column)
      }
    }
    let defaultValue = kind == .array ? elementType : elementType
    switch method {
    case "map":
      let parts = closureParts(closure, defaultParameters: ["$0"])!
      let result = try checkedBody(parts, [defaultValue])
      return .array(result)
    case "filter":
      let parts = closureParts(closure, defaultParameters: ["$0"])!
      try requireBool(try checkedBody(parts, [defaultValue]), role: "filter")
      return baseType
    case "contains", "allSatisfy":
      let parts = closureParts(closure, defaultParameters: ["$0"])!
      try requireBool(try checkedBody(parts, [defaultValue]), role: method)
      return .bool
    case "first":
      let parts = closureParts(closure, defaultParameters: ["$0"])!
      try requireBool(try checkedBody(parts, [defaultValue]), role: "first")
      return .optional(elementType)
    case "firstIndex":
      guard kind == .array else {
        throw SwiftSourceError(
          "type \(baseType.name) has no closure method 'firstIndex'", line: line,
          column: column)
      }
      let parts = closureParts(closure, defaultParameters: ["$0"])!
      try requireBool(try checkedBody(parts, [defaultValue]), role: "firstIndex")
      return .optional(.int)
    case "count":
      let parts = closureParts(closure, defaultParameters: ["$0"])!
      try requireBool(try checkedBody(parts, [defaultValue]), role: "count")
      return .int
    case "min", "max":
      guard let parts = closureParts(closure, defaultParameters: ["$0", "$1"]),
        parts.parameters.count == 2
      else {
        throw SwiftSourceError(
          "method '\(method)' needs a closure with 2 parameters", line: line, column: column)
      }
      try requireBool(try checkedBody(parts, [defaultValue, defaultValue]), role: method)
      return .optional(elementType)
    case "reduce":
      guard
        let initial = arguments.first(where: {
          if case .closure = $0.value { return false }
          return true
        })
      else {
        throw SwiftSourceError("method 'reduce' needs an initial value", line: line, column: column)
      }
      let accumulator = try expressionType(
        initial.value, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
        column: column, enums: enums, structs: structs)
      let parts = closureParts(closure, defaultParameters: ["$0", "$1"])!
      guard parts.parameters.count == 2 else {
        throw SwiftSourceError(
          "method 'reduce' takes a closure with 2 parameters, found \(parts.parameters.count)",
          line: line, column: column)
      }
      let result = try checkedBody(parts, [accumulator, elementType])
      guard isAssignable(result, to: accumulator) else {
        throw SwiftSourceError(
          "reduce closure returns \(result.name), expected \(accumulator.name)", line: line,
          column: column)
      }
      return accumulator
    case "sorted":
      guard let parts = closureParts(closure, defaultParameters: ["$0", "$1"]),
        parts.parameters.count == 2
      else {
        throw SwiftSourceError(
          "method 'sorted' needs a closure with 2 parameters", line: line, column: column)
      }
      try requireBool(try checkedBody(parts, [defaultValue, defaultValue]), role: "sorted")
      return .array(elementType)
    default:
      throw SwiftSourceError(
        "type \(baseType.name) has no closure method '\(method)'", line: line, column: column)
    }
  }

  private static func resolveClosureBody(
    _ closure: SwiftSourceExpr, parameters: [String], types: [SwiftSourceType],
    values: [SwiftSourceExpr], environment: Environment, line: Int, column: Int
  ) throws -> SwiftSourceExpr {
    guard case .closure(_, let body) = closure else {
      throw SwiftSourceError("expected a closure", line: line, column: column)
    }
    var local = environment
    for (index, name) in parameters.enumerated() where index < values.count {
      local.locals[name] = values[index]
      local.localTypes[name] = types[index]
    }
    return try resolve(body, in: &local, line: line, column: column)
  }

  private static func resolveClosureMethod(
    baseType: SwiftSourceType, base: SwiftSourceExpr, method: String,
    arguments: [SwiftSourceCallArgument], closure: SwiftSourceExpr, environment: inout Environment,
    line: Int, column: Int, depth: Int
  ) throws -> SwiftSourceExpr {
    let resolvedBase = try resolve(base, in: &environment, line: line, column: column, depth: depth)
    environment.closureSerial += 1
    let prefix = "TlaSwiftClosure\(line)_\(column)_\(environment.closureSerial)"
    func singleElement() -> (SwiftSourceCollectionKind, SwiftSourceType) {
      switch baseType {
      case .array(let element): return (.array, element)
      case .set(let element): return (.set, element)
      default: break
      }
      return (.array, .int)
    }
    if case .optional(let innerType) = baseType {
      guard method == "map" || method == "flatMap" else {
        throw SwiftSourceError(
          "Optional has no closure method '\(method)'", line: line, column: column)
      }
      guard let parts = closureParts(closure, defaultParameters: ["$0"]),
        parts.parameters.count == 1
      else {
        throw SwiftSourceError(
          "closure for '\(method)' takes 1 parameter", line: line, column: column)
      }
      let body = try resolveClosureBody(
        closure, parameters: parts.parameters, types: [innerType], values: [resolvedBase],
        environment: environment, line: line, column: column)
      return .choose(
        .binary("!=", resolvedBase, .modelValue("Null")), body, .modelValue("Null"))
    }
    if case .dictionary(let keyType, let valueType) = baseType {
      let keyVar = prefix + "_key"
      if method == "mapValues" {
        guard let parts = closureParts(closure, defaultParameters: ["$0"]),
          parts.parameters.count == 1
        else {
          throw SwiftSourceError(
            "closure for 'mapValues' takes 1 parameter", line: line, column: column)
        }
        let valueExpr = SwiftSourceExpr.subscriptAccess(resolvedBase, .variable(keyVar))
        let body = try resolveClosureBody(
          closure, parameters: parts.parameters, types: [valueType], values: [valueExpr],
          environment: environment, line: line, column: column)
        return .collectionClosure(
          operation: .map, base: resolvedBase, initial: nil, kind: .dictionary,
          parameters: [keyVar], body: body)
      }
      let twoParameters: Bool
      if case .closure(let given, let body) = closure {
        twoParameters = given.count >= 2 || body.references.contains("$1")
      } else {
        twoParameters = false
      }
      let tupleType = SwiftSourceType.tuple([keyType, valueType])
      if method == "reduce" {
        guard
          let initialArg = arguments.first(where: {
            if case .closure = $0.value { return false }
            return true
          })
        else {
          throw SwiftSourceError(
            "method 'reduce' needs an initial value", line: line, column: column)
        }
        guard
          let initialType = try? expressionType(
            initialArg.value, stateTypes: environment.stateTypes,
            localTypes: environment.localTypes,
            helpers: environment.helpers, line: line, column: column, enums: environment.enums,
            structs: environment.structs)
        else {
          throw SwiftSourceError(
            "method 'reduce' needs an initial value", line: line, column: column)
        }
        let resolvedInitial = try resolve(
          initialArg.value, in: &environment, line: line, column: column, depth: depth,
          expected: initialType)
        guard let parts = closureParts(closure, defaultParameters: ["$0", "$1"]),
          parts.parameters.count == 2
        else {
          throw SwiftSourceError(
            "method 'reduce' takes a closure with 2 parameters", line: line, column: column)
        }
        let accVar = prefix + "_acc"
        let elemVar = prefix + "_elem"
        let body = try resolveClosureBody(
          closure, parameters: parts.parameters, types: [initialType, tupleType],
          values: [.variable(accVar), .variable(elemVar)], environment: environment, line: line,
          column: column)
        return .collectionClosure(
          operation: .reduce, base: resolvedBase, initial: resolvedInitial, kind: .dictionary,
          parameters: [accVar, elemVar], body: body)
      }
      if method == "sorted" {
        guard let parts = closureParts(closure, defaultParameters: ["$0", "$1"]),
          parts.parameters.count == 2
        else {
          throw SwiftSourceError(
            "method 'sorted' needs a closure with 2 parameters", line: line, column: column)
        }
        let aVar = prefix + "_a"
        let bVar = prefix + "_b"
        let body = try resolveClosureBody(
          closure, parameters: parts.parameters, types: [tupleType, tupleType],
          values: [.variable(aVar), .variable(bVar)], environment: environment, line: line,
          column: column)
        return .collectionClosure(
          operation: .sorted, base: resolvedBase, initial: nil, kind: .dictionary,
          parameters: [aVar, bVar], body: body)
      }
      if method == "min" || method == "max" {
        guard let parts = closureParts(closure, defaultParameters: ["$0", "$1"]),
          parts.parameters.count == 2
        else {
          throw SwiftSourceError(
            "method '\(method)' needs a closure with 2 parameters", line: line, column: column)
        }
        let aVar = prefix + "_a"
        let bVar = prefix + "_b"
        let body = try resolveClosureBody(
          closure, parameters: parts.parameters, types: [tupleType, tupleType],
          values: [.variable(aVar), .variable(bVar)], environment: environment, line: line,
          column: column)
        return .collectionClosure(
          operation: method == "min" ? .min : .max, base: resolvedBase, initial: nil,
          kind: .dictionary, parameters: [aVar, bVar], body: body)
      }
      let keyValue = SwiftSourceExpr.variable(keyVar)
      let valueExpr = SwiftSourceExpr.subscriptAccess(resolvedBase, keyValue)
      let bindings: [String]
      let values: [SwiftSourceExpr]
      let types: [SwiftSourceType]
      if twoParameters {
        guard let parts = closureParts(closure, defaultParameters: ["$0", "$1"]),
          parts.parameters.count >= 2
        else {
          throw SwiftSourceError(
            "closure for '\(method)' takes 2 parameters", line: line, column: column)
        }
        bindings = [parts.parameters[0], parts.parameters[1]]
        values = [keyValue, valueExpr]
        types = [keyType, valueType]
      } else {
        guard let parts = closureParts(closure, defaultParameters: ["$0"]),
          parts.parameters.count == 1
        else {
          throw SwiftSourceError(
            "closure for '\(method)' takes 1 parameter", line: line, column: column)
        }
        bindings = [parts.parameters[0]]
        values = [.tuple([keyValue, valueExpr])]
        types = [tupleType]
      }
      let body = try resolveClosureBody(
        closure, parameters: bindings, types: types, values: values, environment: environment,
        line: line, column: column)
      let operation: SwiftSourceClosureOperation
      switch method {
      case "map": operation = .map
      case "filter": operation = .filter
      case "contains": operation = .contains
      case "allSatisfy": operation = .allSatisfy
      case "first": operation = .first
      case "count": operation = .count
      default:
        throw SwiftSourceError(
          "dictionary has no closure method '\(method)'", line: line, column: column)
      }
      return .collectionClosure(
        operation: operation, base: resolvedBase, initial: nil, kind: .dictionary,
        parameters: [keyVar], body: body)
    }
    let (kind, elementType) = singleElement()
    if method == "reduce" {
      guard
        let initialArg = arguments.first(where: {
          if case .closure = $0.value { return false }
          return true
        })
      else {
        throw SwiftSourceError("method 'reduce' needs an initial value", line: line, column: column)
      }
      guard
        let initialType = try? expressionType(
          initialArg.value, stateTypes: environment.stateTypes, localTypes: environment.localTypes,
          helpers: environment.helpers, line: line, column: column, enums: environment.enums,
          structs: environment.structs)
      else {
        throw SwiftSourceError("method 'reduce' needs an initial value", line: line, column: column)
      }
      let resolvedInitial = try resolve(
        initialArg.value, in: &environment, line: line, column: column, depth: depth,
        expected: initialType)
      guard let parts = closureParts(closure, defaultParameters: ["$0", "$1"]),
        parts.parameters.count == 2
      else {
        throw SwiftSourceError(
          "method 'reduce' takes a closure with 2 parameters", line: line, column: column)
      }
      let accVar = prefix + "_acc"
      let elemVar = prefix + "_elem"
      let body = try resolveClosureBody(
        closure, parameters: parts.parameters, types: [initialType, elementType],
        values: [.variable(accVar), .variable(elemVar)], environment: environment, line: line,
        column: column)
      return .collectionClosure(
        operation: .reduce, base: resolvedBase, initial: resolvedInitial, kind: kind,
        parameters: [accVar, elemVar], body: body)
    }
    if method == "sorted" {
      guard let parts = closureParts(closure, defaultParameters: ["$0", "$1"]),
        parts.parameters.count == 2
      else {
        throw SwiftSourceError(
          "method 'sorted' needs a closure with 2 parameters", line: line, column: column)
      }
      let aVar = prefix + "_a"
      let bVar = prefix + "_b"
      let body = try resolveClosureBody(
        closure, parameters: parts.parameters, types: [elementType, elementType],
        values: [.variable(aVar), .variable(bVar)], environment: environment, line: line,
        column: column)
      return .collectionClosure(
        operation: .sorted, base: resolvedBase, initial: nil, kind: kind,
        parameters: [aVar, bVar], body: body)
    }
    if method == "min" || method == "max" {
      guard let parts = closureParts(closure, defaultParameters: ["$0", "$1"]),
        parts.parameters.count == 2
      else {
        throw SwiftSourceError(
          "method '\(method)' needs a closure with 2 parameters", line: line, column: column)
      }
      let aVar = prefix + "_a"
      let bVar = prefix + "_b"
      let body = try resolveClosureBody(
        closure, parameters: parts.parameters, types: [elementType, elementType],
        values: [.variable(aVar), .variable(bVar)], environment: environment, line: line,
        column: column)
      return .collectionClosure(
        operation: method == "min" ? .min : .max, base: resolvedBase, initial: nil, kind: kind,
        parameters: [aVar, bVar], body: body)
    }
    if method == "firstIndex", kind != .array {
      throw SwiftSourceError(
        "type \(baseType.name) has no closure method 'firstIndex'", line: line, column: column)
    }
    guard let parts = closureParts(closure, defaultParameters: ["$0"]),
      parts.parameters.count == 1
    else {
      throw SwiftSourceError(
        "closure for '\(method)' takes 1 parameter", line: line, column: column)
    }
    let valueVar = prefix + "_value"
    let body = try resolveClosureBody(
      closure, parameters: parts.parameters, types: [elementType],
      values: [.variable(valueVar)], environment: environment, line: line, column: column)
    let operation: SwiftSourceClosureOperation
    switch method {
    case "map": operation = .map
    case "filter": operation = .filter
    case "contains": operation = .contains
    case "allSatisfy": operation = .allSatisfy
    case "first": operation = .first
    case "firstIndex": operation = .firstIndex
    case "count": operation = .count
    default:
      throw SwiftSourceError(
        "type \(baseType.name) has no closure method '\(method)'", line: line, column: column)
    }
    return .collectionClosure(
      operation: operation, base: resolvedBase, initial: nil, kind: kind,
      parameters: [valueVar], body: body)
  }

  private static func isAssignable(_ value: SwiftSourceType, to target: SwiftSourceType) -> Bool {
    if existentialProtocolName(target) != nil, isNamedType(value) {
      return true
    }
    return value == target || optionalInner(target) == value
      || (value == .string && isNamedType(target))
  }

  private static func containsHelperCall(
    _ expression: SwiftSourceExpr, structs: [String: SwiftSourceStruct]
  ) -> Bool {
    switch expression {
    case .integer, .boolean, .string, .variable, .enumCase, .nilLiteral, .modelValue:
      return false
    case .not(let value), .negate(let value), .forceUnwrap(let value),
      .awaitExpression(let value):
      return containsHelperCall(value, structs: structs)
    case .binary(_, let lhs, let rhs):
      return containsHelperCall(lhs, structs: structs) || containsHelperCall(rhs, structs: structs)
    case .choose(let condition, let then, let otherwise):
      return containsHelperCall(condition, structs: structs)
        || containsHelperCall(then, structs: structs)
        || containsHelperCall(otherwise, structs: structs)
    case .member(let base, _):
      return containsHelperCall(base, structs: structs)
    case .enumCaseValue(_, _, let arguments):
      return arguments.contains { containsHelperCall($0.value, structs: structs) }
    case .enumTag(let base), .enumPayload(let base, _, _):
      return containsHelperCall(base, structs: structs)
    case .tuple(let elements):
      return elements.contains { containsHelperCall($0, structs: structs) }
    case .record(let fields):
      return fields.contains { containsHelperCall($0.value, structs: structs) }
    case .update(let base, _, let value):
      return containsHelperCall(base, structs: structs)
        || containsHelperCall(value, structs: structs)
    case .mapUpdate(let base, let key, _, let value):
      return containsHelperCall(base, structs: structs)
        || containsHelperCall(key, structs: structs)
        || containsHelperCall(value, structs: structs)
    case .mapAdd(let base, let key, let value):
      return containsHelperCall(base, structs: structs)
        || containsHelperCall(key, structs: structs)
        || containsHelperCall(value, structs: structs)
    case .arrayInsertAt(let base, let index, let value):
      return containsHelperCall(base, structs: structs)
        || containsHelperCall(index, structs: structs)
        || containsHelperCall(value, structs: structs)
    case .dictionaryKeys(let base), .dictionaryValues(let base):
      return containsHelperCall(base, structs: structs)
    case .call(let name, let arguments):
      if name != "Set", structDeclaration(named: name, in: structs) == nil { return true }
      return arguments.contains { containsHelperCall($0.value, structs: structs) }
    case .methodCall(let base, _, let arguments):
      return containsHelperCall(base, structs: structs)
        || arguments.contains { containsHelperCall($0.value, structs: structs) }
    case .closure(_, let body):
      return containsHelperCall(body, structs: structs)
    case .collectionClosure(_, let base, let initial, _, _, let body):
      return containsHelperCall(base, structs: structs)
        || (initial.map { containsHelperCall($0, structs: structs) } ?? false)
        || containsHelperCall(body, structs: structs)
    case .subscriptAccess(let base, let index), .dictionaryRead(let base, let index):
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
    case .arrayAppend(let base, let value), .arrayConcat(let base, let value),
      .stringHasPrefix(let base, let value), .stringHasSuffix(let base, let value),
      .stringConcat(let base, let value), .setInsert(let base, let value),
      .setRemove(let base, let value), .arrayContains(let base, let value),
      .setContains(let base, let value), .intRange(let base, let value, _, _):
      return containsHelperCall(base, structs: structs)
        || containsHelperCall(value, structs: structs)
    case .arrayRemoveAt(let base, let index):
      return containsHelperCall(base, structs: structs)
        || containsHelperCall(index, structs: structs)
    case .stringLength(let base):
      return containsHelperCall(base, structs: structs)
    case .setConversion(let base, _):
      return containsHelperCall(base, structs: structs)
    case .setUnion(let lhs, let rhs), .setIntersection(let lhs, let rhs),
      .setSubtracting(let lhs, let rhs), .setSubset(let lhs, let rhs):
      return containsHelperCall(lhs, structs: structs)
        || containsHelperCall(rhs, structs: structs)
    case .arraySlice(let base, let lower, let upper, _):
      return containsHelperCall(base, structs: structs)
        || containsHelperCall(lower, structs: structs)
        || containsHelperCall(upper, structs: structs)
    case .arrayPrefix(let base, let length), .arraySuffix(let base, let length),
      .arrayDropFirst(let base, let length), .arrayDropLastCount(let base, let length):
      return containsHelperCall(base, structs: structs)
        || containsHelperCall(length, structs: structs)
    case .dictionaryRemove(let base, let key):
      return containsHelperCall(base, structs: structs)
        || containsHelperCall(key, structs: structs)
    case .stringValue(let value):
      return containsHelperCall(value, structs: structs)
    case .arrayUpdate(let base, let index, let value),
      .dictionaryUpdate(
        let base, let index, let value):
      return containsHelperCall(base, structs: structs)
        || containsHelperCall(index, structs: structs)
        || containsHelperCall(value, structs: structs)
    }
  }

  private static func protocolTypeName(
    _ type: SwiftSourceType, protocols: Set<String>
  ) -> String? {
    switch type {
    case .named(let name):
      guard !name.hasPrefix("any ") else { return nil }
      return protocols.contains(name) ? name : nil
    case .optional(let inner), .array(let inner), .set(let inner):
      return protocolTypeName(inner, protocols: protocols)
    case .dictionary(let key, let value):
      return protocolTypeName(key, protocols: protocols)
        ?? protocolTypeName(value, protocols: protocols)
    case .tuple(let elements):
      for element in elements {
        if let match = protocolTypeName(element, protocols: protocols) { return match }
      }
      return nil
    case .labeledTuple(let fields):
      for field in fields {
        if let match = protocolTypeName(field.type, protocols: protocols) { return match }
      }
      return nil
    case .function(let parameters, let result):
      for parameter in parameters {
        if let match = protocolTypeName(parameter, protocols: protocols) { return match }
      }
      return protocolTypeName(result, protocols: protocols)
    case .int, .uint, .bool, .string:
      return nil
    }
  }

  private static func genericTypeUses(in program: SwiftSourceProgram) -> Set<String> {
    var used = Set<String>()
    func addType(_ type: SwiftSourceType) {
      switch type {
      case .named(let name):
        if let (base, _) = parseGenericName(name) { used.insert(base) }
      case .optional(let inner), .array(let inner), .set(let inner):
        addType(inner)
      case .dictionary(let key, let value):
        addType(key)
        addType(value)
      case .tuple(let elements):
        elements.forEach(addType)
      case .labeledTuple(let fields):
        fields.forEach { addType($0.type) }
      case .function(let parameters, let result):
        parameters.forEach(addType)
        addType(result)
      case .int, .uint, .bool, .string:
        break
      }
    }
    func addStatements(_ statements: [SwiftSourceStatement]) {
      for statement in statements {
        switch statement {
        case .bind(_, let declaredType, _, _, _):
          declaredType.map(addType)
        case .branch(_, let then, let otherwise, _, _):
          addStatements(then)
          addStatements(otherwise)
        case .optionalBranch(_, _, let then, let otherwise, _, _):
          addStatements(then)
          addStatements(otherwise)
        case .switchStatement(_, let cases, _, _):
          for item in cases { addStatements(item.body) }
        case .block(let body):
          addStatements(body)
        case .forLoop(_, _, _, _, let body, _, _):
          addStatements(body)
        case .tryCatch(let tryBody, let catchBody, _, _):
          addStatements(tryBody)
          addStatements(catchBody)
        case .call(let name, _, _, _):
          if let (base, _) = parseGenericName(name) { used.insert(base) }
        default:
          break
        }
      }
    }
    for variable in program.variables {
      variable.declaredType.map(addType)
    }
    for declaration in program.structs {
      declaration.fields.forEach { addType($0.type) }
    }
    for function in program.functions {
      function.parameters.forEach { addType($0.type) }
      function.returnType.map(addType)
      addStatements(function.body)
    }
    for declaration in program.classes {
      declaration.fields.compactMap(\.declaredType).forEach(addType)
      for method in declaration.methods {
        method.parameters.forEach { addType($0.type) }
        method.returnType.map(addType)
        addStatements(method.body)
      }
    }
    return used
  }

  private static func parseGenericName(_ name: String) -> (String, [SwiftSourceType])? {
    guard let start = name.firstIndex(of: "<"), name.hasSuffix(">") else { return nil }
    let base = String(name[..<start])
    let inner = String(name[name.index(after: start)..<name.index(before: name.endIndex)])
    let parts = splitTopLevel(inner)
    guard !parts.isEmpty else { return nil }
    return (base, parts.map(parseTypeText))
  }

  private static func splitTopLevel(_ text: String) -> [String] {
    var parts: [String] = []
    var current = ""
    var depth = 0
    for character in text {
      if character == "<" || character == "[" || character == "(" { depth += 1 }
      if character == ">" || character == "]" || character == ")" { depth -= 1 }
      if character == "," && depth == 0 {
        parts.append(current)
        current = ""
      } else {
        current.append(character)
      }
    }
    parts.append(current)
    return parts.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
  }

  private static func parseTypeText(_ text: String) -> SwiftSourceType {
    let value = text.trimmingCharacters(in: .whitespaces)
    if value.hasSuffix("?") {
      return .optional(parseTypeText(String(value.dropLast())))
    }
    if value.hasPrefix("[") && value.hasSuffix("]") {
      let inner = String(value.dropFirst().dropLast())
      var depth = 0
      for (index, character) in inner.enumerated() {
        if character == "<" || character == "[" || character == "(" { depth += 1 }
        if character == ">" || character == "]" || character == ")" { depth -= 1 }
        if character == ":" && depth == 0 {
          let key = String(inner[..<inner.index(inner.startIndex, offsetBy: index)])
          let rest = inner[inner.index(after: inner.index(inner.startIndex, offsetBy: index))...]
          return .dictionary(parseTypeText(key), parseTypeText(String(rest)))
        }
      }
      return .array(parseTypeText(inner))
    }
    if let (base, arguments) = parseGenericName(value) {
      switch base {
      case "Set":
        if arguments.count == 1 { return .set(arguments[0]) }
      case "Optional":
        if arguments.count == 1 { return .optional(arguments[0]) }
      case "Array":
        if arguments.count == 1 { return .array(arguments[0]) }
      case "Dictionary":
        if arguments.count == 2 { return .dictionary(arguments[0], arguments[1]) }
      default:
        return .named(value)
      }
      return .named(value)
    }
    switch value {
    case "Int", "Int8", "Int16", "Int32", "Int64": return .int
    case "UInt", "UInt8", "UInt16", "UInt32", "UInt64": return .uint
    case "Bool": return .bool
    case "String": return .string
    default: return .named(value)
    }
  }

  private static func encodeGenericName(_ base: String, _ arguments: [SwiftSourceType]) -> String {
    "\(base)<\(arguments.map(\.name).joined(separator: ","))>"
  }

  private static func substituteType(
    _ type: SwiftSourceType, _ mapping: [String: SwiftSourceType]
  ) -> SwiftSourceType {
    switch type {
    case .named(let name):
      if let replacement = mapping[name] { return replacement }
      if let (base, arguments) = parseGenericName(name) {
        let substituted = arguments.map { substituteType($0, mapping) }
        return .named(encodeGenericName(base, substituted))
      }
      return type
    case .optional(let inner):
      return .optional(substituteType(inner, mapping))
    case .array(let inner):
      return .array(substituteType(inner, mapping))
    case .set(let inner):
      return .set(substituteType(inner, mapping))
    case .dictionary(let key, let value):
      return .dictionary(substituteType(key, mapping), substituteType(value, mapping))
    case .tuple(let elements):
      return .tuple(elements.map { substituteType($0, mapping) })
    case .labeledTuple(let fields):
      return .labeledTuple(
        fields.map { SwiftSourceTupleField(name: $0.name, type: substituteType($0.type, mapping)) })
    case .function(let parameters, let result):
      return .function(
        parameters.map { substituteType($0, mapping) }, substituteType(result, mapping))
    case .int, .uint, .bool, .string:
      return type
    }
  }

  private static func specializedStructDeclaration(
    named name: String, expected: SwiftSourceType?, in structs: [String: SwiftSourceStruct]
  ) -> SwiftSourceStruct? {
    guard let declaration = structDeclaration(named: name, in: structs),
      !declaration.genericParameters.isEmpty, let expected,
      case .named(let expectedName) = expected,
      let (base, arguments) = parseGenericName(expectedName), base == name,
      arguments.count == declaration.genericParameters.count
    else { return nil }
    let mapping = Dictionary(
      uniqueKeysWithValues: zip(declaration.genericParameters, arguments))
    let fields = declaration.fields.map {
      SwiftSourceField(
        name: $0.name, type: substituteType($0.type, mapping), line: $0.line,
        column: $0.column, initial: $0.initial)
    }
    return SwiftSourceStruct(
      name: name, genericParameters: [], genericConstraints: [:],
      conformances: declaration.conformances, fields: fields, line: declaration.line,
      column: declaration.column)
  }

  private static func structDeclaration(
    named name: String, in structs: [String: SwiftSourceStruct]
  ) -> SwiftSourceStruct? {
    if let declaration = structs[name] { return declaration }
    guard let (base, arguments) = parseGenericName(name),
      let declaration = structs[base], declaration.genericParameters.count == arguments.count
    else { return nil }
    let mapping = Dictionary(uniqueKeysWithValues: zip(declaration.genericParameters, arguments))
    let fields = declaration.fields.map {
      SwiftSourceField(
        name: $0.name, type: substituteType($0.type, mapping), line: $0.line,
        column: $0.column, initial: $0.initial)
    }
    return SwiftSourceStruct(
      name: name, genericParameters: [], genericConstraints: [:],
      conformances: declaration.conformances, fields: fields, line: declaration.line,
      column: declaration.column)
  }

  private static func structDeclaration(
    named name: String, in structs: [SwiftSourceStruct]
  ) -> SwiftSourceStruct? {
    if let declaration = structs.first(where: { $0.name == name }) { return declaration }
    guard let (base, arguments) = parseGenericName(name),
      let declaration = structs.first(where: { $0.name == base }),
      declaration.genericParameters.count == arguments.count
    else { return nil }
    let mapping = Dictionary(uniqueKeysWithValues: zip(declaration.genericParameters, arguments))
    let fields = declaration.fields.map {
      SwiftSourceField(
        name: $0.name, type: substituteType($0.type, mapping), line: $0.line,
        column: $0.column, initial: $0.initial)
    }
    return SwiftSourceStruct(
      name: name, genericParameters: [], genericConstraints: [:],
      conformances: declaration.conformances, fields: fields, line: declaration.line,
      column: declaration.column)
  }

  private static func typeConforms(
    _ type: SwiftSourceType, to protocolName: String,
    structs: [String: SwiftSourceStruct], enums: [String: SwiftSourceEnum]
  ) -> Bool {
    switch type {
    case .int:
      return [
        "Equatable", "Comparable", "Hashable", "Numeric", "SignedNumeric",
        "BinaryInteger", "CustomStringConvertible",
      ].contains(protocolName)
    case .uint:
      return [
        "Equatable", "Comparable", "Hashable", "Numeric", "UnsignedInteger",
        "BinaryInteger", "CustomStringConvertible",
      ].contains(protocolName)
    case .bool:
      return ["Equatable", "Hashable"].contains(protocolName)
    case .string:
      return ["Equatable", "Comparable", "Hashable", "CustomStringConvertible"].contains(
        protocolName)
    case .optional(let inner):
      return ["Equatable", "Hashable"].contains(protocolName)
        && typeConforms(inner, to: protocolName, structs: structs, enums: enums)
    case .array(let inner), .set(let inner):
      if ["Sequence", "Collection"].contains(protocolName) { return true }
      return ["Equatable", "Hashable"].contains(protocolName)
        && typeConforms(inner, to: protocolName, structs: structs, enums: enums)
    case .dictionary(let key, let value):
      return ["Equatable", "Hashable", "Sequence", "Collection"].contains(protocolName)
        ? (protocolName == "Sequence" || protocolName == "Collection"
          || (typeConforms(key, to: protocolName, structs: structs, enums: enums)
            && typeConforms(value, to: protocolName, structs: structs, enums: enums)))
        : false
    case .tuple(let elements):
      return ["Equatable", "Hashable"].contains(protocolName)
        && elements.allSatisfy {
          typeConforms($0, to: protocolName, structs: structs, enums: enums)
        }
    case .named(let name):
      if name.hasPrefix("any ") { return false }
      if let declaration = structs[name] {
        return declaration.conformances.contains(protocolName)
      }
      if let (base, _) = parseGenericName(name), let declaration = structs[base] {
        return declaration.conformances.contains(protocolName)
      }
      if enums[name] != nil {
        return ["Equatable", "Hashable"].contains(protocolName)
      }
      return false
    case .function, .labeledTuple:
      return false
    }
  }

  private static func validateGenericConstraints(
    _ constraints: [String: [String]], mapping: [String: SwiftSourceType],
    structs: [String: SwiftSourceStruct], enums: [String: SwiftSourceEnum], line: Int,
    column: Int
  ) throws {
    for (parameter, protocols) in constraints {
      guard let type = mapping[parameter] else { continue }
      for protocolName in protocols {
        guard typeConforms(type, to: protocolName, structs: structs, enums: enums) else {
          throw SwiftSourceError(
            "type '\(type.name)' does not satisfy constraint '\(protocolName)' for '\(parameter)'",
            line: line, column: column)
        }
      }
    }
  }

  private static func matchGenericType(
    _ pattern: SwiftSourceType, _ actual: SwiftSourceType, parameters: Set<String>,
    mapping: inout [String: SwiftSourceType]
  ) -> Bool {
    switch pattern {
    case .named(let name):
      if parameters.contains(name) {
        if let existing = mapping[name] { return existing == actual }
        mapping[name] = actual
        return true
      }
      if let (base, arguments) = parseGenericName(name),
        let (actualBase, actualArguments) = parseGenericName(actual.name),
        base == actualBase, arguments.count == actualArguments.count
      {
        return zip(arguments, actualArguments).allSatisfy {
          matchGenericType($0, $1, parameters: parameters, mapping: &mapping)
        }
      }
      return pattern == actual
    case .optional(let inner):
      guard case .optional(let actualInner) = actual else { return false }
      return matchGenericType(inner, actualInner, parameters: parameters, mapping: &mapping)
    case .array(let inner):
      guard case .array(let actualInner) = actual else { return false }
      return matchGenericType(inner, actualInner, parameters: parameters, mapping: &mapping)
    case .set(let inner):
      guard case .set(let actualInner) = actual else { return false }
      return matchGenericType(inner, actualInner, parameters: parameters, mapping: &mapping)
    case .dictionary(let key, let value):
      guard case .dictionary(let actualKey, let actualValue) = actual else { return false }
      return matchGenericType(key, actualKey, parameters: parameters, mapping: &mapping)
        && matchGenericType(value, actualValue, parameters: parameters, mapping: &mapping)
    case .tuple(let elements):
      guard case .tuple(let actualElements) = actual, elements.count == actualElements.count
      else { return false }
      return zip(elements, actualElements).allSatisfy {
        matchGenericType($0, $1, parameters: parameters, mapping: &mapping)
      }
    default:
      return pattern == actual
    }
  }

  private static func specializeFunction(
    _ function: SwiftSourceFunction, mapping: [String: SwiftSourceType]
  ) -> SwiftSourceFunction {
    SwiftSourceFunction(
      name: function.name, genericParameters: [], genericConstraints: [:],
      parameters: function.parameters.map {
        SwiftSourceParameter(
          label: $0.label, name: $0.name, type: substituteType($0.type, mapping),
          defaultValue: $0.defaultValue, isInout: $0.isInout)
      },
      returnType: function.returnType.map { substituteType($0, mapping) },
      body: substituteStatementTypes(function.body, mapping),
      tag: function.tag, boundTags: function.boundTags, isPrivate: function.isPrivate,
      line: function.line,
      column: function.column)
  }

  private static func substituteStatementTypes(
    _ statements: [SwiftSourceStatement], _ mapping: [String: SwiftSourceType]
  ) -> [SwiftSourceStatement] {
    statements.map { statement in
      switch statement {
      case .bind(let name, let declaredType, let value, let line, let column):
        return .bind(
          name: name, declaredType: declaredType.map { substituteType($0, mapping) },
          value: value, line: line, column: column)
      case .branch(let condition, let then, let otherwise, let line, let column):
        return .branch(
          condition: condition, then: substituteStatementTypes(then, mapping),
          otherwise: substituteStatementTypes(otherwise, mapping), line: line, column: column)
      case .optionalBranch(let name, let value, let then, let otherwise, let line, let column):
        return .optionalBranch(
          name: name, value: value, then: substituteStatementTypes(then, mapping),
          otherwise: substituteStatementTypes(otherwise, mapping), line: line, column: column)
      case .switchStatement(let value, let cases, let line, let column):
        return .switchStatement(
          value: value,
          cases: cases.map {
            SwiftSourceSwitchCase(
              patterns: $0.patterns, body: substituteStatementTypes($0.body, mapping))
          }, line: line, column: column)
      case .block(let body):
        return .block(substituteStatementTypes(body, mapping))
      case .forLoop(
        let variable, let lower, let upper, let inclusive, let body, let line, let column):
        return .forLoop(
          variable: variable, lower: lower, upper: upper, inclusive: inclusive,
          body: substituteStatementTypes(body, mapping), line: line, column: column)
      case .tryCatch(let tryBody, let catchBody, let line, let column):
        return .tryCatch(
          tryBody: substituteStatementTypes(tryBody, mapping),
          catchBody: substituteStatementTypes(catchBody, mapping), line: line, column: column)
      default:
        return statement
      }
    }
  }

  private static func resolveGenericHelper(
    _ name: String, arguments: [SwiftSourceCallArgument],
    stateTypes: [String: SwiftSourceType], localTypes: [String: SwiftSourceType],
    helpers: [String: SwiftSourceFunction], enums: [String: SwiftSourceEnum],
    structs: [String: SwiftSourceStruct], line: Int, column: Int
  ) throws -> SwiftSourceFunction? {
    let explicit = parseGenericName(name)
    let baseName = explicit?.0 ?? name
    guard let helper = helpers[baseName] ?? helpers[name] else { return nil }
    guard !helper.genericParameters.isEmpty else { return helper }
    var mapping: [String: SwiftSourceType] = [:]
    if let explicit {
      guard explicit.1.count == helper.genericParameters.count else {
        throw SwiftSourceError(
          "function '\(baseName)' takes \(helper.genericParameters.count) type argument(s), found \(explicit.1.count)",
          line: line, column: column)
      }
      mapping = Dictionary(uniqueKeysWithValues: zip(helper.genericParameters, explicit.1))
    } else {
      let values = try mapArguments(helper, arguments: arguments, line: line, column: column)
      for (parameter, value) in zip(helper.parameters, values) {
        let actual = try expressionType(
          value, stateTypes: stateTypes, localTypes: localTypes, helpers: helpers, line: line,
          column: column, enums: enums, structs: structs)
        guard
          matchGenericType(
            parameter.type, actual, parameters: Set(helper.genericParameters), mapping: &mapping)
        else {
          throw SwiftSourceError(
            "generic argument for '\(parameter.name)' could not be inferred as \(parameter.type.name)",
            line: line, column: column)
        }
      }
      let missing = helper.genericParameters.filter { mapping[$0] == nil }
      guard missing.isEmpty else {
        throw SwiftSourceError(
          "cannot infer generic parameter '\(missing[0])' for function '\(baseName)'",
          line: line, column: column)
      }
    }
    try validateGenericConstraints(
      helper.genericConstraints, mapping: mapping, structs: structs, enums: enums, line: line,
      column: column)
    return specializeFunction(helper, mapping: mapping)
  }

  private static func isNamedType(_ type: SwiftSourceType) -> Bool {
    if case .named = type { return true }
    return false
  }

  private struct ParameterBounds {
    var range: SwiftSourceRangeBound?
    var intValues: SwiftSourceValueSet?
    var stringValues: SwiftSourceValueSet?
    var maxLength: Int?
    var namedRange: [String: SwiftSourceRangeBound] = [:]
    var namedIntValues: [String: SwiftSourceValueSet] = [:]
    var namedStringValues: [String: SwiftSourceValueSet] = [:]
    var namedMaxLength: [String: Int] = [:]

    var isEmpty: Bool {
      range == nil && intValues == nil && stringValues == nil && maxLength == nil
        && namedRange.isEmpty && namedIntValues.isEmpty && namedStringValues.isEmpty
        && namedMaxLength.isEmpty
    }

    func forParameter(_ name: String) -> ParameterBounds {
      let resolvedRange: SwiftSourceRangeBound?
      let resolvedIntValues: SwiftSourceValueSet?
      if let values = namedIntValues[name] {
        resolvedIntValues = values
        resolvedRange = nil
      } else if let bound = namedRange[name] {
        resolvedRange = bound
        resolvedIntValues = nil
      } else {
        resolvedRange = range
        resolvedIntValues = intValues
      }
      return ParameterBounds(
        range: resolvedRange,
        intValues: resolvedIntValues,
        stringValues: namedStringValues[name] ?? stringValues,
        maxLength: namedMaxLength[name] ?? maxLength)
    }
  }

  private static func parseParameterBounds(
    for function: SwiftSourceFunction, in program: SwiftSourceProgram
  ) throws -> ParameterBounds {
    var bounds = ParameterBounds()
    guard !function.boundTags.isEmpty else { return bounds }
    let parameterTypes = Dictionary(
      uniqueKeysWithValues: function.parameters.map { ($0.name, $0.type) })
    func containsMatching(
      _ type: SwiftSourceType, seen: Set<String> = [], _ predicate: (SwiftSourceType) -> Bool
    ) -> Bool {
      if predicate(type) { return true }
      switch type {
      case .optional(let inner), .array(let inner), .set(let inner):
        return containsMatching(inner, seen: seen, predicate)
      case .dictionary(let key, let value):
        return containsMatching(key, seen: seen, predicate)
          || containsMatching(value, seen: seen, predicate)
      case .tuple(let elements):
        return elements.contains { containsMatching($0, seen: seen, predicate) }
      case .labeledTuple(let fields):
        return fields.contains { containsMatching($0.type, seen: seen, predicate) }
      case .named(let name):
        guard !seen.contains(name),
          let declaration = program.structs.first(where: { $0.name == name })
        else { return false }
        var next = seen
        next.insert(name)
        return declaration.fields.contains { containsMatching($0.type, seen: next, predicate) }
      default:
        return false
      }
    }
    func containsInteger(_ type: SwiftSourceType) -> Bool {
      containsMatching(type) { $0.isInteger }
    }
    func containsString(_ type: SwiftSourceType) -> Bool {
      containsMatching(type) { $0 == .string }
    }
    func containsCollection(_ type: SwiftSourceType) -> Bool {
      containsMatching(type) {
        switch $0 {
        case .array, .set, .dictionary: return true
        default: return false
        }
      }
    }
    func validateUnsigned(
      _ parameterName: String, _ parameterType: SwiftSourceType, _ spec: SwiftSourceBoundSpec,
      tag: SwiftSourceTag
    ) throws {
      guard parameterType == .uint else { return }
      switch spec {
      case .range(let range) where range.lower < 0:
        throw SwiftSourceError(
          "@\(tag.name) lower bound \(range.lower) must be non-negative for unsigned parameter '\(parameterName)'",
          line: tag.line, column: tag.column)
      case .values(.integers(let values)) where values.contains(where: { $0 < 0 }):
        throw SwiftSourceError(
          "@\(tag.name) values must be non-negative for unsigned parameter '\(parameterName)'",
          line: tag.line, column: tag.column)
      default:
        break
      }
    }
    for tag in function.boundTags {
      let parsed = try SwiftSourceTags.parseBound(tag)
      if let parameterName = parsed.parameter {
        guard let parameterType = parameterTypes[parameterName] else {
          throw SwiftSourceError(
            "doc tag @\(tag.name) names unknown parameter '\(parameterName)'",
            line: tag.line, column: tag.column)
        }
        switch parsed.spec {
        case .range(let range):
          guard containsInteger(parameterType) else {
            throw SwiftSourceError(
              "doc tag @range does not apply to parameter '\(parameterName)' of type \(parameterType.name)",
              line: tag.line, column: tag.column)
          }
          guard bounds.namedRange[parameterName] == nil,
            bounds.namedIntValues[parameterName] == nil
          else {
            throw SwiftSourceError(
              "duplicate integer bound for parameter '\(parameterName)'",
              line: tag.line, column: tag.column)
          }
          try validateUnsigned(parameterName, parameterType, parsed.spec, tag: tag)
          bounds.namedRange[parameterName] = range
        case .values(let values):
          switch values {
          case .integers:
            guard containsInteger(parameterType) else {
              throw SwiftSourceError(
                "doc tag @values with integers does not apply to parameter '\(parameterName)' of type \(parameterType.name)",
                line: tag.line, column: tag.column)
            }
            guard bounds.namedRange[parameterName] == nil,
              bounds.namedIntValues[parameterName] == nil
            else {
              throw SwiftSourceError(
                "duplicate integer bound for parameter '\(parameterName)'",
                line: tag.line, column: tag.column)
            }
            try validateUnsigned(parameterName, parameterType, parsed.spec, tag: tag)
            bounds.namedIntValues[parameterName] = values
          case .strings:
            guard containsString(parameterType) else {
              throw SwiftSourceError(
                "doc tag @values with strings does not apply to parameter '\(parameterName)' of type \(parameterType.name)",
                line: tag.line, column: tag.column)
            }
            guard bounds.namedStringValues[parameterName] == nil else {
              throw SwiftSourceError(
                "duplicate @values bound for parameter '\(parameterName)'",
                line: tag.line, column: tag.column)
            }
            bounds.namedStringValues[parameterName] = values
          }
        case .maxLength(let length):
          guard containsCollection(parameterType) else {
            throw SwiftSourceError(
              "doc tag @maxLength does not apply to parameter '\(parameterName)' of type \(parameterType.name)",
              line: tag.line, column: tag.column)
          }
          guard bounds.namedMaxLength[parameterName] == nil else {
            throw SwiftSourceError(
              "duplicate @maxLength bound for parameter '\(parameterName)'",
              line: tag.line, column: tag.column)
          }
          bounds.namedMaxLength[parameterName] = length
        }
      } else {
        switch parsed.spec {
        case .range(let range):
          guard function.parameters.contains(where: { containsInteger($0.type) }) else {
            throw SwiftSourceError(
              "doc tag @range does not match any integer parameter of '\(function.name)'",
              line: tag.line, column: tag.column)
          }
          guard bounds.range == nil, bounds.intValues == nil else {
            throw SwiftSourceError(
              "duplicate integer bound on '\(function.name)'",
              line: tag.line, column: tag.column)
          }
          for parameter in function.parameters {
            try validateUnsigned(parameter.name, parameter.type, parsed.spec, tag: tag)
          }
          bounds.range = range
        case .values(let values):
          switch values {
          case .integers:
            guard function.parameters.contains(where: { containsInteger($0.type) }) else {
              throw SwiftSourceError(
                "doc tag @values with integers does not match any integer parameter of '\(function.name)'",
                line: tag.line, column: tag.column)
            }
            guard bounds.range == nil, bounds.intValues == nil else {
              throw SwiftSourceError(
                "duplicate integer bound on '\(function.name)'",
                line: tag.line, column: tag.column)
            }
            for parameter in function.parameters {
              try validateUnsigned(parameter.name, parameter.type, parsed.spec, tag: tag)
            }
            bounds.intValues = values
          case .strings:
            guard function.parameters.contains(where: { containsString($0.type) }) else {
              throw SwiftSourceError(
                "doc tag @values with strings does not match any String parameter of '\(function.name)'",
                line: tag.line, column: tag.column)
            }
            guard bounds.stringValues == nil else {
              throw SwiftSourceError(
                "duplicate @values bound on '\(function.name)'",
                line: tag.line, column: tag.column)
            }
            bounds.stringValues = values
          }
        case .maxLength(let length):
          guard function.parameters.contains(where: { containsCollection($0.type) }) else {
            throw SwiftSourceError(
              "doc tag @maxLength does not match any collection parameter of '\(function.name)'",
              line: tag.line, column: tag.column)
          }
          guard bounds.maxLength == nil else {
            throw SwiftSourceError(
              "duplicate @maxLength bound on '\(function.name)'",
              line: tag.line, column: tag.column)
          }
          bounds.maxLength = length
        }
      }
    }
    return bounds
  }

  private static let listLimit = 1_000_000
  private static let countCap = 1_000_000_000
  private static let stringDomainValues = ["", "a", "b"]
  private static let numberRungs = ["-3..3", "-1..1", "0..1"]
  private static let unsignedNumberRungs = ["0..3", "0..1", "0..1"]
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

  private static func cappedChoose(_ n: Int, _ k: Int) -> Int {
    if k < 0 || k > n { return 0 }
    let r = min(k, n - k)
    var result = 1
    for i in 0..<r {
      let factor = n - i
      result = cappedProduct(result, factor) / (i + 1)
    }
    return min(countCap, result)
  }

  private static func valueCount(
    of type: SwiftSourceType, in program: SwiftSourceProgram, rung: Int,
    bounds: ParameterBounds = ParameterBounds()
  ) -> Int? {
    switch type {
    case .bool:
      return 2
    case .int:
      if let values = bounds.intValues { return values.count }
      if let range = bounds.range { return range.count }
      return [7, 3, 2][rung]
    case .uint:
      if let values = bounds.intValues { return values.count }
      if let range = bounds.range { return range.count }
      return [4, 2, 2][rung]
    case .string:
      if let values = bounds.stringValues { return values.count }
      return 3
    case .optional(let inner):
      guard let count = valueCount(of: inner, in: program, rung: rung, bounds: bounds) else {
        return nil
      }
      return cappedSum(count, 1)
    case .array(let element):
      guard let count = valueCount(of: element, in: program, rung: rung, bounds: bounds) else {
        return nil
      }
      let maxLength = bounds.maxLength ?? arrayLengthRungs[rung]
      var total = 1
      var power = 1
      if maxLength >= 1 {
        for _ in 1...maxLength {
          power = cappedProduct(power, count)
          total = cappedSum(total, power)
        }
      }
      return total
    case .set(let element):
      guard let count = valueCount(of: element, in: program, rung: rung, bounds: bounds) else {
        return nil
      }
      if let maxLength = bounds.maxLength {
        let limit = min(maxLength, count)
        var total = 0
        for size in 0...limit { total = cappedSum(total, cappedChoose(count, size)) }
        return total
      }
      return cappedPower(2, count)
    case .dictionary(let key, let value):
      guard let keyCount = valueCount(of: key, in: program, rung: rung, bounds: bounds),
        let valueCount = valueCount(of: value, in: program, rung: rung, bounds: bounds)
      else { return nil }
      if let maxLength = bounds.maxLength {
        let limit = min(maxLength, keyCount)
        var total = 0
        for size in 0...limit {
          total = cappedSum(
            total, cappedProduct(cappedChoose(keyCount, size), cappedPower(valueCount, size)))
        }
        return total
      }
      return cappedPower(cappedSum(1, valueCount), keyCount)
    case .tuple(let elements):
      var total = 1
      for element in elements {
        guard let count = valueCount(of: element, in: program, rung: rung, bounds: bounds) else {
          return nil
        }
        total = cappedProduct(total, count)
      }
      return total
    case .labeledTuple(let fields):
      var total = 1
      for field in fields {
        guard let count = valueCount(of: field.type, in: program, rung: rung, bounds: bounds) else {
          return nil
        }
        total = cappedProduct(total, count)
      }
      return total
    case .function:
      return nil
    case .named(let name):
      if name.hasPrefix("any ") {
        let protocolName = String(name.dropFirst(4))
        let classes = Dictionary(uniqueKeysWithValues: program.classes.map { ($0.name, $0) })
        let structs = Dictionary(uniqueKeysWithValues: program.structs.map { ($0.name, $0) })
        let conformers = protocolConformers(
          protocolName, classes: classes, structs: structs)
        var total = 0
        for conformer in conformers {
          guard let declaration = structDeclaration(named: conformer, in: structs) else {
            continue
          }
          var count = 1
          for field in declaration.fields {
            guard let fieldCount = valueCount(of: field.type, in: program, rung: rung) else {
              return nil
            }
            count = cappedProduct(count, fieldCount)
          }
          total = cappedSum(total, count)
        }
        return total
      }
      if let declaration = program.enums.first(where: { $0.name == name }) {
        if !enumHasAssociatedValues(declaration) {
          return declaration.cases.count
        }
        var total = 0
        for caseName in declaration.cases {
          let values = enumAssociatedValues(declaration, caseName)
          var count = 1
          for value in values {
            guard let element = valueCount(of: value.type, in: program, rung: rung) else {
              return nil
            }
            count = cappedProduct(count, element)
          }
          total = cappedSum(total, count)
        }
        return total
      }
      if let declaration = structDeclaration(named: name, in: program.structs) {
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
    for type: SwiftSourceType, in program: SwiftSourceProgram,
    bounds: ParameterBounds = ParameterBounds()
  ) -> Int? {
    for rung in numberRungs.indices {
      if let count = valueCount(of: type, in: program, rung: rung, bounds: bounds),
        count <= listLimit
      {
        return rung
      }
    }
    return nil
  }

  private static func boundDescription(
    for type: SwiftSourceType, in program: SwiftSourceProgram, rung: Int,
    bounds: ParameterBounds = ParameterBounds()
  ) -> String? {
    var hasNumbers = false
    var hasUnsigned = false
    var hasStrings = false
    var hasArrays = false
    var hasSets = false
    var hasDictionaries = false
    var seen = Set<String>()
    func visit(_ type: SwiftSourceType) {
      switch type {
      case .int:
        hasNumbers = true
      case .uint:
        hasUnsigned = true
      case .string:
        hasStrings = true
      case .optional(let inner):
        visit(inner)
      case .array(let element):
        hasArrays = true
        visit(element)
      case .set(let element):
        hasSets = true
        visit(element)
      case .dictionary(let key, let value):
        hasDictionaries = true
        visit(key)
        visit(value)
      case .tuple(let elements):
        for element in elements { visit(element) }
      case .labeledTuple(let fields):
        for field in fields { visit(field.type) }
      case .named(let name):
        guard seen.insert(name).inserted,
          let declaration = program.structs.first(where: { $0.name == name })
        else { return }
        for field in declaration.fields { visit(field.type) }
      default:
        break
      }
    }
    visit(type)
    var parts: [String] = []
    if hasNumbers || hasUnsigned {
      if let values = bounds.intValues {
        parts.append("numbers in \(values.tlaDomain)")
      } else if let range = bounds.range {
        parts.append("numbers in \(range.tlaDomain)")
      } else if hasNumbers {
        parts.append("numbers in \(numberRungs[rung])")
      } else if hasUnsigned {
        parts.append("numbers in \(unsignedNumberRungs[rung])")
      }
    }
    if hasStrings, let values = bounds.stringValues {
      parts.append("strings in \(values.tlaDomain)")
    }
    if hasArrays {
      parts.append("arrays up to length \(bounds.maxLength ?? arrayLengthRungs[rung])")
    }
    if hasSets, let maxLength = bounds.maxLength {
      parts.append("sets up to length \(maxLength)")
    }
    if hasDictionaries, let maxLength = bounds.maxLength {
      parts.append("dictionaries up to length \(maxLength)")
    }
    return parts.isEmpty ? nil : parts.joined(separator: " and ")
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
    case .function:
      return false
    case .named(let name):
      guard !seen.contains(name),
        let declaration = program.structs.first(where: { $0.name == name })
      else { return false }
      var next = seen
      next.insert(name)
      return declaration.fields.contains {
        containsArray($0.type, in: program, seen: next)
      }
    case .bool, .int, .uint, .string:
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

  private static func programContainsLoggingCall(_ program: SwiftSourceProgram) -> Bool {
    func expression(_ value: SwiftSourceExpr) -> Bool {
      switch value {
      case .call(let name, let arguments):
        if ["print", "debugPrint", "NSLog", "os_log"].contains(name) { return true }
        return arguments.contains { expression($0.value) }
      case .methodCall(let base, let method, let arguments):
        if base.references.contains(where: { $0.lowercased().contains("log") }),
          ["info", "debug", "warning", "error", "log", "notice", "trace", "print"].contains(method)
        {
          return true
        }
        return expression(base) || arguments.contains { expression($0.value) }
      case .not(let inner), .negate(let inner): return expression(inner)
      case .binary(_, let lhs, let rhs): return expression(lhs) || expression(rhs)
      case .choose(let condition, let then, let otherwise):
        return expression(condition) || expression(then) || expression(otherwise)
      case .member(let base, _), .enumTag(let base), .enumPayload(let base, _, _),
        .collectionCount(let base, _), .collectionIsEmpty(let base, _), .arrayHead(let base),
        .arrayTail(let base), .arrayLast(let base), .arrayDropLast(let base),
        .setConversion(let base, _), .dictionaryKeys(let base):
        return expression(base)
      case .enumCaseValue(_, _, let arguments):
        return arguments.contains { expression($0.value) }
      case .tuple(let elements), .collectionLiteral(let elements), .arrayLiteral(let elements),
        .setLiteral(let elements):
        return elements.contains(where: expression)
      case .record(let fields): return fields.contains { expression($0.value) }
      case .dictionaryLiteral(let entries), .dictionaryValueLiteral(let entries):
        return entries.contains { expression($0.key) || expression($0.value) }
      case .update(let base, _, let value): return expression(base) || expression(value)
      case .closure(_, let body): return expression(body)
      case .collectionClosure(_, let base, let initial, _, _, let body):
        return expression(base) || (initial.map(expression) ?? false) || expression(body)
      case .subscriptAccess(let base, let index): return expression(base) || expression(index)
      case .arrayAppend(let base, let value), .setInsert(let base, let value),
        .setRemove(let base, let value), .arrayContains(let base, let value),
        .setContains(let base, let value):
        return expression(base) || expression(value)
      case .arrayInsertAt(let base, let index, let value):
        return expression(base) || expression(index) || expression(value)
      case .arrayRemoveAt(let base, let index):
        return expression(base) || expression(index)
      case .arrayConcat(let base, let value), .stringHasPrefix(let base, let value),
        .stringHasSuffix(let base, let value), .stringConcat(let base, let value),
        .intRange(let base, let value, _, _):
        return expression(base) || expression(value)
      case .stringLength(let base): return expression(base)
      case .arrayUpdate(let base, let index, let value),
        .dictionaryUpdate(let base, let index, let value):
        return expression(base) || expression(index) || expression(value)
      default:
        return false
      }
    }
    func statements(_ list: [SwiftSourceStatement]) -> Bool {
      for statement in list {
        switch statement {
        case .call(let name, let arguments, _, _):
          if ["print", "debugPrint", "NSLog", "os_log"].contains(name) { return true }
          if arguments.contains(where: { expression($0.value) }) { return true }
        case .methodStatement(let base, let method, let arguments, _, _):
          if base.lowercased().contains("log"),
            ["info", "debug", "warning", "error", "log", "notice", "trace", "print"]
              .contains(method)
          {
            return true
          }
          if arguments.contains(where: { expression($0.value) }) { return true }
        case .fieldMethodStatement(_, _, _, let arguments, _, _):
          if arguments.contains(where: { expression($0.value) }) { return true }
        case .bind(_, _, let value, _, _), .assign(_, _, let value, _, _),
          .assignPath(_, _, _, let value, _, _), .returnExpression(let value, _, _),
          .throwStatement(let value, _, _):
          if expression(value) { return true }
        case .assignSubscript(_, let index, _, let value, _, _):
          if expression(index) || expression(value) { return true }
        case .branch(let condition, let then, let otherwise, _, _),
          .optionalBranch(_, let condition, let then, let otherwise, _, _),
          .caseBranch(_, let condition, let then, let otherwise, _, _):
          if expression(condition) || statements(then) || statements(otherwise) { return true }
        case .guardCondition(let condition, _, _), .guardOptionalBind(_, let condition, _, _),
          .guardCase(_, let condition, _, _):
          if expression(condition) { return true }
        case .switchStatement(let value, let cases, _, _):
          if expression(value) || cases.contains(where: { statements($0.body) }) { return true }
        case .block(let body), .forEachCollection(_, _, let body, _, _):
          if statements(body) { return true }
        case .forLoop(_, let lower, let upper, _, let body, _, _):
          if expression(lower) || expression(upper) || statements(body) { return true }
        case .forEachLoop(_, let collection, let body, _, _):
          if expression(collection) || statements(body) { return true }
        case .whileLoop(let condition, let body, _, _):
          if expression(condition) || statements(body) { return true }
        case .tryCatch(let tryBody, let catchBody, _, _):
          if statements(tryBody) || statements(catchBody) { return true }
        default: break
        }
      }
      return false
    }
    return program.functions.contains(where: { statements($0.body) })
  }

  private static func validateType(
    _ type: SwiftSourceType, in program: SwiftSourceProgram, line: Int, column: Int
  ) throws {
    switch type {
    case .int, .uint, .bool, .string:
      return
    case .named(let name):
      let base = name.split(separator: "<", maxSplits: 1).first.map(String.init) ?? name
      if program.enums.contains(where: { $0.name == base })
        || program.structs.contains(where: { $0.name == base })
        || program.classes.contains(where: { $0.name == base })
        || program.protocols.contains(base)
        || name.hasPrefix("any ")
        || name.contains("<")
      {
        return
      }
      throw SwiftSourceError(
        "unsupported type '\(name)'; declare it as an enum or struct before using it",
        line: line, column: column)
    case .optional(let inner), .array(let inner), .set(let inner):
      try validateType(inner, in: program, line: line, column: column)
    case .dictionary(let key, let value):
      try validateType(key, in: program, line: line, column: column)
      try validateType(value, in: program, line: line, column: column)
    case .tuple(let elements):
      for element in elements {
        try validateType(element, in: program, line: line, column: column)
      }
    case .labeledTuple(let fields):
      for field in fields {
        try validateType(field.type, in: program, line: line, column: column)
      }
    case .function(let parameters, let result):
      for parameter in parameters {
        try validateType(parameter, in: program, line: line, column: column)
      }
      try validateType(result, in: program, line: line, column: column)
    }
  }

  private static func domain(
    of type: SwiftSourceType, in program: SwiftSourceProgram, line: Int, column: Int,
    avoiding: Set<String> = [], rung: Int = 0, bounds: ParameterBounds = ParameterBounds()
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
      if let values = bounds.intValues { return values.tlaDomain }
      if let range = bounds.range { return range.tlaDomain }
      return numberRungs[rung]
    case .uint:
      if let values = bounds.intValues { return values.tlaDomain }
      if let range = bounds.range { return range.tlaDomain }
      return unsignedNumberRungs[rung]
    case .string:
      if let values = bounds.stringValues { return values.tlaDomain }
      return "{"
        + stringDomainValues.map { ContractExpression(stringLiteral: $0).tlaText }.joined(
          separator: ", ") + "}"
    case .function:
      throw SwiftSourceError(
        "function type \(type.name) is not a finite state domain", line: line, column: column)
    case .optional(let inner):
      let value = try domain(
        of: inner, in: program, line: line, column: column, avoiding: used, rung: rung,
        bounds: bounds)
      return "((\(value)) \\cup {Null})"
    case .array(let element):
      let length = freshName("n", avoiding: used)
      let value = try domain(
        of: element, in: program, line: line, column: column, avoiding: used.union([length]),
        rung: rung, bounds: bounds)
      let maxLength = bounds.maxLength ?? arrayLengthRungs[rung]
      return "UNION {[1..\(length) -> (\(value))] : \(length) \\in 0..\(maxLength)}"
    case .set(let element):
      let value = try domain(
        of: element, in: program, line: line, column: column, avoiding: used, rung: rung,
        bounds: bounds)
      if let maxLength = bounds.maxLength {
        let subsetVar = freshName("s", avoiding: used)
        return "{\(subsetVar) \\in SUBSET (\(value)) : Cardinality(\(subsetVar)) <= \(maxLength)}"
      }
      return "SUBSET (\(value))"
    case .dictionary(let key, let value):
      let keys = freshName("keys", avoiding: used)
      let keyDomain = try domain(
        of: key, in: program, line: line, column: column, avoiding: used.union([keys]),
        rung: rung, bounds: bounds)
      let valueDomain = try domain(
        of: value, in: program, line: line, column: column, avoiding: used.union([keys]),
        rung: rung, bounds: bounds)
      if let maxLength = bounds.maxLength {
        let subsetVar = freshName("s", avoiding: used.union([keys]))
        let boundedKeys =
          "{\(subsetVar) \\in SUBSET (\(keyDomain)) : Cardinality(\(subsetVar)) <= \(maxLength)}"
        return "UNION {[\(keys) -> (\(valueDomain))] : \(keys) \\in \(boundedKeys)}"
      }
      return "UNION {[\(keys) -> (\(valueDomain))] : \(keys) \\in SUBSET (\(keyDomain))}"
    case .tuple(let elements):
      let domains = try elements.map {
        try domain(
          of: $0, in: program, line: line, column: column, avoiding: used, rung: rung,
          bounds: bounds)
      }
      if domains.isEmpty { return "{<<>>}" }
      return "(" + domains.map { "(\($0))" }.joined(separator: " \\X ") + ")"
    case .labeledTuple(let fields):
      let entries = try fields.map { field -> String in
        let fieldDomain = try domain(
          of: field.type, in: program, line: line, column: column, rung: rung, bounds: bounds)
        return "\(field.name) : \(fieldDomain)"
      }
      return "[\(entries.joined(separator: ", "))]"
    case .named(let name):
      if name.hasPrefix("any ") {
        let protocolName = String(name.dropFirst(4))
        let classes = Dictionary(uniqueKeysWithValues: program.classes.map { ($0.name, $0) })
        let structs = Dictionary(uniqueKeysWithValues: program.structs.map { ($0.name, $0) })
        let conformers = protocolConformers(
          protocolName, classes: classes, structs: structs)
        guard !conformers.isEmpty else {
          throw SwiftSourceError(
            "protocol '\(protocolName)' has no concrete conforming types", line: line,
            column: column)
        }
        var pieces: [String] = []
        for conformer in conformers {
          guard let declaration = structDeclaration(named: conformer, in: structs) else {
            continue
          }
          let fields = try declaration.fields.map { field in
            let fieldDomain = try domain(
              of: field.type, in: program, line: line, column: column, avoiding: used,
              rung: rung)
            return "\(field.name) : \(fieldDomain)"
          }
          let record =
            "tag : {\"\(conformer)\"}"
            + (fields.isEmpty ? "" : ", " + fields.joined(separator: ", "))
          pieces.append("[\(record)]")
        }
        return "(" + pieces.map { "(\($0))" }.joined(separator: " \\cup ") + ")"
      }
      if let declaration = program.enums.first(where: { $0.name == name }) {
        if declaration.isSymmetric {
          return "{\(declaration.cases.joined(separator: ", "))}"
        }
        if enumHasAssociatedValues(declaration) {
          var pieces: [String] = []
          for caseName in declaration.cases {
            let values = enumAssociatedValues(declaration, caseName)
            let fields = (0..<values.count).map { enumFieldName(values, $0) }
            let domains = try values.map {
              try domain(
                of: $0.type, in: program, line: line, column: column, avoiding: used,
                rung: rung)
            }
            if values.isEmpty {
              pieces.append("[tag |-> \"\(caseName)\"]")
            } else if values.count == 1 {
              let variable = freshName("associatedValue", avoiding: used)
              pieces.append(
                "{[tag |-> \"\(caseName)\", \(fields[0]) |-> \(variable)] : \(variable) \\in (\(domains[0]))}"
              )
            } else {
              let tuple = freshName("associatedValues", avoiding: used)
              let fieldText = fields.enumerated().map { index, field in
                "\(field) |-> \(tuple)[\(index + 1)]"
              }.joined(separator: ", ")
              let product = domains.map { "(\($0))" }.joined(separator: " \\X ")
              pieces.append(
                "{[tag |-> \"\(caseName)\", \(fieldText)] : \(tuple) \\in \(product)}"
              )
            }
          }
          return "(" + pieces.map { "(\($0))" }.joined(separator: " \\cup ") + ")"
        }
        let cases = declaration.cases.map { "\"\($0)\"" }
        return "{\(cases.joined(separator: ", "))}"
      }
      if let declaration = structDeclaration(named: name, in: program.structs) {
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
    case .not(let value), .negate(let value), .forceUnwrap(let value),
      .awaitExpression(let value):
      return value.containsCall
    case .binary(_, let lhs, let rhs): return lhs.containsCall || rhs.containsCall
    case .choose(let condition, let then, let otherwise):
      return condition.containsCall || then.containsCall || otherwise.containsCall
    case .call: return true
    case .member(let base, _): return base.containsCall
    case .enumCaseValue(_, _, let arguments):
      return arguments.contains { $0.value.containsCall }
    case .enumTag(let base), .enumPayload(let base, _, _):
      return base.containsCall
    case .tuple(let elements): return elements.contains(where: \.containsCall)
    case .record(let fields): return fields.contains(where: { $0.value.containsCall })
    case .update(let base, _, let value): return base.containsCall || value.containsCall
    case .mapUpdate(let base, let key, _, let value):
      return base.containsCall || key.containsCall || value.containsCall
    case .mapAdd(let base, let key, let value):
      return base.containsCall || key.containsCall || value.containsCall
    case .methodCall(let base, _, let arguments):
      return base.containsCall || arguments.contains { $0.value.containsCall }
    case .closure(_, let body):
      return body.containsCall
    case .collectionClosure(_, let base, let initial, _, _, let body):
      return base.containsCall || (initial?.containsCall ?? false) || body.containsCall
    case .subscriptAccess(let base, let index), .dictionaryRead(let base, let index):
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
    case .arrayInsertAt(let base, let index, let value):
      return base.containsCall || index.containsCall || value.containsCall
    case .arrayConcat(let base, let value), .stringHasPrefix(let base, let value),
      .stringHasSuffix(let base, let value), .stringConcat(let base, let value),
      .intRange(let base, let value, _, _):
      return base.containsCall || value.containsCall
    case .arrayRemoveAt(let base, let index):
      return base.containsCall || index.containsCall
    case .stringLength(let base), .stringValue(let base):
      return base.containsCall
    case .dictionaryKeys(let base), .dictionaryValues(let base):
      return base.containsCall
    case .arrayUpdate(let base, let index, let value),
      .dictionaryUpdate(
        let base, let index, let value):
      return base.containsCall || index.containsCall || value.containsCall
    case .setConversion(let base, _):
      return base.containsCall
    case .setUnion(let lhs, let rhs), .setIntersection(let lhs, let rhs),
      .setSubtracting(let lhs, let rhs), .setSubset(let lhs, let rhs):
      return lhs.containsCall || rhs.containsCall
    case .arraySlice(let base, let lower, let upper, _):
      return base.containsCall || lower.containsCall || upper.containsCall
    case .arrayPrefix(let base, let length), .arraySuffix(let base, let length),
      .arrayDropFirst(let base, let length), .arrayDropLastCount(let base, let length):
      return base.containsCall || length.containsCall
    case .dictionaryRemove(let base, let key):
      return base.containsCall || key.containsCall
    }
  }
}
