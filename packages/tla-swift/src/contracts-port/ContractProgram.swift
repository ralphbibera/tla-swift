/// tla-ts src/contracts/program.ts
import Foundation

let contractLanguageModules = ["tla", "tla-ts"]
private let contractSpecSuffix = ".tla.ts"

final class TlaTypeScriptError: TlaError, @unchecked Sendable {
  // Node references are read synchronously while reporting diagnostics.
  let node: (any ContractNode)?

  init(_ message: String, _ node: (any ContractNode)? = nil) {
    self.node = node
    super.init(message)
  }
}

func contractGetPresent<Present>(_ value: Present?) throws -> Present {
  guard let value else {
    throw TlaInvariantError("A value that must be present is missing")
  }
  return value
}

enum ContractSyntaxKind: Int, Equatable, Hashable {
  case unknown
  case declareKeyword
  case exportKeyword
  case asyncKeyword
  case ampersandAmpersandToken
  case barBarToken
  case plusToken
  case minusToken
  case asteriskToken
  case asteriskAsteriskToken
  case slashToken
  case percentToken
  case lessThanToken
  case lessThanEqualsToken
  case greaterThanToken
  case greaterThanEqualsToken
  case equalsEqualsEqualsToken
  case exclamationEqualsEqualsToken
  case instanceOfKeyword
  case exclamationToken
  case plusPlusToken
  case minusMinusToken
  case equalsToken
  case plusEqualsToken
  case minusEqualsToken
  case asteriskEqualsToken
  case minusMinusEqualsToken
  case firstAssignment
  case lastAssignment
  case trueKeyword
  case falseKeyword
  case thisKeyword
}

struct ContractNodeFlags: OptionSet {
  let rawValue: Int
  static let const = ContractNodeFlags(rawValue: 1 << 0)
}

struct ContractSymbolFlags: OptionSet {
  let rawValue: Int
  static let alias = ContractSymbolFlags(rawValue: 1 << 0)
  static let valueModule = ContractSymbolFlags(rawValue: 1 << 1)
}

struct ContractTypeFlags: OptionSet {
  let rawValue: Int
  static let object = ContractTypeFlags(rawValue: 1 << 0)
  static let union = ContractTypeFlags(rawValue: 1 << 1)
  static let intersection = ContractTypeFlags(rawValue: 1 << 2)
}

enum ContractIndexKind {
  case number
  case string
}

protocol ContractNode: AnyObject {
  var kind: ContractSyntaxKind { get }
  var parent: (any ContractNode)? { get }
  var nodeFlags: ContractNodeFlags { get }
  var modifiers: [ContractSyntaxKind] { get }
  func getText() -> String
  func getSourceFile() -> any ContractSourceFile
  func forEachChild<Result>(_ visitor: (any ContractNode) throws -> Result?) rethrows -> Result?
}

extension ContractNode {
  var nodeFlags: ContractNodeFlags { [] }
  var modifiers: [ContractSyntaxKind] { [] }
}

protocol ContractSourceFile: ContractNode {
  var fileName: String { get }
  var isDeclarationFile: Bool { get }
  var statements: [any ContractStatement] { get }
}

protocol ContractStatement: ContractNode {}
protocol ContractSyntaxExpression: ContractNode {}
protocol ContractConciseBody: ContractNode {}
protocol ContractBindingName: ContractNode {}
protocol ContractPropertyName: ContractNode {}
protocol ContractObjectLiteralElement: ContractNode {}
protocol ContractTypeNode: ContractNode {}
protocol ContractIterationStatement: ContractStatement {
  var statement: any ContractStatement { get }
}

protocol ContractIdentifier: ContractSyntaxExpression, ContractBindingName, ContractPropertyName {
  var text: String { get }
}

protocol ContractStringLiteralLike: ContractSyntaxExpression {
  var text: String { get }
}

protocol ContractStringLiteral: ContractStringLiteralLike {}

protocol ContractNumericLiteral: ContractSyntaxExpression {
  var text: String { get }
}

protocol ContractOmittedExpression: ContractSyntaxExpression {}

protocol ContractParenthesizedExpression: ContractSyntaxExpression {
  var expression: any ContractSyntaxExpression { get }
}

protocol ContractNonNullExpression: ContractSyntaxExpression {
  var expression: any ContractSyntaxExpression { get }
}

protocol ContractSatisfiesExpression: ContractSyntaxExpression {
  var expression: any ContractSyntaxExpression { get }
}

protocol ContractAsExpression: ContractSyntaxExpression {
  var expression: any ContractSyntaxExpression { get }
  var typeNode: any ContractTypeNode { get }
  var isConstTypeReference: Bool { get }
}

protocol ContractTypeAssertionExpression: ContractSyntaxExpression {
  var expression: any ContractSyntaxExpression { get }
}

