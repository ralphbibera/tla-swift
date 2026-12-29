/// tla-ts src/contracts/module-writer.ts
import Foundation

struct ModuleVariable: Equatable, Sendable {
  let field: String
  let name: String
}

struct WriterOptions {
  let program: ContractSpecProgram
  let specFile: SpecFile
  let variables: [ModuleVariable]
  var erasedGhosts: OrderedSet<String>?
  let getStepName: (ContractModuleDefinition) throws -> String
}

final class ContractWriter {
  let writer: ContractWriterHandle
  private let createScopeHandler: () throws -> ContractScope
  private let lowerStatementHandler: (any ContractSyntaxExpression) throws -> ContractTerm
  private let addSectionHandler: (String) -> Void
  private let getDefinedNamesHandler: () -> [String]
  private let getSectionsHandler: () -> [String]
  private let getConstantsHandler: () -> [String]
  private let getInstancedFilesHandler: () -> OrderedSet<ObjectIdentifier>
  private let isUsingRealsHandler: () -> Bool

  init(
    writer: ContractWriterHandle,
    createScope: @escaping () throws -> ContractScope,
    lowerStatement: @escaping (any ContractSyntaxExpression) throws -> ContractTerm,
    addSection: @escaping (String) -> Void,
    getDefinedNames: @escaping () -> [String],
    getSections: @escaping () -> [String],
    getConstants: @escaping () -> [String],
    getInstancedFiles: @escaping () -> OrderedSet<ObjectIdentifier>,
    isUsingReals: @escaping () -> Bool
  ) {
    self.writer = writer
    self.createScopeHandler = createScope
    self.lowerStatementHandler = lowerStatement
    self.addSectionHandler = addSection
    self.getDefinedNamesHandler = getDefinedNames
    self.getSectionsHandler = getSections
    self.getConstantsHandler = getConstants
    self.getInstancedFilesHandler = getInstancedFiles
    self.isUsingRealsHandler = isUsingReals
  }

  func createScope() throws -> ContractScope { try createScopeHandler() }

  func lowerStatement(_ node: any ContractSyntaxExpression) throws -> ContractTerm {
    try lowerStatementHandler(node)
  }

  func addSection(_ text: String) { addSectionHandler(text) }

  func getDefinedNames() -> [String] { getDefinedNamesHandler() }

  func getSections() -> [String] { getSectionsHandler() }

  func getConstants() -> [String] { getConstantsHandler() }

  func getInstancedFiles() -> OrderedSet<ObjectIdentifier> { getInstancedFilesHandler() }

  func isUsingReals() -> Bool { isUsingRealsHandler() }
}

