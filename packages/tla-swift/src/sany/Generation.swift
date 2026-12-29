/// tla-ts src/sany/generation.ts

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
  var depth: Int
  var isDeclared: [Bool]
  var goal: AssumeProveScope?
  var goalClause: Int

  /// `isDeclared[depth] = value`, which also adds the first entry of a depth.
  mutating func setDeclared(_ depth: Int, _ value: Bool) {
    while isDeclared.count <= depth { isDeclared.append(false) }
    isDeclared[depth] = value
  }
}

struct LabelGoal {
  let scope: AssumeProveScope
  let clause: Int
}

struct OpApplBinding {
  var unbounded: [FormalParamNode]? = nil
  var bounded: [[FormalParamNode]]? = nil
  var tupleOrs: [Bool]? = nil
  var ranges: [ExprNode]? = nil
}

func getTopContext(_ contexts: [SanyContext]) -> SanyContext { contexts[contexts.count - 1] }

func resolveSymbol(_ contexts: [SanyContext], _ name: String) -> SymbolNode? {
  for context in contexts.reversed() {
    if let symbol = getContextSymbol(context, name) { return symbol }
  }
  return nil
}

private func getSymbolKind(_ symbol: SymbolNode) -> String {
  switch symbol {
  case .opDecl(let node): return "\(node.kind)\(node.declKind)"
  case .opDef(let node): return node.defKind.rawValue
  case .formalParam(let node): return node.kind
  case .thmOrAssumpDef(let node): return node.kind
  case .module(let node): return node.kind
  }
}

func isSameOrigin(_ symbol: SymbolNode, _ other: SymbolNode) -> Bool {
  if case .opDef(let symbol) = symbol, case .opDef(let other) = other {
    let source = symbol.source ?? symbol
    if source !== (other.source ?? other) { return false }
    guard let module = source.module else { return true }
    return isParameterFree(module)
  }
  if case .thmOrAssumpDef(let symbol) = symbol, case .thmOrAssumpDef(let other) = other {
    let source = symbol.source ?? symbol
    return source === (other.source ?? other) && isParameterFree(source.module)
  }
  return false
}

func isParameterFree(_ module: ModuleNode) -> Bool {
  getDeclarations(module, constantDeclKind).count == 0
    && getDeclarations(module, variableDeclKind).count == 0
}

final class LabelScope {
  var labels = OrderedMap<String, LabelNode>()
  var params: [[FormalParamNode]] = []
}

final class Recursion {
  var sectionCount = 0
  /// `unresolvedCount[level]`; a level that was never set reads as nil through getItem.
  var unresolvedCount = [0]
  var unresolvedSum = 0

  /// `unresolvedCount[level] = count`
  func setUnresolvedCount(_ level: Int, _ count: Int) {
    while unresolvedCount.count <= level { unresolvedCount.append(0) }
    unresolvedCount[level] = count
  }
}

typealias SelectorResolver = (
  _ items: [SelectorItem], _ expectedArity: Int, _ isFact: Bool, _ isDef: Bool,
  _ location: SanyLocation
) throws -> SelectorResult

final class ModuleGeneration {
  let version: TlcVersion?
  let addError: (_ location: SanyMessageLocation?, _ text: String) -> Void
  let addWarning: (_ location: SanyLocation?, _ text: String) -> Void
  let getId: () -> Int
  let builtinsByName: OrderedMap<String, OpDefNode>
  let externalModules: OrderedMap<String, ModuleNode>
  let nullApplicationId: Int
  let file: SourceFile
  var contexts: [SanyContext]
  let currentModule: ModuleNode
  var curLevel = 0
  let recursion: Recursion
  var functions: [(name: String, node: OpApplNode)] = []
  var exceptStack: [OpApplNode] = []
  var exceptSpecStack: [OpApplNode] = []
  var labelScopes: [LabelScope] = []
  let assumeContexts = WeakSet<SanyContext>()
  var assumeProveState = AssumeProveState(depth: 0, isDeclared: [], goal: nil, goalClause: 0)
  let assumeProveScopes: WeakMap<AssumeProveNode, AssumeProveScope>
  let labelGoals: WeakMap<LabelNode, LabelGoal>
  var recursiveDeclarations: [OpDefNode] = []
  /// Both are set right after the object is made, because they refer to it.
  var selectorToNode: SelectorResolver!
  var generateLet: ((_ expression: Expression) throws -> LetInNode)!

  init(
    version: TlcVersion?, addError: @escaping (SanyMessageLocation?, String) -> Void,
    addWarning: @escaping (SanyLocation?, String) -> Void, getId: @escaping () -> Int,
    builtinsByName: OrderedMap<String, OpDefNode>, externalModules: OrderedMap<String, ModuleNode>,
    nullApplicationId: Int, file: SourceFile, contexts: [SanyContext], currentModule: ModuleNode,
    recursion: Recursion, assumeProveScopes: WeakMap<AssumeProveNode, AssumeProveScope>,
    labelGoals: WeakMap<LabelNode, LabelGoal>
  ) {
    self.version = version
    self.addError = addError
    self.addWarning = addWarning
    self.getId = getId
    self.builtinsByName = builtinsByName
    self.externalModules = externalModules
    self.nullApplicationId = nullApplicationId
    self.file = file
    self.contexts = contexts
    self.currentModule = currentModule
    self.recursion = recursion
    self.assumeProveScopes = assumeProveScopes
    self.labelGoals = labelGoals
  }
}