protocol ContractPropertyAccessExpression: ContractSyntaxExpression {
  var expression: any ContractSyntaxExpression { get }
  var name: any ContractIdentifier { get }
}

protocol ContractElementAccessExpression: ContractSyntaxExpression {
  var expression: any ContractSyntaxExpression { get }
  var argumentExpression: any ContractSyntaxExpression { get }
}

protocol ContractCallExpression: ContractSyntaxExpression {
  var expression: any ContractSyntaxExpression { get }
  var arguments: [any ContractSyntaxExpression] { get }
}

protocol ContractNewExpression: ContractSyntaxExpression {
  var expression: any ContractSyntaxExpression { get }
  var arguments: [any ContractSyntaxExpression]? { get }
}

protocol ContractBinaryExpression: ContractSyntaxExpression {
  var left: any ContractSyntaxExpression { get }
  var operatorTokenKind: ContractSyntaxKind { get }
  var operatorTokenText: String { get }
  var right: any ContractSyntaxExpression { get }
}

protocol ContractPrefixUnaryExpression: ContractSyntaxExpression {
  var operatorKind: ContractSyntaxKind { get }
  var operand: any ContractSyntaxExpression { get }
}

protocol ContractPostfixUnaryExpression: ContractSyntaxExpression {
  var operatorKind: ContractSyntaxKind { get }
  var operand: any ContractSyntaxExpression { get }
}

protocol ContractDeleteExpression: ContractSyntaxExpression {
  var expression: any ContractSyntaxExpression { get }
}

protocol ContractAwaitExpression: ContractSyntaxExpression {
  var expression: any ContractSyntaxExpression { get }
}

protocol ContractConditionalExpression: ContractSyntaxExpression {
  var condition: any ContractSyntaxExpression { get }
  var whenTrue: any ContractSyntaxExpression { get }
  var whenFalse: any ContractSyntaxExpression { get }
}

protocol ContractOptionalChain: ContractSyntaxExpression {}

protocol ContractSpreadElement: ContractSyntaxExpression {
  var expression: any ContractSyntaxExpression { get }
}

protocol ContractArrayLiteralExpression: ContractSyntaxExpression {
  var elements: [any ContractSyntaxExpression] { get }
}

protocol ContractObjectLiteralExpression: ContractSyntaxExpression {
  var properties: [any ContractObjectLiteralElement] { get }
}

protocol ContractComputedPropertyName: ContractPropertyName {
  var expression: any ContractSyntaxExpression { get }
}

protocol ContractShorthandPropertyAssignment: ContractObjectLiteralElement {
  var name: any ContractIdentifier { get }
}

protocol ContractPropertyAssignment: ContractObjectLiteralElement {
  var name: any ContractPropertyName { get }
  var initializer: any ContractSyntaxExpression { get }
}

protocol ContractSpreadAssignment: ContractObjectLiteralElement {
  var expression: any ContractSyntaxExpression { get }
}

protocol ContractBlock: ContractStatement, ContractConciseBody {
  var statements: [any ContractStatement] { get }
}

protocol ContractEmptyStatement: ContractStatement {}
protocol ContractImportDeclaration: ContractStatement {}
protocol ContractExportDeclaration: ContractStatement {}

protocol ContractExpressionStatement: ContractStatement {
  var expression: any ContractSyntaxExpression { get }
}

protocol ContractReturnStatement: ContractStatement {
  var expression: (any ContractSyntaxExpression)? { get }
}

protocol ContractThrowStatement: ContractStatement {
  var expression: any ContractSyntaxExpression { get }
}

protocol ContractIfStatement: ContractStatement {
  var expression: any ContractSyntaxExpression { get }
  var thenStatement: any ContractStatement { get }
  var elseStatement: (any ContractStatement)? { get }
}

protocol ContractBreakStatement: ContractStatement {
  var label: (any ContractIdentifier)? { get }
}

protocol ContractContinueStatement: ContractStatement {
  var label: (any ContractIdentifier)? { get }
}

protocol ContractCatchClause: ContractNode {
  var variableDeclaration: (any ContractVariableDeclaration)? { get }
  var block: any ContractBlock { get }
}

protocol ContractTryStatement: ContractStatement {
  var tryBlock: any ContractBlock { get }
  var catchClause: (any ContractCatchClause)? { get }
  var finallyBlock: (any ContractBlock)? { get }
}

protocol ContractWhileStatement: ContractIterationStatement {
  var expression: any ContractSyntaxExpression { get }
}

protocol ContractForStatement: ContractIterationStatement {
  var initializer: (any ContractNode)? { get }
  var condition: (any ContractSyntaxExpression)? { get }
  var incrementor: (any ContractSyntaxExpression)? { get }
}

