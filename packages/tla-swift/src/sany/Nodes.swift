import Foundation

let CONSTANT_LEVEL = 0
let VARIABLE_LEVEL = 1
let ACTION_LEVEL = 2
let TEMPORAL_LEVEL = 3

extension SanyLocation: Equatable, Hashable {
  static func == (left: SanyLocation, right: SanyLocation) -> Bool {
    left.file == right.file && left.beginLine == right.beginLine
      && left.beginColumn == right.beginColumn && left.endLine == right.endLine
      && left.endColumn == right.endColumn
  }

  func hash(into hasher: inout Hasher) {
    hasher.combine(file)
    hasher.combine(beginLine)
    hasher.combine(beginColumn)
    hasher.combine(endLine)
    hasher.combine(endColumn)
  }
}

enum SanyMessageLocation: Equatable {
  case unknown
  case module(String)
  case location(SanyLocation)
}

struct SanyMessage: Equatable {
  var location: SanyMessageLocation
  var text: String
  var isWarning: Bool
  var code: String?
}

func addSanyMessage(_ messages: inout [SanyMessage], _ message: SanyMessage) {
  if !messages.contains(message) { messages.append(message) }
}

func formatSanyLocation(_ location: SanyMessageLocation) -> String {
  switch location {
  case .unknown:
    return "Unknown location"
  case .module(let name):
    return "In module \(name)"
  case .location(let location):
    if location.beginLine == 0 && location.beginColumn == 0 && location.endLine == 0
      && location.endColumn == 0
    {
      return "In module \(location.file)"
    }
    return
      "line \(location.beginLine), col \(location.beginColumn) to line \(location.endLine), col \(location.endColumn) of module \(location.file)"
  }
}

struct ArgLevelParam: Equatable {
  var op: SymbolNode
  var index: Int
  var param: SymbolNode
}

struct ArgLevelConstraint: Equatable {
  var param: SymbolNode
  var position: Int
  var level: Int
}

struct RequiredLeibnizArg: Equatable {
  var param: SymbolNode
  var position: Int
  var module: String
  var constant: String
}

let noRequiredLeibnizArgs: [String: RequiredLeibnizArg] = [:]

let CONSTANT_DECL_KIND = 2
let VARIABLE_DECL_KIND = 3
let NEW_CONSTANT_KIND = 24

class LevelFields {
  let id: Int
  var levelChecked = 0
  var level = 0
  var levelParams: Set<SymbolNode> = []
  var allParams: Set<SymbolNode> = []
  var nonLeibnizParams: Set<SymbolNode> = []
  var appliedParams: Set<SymbolNode>?
  var requiredLeibnizArgs: [String: RequiredLeibnizArg] = noRequiredLeibnizArgs
  var argLevelParams: [String: ArgLevelParam] = [:]
  var levelCorrect = true
  var levelConstraints: [SymbolNode: Int] = [:]
  var argLevelConstraints: [String: ArgLevelConstraint] = [:]

  init(id: Int) {
    self.id = id
  }
}

final class FormalParamNode: LevelFields {
  var name: String
  var arity: Int
  var location: SanyLocation?

  init(id: Int, name: String, arity: Int, location: SanyLocation?) {
    self.name = name
    self.arity = arity
    self.location = location
    super.init(id: id)
  }
}

final class OpDeclNode: LevelFields {
  var name: String
  var arity: Int
  var declKind: Int
  var location: SanyLocation
  var module: ModuleNode!

  init(
    id: Int,
    name: String,
    arity: Int,
    declKind: Int,
    location: SanyLocation,
    module: ModuleNode? = nil
  ) {
    self.name = name
    self.arity = arity
    self.declKind = declKind
    self.location = location
    self.module = module
    super.init(id: id)
  }
}

enum DefKind {
  case userDefined, builtIn, moduleInstance, numberedProofStep
}