func createWriter(_ options: WriterOptions) throws -> ContractWriter {
  let program = options.program
  let checker = program.checker
  let specFile = options.specFile
  let lowering = createLowering(program)
  var sections: [String] = []
  let constants = OrderedMap<String, any ContractSymbol>()
  let instances = OrderedMap<String, String>()
  let instancedFiles = OrderedMap<ObjectIdentifier, SpecFile>()
  let instancedIds = OrderedSet<ObjectIdentifier>()
  let started = OrderedSet<ObjectIdentifier>()
  let finished = OrderedMap<ObjectIdentifier, ContractModuleDefinition>()
  let recursive = OrderedSet<ObjectIdentifier>()
  var isUsingReals = false

  var importedNames: [String] = []
  for statement in specFile.file.statements {
    if let importDecl = statement as? any ContractImportNamesDeclaration {
      importedNames.append(contentsOf: importDecl.importedNames)
    }
  }
  let takenNames = OrderedSet<String>()
  for name in importedNames { takenNames.add(name) }
  for entry in specFile.definitions.entries { takenNames.add(entry.value.name) }
  for variable in options.variables { takenNames.add(variable.name) }

  func createState(_ prime: String, _ moment: ContractMoment) -> ContractTerm {
    let fields = OrderedMap<String, ContractTerm>()
    for variable in options.variables {
      fields.set(variable.field, ContractTerm(value: simple("\(variable.name)\(prime)")))
    }
    return getState(fields, moment)
  }

  func countParameters(_ type: any ContractType) -> Int {
    type.getCallSignatures().first?.getParameters().count ?? 0
  }

  func formatOperator(_ name: String, _ type: any ContractType) -> String {
    let count = countParameters(type)
    if count == 0 { return name }
    let blanks = Array(repeating: "_", count: count).joined(separator: ", ")
    return "\(name)(\(blanks))"
  }

  func defineConstant(_ definition: ContractModuleDefinition) throws {
    guard let known = constants.get(definition.name) else {
      constants.set(definition.name, definition.symbol)
      return
    }
    if ObjectIdentifier(known) != ObjectIdentifier(definition.symbol) {
      throw TlaTypeScriptError(
        "Two modules declare the constant \(definition.name): import one of them, or give it a value with TLA.INSTANCE",
        definition.node
      )
    }
  }

  let current = createState("", .current)
  let next = createState("'", .next)
  let subscriptText: String
  if options.variables.count == 1 {
    subscriptText = options.variables[0].name
  } else {
    subscriptText = getTuple(options.variables.map { simple($0.name) }).text
  }

  var writerRef: ContractWriterHandle?
  var defineOnceRef: ((ContractModuleDefinition) throws -> Void)?
  var defineInstanceRef: ((ContractInstance) throws -> String)?

  let writer = ContractWriterHandle(
    specFile: specFile,
    current: current,
    next: next,
    subscriptText: subscriptText,
    define: { definition in
      if case .contract = definition {
        return try options.getStepName(definition)
      }
      if case .value(let valueDef) = definition, valueDef.kind == .constant {
        try defineConstant(definition)
        return definition.name
      }
      let key = ObjectIdentifier(definition.symbol)
      if started.has(key) && !finished.has(key) {
        recursive.add(key)
      }
      if !started.has(key) {
        try defineOnceRef?(definition)
      }
      return definition.name
    },
    defineInstance: { instance in
      guard let handler = defineInstanceRef else {
        throw TlaInvariantError("Writer instance handler was not initialized")
      }
      return try handler(instance)
    },
    useReals: {
      isUsingReals = true
    }
  )
  writerRef = writer

  func createScope() throws -> ContractScope {
    ContractScope(
      kind: .formula,
      locals: ContractTerms(),
      names: try createNames(takenNames),
      moduleState: writer.current,
      writer: writerRef,
      erasedGhosts: options.erasedGhosts
    )
  }

  func lowerOperator(
    _ definition: OperatorDefinition,
    _ scope: ContractScope
  ) throws -> (names: [String], body: ContractTerm) {
    var stateCount = 0
    var names: [String] = []
    var args: [ContractTerm] = []
    for parameter in definition.lambda.parameters {
      if lowering.isStateParameter(parameter, specFile) {
        stateCount += 1
        if stateCount > 2 {
          throw TlaTypeScriptError("A formula relates two states at most", parameter)
        }
        args.append(stateCount == 1 ? writer.current : writer.next)
        continue
      }
      let rawName = contractBindingNameText(parameter.name)
      let fresh = scope.names.getFresh(rawName)
      let type = checker.getTypeAtLocation(parameter)
      names.append(formatOperator(fresh, type))
      if countParameters(type) == 0 {
        args.append(ContractTerm(value: simple(fresh)))
      } else {
        let term = ContractTerm(
          value: simple(fresh),
          apply: { values in
            let rendered = values.map(\.value.text).joined(separator: ", ")
            return ContractTerm(
              value: ContractValue(text: "\(fresh)(\(rendered))", precedence: ATOM))
          }
        )
        args.append(term)
      }
    }
    var bound = lowering.bind(
      scope, try lowering.bindParameters(definition.lambda.parameters, args))
    if stateCount == 0 {
      bound.moduleState = scope.moduleState
    } else if stateCount == 1 {
      bound.moduleState = writer.current
    } else {
      bound.moduleState = nil
    }
    guard let lambdaBody = definition.lambda.body else {
      throw TlaTypeScriptError("Missing body for \(definition.name)", definition.lambda)
    }
    let body = try lowering.lowerBody(lambdaBody, bound)
    return (names: names, body: body)
  }

  func lowerStatement(_ node: any ContractSyntaxExpression) throws -> ContractTerm {
    let scope = try createScope()
    if let formula = node as? any ContractArrowFunction {
      let bound = lowering.bind(
        scope,
        try lowering.bindParameters(formula.parameters, [writer.current])
      )
      guard let body = formula.body else {
        throw TlaTypeScriptError("Missing body for statement formula", formula)
      }
      return try lowering.lowerBody(body, bound)
    }
    return try lowering.lower(node, scope)
  }

  func defineOnce(_ definition: ContractModuleDefinition) throws {
    let key = ObjectIdentifier(definition.symbol)
    started.add(key)
    let start = sections.count
    let name = definition.name
    switch definition {
    case .contract:
      break
    case .operator(let opDef):
      let lowered = try lowerOperator(opDef, try createScope())
      let opNames = lowered.names
      let head = opNames.isEmpty ? name : "\(name)(\(opNames.joined(separator: ", ")))"
      sections.append("\(head) ==\n  \(lowered.body.value.text)")
      if recursive.has(key) {
        let blanks = opNames.map { _ in "_" }.joined(separator: ", ")
        let recHead = opNames.isEmpty ? name : "\(name)(\(blanks))"
        sections.insert("RECURSIVE \(recHead)", at: start)
      }
    case .value(let valueDef):
      if valueDef.kind == .assume || valueDef.kind == .theorem {
        guard let call = valueDef.node.initializer else {
          throw TlaTypeScriptError("Missing initializer for \(name)", valueDef.node)
        }
        let formula: any ContractSyntaxExpression
        if let callExpr = call as? any ContractCallExpression, let first = callExpr.arguments.first
        {
          formula = first
        } else {
          formula = call
        }
        let keyword = valueDef.kind == .assume ? "ASSUME" : "THEOREM"
        sections.append("\(keyword) \(name) == \(try lowerStatement(formula).value.text)")
      } else if valueDef.kind != .instance {
        guard let initializer = valueDef.node.initializer else {
          throw TlaTypeScriptError("Missing initializer for \(name)", valueDef.node)
        }
        let value = try lowering.lower(initializer, try createScope())
        if recursive.has(key), let mapping = value.mapping {
          sections.append(
            "\(name)[\(mapping.variable) \\in \(mapping.domain)] ==\n  \(mapping.body)"
          )
        } else {
          sections.append("\(name) ==\n  \(value.value.text)")
          if recursive.has(key) {
            sections.insert("RECURSIVE \(name)", at: start)
          }
        }
      }
    }
    finished.set(key, definition)
  }
  defineOnceRef = defineOnce

  func defineInstance(_ instance: ContractInstance) throws -> String {
    let target = instance.specFile
    let targetId = ObjectIdentifier(target.file)
    instancedFiles.set(targetId, target)
    instancedIds.add(targetId)
    for entry in target.definitions.entries {
      let definition = entry.value
      if case .value(let valueDef) = definition,
        valueDef.kind == .constant,
        !instance.constants.has(definition.name)
      {
        if let local = specFile.definitions.entries.first(where: {
          $0.value.name == definition.name
        })?.value {
          throw TlaTypeScriptError(
            "\(definition.name) is also a constant of \(target.moduleName): import it from there, or give it a value with TLA.INSTANCE",
            local.node
          )
        }
        try defineConstant(definition)
      }
    }
    func isTopLevel(_ name: String) -> Bool {
      constants.has(name)
        || options.variables.contains { $0.name == name }
        || specFile.definitions.entries.contains { $0.value.name == name }
    }
    let uniqueBound = OrderedSet(instance.bound)
    var bound: [String] = []
    for name in uniqueBound where !isTopLevel(name) {
      bound.append(name)
    }
    var substitutions: [String] = []
    for entry in instance.constants.entries where entry.key != entry.value.value.text {
      substitutions.append("\(entry.key) <- \(entry.value.value.text)")
    }
    for entry in instance.variables.entries where entry.key != entry.value.value.text {
      substitutions.append("\(entry.key) <- \(entry.value.value.text)")
    }
    let args = bound.isEmpty ? "" : "(\(bound.joined(separator: ", ")))"
    let withClause = substitutions.isEmpty ? "" : " WITH \(substitutions.joined(separator: ", "))"
    let body = "INSTANCE \(target.moduleName)\(withClause)"
    let key = "\(instance.name)\(args) == \(body)"
    if let known = instances.get(key) { return known }
    let existingValues = OrderedSet(instances.entries.map(\.value))
    var name = instance.name
    var index = 1
    while existingValues.has("\(name)\(args)") {
      name = "\(instance.name)_\(index)"
      index += 1
    }
    let defined = "\(name)\(args)"
    sections.append("\(defined) == \(body)")
    instances.set(key, defined)
    return defined
  }
  defineInstanceRef = defineInstance

  return ContractWriter(
    writer: writer,
    createScope: createScope,
    lowerStatement: lowerStatement,
    addSection: { sections.append($0) },
    getDefinedNames: {
      var names: [String] = []
      for entry in finished.entries {
        switch entry.value {
        case .operator(let opDef):
          names.append(opDef.name)
        case .value(let valDef) where valDef.kind == .value:
          names.append(valDef.name)
        default:
          break
        }
      }
      return names
    },
    getSections: { sections },
    getConstants: {
      constants.entries.map { entry in
        formatOperator(entry.key, checker.getTypeOfSymbol(entry.value))
      }
    },
    getInstancedFiles: { instancedIds },
    isUsingReals: { isUsingReals }
  )
}