protocol ContractForOfStatement: ContractIterationStatement {
  var initializer: any ContractNode { get }
  var expression: any ContractSyntaxExpression { get }
}

protocol ContractForInStatement: ContractIterationStatement {
  var initializer: any ContractNode { get }
  var expression: any ContractSyntaxExpression { get }
}

protocol ContractVariableDeclaration: ContractNode {
  var name: any ContractBindingName { get }
  var initializer: (any ContractSyntaxExpression)? { get }
}

protocol ContractVariableDeclarationList: ContractNode {
  var declarations: [any ContractVariableDeclaration] { get }
}

protocol ContractVariableStatement: ContractStatement {
  var declarationList: any ContractVariableDeclarationList { get }
}

protocol ContractBindingElement: ContractNode {
  var name: any ContractBindingName { get }
  var propertyName: (any ContractPropertyName)? { get }
  var initializer: (any ContractSyntaxExpression)? { get }
  var hasDotDotDotToken: Bool { get }
}

protocol ContractArrayBindingPattern: ContractBindingName {
  var elements: [any ContractNode] { get }
}

protocol ContractParameterDeclaration: ContractNode {
  var name: any ContractBindingName { get }
  var hasQuestionToken: Bool { get }
  var hasDotDotDotToken: Bool { get }
  var initializer: (any ContractSyntaxExpression)? { get }
}

protocol ContractFunctionLike: ContractNode {
  var parameters: [any ContractParameterDeclaration] { get }
  var body: (any ContractConciseBody)? { get }
  var hasAsteriskToken: Bool { get }
}

protocol ContractArrowFunction: ContractSyntaxExpression, ContractFunctionLike {}
protocol ContractFunctionExpression: ContractSyntaxExpression, ContractFunctionLike {}
protocol ContractFunctionDeclaration: ContractStatement, ContractFunctionLike {
  var name: (any ContractIdentifier)? { get }
}

protocol ContractInterfaceDeclaration: ContractStatement {
  var name: any ContractIdentifier { get }
}

protocol ContractTypeAliasDeclaration: ContractStatement {
  var name: any ContractIdentifier { get }
}

protocol ContractClassLike: ContractNode {
  var name: (any ContractIdentifier)? { get }
}

protocol ContractClassDeclaration: ContractStatement, ContractClassLike {}
protocol ContractExpressionWithTypeArguments: ContractTypeNode {}

protocol ContractSymbol: AnyObject {
  var name: String { get }
  var flags: ContractSymbolFlags { get }
  var valueDeclaration: (any ContractNode)? { get }
  var declarations: [any ContractNode]? { get }
}

protocol ContractSignature: AnyObject {
  func getParameters() -> [any ContractSymbol]
}

protocol ContractIndexInfo: AnyObject {
  var type: any ContractType { get }
}

protocol ContractType: AnyObject {
  var flags: ContractTypeFlags { get }
  var symbol: (any ContractSymbol)? { get }
  var isUnionType: Bool { get }
  var unionTypes: [any ContractType] { get }
  var isStringLiteralType: Bool { get }
  var stringLiteralValue: String? { get }
  func getProperties() -> [any ContractSymbol]
  func getCallSignatures() -> [any ContractSignature]
  func getBaseTypes() -> [any ContractType]?
}

protocol ContractTypeChecker: AnyObject {
  func getSymbolAtLocation(_ node: any ContractNode) -> (any ContractSymbol)?
  func getShorthandAssignmentValueSymbol(_ node: any ContractShorthandPropertyAssignment) -> (
    any ContractSymbol
  )?
  func getAliasedSymbol(_ symbol: any ContractSymbol) -> any ContractSymbol
  func getExportsOfModule(_ symbol: any ContractSymbol) -> [any ContractSymbol]
  func getTypeAtLocation(_ node: any ContractNode) -> any ContractType
  func getTypeOfSymbol(_ symbol: any ContractSymbol) -> any ContractType
  func getDeclaredTypeOfSymbol(_ symbol: any ContractSymbol) -> any ContractType
  func getNonNullableType(_ type: any ContractType) -> any ContractType
  func isArrayLikeType(_ type: any ContractType) -> Bool
  func isArrayType(_ type: any ContractType) -> Bool
  func getIndexTypeOfType(_ type: any ContractType, _ kind: ContractIndexKind) -> (
    any ContractType
  )?
  func getIndexInfosOfType(_ type: any ContractType) -> [any ContractIndexInfo]
}

protocol ContractProgramHost: AnyObject {
  func getSourceFile(_ path: String) -> (any ContractSourceFile)?
  func getSourceFiles() -> [any ContractSourceFile]
  func getTypeChecker() -> any ContractTypeChecker
  func getFirstPreEmitDiagnostic() -> ContractDiagnostic?
}

struct ContractDiagnostic {
  let fileName: String?
  let line: Int?
  let character: Int?
  let code: Int
  let messageText: String
}