final class OpDefNode: LevelFields {
  var defKind: DefKind = .userDefined
  var name: String
  var arity: Int
  var params: [FormalParamNode]?
  var body: ExprNode?
  var isLocal: Bool = false
  var location: SanyLocation
  var module: ModuleNode?
  var source: OpDefNode?
  var preComments: [String] = []
  var isDefined: Bool = true
  var inRecursive: Bool = false
  var inRecursiveSection: Bool = false
  var recursiveSection: Int = -1
  var letInLevel: Int = 0
  var weights: [Int] = []
  var isLeibnizArg: [Bool]?
  var isLeibniz: Bool = true
  var opLevelCond: [[[Bool]]]?
  var maxLevels: [Int] = []
  var minMaxLevel: [[Int]]?
  var labels: [String: LabelNode] = [:]
  var step: ProofStepNode?

  init(
    id: Int,
    name: String,
    arity: Int? = nil,
    params: [FormalParamNode]? = nil,
    body: ExprNode? = nil,
    location: SanyLocation,
    module: ModuleNode? = nil
  ) {
    self.name = name
    self.params = params
    self.arity = arity ?? params?.count ?? 0
    self.body = body
    self.location = location
    self.module = module
    super.init(id: id)
  }
}

final class ThmOrAssumpDefNode: LevelFields {
  var name: String
  var isTheorem: Bool
  var body: LevelNode
  var params: [FormalParamNode]
  var isLocal: Bool = false
  var location: SanyLocation
  var module: ModuleNode!
  var source: ThmOrAssumpDefNode?
  var labels: [String: LabelNode] = [:]
  var isLeibnizArg: [Bool]
  var isLeibniz: Bool = true
  var opLevelCond: [[[Bool]]] = []
  var maxLevels: [Int] = []
  var weights: [Int] = []
  var minMaxLevel: [[Int]] = []

  init(
    id: Int,
    name: String,
    isTheorem: Bool,
    body: LevelNode,
    params: [FormalParamNode],
    location: SanyLocation,
    module: ModuleNode? = nil
  ) {
    self.name = name
    self.isTheorem = isTheorem
    self.body = body
    self.params = params
    self.location = location
    self.module = module
    self.isLeibnizArg = params.enumerated().map { $0.offset == params.count - 1 }
    super.init(id: id)
  }
}

final class ModuleNode {
  let id: Int
  var name: String
  var location: SanyLocation
  var extendees: [ModuleNode] = []
  var context: SanyContext
  var constantDecls: [OpDeclNode]?
  var variableDecls: [OpDeclNode]?
  var opDefs: [OpDefNode]?
  var thmOrAssDefs: [ThmOrAssumpDefNode]?
  var topLevel: [TopLevelNode] = []
  var definitions: [SemanticNode] = []
  var opDefsInRecursiveSection: [OpDefNode] = []
  var isLevelChecked = false
  var levelCorrect = true
  var argLevelParams: [String: ArgLevelParam] = [:]
  var levelConstraints: [SymbolNode: Int] = [:]
  var argLevelConstraints: [String: ArgLevelConstraint] = [:]
  var records: [OpApplNode] = []

  init(id: Int, name: String, location: SanyLocation, context: SanyContext = createContext()) {
    self.id = id
    self.name = name
    self.location = location
    self.context = context
  }
}

enum NullKind {
  case null, absent
}

final class OpApplNode: LevelFields {
  var `operator`: SymbolNode
  var operands: [ExprOrOpArgNode?]
  var unbounded: [FormalParamNode]?
  var bounded: [[FormalParamNode]]?
  var tupleOrs: [Bool]?
  var ranges: [ExprNode]
  var location: SanyLocation
  var nullKind: NullKind?

  init(
    id: Int,
    operator: SymbolNode,
    operands: [ExprOrOpArgNode?] = [],
    unbounded: [FormalParamNode]? = nil,
    bounded: [[FormalParamNode]]? = nil,
    tupleOrs: [Bool]? = nil,
    ranges: [ExprNode] = [],
    location: SanyLocation,
    nullKind: NullKind? = nil
  ) {
    self.operator = `operator`
    self.operands = operands
    self.unbounded = unbounded
    self.bounded = bounded
    self.tupleOrs = tupleOrs
    self.ranges = ranges
    self.location = location
    self.nullKind = nullKind
    super.init(id: id)
  }
}

func isAbsent(_ node: OpApplNode?) -> Bool {
  node?.nullKind == .absent
}

func isAbsent(_ node: ExprNode?) -> Bool {
  if case .opAppl(let node) = node { return isAbsent(node) }
  return false
}