func addSymbol(_ generation: ModuleGeneration, _ symbol: SymbolNode) {
  let location = symbol.location.map { SanyMessageLocation.location($0) }
  guard let binding = resolveSymbol(generation.contexts, symbol.name) else {
    addToContext(getTopContext(generation.contexts), symbol)
    return
  }
  if binding == symbol { return }
  var isConflict =
    getSymbolKind(binding) != getSymbolKind(symbol)
    || getSymbolArity(binding) != getSymbolArity(symbol)
  if case .formalParam = symbol { isConflict = true }
  var isBuiltIn = false
  if case .opDef(let definition) = binding { isBuiltIn = definition.defKind == .builtIn }
  if isBuiltIn && !(isConflict && generation.version == .v174) {
    generation.addError(
      location, "Symbol \(symbol.name) is a built-in operator, and cannot be redefined.")
    return
  }
  let bindingLocation = formatSanyLocation(binding.location.map { .location($0) })
  if isConflict {
    generation.addError(
      location,
      "Multiply-defined symbol '\(symbol.name)': this definition or declaration conflicts \nwith the one at \(bindingLocation)."
    )
  } else if !isSameOrigin(symbol, binding) {
    generation.addWarning(
      symbol.location,
      "Multiple declarations or definitions for symbol \(symbol.name).  \nThis duplicates the one at \(bindingLocation)."
    )
  }
}

func pushLabelScope(_ generation: ModuleGeneration) { generation.labelScopes.append(LabelScope()) }

func popLabels(_ generation: ModuleGeneration) -> OrderedMap<String, LabelNode> {
  generation.labelScopes.popLast()?.labels ?? OrderedMap()
}

func endProof(_ generation: ModuleGeneration, _ statement: LevelNode) {
  guard case .assumeProve(let node) = statement else { return }
  generation.assumeProveScopes.get(node)?.isInProof = false
}

func getLocation(_ file: SourceFile, _ expression: Expression) -> SanyLocation {
  getSpanLocation(file, getExpressionSpan(file, expression))
}

func getUnitSpan(_ file: SourceFile, _ location: SourceLocation) -> TokenSpan {
  if let range = location.range { return getRangeSpan(file, range) }
  return TokenSpan(start: getTokenIndex(file, location), end: getTokenIndex(file, location))
}

func getUnitLocation(_ file: SourceFile, _ location: SourceLocation) -> SanyLocation {
  getSpanLocation(file, getUnitSpan(file, location))
}

func resolveModule(_ generation: ModuleGeneration, _ name: String) -> ModuleNode? {
  for context in generation.contexts.reversed() {
    if case .module(let module)? = getContextModule(context, name) { return module }
  }
  return generation.externalModules.get(name)
}

func getModule(_ generation: ModuleGeneration, _ name: String) throws -> ModuleNode {
  guard let module = resolveModule(generation, name) else {
    throw TlaSyntaxError("Could not find module \(name)")
  }
  return module
}

func withContext<Result>(
  _ generation: ModuleGeneration, _ context: SanyContext, _ generate: () throws -> Result
) rethrows -> Result {
  generation.contexts.append(context)
  let result = try generate()
  generation.contexts.removeLast()
  return result
}

@discardableResult
func createFormalParam(
  _ generation: ModuleGeneration, _ name: String, _ arity: Int, _ location: SanyLocation?,
  _ isAdded: Bool
) -> FormalParamNode {
  let param = FormalParamNode(
    fields: createLevelFields(generation.getId()), name: name, arity: arity, location: location)
  if isAdded { addSymbol(generation, .formalParam(param)) }
  return param
}

/// A field that is left out has the value TypeScript's createOpDef gives it.
func createOpDef(
  _ generation: ModuleGeneration, name: String, location: SanyLocation,
  defKind: DefKind = .userDefined, arity: Int? = nil, params: [FormalParamNode] = [],
  body: ExprNode? = nil, isLocal: Bool = false, module: ModuleNode? = nil,
  source: OpDefNode? = nil, preComments: [String] = [], isDefined: Bool = true,
  inRecursive: Bool = false, inRecursiveSection: Bool = false, recursiveSection: Int = -1,
  letInLevel: Int = 0, labels: OrderedMap<String, LabelNode> = OrderedMap(),
  step: ProofStepNode? = nil
) -> OpDefNode {
  OpDefNode(
    fields: createLevelFields(generation.getId()), defKind: defKind, name: name,
    arity: arity ?? params.count, params: params, body: body, isLocal: isLocal, location: location,
    module: module ?? generation.currentModule, source: source, preComments: preComments,
    isDefined: isDefined, inRecursive: inRecursive, inRecursiveSection: inRecursiveSection,
    recursiveSection: recursiveSection, letInLevel: letInLevel, weights: params.map { _ in 0 },
    isLeibnizArg: params.map { _ in true }, isLeibniz: true, opLevelCond: nil,
    maxLevels: params.map { _ in temporalLevel }, minMaxLevel: nil, labels: labels, step: step)
}