/// Hook supplied by the frontend host to load a spec and its language file.
typealias ContractProgramLoader = (_ specPath: String, _ languagePath: String) throws ->
  any ContractProgramHost

struct StateVariable {
  let name: String
  let field: String
  let type: any ContractType
  let node: any ContractNode
  let source: (any ContractVariableDeclaration)?
}

struct OperatorDefinition {
  let symbol: any ContractSymbol
  let name: String
  let node: any ContractVariableDeclaration
  let isExported: Bool
  let lambda: any ContractArrowFunction
}

struct ContractDefinition {
  let symbol: any ContractSymbol
  let name: String
  let node: any ContractVariableDeclaration
  let isExported: Bool
  let subject: any ContractSyntaxExpression
  let lambda: any ContractArrowFunction
}

enum ValueDefinitionKind: String {
  case constant
  case value
  case instance
  case assume
  case theorem
}

struct ValueDefinition {
  let kind: ValueDefinitionKind
  let symbol: any ContractSymbol
  let name: String
  let node: any ContractVariableDeclaration
  let isExported: Bool
}

enum ContractModuleDefinition {
  case `operator`(OperatorDefinition)
  case contract(ContractDefinition)
  case value(ValueDefinition)

  var symbol: any ContractSymbol {
    switch self {
    case .operator(let definition): definition.symbol
    case .contract(let definition): definition.symbol
    case .value(let definition): definition.symbol
    }
  }

  var name: String {
    switch self {
    case .operator(let definition): definition.name
    case .contract(let definition): definition.name
    case .value(let definition): definition.name
    }
  }

  var node: any ContractVariableDeclaration {
    switch self {
    case .operator(let definition): definition.node
    case .contract(let definition): definition.node
    case .value(let definition): definition.node
    }
  }

  var isExported: Bool {
    switch self {
    case .operator(let definition): definition.isExported
    case .contract(let definition): definition.isExported
    case .value(let definition): definition.isExported
    }
  }
}

struct SpecFile {
  let file: any ContractSourceFile
  let moduleName: String
  let stateType: (any ContractType)?
  let definitions: OrderedMap<ObjectIdentifier, ContractModuleDefinition>
  let calls: [any ContractCallExpression]
}

final class ContractEntry {
  let subject: ModuleFunction
  let definition: ContractDefinition
  let loops: [any ContractArrowFunction]

  init(
    subject: ModuleFunction,
    definition: ContractDefinition,
    loops: [any ContractArrowFunction]
  ) {
    self.subject = subject
    self.definition = definition
    self.loops = loops
  }
}

enum ContractFairnessOperator: String {
  case wf = "WF"
  case sf = "SF"
}

struct ContractFairnessEntry {
  let `operator`: ContractFairnessOperator
  let contract: ContractEntry
}

struct ContractSpecProgram {
  let checker: any ContractTypeChecker
  let languageFile: any ContractSourceFile
  let main: SpecFile
  let specFiles: OrderedMap<ObjectIdentifier, SpecFile>
  let sourceFiles: [any ContractSourceFile]
}

struct GeneratedNames {
  let typeOk: String
  let `init`: String
  let next: String
  let spec: String
  let inv: String
  let invariance: String
  let vars: String

  var all: [String] { [typeOk, `init`, next, spec, inv, invariance, vars] }
}

struct ContractModule {
  let checker: any ContractTypeChecker
  let languageFile: any ContractSourceFile
  let main: SpecFile
  let specFiles: OrderedMap<ObjectIdentifier, SpecFile>
  let sourceFiles: [any ContractSourceFile]
  let subjectFile: any ContractSourceFile
  let variables: [StateVariable]
  let functions: OrderedMap<ObjectIdentifier, ModuleFunction>
  let `init`: OperatorDefinition?
  let contracts: OrderedMap<ObjectIdentifier, ContractEntry>
  let invariants: [OperatorDefinition]
  let fairness: [ContractFairnessEntry]
  let liveness: [OperatorDefinition]
  let isMutatingObjects: Bool
  let generated: GeneratedNames
  let createLocalNames: () throws -> Names

  var specProgram: ContractSpecProgram {
    ContractSpecProgram(
      checker: checker,
      languageFile: languageFile,
      main: main,
      specFiles: specFiles,
      sourceFiles: sourceFiles)
  }
}

private let temporalOperators: Set<String> = [
  "always",
  "eventually",
  "leadsTo",
  "WF",
  "SF",
  "whilePlus",
  "EE",
  "AA",
]

func skipWrappers(_ node: any ContractSyntaxExpression) -> any ContractSyntaxExpression {
  var current = node
  while true {
    if let paren = current as? any ContractParenthesizedExpression {
      current = paren.expression
    } else if let satisfies = current as? any ContractSatisfiesExpression {
      current = satisfies.expression
    } else if let cast = current as? any ContractAsExpression, cast.isConstTypeReference {
      current = cast.expression
    } else {
      return current
    }
  }
}