func isAbsent(_ node: ExprOrOpArgNode?) -> Bool {
  if case .expr(let node) = node { return isAbsent(node) }
  return false
}

func isAbsent(_ node: LevelNode?) -> Bool {
  if case .expr(let node) = node { return isAbsent(node) }
  return false
}

func isAbsent(_ node: SymbolNode?) -> Bool {
  false
}

final class NumeralNode: LevelFields {
  var value: String
  var location: SanyLocation

  init(id: Int, value: String, location: SanyLocation) {
    self.value = value
    self.location = location
    super.init(id: id)
  }
}

final class StringNode: LevelFields {
  var value: String
  var location: SanyLocation

  init(id: Int, value: String, location: SanyLocation) {
    self.value = value
    self.location = location
    super.init(id: id)
  }
}

final class DecimalNode: LevelFields {
  var mantissa: String
  var exponent: String
  var integralPart: String
  var fractionalPart: String
  var location: SanyLocation

  init(
    id: Int,
    mantissa: String,
    exponent: String,
    integralPart: String,
    fractionalPart: String,
    location: SanyLocation
  ) {
    self.mantissa = mantissa
    self.exponent = exponent
    self.integralPart = integralPart
    self.fractionalPart = fractionalPart
    self.location = location
    super.init(id: id)
  }
}

final class LetInNode: LevelFields {
  var opDefs: [AnyDefNode]
  var instances: [InstanceNode]
  var body: ExprNode
  var context: SanyContext
  var location: SanyLocation

  init(
    id: Int,
    opDefs: [AnyDefNode],
    instances: [InstanceNode],
    body: ExprNode,
    context: SanyContext,
    location: SanyLocation
  ) {
    self.opDefs = opDefs
    self.instances = instances
    self.body = body
    self.context = context
    self.location = location
    super.init(id: id)
  }
}

final class LabelNode: LevelFields {
  var name: String
  var params: [FormalParamNode]
  var body: LevelNode
  var labels: [String: LabelNode]
  var isAssumeProve: Bool
  var location: SanyLocation

  init(
    id: Int,
    name: String,
    params: [FormalParamNode] = [],
    body: LevelNode,
    labels: [String: LabelNode] = [:],
    isAssumeProve: Bool = false,
    location: SanyLocation
  ) {
    self.name = name
    self.params = params
    self.body = body
    self.labels = labels
    self.isAssumeProve = isAssumeProve
    self.location = location
    super.init(id: id)
  }
}

final class OpArgNode: LevelFields {
  var op: SymbolNode
  var location: SanyLocation

  init(id: Int, op: SymbolNode, location: SanyLocation) {
    self.op = op
    self.location = location
    super.init(id: id)
  }
}

final class AtNode: LevelFields {
  var except: OpApplNode
  var component: OpApplNode
  var location: SanyLocation

  init(id: Int, except: OpApplNode, component: OpApplNode, location: SanyLocation) {
    self.except = except
    self.component = component
    self.location = location
    super.init(id: id)
  }
}

struct Subst {
  var op: OpDeclNode
  var expr: ExprOrOpArgNode
  var isImplicit: Bool
}

final class SubstInNode: LevelFields {
  var isAPSubstIn: Bool
  var substs: [Subst]
  var body: LevelNode
  var instantiatingModule: ModuleNode
  var instantiatedModule: ModuleNode
  var location: SanyLocation

  init(
    id: Int,
    isAPSubstIn: Bool = false,
    substs: [Subst],
    body: LevelNode,
    instantiatingModule: ModuleNode,
    instantiatedModule: ModuleNode,
    location: SanyLocation
  ) {
    self.isAPSubstIn = isAPSubstIn
    self.substs = substs
    self.body = body
    self.instantiatingModule = instantiatingModule
    self.instantiatedModule = instantiatedModule
    self.location = location
    super.init(id: id)
  }
}

final class InstanceNode: LevelFields {
  var name: String?
  var isLocal: Bool
  var params: [FormalParamNode]
  var module: ModuleNode
  var substs: [Subst]
  var location: SanyLocation

  init(
    id: Int,
    name: String? = nil,
    isLocal: Bool = false,
    params: [FormalParamNode] = [],
    module: ModuleNode,
    substs: [Subst] = [],
    location: SanyLocation
  ) {
    self.name = name
    self.isLocal = isLocal
    self.params = params
    self.module = module
    self.substs = substs
    self.location = location
    super.init(id: id)
  }
}