private func requireDefinitionName(_ name: String, _ node: any ContractNode) throws {
  if try isDefinitionName(name) { return }
  throw TlaTypeScriptError("TLA+ can't define the name \(name): rename it", node)
}

private func writeSpecFile(
  _ program: ContractSpecProgram,
  _ specFile: SpecFile
) throws -> (instancedFiles: OrderedSet<ObjectIdentifier>, text: String) {
  let definitions = OrderedMap<String, any ContractNode>()
  for entry in specFile.definitions.entries {
    definitions.set(entry.value.name, entry.value.node)
  }
  for entry in definitions.entries {
    try requireDefinitionName(entry.key, entry.value)
  }
  let stateProperties = specFile.stateType?.getProperties() ?? []
  for property in stateProperties {
    let node: any ContractNode = property.valueDeclaration ?? specFile.file
    try requireDefinitionName(property.name, node)
    if definitions.has(property.name) {
      throw TlaTypeScriptError(
        "\(property.name) is both a definition and a field of State: rename one of them",
        node
      )
    }
  }
  let variables = stateProperties.map { ModuleVariable(field: $0.name, name: $0.name) }
  let moduleWriter = try createWriter(
    WriterOptions(
      program: program,
      specFile: specFile,
      variables: variables,
      getStepName: { definition in
        throw TlaTypeScriptError(
          "A specification of its own can't use TLA.contract: write the step as (pre, post) => formula",
          definition.node
        )
      }
    )
  )
  for entry in specFile.definitions.entries {
    _ = try moduleWriter.writer.define(entry.value)
  }
  for call in specFile.calls {
    let keyword = call.expression.getText().hasSuffix("assume") ? "ASSUME" : "THEOREM"
    guard let firstArg = call.arguments.first else {
      throw TlaTypeScriptError("Missing formula argument", call)
    }
    moduleWriter.addSection("\(keyword) \(try moduleWriter.lowerStatement(firstArg).value.text)")
  }
  let constants = moduleWriter.getConstants()
  let realsExt = moduleWriter.isUsingReals() ? ", Reals" : ""
  var parts: [String] = [
    "---- MODULE \(specFile.moduleName) ----\nEXTENDS Integers, Sequences, FiniteSets\(realsExt)"
  ]
  if !constants.isEmpty {
    parts.append("CONSTANTS \(constants.joined(separator: ", "))")
  }
  if !variables.isEmpty {
    parts.append("VARIABLES \(variables.map(\.name).joined(separator: ", "))")
  }
  parts.append(contentsOf: moduleWriter.getSections())
  parts.append("====")
  return (
    instancedFiles: moduleWriter.getInstancedFiles(),
    text: "\(parts.joined(separator: "\n\n"))\n"
  )
}

func writeSpecModules(_ program: ContractSpecProgram) throws -> OrderedMap<String, String> {
  let modules = OrderedMap<String, String>()
  let files = OrderedMap<String, SpecFile>()
  var pending: [SpecFile] = [program.main]
  while let specFile = pending.popLast() {
    if let known = files.get(specFile.moduleName) {
      if ObjectIdentifier(known.file) == ObjectIdentifier(specFile.file) { continue }
      throw TlaTypeScriptError(
        "\(known.file.fileName) and \(specFile.file.fileName) both write the module \(specFile.moduleName): rename one of them",
        specFile.file
      )
    }
    files.set(specFile.moduleName, specFile)
    let written = try writeSpecFile(program, specFile)
    modules.set(specFile.moduleName, written.text)
    for fileId in written.instancedFiles {
      if let target = program.specFiles.get(fileId) {
        pending.append(target)
      }
    }
  }
  return modules
}