func contractGetOperatorName(
  _ checker: any ContractTypeChecker,
  _ languageFile: any ContractSourceFile,
  _ outer: any ContractSyntaxExpression
) -> String? {
  let node = skipWrappers(outer)
  guard let access = node as? any ContractPropertyAccessExpression else { return nil }
  let symbol = getValueSymbol(checker, access)
  let owner = symbol?.valueDeclaration?.parent
  if let owner,
    owner.getSourceFile() === languageFile,
    let iface = owner as? any ContractInterfaceDeclaration,
    iface.name.text == "Language"
  {
    return symbol?.name
  }
  return nil
}

func contractGetOperatorName(
  _ program: ContractSpecProgram,
  _ outer: any ContractSyntaxExpression
) -> String? {
  contractGetOperatorName(program.checker, program.languageFile, outer)
}

func contractGetOperatorName(
  _ contractModule: ContractModule,
  _ outer: any ContractSyntaxExpression
) -> String? {
  contractGetOperatorName(contractModule.checker, contractModule.languageFile, outer)
}

private func loadProgram(
  _ specPath: String,
  _ languagePath: String,
  loader: ContractProgramLoader
) throws -> (
  program: any ContractProgramHost,
  specFile: any ContractSourceFile,
  languageFile: any ContractSourceFile
) {
  let program = try loader(specPath, languagePath)
  guard let specFile = program.getSourceFile(specPath) else {
    throw TlaTypeScriptError("Can't read \(specPath)")
  }
  guard let languageFile = program.getSourceFile(languagePath) else {
    throw TlaTypeScriptError("Import TLA from \"\(contractLanguageModules[0])\"", specFile)
  }
  if let problem = program.getFirstPreEmitDiagnostic() {
    let prefix: String
    if let fileName = problem.fileName, let line = problem.line, let character = problem.character {
      prefix = "\(fileName):\(line + 1):\(character + 1) "
    } else {
      prefix = ""
    }
    throw TlaTypeScriptError("\(prefix)TS\(problem.code): \(problem.messageText)")
  }
  return (program, specFile, languageFile)
}

private func isAsciiWordByte(_ byte: UInt8) -> Bool {
  (byte >= UInt8(ascii: "a") && byte <= UInt8(ascii: "z"))
    || (byte >= UInt8(ascii: "A") && byte <= UInt8(ascii: "Z"))
    || (byte >= UInt8(ascii: "0") && byte <= UInt8(ascii: "9"))
    || byte == UInt8(ascii: "_")
}

private func toAsciiUpper(_ byte: UInt8) -> UInt8 {
  if byte >= UInt8(ascii: "a") && byte <= UInt8(ascii: "z") { return byte - 32 }
  return byte
}

private func getContractModuleName(_ fileName: String) -> String {
  let bytes = Array(fileName.utf8)
  let start = (bytes.lastIndex(of: UInt8(ascii: "/")) ?? -1) + 1
  let end = bytes.count - contractSpecSuffix.utf8.count
  guard end > start else { return "" }
  let stem = Array(bytes[start..<end])
  let lastHyphen = stem.lastIndex(of: UInt8(ascii: "-")) ?? -1
  var out: [UInt8] = []
  out.reserveCapacity(stem.count)
  var index = 0
  while index < stem.count {
    let byte = stem[index]
    if index == 0, isAsciiWordByte(byte), lastHyphen >= 0 {
      out.append(toAsciiUpper(byte))
      index += 1
    } else if byte == UInt8(ascii: "-"), index + 1 < stem.count, isAsciiWordByte(stem[index + 1]) {
      out.append(toAsciiUpper(stem[index + 1]))
      index += 2
    } else {
      out.append(byte)
      index += 1
    }
  }
  return String(decoding: out, as: UTF8.self)
}

private func isAmbient(_ statement: any ContractVariableStatement) -> Bool {
  statement.modifiers.contains(.declareKeyword)
}

