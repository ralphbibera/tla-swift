import Foundation

final class AssumeProveScope {
  var isDeclaredBefore: [Bool]
  var hasGoal: Bool
  var isSuffices: Bool
  var isInProof: Bool

  init(isDeclaredBefore: [Bool], hasGoal: Bool, isSuffices: Bool, isInProof: Bool) {
    self.isDeclaredBefore = isDeclaredBefore
    self.hasGoal = hasGoal
    self.isSuffices = isSuffices
    self.isInProof = isInProof
  }
}

struct AssumeProveState {
  var depth: Int = 0
  var isDeclared: [Bool] = []
  var goal: AssumeProveScope? = nil
  var goalClause: Int = 0
}

struct LabelGoal {
  var scope: AssumeProveScope
  var clause: Int
}

final class GenerationScopes {
  var assumeProveScopes: [ObjectIdentifier: AssumeProveScope] = [:]
  var labelGoals: [ObjectIdentifier: LabelGoal] = [:]
}

struct OpApplBinding {
  var unbounded: [FormalParamNode]? = nil
  var bounded: [[FormalParamNode]]? = nil
  var tupleOrs: [Bool]? = nil
  var ranges: [ExprNode] = []
}

struct LabelScope {
  var labels: [String: LabelNode] = [:]
  var params: [[FormalParamNode]] = []
}

final class Recursion {
  var sectionCount: Int
  var unresolvedCount: [Int]
  var unresolvedSum: Int

  init(sectionCount: Int = 0, unresolvedCount: [Int] = [], unresolvedSum: Int = 0) {
    self.sectionCount = sectionCount
    self.unresolvedCount = unresolvedCount
    self.unresolvedSum = unresolvedSum
  }
}

final class ModuleGeneration {
  var version: String? = nil
  var addError: (SanyMessageLocation, String) -> Void
  var addWarning: (SanyMessageLocation, String) -> Void
  let getId: () -> Int
  var builtinsByName: [String: OpDefNode]
  var externalModules: [String: ModuleNode] = [:]
  var nullApplicationId: Int
  var file: SourceFile? = nil
  var contexts: [SanyContext] = []
  var currentModule: ModuleNode
  var curLevel: Int = CONSTANT_LEVEL
  var recursion = Recursion()
  var functions: [(name: String, node: OpApplNode)] = []
  var exceptStack: [OpApplNode] = []
  var exceptSpecStack: [OpApplNode] = []
  var labelScopes: [LabelScope] = []
  var assumeProveState = AssumeProveState()
  var scopes = GenerationScopes()
  var recursiveDeclarations: [OpDefNode] = []
  var selectorToNode: (([SelectorItem], Int, Bool, Bool, SanyLocation) -> SemanticNode)? = nil
  var generateLet: ((SyntaxExpression) -> LetInNode)? = nil

  init(
    version: String? = nil,
    builtinsByName: [String: OpDefNode],
    currentModule: ModuleNode,
    addError: @escaping (SanyMessageLocation, String) -> Void,
    addWarning: @escaping (SanyMessageLocation, String) -> Void,
    nextId: @escaping () -> Int,
    nullApplicationId: Int
  ) {
    self.version = version
    self.builtinsByName = builtinsByName
    self.currentModule = currentModule
    self.addError = addError
    self.addWarning = addWarning
    self.getId = nextId
    self.nullApplicationId = nullApplicationId
  }
}

func getTopContext(_ contexts: [SanyContext]) -> SanyContext {
  contexts[contexts.count - 1]
}

func resolveSymbol(_ contexts: [SanyContext], name: String) -> SymbolNode? {
  for context in contexts.reversed() {
    if let symbol = getContextSymbol(context, name) { return symbol }
  }
  return nil
}

private func getSymbolKind(_ symbol: SymbolNode) -> String {
  switch symbol {
  case .opDecl(let node): return "OpDecl\(node.declKind)"
  case .opDef(let node): return "\(node.defKind)"
  default:
    switch symbol {
    case .formalParam: return "FormalParam"
    case .thmOrAssumpDef: return "ThmOrAssumpDef"
    case .module: return "Module"
    default: return "Unknown"
    }
  }
}