final class AssumeNode: LevelFields {
  var definition: ThmOrAssumpDefNode?
  var body: ExprNode
  var location: SanyLocation

  init(id: Int, definition: ThmOrAssumpDefNode? = nil, body: ExprNode, location: SanyLocation) {
    self.definition = definition
    self.body = body
    self.location = location
    super.init(id: id)
  }
}

final class TheoremNode: LevelFields {
  var definition: ThmOrAssumpDefNode?
  var body: LevelNode
  var proof: ProofNode?
  var isSuffices: Bool
  var location: SanyLocation

  init(
    id: Int,
    definition: ThmOrAssumpDefNode? = nil,
    body: LevelNode,
    proof: ProofNode? = nil,
    isSuffices: Bool = false,
    location: SanyLocation
  ) {
    self.definition = definition
    self.body = body
    self.proof = proof
    self.isSuffices = isSuffices
    self.location = location
    super.init(id: id)
  }
}

enum ProofDefNode {
  case opDef(OpDefNode)
  case thmOrAssumpDef(ThmOrAssumpDefNode)
  case module(ModuleNode)
}

final class LeafProofNode: LevelFields {
  var facts: [FactNode]
  var defs: [ProofDefNode]
  var isOmitted: Bool
  var isOnly: Bool
  var location: SanyLocation

  init(
    id: Int,
    facts: [FactNode] = [],
    defs: [ProofDefNode] = [],
    isOmitted: Bool = false,
    isOnly: Bool = false,
    location: SanyLocation
  ) {
    self.facts = facts
    self.defs = defs
    self.isOmitted = isOmitted
    self.isOnly = isOnly
    self.location = location
    super.init(id: id)
  }
}

final class DefStepNode: LevelFields {
  var defs: [OpDefNode]
  var location: SanyLocation

  init(id: Int, defs: [OpDefNode], location: SanyLocation) {
    self.defs = defs
    self.location = location
    super.init(id: id)
  }
}

final class NonLeafProofNode: LevelFields {
  var steps: [ProofStepNode]
  var instances: [InstanceNode]
  var proofLevel: Int
  var location: SanyLocation

  init(
    id: Int,
    steps: [ProofStepNode],
    instances: [InstanceNode] = [],
    proofLevel: Int = 0,
    location: SanyLocation
  ) {
    self.steps = steps
    self.instances = instances
    self.proofLevel = proofLevel
    self.location = location
    super.init(id: id)
  }
}

final class NewSymbNode: LevelFields {
  var declaration: OpDeclNode
  var set: ExprNode?
  var location: SanyLocation

  init(id: Int, declaration: OpDeclNode, set: ExprNode? = nil, location: SanyLocation) {
    self.declaration = declaration
    self.set = set
    self.location = location
    super.init(id: id)
  }
}

final class AssumeProveNode: LevelFields {
  var assumptions: [LevelNode]
  var goal: ExprNode
  var isSuffices: Bool
  var isBoxed: Bool
  var location: SanyLocation

  init(
    id: Int,
    assumptions: [LevelNode],
    goal: ExprNode,
    isSuffices: Bool = false,
    isBoxed: Bool = false,
    location: SanyLocation
  ) {
    self.assumptions = assumptions
    self.goal = goal
    self.isSuffices = isSuffices
    self.isBoxed = isBoxed
    self.location = location
    super.init(id: id)
  }
}

final class UseOrHideNode: LevelFields {
  var facts: [FactNode]
  var defs: [ProofDefNode]
  var isOnly: Bool
  var isHide: Bool
  var location: SanyLocation

  init(
    id: Int,
    facts: [FactNode] = [],
    defs: [ProofDefNode] = [],
    isOnly: Bool = false,
    isHide: Bool = false,
    location: SanyLocation
  ) {
    self.facts = facts
    self.defs = defs
    self.isOnly = isOnly
    self.isHide = isHide
    self.location = location
    super.init(id: id)
  }
}

enum SymbolNode: Hashable {
  case formalParam(FormalParamNode)
  case opDecl(OpDeclNode)
  case opDef(OpDefNode)
  case thmOrAssumpDef(ThmOrAssumpDefNode)
  case module(ModuleNode)