private func readSpecFile(
  _ checker: any ContractTypeChecker,
  _ languageFile: any ContractSourceFile,
  _ file: any ContractSourceFile
) throws -> SpecFile {
  let definitions = OrderedMap<ObjectIdentifier, ContractModuleDefinition>()
  var calls: [any ContractCallExpression] = []
  var stateType: (any ContractType)?

  func addDeclaration(
    _ declaration: any ContractVariableDeclaration,
    _ statement: any ContractVariableStatement
  ) throws {
    guard let ident = declaration.name as? any ContractIdentifier else {
      throw TlaTypeScriptError("Give each definition one name", declaration)
    }
    if !declaration.nodeFlags.contains(.const) {
      throw TlaTypeScriptError(
        "A .tla.ts file has no variables of its own: declare state as a field of State",
        declaration)
    }
    let symbol = try contractGetPresent(getValueSymbol(checker, ident))
    let isExported = statement.modifiers.contains(.exportKeyword)
    let symbolId = ObjectIdentifier(symbol)
    if isAmbient(statement) {
      definitions.set(
        symbolId,
        .value(
          ValueDefinition(
            kind: .constant, symbol: symbol, name: ident.text, node: declaration,
            isExported: isExported)))
      return
    }
    let initializer = skipWrappers(try contractGetPresent(declaration.initializer))
    if let arrow = initializer as? any ContractArrowFunction {
      definitions.set(
        symbolId,
        .operator(
          OperatorDefinition(
            symbol: symbol, name: ident.text, node: declaration, isExported: isExported,
            lambda: arrow)))
      return
    }
    let call = initializer as? any ContractCallExpression
    let `operator` = call.flatMap { contractGetOperatorName(checker, languageFile, $0.expression) }
    if let call, `operator` == "contract" {
      guard call.arguments.count >= 2 else {
        throw TlaTypeScriptError(
          "Write the contract here, as (args, pre, post, exit) => formula", call)
      }
      let subject = call.arguments[0]
      let lambdaNode = call.arguments[1]
      guard let lambda = lambdaNode as? any ContractArrowFunction else {
        throw TlaTypeScriptError(
          "Write the contract here, as (args, pre, post, exit) => formula", lambdaNode)
      }
      definitions.set(
        symbolId,
        .contract(
          ContractDefinition(
            symbol: symbol, name: ident.text, node: declaration, isExported: isExported,
            subject: subject, lambda: lambda)))
      return
    }
    let kind: ValueDefinitionKind
    if `operator` == "INSTANCE" {
      kind = .instance
    } else if `operator` == "assume" {
      kind = .assume
    } else if `operator` == "theorem" {
      kind = .theorem
    } else {
      kind = .value
    }
    definitions.set(
      symbolId,
      .value(
        ValueDefinition(
          kind: kind, symbol: symbol, name: ident.text, node: declaration,
          isExported: isExported)))
  }

  for statement in file.statements {
    if let variableStatement = statement as? any ContractVariableStatement {
      for declaration in variableStatement.declarationList.declarations {
        try addDeclaration(declaration, variableStatement)
      }
      continue
    }
    if let iface = statement as? any ContractInterfaceDeclaration {
      if iface.name.text == "State" { stateType = checker.getTypeAtLocation(iface.name) }
      continue
    }
    if let alias = statement as? any ContractTypeAliasDeclaration {
      if alias.name.text == "State" { stateType = checker.getTypeAtLocation(alias.name) }
      continue
    }
    if let exprStatement = statement as? any ContractExpressionStatement,
      let call = exprStatement.expression as? any ContractCallExpression
    {
      let `operator` = contractGetOperatorName(checker, languageFile, call.expression)
      if `operator` == "assume" || `operator` == "theorem" || `operator` == "loopInvariant" {
        calls.append(call)
        continue
      }
    }
    if statement is any ContractImportDeclaration || statement is any ContractExportDeclaration {
      continue
    }
    throw TlaTypeScriptError(
      "A .tla.ts file holds definitions: tla-ts translates it to TLA+ and never runs it",
      statement)
  }
  return SpecFile(
    file: file,
    moduleName: getContractModuleName(file.fileName),
    stateType: stateType,
    definitions: definitions,
    calls: calls)
}

func readSpecProgram(
  _ specPath: String,
  _ languagePath: String,
  loader: ContractProgramLoader
) throws -> ContractSpecProgram {
  let loaded = try loadProgram(specPath, languagePath, loader: loader)
  let checker = loaded.program.getTypeChecker()
  let languageFile = loaded.languageFile
  let sources = loaded.program.getSourceFiles().filter {
    !$0.isDeclarationFile && $0 !== languageFile
  }
  let specFiles = OrderedMap<ObjectIdentifier, SpecFile>()
  for file in sources where file.fileName.hasSuffix(contractSpecSuffix) {
    specFiles.set(ObjectIdentifier(file), try readSpecFile(checker, languageFile, file))
  }
  let main = try contractGetPresent(specFiles.get(ObjectIdentifier(loaded.specFile)))
  let sourceFiles = sources.filter { !specFiles.has(ObjectIdentifier($0)) }
  return ContractSpecProgram(
    checker: checker,
    languageFile: languageFile,
    main: main,
    specFiles: specFiles,
    sourceFiles: sourceFiles)
}

func isContractProgram(_ program: ContractSpecProgram) -> Bool {
  program.main.definitions.entries.contains { entry in
    if case .contract = entry.value { return true }
    return false
  }
}