func isSameOrigin(_ symbol: SymbolNode, _ other: SymbolNode) -> Bool {
  if case .opDef(let left) = symbol, case .opDef(let right) = other {
    let leftSource = left.source ?? left
    let rightSource = right.source ?? right
    if leftSource !== rightSource { return false }
    guard let module = leftSource.module else { return true }
    return isParameterFree(module)
  }
  if case .thmOrAssumpDef(let left) = symbol, case .thmOrAssumpDef(let right) = other {
    let leftSource = left.source ?? left
    let rightSource = right.source ?? right
    return leftSource === rightSource && leftSource.module.map(isParameterFree) == true
  }
  return false
}

func isParameterFree(_ module: ModuleNode) -> Bool {
  getDeclarations(module, CONSTANT_DECL_KIND).isEmpty
    && getDeclarations(module, VARIABLE_DECL_KIND).isEmpty
}

func addSymbol(_ generation: ModuleGeneration, _ symbol: SymbolNode) {
  let binding = resolveSymbol(generation.contexts, name: symbol.name)
  if let binding, binding == symbol { return }
  guard let binding else {
    addToContext(getTopContext(generation.contexts), symbol)
    return
  }
  let isConflict =
    isFormalParam(symbol)
    || getSymbolKind(binding) != getSymbolKind(symbol)
    || getSymbolArity(binding) != getSymbolArity(symbol)
  let isBuiltIn: Bool = {
    if case .opDef(let node) = binding { return node.defKind == .builtIn }
    return false
  }()
  if isBuiltIn && !(isConflict && generation.version == "1.7.4") {
    generation.addError(
      symbolMessageLocation(symbol),
      "Symbol \(symbol.name) is a built-in operator, and cannot be redefined.")
    return
  }
  if isConflict {
    generation.addError(
      symbolMessageLocation(symbol),
      "Multiply-defined symbol '\(symbol.name)': this definition or declaration conflicts \nwith the one at \(formatSanyLocation(symbolMessageLocation(binding))).")
  } else if !isSameOrigin(symbol, binding) {
    generation.addWarning(
      symbolMessageLocation(symbol),
      "Multiple declarations or definitions for symbol \(symbol.name).  \nThis duplicates the one at \(formatSanyLocation(symbolMessageLocation(binding))).")
  }
}

func symbolMessageLocation(_ symbol: SymbolNode) -> SanyMessageLocation {
  switch symbol {
  case .formalParam(let node):
    return node.location.map(messageLocation) ?? .unknown
  case .opDecl(let node): return messageLocation(node.location)
  case .opDef(let node): return messageLocation(node.location)
  case .thmOrAssumpDef(let node): return messageLocation(node.location)
  case .module(let node): return messageLocation(node.location)
  }
}

private func isFormalParam(_ symbol: SymbolNode) -> Bool {
  if case .formalParam = symbol { return true }
  return false
}

func messageLocation(_ location: SanyLocation) -> SanyMessageLocation {
  .location(location)
}

func pushLabelScope(_ generation: ModuleGeneration) {
  generation.labelScopes.append(LabelScope())
}

@discardableResult
func popLabels(_ generation: ModuleGeneration) -> [String: LabelNode] {
  generation.labelScopes.popLast()?.labels ?? [:]
}

func endProof(_ generation: ModuleGeneration, statement: LevelNode) {
  guard case .assumeProve(let node) = statement else { return }
  generation.scopes.assumeProveScopes[ObjectIdentifier(node)]?.isInProof = false
}

func locationFromSyntax(_ location: SyntaxSourceLocation) -> SanyLocation {
  if let range = location.range {
    return SanyLocation(
      file: range.module,
      beginLine: range.start.line,
      beginColumn: range.start.column,
      endLine: range.end.line,
      endColumn: range.end.column)
  }
  return SanyLocation(
    file: "", beginLine: location.line, beginColumn: location.column,
    endLine: location.line, endColumn: location.column)
}


func getOperandSpan(_ file: SourceFile, _ expression: SyntaxExpression) -> TokenSpan {
  let range: SourceRange?
  if let source = expression.location.range {
    range = SourceRange(
      module: source.module,
      start: SourcePosition(line: source.start.line, column: source.start.column),
      end: SourcePosition(line: source.end.line, column: source.end.column))
  } else {
    range = nil
  }
  return getParenthesizedSpan(file, getExpressionSpan(file, range))
}