  var id: Int {
    switch self {
    case .formalParam(let node): return node.id
    case .opDecl(let node): return node.id
    case .opDef(let node): return node.id
    case .thmOrAssumpDef(let node): return node.id
    case .module(let node): return node.id
    }
  }

  var name: String {
    switch self {
    case .formalParam(let node): return node.name
    case .opDecl(let node): return node.name
    case .opDef(let node): return node.name
    case .thmOrAssumpDef(let node): return node.name
    case .module(let node): return node.name
    }
  }

  var objectIdentifier: ObjectIdentifier {
    switch self {
    case .formalParam(let node): return ObjectIdentifier(node)
    case .opDecl(let node): return ObjectIdentifier(node)
    case .opDef(let node): return ObjectIdentifier(node)
    case .thmOrAssumpDef(let node): return ObjectIdentifier(node)
    case .module(let node): return ObjectIdentifier(node)
    }
  }

  static func == (left: SymbolNode, right: SymbolNode) -> Bool {
    left.objectIdentifier == right.objectIdentifier
  }

  func hash(into hasher: inout Hasher) {
    hasher.combine(objectIdentifier)
  }
}

enum AnyDefNode {
  case opDef(OpDefNode)
  case thmOrAssumpDef(ThmOrAssumpDefNode)

  var name: String {
    switch self {
    case .opDef(let node): return node.name
    case .thmOrAssumpDef(let node): return node.name
    }
  }

  var location: SanyLocation {
    switch self {
    case .opDef(let node): return node.location
    case .thmOrAssumpDef(let node): return node.location
    }
  }

  var fields: LevelFields {
    switch self {
    case .opDef(let node): return node
    case .thmOrAssumpDef(let node): return node
    }
  }

  var params: [FormalParamNode]? {
    switch self {
    case .opDef(let node): return node.params
    case .thmOrAssumpDef(let node): return node.params
    }
  }

  var isLeibniz: Bool {
    get {
      switch self {
      case .opDef(let node): return node.isLeibniz
      case .thmOrAssumpDef(let node): return node.isLeibniz
      }
    }
    set {
      switch self {
      case .opDef(let node): node.isLeibniz = newValue
      case .thmOrAssumpDef(let node): node.isLeibniz = newValue
      }
    }
  }

  var isLeibnizArg: [Bool]? {
    get {
      switch self {
      case .opDef(let node): return node.isLeibnizArg
      case .thmOrAssumpDef(let node): return node.isLeibnizArg
      }
    }
    set {
      switch self {
      case .opDef(let node): node.isLeibnizArg = newValue
      case .thmOrAssumpDef(let node): node.isLeibnizArg = newValue ?? []
      }
    }
  }

  var weights: [Int] {
    get {
      switch self {
      case .opDef(let node): return node.weights
      case .thmOrAssumpDef(let node): return node.weights
      }
    }
    set {
      switch self {
      case .opDef(let node): node.weights = newValue
      case .thmOrAssumpDef(let node): node.weights = newValue
      }
    }
  }

  var maxLevels: [Int] {
    get {
      switch self {
      case .opDef(let node): return node.maxLevels
      case .thmOrAssumpDef(let node): return node.maxLevels
      }
    }
    set {
      switch self {
      case .opDef(let node): node.maxLevels = newValue
      case .thmOrAssumpDef(let node): node.maxLevels = newValue
      }
    }
  }

  var minMaxLevel: [[Int]]? {
    get {
      switch self {
      case .opDef(let node): return node.minMaxLevel
      case .thmOrAssumpDef(let node): return node.minMaxLevel
      }
    }
    set {
      switch self {
      case .opDef(let node): node.minMaxLevel = newValue
      case .thmOrAssumpDef(let node): node.minMaxLevel = newValue ?? []
      }
    }
  }

  var opLevelCond: [[[Bool]]]? {
    get {
      switch self {
      case .opDef(let node): return node.opLevelCond
      case .thmOrAssumpDef(let node): return node.opLevelCond
      }
    }
    set {
      switch self {
      case .opDef(let node): node.opLevelCond = newValue
      case .thmOrAssumpDef(let node): node.opLevelCond = newValue ?? []
      }
    }
  }
}