func isTemporal(_ program: ContractSpecProgram, _ definition: OperatorDefinition) -> Bool {
  let seen = OrderedSet<ObjectIdentifier>()

  func visit(_ node: any ContractNode) -> Bool {
    if node is any ContractPropertyAccessExpression,
      let expr = node as? any ContractSyntaxExpression,
      let `operator` = contractGetOperatorName(program, expr)
    {
      return temporalOperators.contains(`operator`)
    }
    if node is any ContractIdentifier {
      let symbol = getValueSymbol(program.checker, node)
      if let symbol, let declaration = symbol.valueDeclaration,
        let specFile = program.specFiles.get(ObjectIdentifier(declaration.getSourceFile())),
        let usedEntry = specFile.definitions.get(ObjectIdentifier(symbol)),
        case .operator(let used) = usedEntry,
        !seen.has(ObjectIdentifier(used.symbol))
      {
        seen.add(ObjectIdentifier(used.symbol))
        if let body = used.lambda.body, visit(body) { return true }
      }
    }
    return node.forEachChild { child in
      visit(child) ? true : nil
    } ?? false
  }

  guard let body = definition.lambda.body else { return false }
  return visit(body)
}

func getConjuncts(_ outer: any ContractSyntaxExpression) -> [any ContractSyntaxExpression] {
  let node = skipWrappers(outer)
  if let binary = node as? any ContractBinaryExpression,
    binary.operatorTokenKind == .ampersandAmpersandToken
  {
    return getConjuncts(binary.left) + getConjuncts(binary.right)
  }
  return [node]
}

private func readFairness(
  _ program: ContractSpecProgram,
  _ definition: OperatorDefinition,
  _ contracts: [ContractEntry]
) throws -> [ContractFairnessEntry] {
  guard let body = definition.lambda.body else { return [] }
  if body is any ContractBlock { return [] }
  guard let expr = body as? any ContractSyntaxExpression else { return [] }
  let contractsBySymbol = OrderedMap<ObjectIdentifier, ContractEntry>()
  for contract in contracts {
    contractsBySymbol.set(ObjectIdentifier(contract.definition.symbol), contract)
  }
  var result: [ContractFairnessEntry] = []
  for node in getConjuncts(expr) {
    let call = node as? any ContractCallExpression
    let `operator` = call.flatMap { contractGetOperatorName(program, $0.expression) }
    guard let call, `operator` == "WF" || `operator` == "SF" else {
      throw TlaTypeScriptError(
        "Write Fairness as TLA.WF(…) and TLA.SF(…) of contracts, joined with &&", node)
    }
    let firstArg = call.arguments.first
    let symbol = firstArg.flatMap { getValueSymbol(program.checker, $0) }
    let contract = symbol.flatMap { contractsBySymbol.get(ObjectIdentifier($0)) }
    guard let contract,
      contract.subject.node.parameters.isEmpty,
      call.arguments.count <= 1
    else {
      throw TlaTypeScriptError(
        "Fairness takes the contract of a function without parameters", node)
    }
    result.append(
      ContractFairnessEntry(
        operator: `operator` == "WF" ? .wf : .sf,
        contract: contract))
  }
  return result
}