func setRecursionFields(_ generation: ModuleGeneration, _ definition: OpDefNode) {
  definition.letInLevel = generation.curLevel
  if generation.recursion.unresolvedSum > 0 {
    definition.recursiveSection = generation.recursion.sectionCount
    definition.inRecursiveSection =
      (getItem(generation.recursion.unresolvedCount, generation.curLevel) ?? 0) > 0
    generation.currentModule.opDefsInRecursiveSection.append(definition)
  }
}

func createOpAppl(
  _ generation: ModuleGeneration, _ operator: SymbolNode, _ operands: [ExprOrOpArgNode?],
  _ location: SanyLocation, _ binding: OpApplBinding = OpApplBinding(), _ id: Int? = nil
) -> OpApplNode {
  OpApplNode(
    fields: createLevelFields(id ?? generation.getId()), operator: `operator`, operands: operands,
    unbounded: binding.unbounded, bounded: binding.bounded, tupleOrs: binding.tupleOrs,
    ranges: binding.ranges ?? [], location: location)
}

func createNullNode(_ generation: ModuleGeneration) throws -> OpApplNode {
  let node = createOpAppl(
    generation, .opDef(try getBuiltin(generation, "$Nop")), [], sanyBuiltinLocation,
    OpApplBinding(),
    generation.nullApplicationId)
  node.nullKind = .null
  return node
}

func getBuiltin(_ generation: ModuleGeneration, _ name: String) throws -> OpDefNode {
  guard let builtin = generation.builtinsByName.get(name) else {
    throw TlaUnsupportedError("SANY has no builtin operator \(name)")
  }
  return builtin
}

func applyBuiltin(
  _ generation: ModuleGeneration, _ name: String, _ operands: [ExprOrOpArgNode?],
  _ location: SanyLocation, _ binding: OpApplBinding = OpApplBinding()
) throws -> OpApplNode {
  createOpAppl(
    generation, .opDef(try getBuiltin(generation, name)), operands, location, binding)
}

func createString(_ generation: ModuleGeneration, _ value: String, _ location: SanyLocation)
  -> ExprNode
{
  .string(
    StringNode(fields: createLevelFields(generation.getId()), value: value, location: location))
}

func createOpArg(_ generation: ModuleGeneration, _ operator: SymbolNode, _ location: SanyLocation)
  -> OpArgNode
{
  OpArgNode(
    fields: createLevelFields(generation.getId()), op: `operator`, location: location)
}

/// Never gives a module.
func resolveName(_ generation: ModuleGeneration, _ name: String, _ location: SanyLocation) throws
  -> SymbolNode
{
  let symbol = resolveSymbol(generation.contexts, resolveSynonym(name))
  if let symbol {
    if case .module = symbol {} else { return symbol }
  }
  throw TlaSyntaxError(
    "Unknown operator: `\(name)' at line \(location.beginLine), column \(location.beginColumn) of module \(location.file)"
  )
}

func matchArguments(
  _ generation: ModuleGeneration, _ operator: SymbolNode, _ operands: [ExprOrOpArgNode],
  _ location: SanyLocation
) {
  if case .opDecl(let declaration) = `operator`, declaration.arity != operands.count {
    generation.addError(
      .location(location), "Operator used with the wrong number of arguments.")
  }
  guard case .opDef(let definition) = `operator` else { return }
  if definition.defKind == .moduleInstance {
    generation.addError(
      .location(location), "Module instance identifier where operator should be.")
  }
  if definition.defKind != .userDefined { return }
  let params = definition.params ?? []
  if params.count != operands.count {
    generation.addError(
      .location(location),
      "Wrong number of arguments (\(operands.count)) given to operator '\(definition.name)', \nwhich requires \(params.count) arguments."
    )
    return
  }
  for index in 0..<params.count {
    let param = params[index]
    var isMatching = false
    if case .opArg(let operand) = operands[index] {
      if param.arity == 0 {
        generation.addError(
          .location(location),
          "Operator used in argument number \(index + 1) has incorrect number of arguments.")
      }
      isMatching = getSymbolArity(operand.op) == param.arity
      // Deviation from SANY: OpDefNode#matchingOpArgOperand reads as many parameters as a RECURSIVE declaration gives and crashes when the definition has fewer.
      if case .opDef(let applied) = operand.op,
        (applied.params ?? []).contains(where: { $0.arity > 0 })
      {
        isMatching = false
      }
    }
    if param.arity > 0 && !isMatching {
      generation.addError(
        .location(location),
        "Argument number \(index + 1) to operator '\(definition.name)' \nshould be a \(param.arity)-parameter operator."
      )
    }
  }
}