func getLocation(_ file: SourceFile?, _ expression: SyntaxExpression) -> SanyLocation {
  locationFromSyntax(expression.location)
}

func getUnitSpan(_ file: SourceFile?, _ location: SyntaxSourceLocation) -> TokenSpan {
  guard let range = location.range else {
    let point = SourcePosition(line: location.line, column: location.column)
    let index = file.map { getTokenIndex($0, point) } ?? 0
    return TokenSpan(start: index, end: index)
  }
  guard let file else {
    return TokenSpan(start: 0, end: 0)
  }
  return getRangeSpan(file, SourceRange(
    module: range.module,
    start: SourcePosition(line: range.start.line, column: range.start.column),
    end: SourcePosition(line: range.end.line, column: range.end.column)))
}

func getUnitLocation(_ file: SourceFile?, _ location: SyntaxSourceLocation) -> SanyLocation {
  guard let file else { return locationFromSyntax(location) }
  return getSpanLocation(file, getUnitSpan(file, location))
}

func resolveModule(_ generation: ModuleGeneration, name: String) -> ModuleNode? {
  for context in generation.contexts.reversed() {
    if case .module(let module)? = getContextModule(context, name) { return module }
  }
  return generation.externalModules[name]
}

func getModule(_ generation: ModuleGeneration, name: String) throws -> ModuleNode {
  guard let module = resolveModule(generation, name: name) else {
    throw SanyGeneratorError("Could not find module \(name)")
  }
  return module
}

struct SanyGeneratorError: Error, CustomStringConvertible {
  let message: String
  init(_ message: String) { self.message = message }
  var description: String { message }
}

func withContext<Result>(
  _ generation: ModuleGeneration, _ context: SanyContext, _ generate: () throws -> Result
) rethrows -> Result {
  generation.contexts.append(context)
  defer { generation.contexts.removeLast() }
  return try generate()
}

func createFormalParam(
  _ generation: ModuleGeneration,
  name: String,
  arity: Int,
  location: SanyLocation?,
  isAdded: Bool
) -> FormalParamNode {
  let param = FormalParamNode(
    id: generation.getId(), name: name, arity: arity, location: location)
  if isAdded { addSymbol(generation, .formalParam(param)) }
  return param
}

func createOpDef(
  _ generation: ModuleGeneration,
  name: String,
  location: SanyLocation,
  params: [FormalParamNode]? = nil,
  configure: ((OpDefNode) -> Void)? = nil
) -> OpDefNode {
  let node = OpDefNode(
    id: generation.getId(), name: name, arity: params?.count ?? 0, params: params,
    body: nil, location: location, module: generation.currentModule)
  node.defKind = .userDefined
  node.params = params ?? []
  node.isLocal = false
  node.source = nil
  node.preComments = []
  node.isDefined = true
  node.inRecursive = false
  node.inRecursiveSection = false
  node.recursiveSection = -1
  node.letInLevel = 0
  node.weights = (params ?? []).map { _ in 0 }
  node.isLeibnizArg = (params ?? []).map { _ in true }
  node.isLeibniz = true
  node.opLevelCond = nil
  node.maxLevels = (params ?? []).map { _ in TEMPORAL_LEVEL }
  node.minMaxLevel = nil
  node.labels = [:]
  node.step = nil
  configure?(node)
  return node
}

func setRecursionFields(_ generation: ModuleGeneration, _ definition: OpDefNode) {
  definition.letInLevel = generation.curLevel
  if generation.recursion.unresolvedSum > 0 {
    definition.recursiveSection = generation.recursion.sectionCount
    definition.inRecursiveSection =
      generation.curLevel < generation.recursion.unresolvedCount.count
      && generation.recursion.unresolvedCount[generation.curLevel] > 0
    generation.currentModule.opDefsInRecursiveSection.append(definition)
  }
}