func readContractModule(_ program: ContractSpecProgram) throws -> ContractModule {
  let checker = program.checker
  let main = program.main
  let definitions = main.definitions.entries.map(\.value)
  var contractDefinitions: [ContractDefinition] = []
  var operators: [OperatorDefinition] = []
  for definition in definitions {
    switch definition {
    case .contract(let contractDef): contractDefinitions.append(contractDef)
    case .operator(let opDef): operators.append(opDef)
    case .value: break
    }
  }
  let first = try contractGetPresent(contractDefinitions.first)
  let firstDecl = try contractGetPresent(getValueSymbol(checker, first.subject)?.valueDeclaration)
  let subjectFile = firstDecl.getSourceFile()
  let subject = try readSubject(subjectFile, checker)
  let takenNames = OrderedSet<String>(definitions.map(\.name))
  let moduleReserved = OrderedSet<String>(takenNames.items + ["contractCall", "contractDepth"])
  let moduleNames = try createNames(moduleReserved)
  let generated = GeneratedNames(
    typeOk: moduleNames.getFresh("ModuleTypes"),
    init: moduleNames.getFresh("ModuleInit"),
    next: moduleNames.getFresh("ModuleNext"),
    spec: moduleNames.getFresh("ModuleSpec"),
    inv: moduleNames.getFresh("ModuleInv"),
    invariance: moduleNames.getFresh("ModuleInvariance"),
    vars: moduleNames.getFresh("moduleVars"))
  let moduleSymbol = try contractGetPresent(checker.getSymbolAtLocation(subjectFile))
  let moduleExports = OrderedSet<String>(checker.getExportsOfModule(moduleSymbol).map(\.name))
  let stateNode: (any ContractNode)? = main.stateType == nil ? nil : main.file
  var variables: [StateVariable] = []
  for declaration in subject.state {
    let fieldName = declaration.name.getText()
    variables.append(
      StateVariable(
        name: moduleNames.getFresh(fieldName),
        field: fieldName,
        type: checker.getTypeAtLocation(declaration.name),
        node: declaration,
        source: declaration))
  }
  var ghosts: [StateVariable] = []
  for property in main.stateType?.getProperties() ?? [] where !moduleExports.has(property.name) {
    let node: any ContractNode
    if let decl = property.valueDeclaration {
      node = decl
    } else {
      node = try contractGetPresent(stateNode)
    }
    ghosts.append(
      StateVariable(
        name: moduleNames.getFresh(property.name),
        field: property.name,
        type: checker.getTypeOfSymbol(property),
        node: node,
        source: nil))
  }
  let allVariables = variables + ghosts
  for variable in allVariables { takenNames.add(variable.name) }
  for name in generated.all { takenNames.add(name) }

  func getFunction(_ node: any ContractSyntaxExpression) throws -> ModuleFunction {
    let symbol = getValueSymbol(checker, node)
    let found = symbol.flatMap { subject.functions.get(ObjectIdentifier($0)) }
    guard let found, found.isExported else {
      throw TlaTypeScriptError(
        "\(node.getText()) isn't a function that \(subjectFile.fileName) declares and exports",
        node)
    }
    return found
  }

  let loops = OrderedMap<ObjectIdentifier, [any ContractArrowFunction]>()
  for call in main.calls where contractGetOperatorName(program, call.expression) == "loopInvariant"
  {
    guard call.arguments.count >= 2 else {
      throw TlaTypeScriptError(
        "Write the loop invariant as (args, pre, post, locals) => formula", call)
    }
    let subjectNode = call.arguments[0]
    let lambdaNode = call.arguments[1]
    guard let lambda = lambdaNode as? any ContractArrowFunction,
      !(lambda.body is any ContractBlock)
    else {
      throw TlaTypeScriptError(
        "Write the loop invariant as (args, pre, post, locals) => formula", lambdaNode)
    }
    let symbolId = ObjectIdentifier(try getFunction(subjectNode).symbol)
    var existing = loops.get(symbolId) ?? []
    existing.append(lambda)
    loops.set(symbolId, existing)
  }

  let contracts = OrderedMap<ObjectIdentifier, ContractEntry>()
  for definition in contractDefinitions {
    let found = try getFunction(definition.subject)
    let symbolId = ObjectIdentifier(found.symbol)
    if contracts.has(symbolId) {
      throw TlaTypeScriptError("\(found.name) has two contracts", definition.node)
    }
    contracts.set(
      symbolId,
      ContractEntry(
        subject: found,
        definition: definition,
        loops: loops.get(symbolId) ?? []))
  }

  let initDef = operators.first { $0.name == "Init" }
  if initDef == nil && !variables.isEmpty {
    throw TlaTypeScriptError(
      "Declare Init, which says what the state starts as: const Init = (state: State) => …",
      main.file)
  }
  let fairnessDef = operators.first { $0.name == "Fairness" }
  let claims = operators.filter { definition in
    definition.isExported
      && definition.symbol !== initDef?.symbol
      && definition.symbol !== fairnessDef?.symbol
  }
  for claim in claims {
    let hasWrongType = claim.lambda.parameters.contains { parameter in
      checker.getTypeAtLocation(parameter) !== main.stateType
    }
    if hasWrongType || claim.lambda.parameters.count > 1 {
      throw TlaTypeScriptError(
        "tla-ts proves each formula that a contract file exports, and \(claim.name) takes more than one state: remove its export",
        claim.node)
    }
  }
  var invariants: [OperatorDefinition] = []
  var liveness: [OperatorDefinition] = []
  for claim in claims {
    if isTemporal(program, claim) {
      liveness.append(claim)
    } else {
      invariants.append(claim)
    }
  }
  let fairness =
    try fairnessDef.map {
      try readFairness(program, $0, contracts.entries.map(\.value))
    } ?? []
  let localNamesBase = takenNames
  return ContractModule(
    checker: checker,
    languageFile: program.languageFile,
    main: main,
    specFiles: program.specFiles,
    sourceFiles: program.sourceFiles,
    subjectFile: subjectFile,
    variables: allVariables,
    functions: subject.functions,
    init: initDef,
    contracts: contracts,
    invariants: invariants,
    fairness: fairness,
    liveness: liveness,
    isMutatingObjects: subject.isMutatingObjects,
    generated: generated,
    createLocalNames: { try createNames(localNamesBase) })
}