enum ExprNode {
  case opAppl(OpApplNode)
  case numeral(NumeralNode)
  case string(StringNode)
  case decimal(DecimalNode)
  case letIn(LetInNode)
  case label(LabelNode)
  case at(AtNode)
  case substIn(SubstInNode)
}

enum ExprOrOpArgNode {
  case expr(ExprNode)
  case opArg(OpArgNode)
}

enum LevelNode {
  case expr(ExprOrOpArgNode)
  case assumeProve(AssumeProveNode)
  case newSymb(NewSymbNode)
}

enum ProofStepNode {
  case theorem(TheoremNode)
  case defStep(DefStepNode)
  case useOrHide(UseOrHideNode)
  case instance(InstanceNode)
}

enum ProofNode {
  case leafProof(LeafProofNode)
  case nonLeafProof(NonLeafProofNode)
}

enum ProofPartNode {
  case proof(ProofNode)
  case defStep(DefStepNode)
}

enum FactNode {
  case levelNode(LevelNode)
  case module(ModuleNode)
  case opDef(OpDefNode)
}

enum TopLevelNode {
  case instance(InstanceNode)
  case assume(AssumeNode)
  case theorem(TheoremNode)
  case useOrHide(UseOrHideNode)
}

enum SemanticNode {
  case symbol(SymbolNode)
  case levelNode(LevelNode)
  case topLevel(TopLevelNode)
  case proofPart(ProofPartNode)
}

final class SanyContext {
  var table = JavaHashtable<SymbolNode>()
  var symbols: [SymbolNode] = []
}

func createContext() -> SanyContext {
  SanyContext()
}

private let MODULE_KEY_PREFIX = "\u{0}module "

private func getSymbolKey(_ symbol: SymbolNode) -> String {
  if case .module(let module) = symbol { return MODULE_KEY_PREFIX + module.name }
  return symbol.name
}

func addToContext(_ context: SanyContext, _ symbol: SymbolNode) {
  context.table.put(getSymbolKey(symbol), symbol, hashKey: symbol.name)
  context.symbols.append(symbol)
}

func getSymbolArity(_ node: SymbolNode) -> Int {
  switch node {
  case .thmOrAssumpDef(let node): return node.params.count
  case .module: return 0
  case .formalParam(let node): return node.arity
  case .opDecl(let node): return node.arity
  case .opDef(let node): return node.arity
  }
}

func getContextSymbol(_ context: SanyContext, _ name: String) -> SymbolNode? {
  context.table.value(forKey: name)
}

func getContextModule(_ context: SanyContext, _ name: String) -> SymbolNode? {
  context.table.value(forKey: MODULE_KEY_PREFIX + name, hashKey: name)
}

func getOpDefs(_ module: ModuleNode) -> [OpDefNode] {
  if let defs = module.opDefs { return defs }
  let defs = module.context.symbols.compactMap { symbol -> OpDefNode? in
    guard case .opDef(let node) = symbol, node.defKind == .userDefined else { return nil }
    return node
  }
  module.opDefs = defs
  return defs
}

private func getContextDeclarations(_ context: SanyContext, _ declKind: Int) -> [OpDeclNode] {
  Array(
    context.table.values.compactMap { symbol -> OpDeclNode? in
      guard case .opDecl(let node) = symbol, node.declKind == declKind else { return nil }
      return node
    }.reversed())
}

func getDeclarations(_ module: ModuleNode, _ declKind: Int) -> [OpDeclNode] {
  if declKind == CONSTANT_DECL_KIND {
    if let decls = module.constantDecls { return decls }
    let decls = getContextDeclarations(module.context, declKind)
    module.constantDecls = decls
    return decls
  }
  if let decls = module.variableDecls { return decls }
  let decls = getContextDeclarations(module.context, declKind)
  module.variableDecls = decls
  return decls
}

func getThmOrAssumpDefs(_ module: ModuleNode) -> [ThmOrAssumpDefNode] {
  if let defs = module.thmOrAssDefs { return defs }
  let defs = module.context.symbols.compactMap { symbol -> ThmOrAssumpDefNode? in
    guard case .thmOrAssumpDef(let node) = symbol else { return nil }
    return node
  }
  module.thmOrAssDefs = defs
  return defs
}