func createOpAppl(
  _ generation: ModuleGeneration,
  operator: SymbolNode,
  operands: [ExprOrOpArgNode?],
  location: SanyLocation,
  binding: OpApplBinding = OpApplBinding(),
  id: Int? = nil
) -> OpApplNode {
  OpApplNode(
    id: id ?? generation.getId(),
    operator: `operator`,
    operands: operands,
    unbounded: binding.unbounded,
    bounded: binding.bounded,
    tupleOrs: binding.tupleOrs,
    ranges: binding.ranges,
    location: location)
}

func createNullNode(_ generation: ModuleGeneration) -> OpApplNode {
  let node = createOpAppl(
    generation, operator: .opDef(try! getBuiltin(generation, "$Nop")), operands: [],
    location: BUILTIN_LOCATION, id: generation.nullApplicationId)
  node.nullKind = NullKind.null
  return node
}

func getBuiltin(_ generation: ModuleGeneration, _ name: String) throws -> OpDefNode {
  guard let builtin = generation.builtinsByName[name] else {
    throw SanyGeneratorError("SANY has no builtin operator \(name)")
  }
  return builtin
}

func applyBuiltin(
  _ generation: ModuleGeneration,
  name: String,
  operands: [ExprOrOpArgNode?],
  location: SanyLocation,
  binding: OpApplBinding = OpApplBinding()
) -> OpApplNode {
  guard let builtin = generation.builtinsByName[name] else {
    generation.addError(
      messageLocation(location), "SANY has no builtin operator \(name)")
    return createNullNode(generation)
  }
  return createOpAppl(
    generation, operator: .opDef(builtin), operands: operands,
    location: location, binding: binding)
}

func createString(
  _ generation: ModuleGeneration, value: String, location: SanyLocation
) -> ExprNode {
  .string(StringNode(id: generation.getId(), value: value, location: location))
}

func createOpArg(
  _ generation: ModuleGeneration, operator: SymbolNode, location: SanyLocation
) -> OpArgNode {
  OpArgNode(id: generation.getId(), op: `operator`, location: location)
}

func resolveName(
  _ generation: ModuleGeneration, name: String, location: SanyLocation
) throws -> SymbolNode {
  let symbol = resolveSymbol(generation.contexts, name: Operators.canonical(name))
  guard let symbol, !isModuleSymbol(symbol) else {
    throw SanyGeneratorError(
      "Unknown operator: `\(name)' at line \(location.beginLine), column \(location.beginColumn) of module \(location.file)")
  }
  return symbol
}

private func isModuleSymbol(_ symbol: SymbolNode) -> Bool {
  if case .module = symbol { return true }
  return false
}

func matchArguments(
  _ generation: ModuleGeneration,
  operator: SymbolNode,
  operands: [ExprOrOpArgNode],
  location: SanyLocation
) {
  if case .opDecl(let node) = `operator`, node.arity != operands.count {
    generation.addError(
      messageLocation(location), "Operator used with the wrong number of arguments.")
  }
  if case .opDef(let node) = `operator`, node.defKind == .moduleInstance {
    generation.addError(
      messageLocation(location), "Module instance identifier where operator should be.")
  }
  guard case .opDef(let definition) = `operator`, definition.defKind == .userDefined else {
    return
  }
  let params = definition.params ?? []
  if params.count != operands.count {
    generation.addError(
      messageLocation(location),
      "Wrong number of arguments (\(operands.count)) given to operator '\(definition.name)', \nwhich requires \(params.count) arguments.")
    return
  }
  for (index, param) in params.enumerated() {
    let operand = operands[index]
    if param.arity == 0, case .opArg = operand {
      generation.addError(
        messageLocation(location),
        "Operator used in argument number \(index + 1) has incorrect number of arguments.")
    }
    let isMatching: Bool = {
      guard case .opArg(let arg) = operand else { return false }
      if getSymbolArity(arg.op) != param.arity { return false }
      if case .opDef(let op) = arg.op,
        (op.params ?? []).contains(where: { $0.arity > 0 })
      {
        return false
      }
      return true
    }()
    if param.arity > 0 && !isMatching {
      generation.addError(
        messageLocation(location),
        "Argument number \(index + 1) to operator '\(definition.name)' \nshould be a \(param.arity)-parameter operator.")
    }
  }
}
