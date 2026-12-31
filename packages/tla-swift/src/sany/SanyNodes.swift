/// tla-ts src/sany/nodes.ts, lines 3-449

enum SanyMessageLocation {
  case location(SanyLocation)
  case module(String)
}

struct SanyMessage {
  var location: SanyMessageLocation?
  var text: String
  var isWarning: Bool
  var code: String?
}

func addSanyMessage(_ messages: inout [SanyMessage], _ message: SanyMessage) {
  let key = message
  if !messages.contains(where: { candidate in
    switch (candidate.location, key.location) {
    case (nil, nil):
      break
    case (.location(let left), .location(let right)):
      if !(left.file.utf16.elementsEqual(right.file.utf16)
        && left.beginLine == right.beginLine && left.beginColumn == right.beginColumn
        && left.endLine == right.endLine && left.endColumn == right.endColumn)
      {
        return false
      }
    case (.module(let left), .module(let right)):
      if !left.utf16.elementsEqual(right.utf16) { return false }
    default:
      return false
    }
    return candidate.text.utf16.elementsEqual(key.text.utf16)
      && candidate.isWarning == key.isWarning
      && candidate.code.map { Array($0.utf16) } == key.code.map { Array($0.utf16) }
  }) {
    messages.append(message)
  }
}

func formatSanyLocation(_ location: SanyMessageLocation?) -> String {
  switch location {
  case nil: return "Unknown location"
  case .module(let name): return "In module \(name)"
  case .location(let location): return formatSanyLocation(location)
  }
}

struct ArgLevelParam {
  var op: SymbolNode
  var index: Int
  var param: SymbolNode
}

struct ArgLevelConstraint {
  var param: SymbolNode
  var position: Int
  var level: Int
}

struct SanyRequiredLeibnizArg {
  var param: SymbolNode
  var position: Int
  var module: String
  var constant: String
}

// Builtin nodes only read this empty map. Requirements are accumulated separately.
nonisolated(unsafe) let sanyNoRequiredLeibnizArgs = OrderedMap<String, SanyRequiredLeibnizArg>()

/// The level fields of one node; every node has its own object, which the level checker fills in.
final class LevelFields {
  var id: Int
  var levelChecked: Int
  var level: Int
  var levelParams: OrderedSet<SymbolNode>
  var allParams: OrderedSet<SymbolNode>
  var nonLeibnizParams: OrderedSet<SymbolNode>
  var appliedParams: OrderedSet<SymbolNode>?
  var requiredLeibnizArgs: OrderedMap<String, SanyRequiredLeibnizArg>
  var argLevelParams: OrderedMap<String, ArgLevelParam>
  var levelCorrect: Bool
  var levelConstraints: OrderedMap<SymbolNode, Int>
  var argLevelConstraints: OrderedMap<String, ArgLevelConstraint>

  init(
    id: Int,
    levelChecked: Int,
    level: Int,
    levelParams: OrderedSet<SymbolNode>,
    allParams: OrderedSet<SymbolNode>,
    nonLeibnizParams: OrderedSet<SymbolNode>,
    appliedParams: OrderedSet<SymbolNode>?,
    requiredLeibnizArgs: OrderedMap<String, SanyRequiredLeibnizArg>,
    argLevelParams: OrderedMap<String, ArgLevelParam>,
    levelCorrect: Bool,
    levelConstraints: OrderedMap<SymbolNode, Int>,
    argLevelConstraints: OrderedMap<String, ArgLevelConstraint>
  ) {
    self.id = id
    self.levelChecked = levelChecked
    self.level = level
    self.levelParams = levelParams
    self.allParams = allParams
    self.nonLeibnizParams = nonLeibnizParams
    self.appliedParams = appliedParams
    self.requiredLeibnizArgs = requiredLeibnizArgs
    self.argLevelParams = argLevelParams
    self.levelCorrect = levelCorrect
    self.levelConstraints = levelConstraints
    self.argLevelConstraints = argLevelConstraints
  }

  /// `{ ...fields }`: the sets and maps stay shared.
  func copy() -> LevelFields {
    LevelFields(
      id: id,
      levelChecked: levelChecked,
      level: level,
      levelParams: levelParams,
      allParams: allParams,
      nonLeibnizParams: nonLeibnizParams,
      appliedParams: appliedParams,
      requiredLeibnizArgs: requiredLeibnizArgs,
      argLevelParams: argLevelParams,
      levelCorrect: levelCorrect,
      levelConstraints: levelConstraints,
      argLevelConstraints: argLevelConstraints)
  }
}

let constantDeclKind = 2
let variableDeclKind = 3
let newConstantKind = 24

final class FormalParamNode {
  var fields: LevelFields
  let kind = "FormalParam"
  var name: String
  var arity: Int
  var location: SanyLocation?

  init(fields: LevelFields, name: String, arity: Int, location: SanyLocation?) {
    self.fields = fields
    self.name = name
    self.arity = arity
    self.location = location
  }
}

final class OpDeclNode {
  var fields: LevelFields
  let kind = "OpDecl"
  var name: String
  var arity: Int
  var declKind: Int
  var location: SanyLocation
  var module: ModuleNode

  init(
    fields: LevelFields, name: String, arity: Int, declKind: Int, location: SanyLocation,
    module: ModuleNode
  ) {
    self.fields = fields
    self.name = name
    self.arity = arity
    self.declKind = declKind
    self.location = location
    self.module = module
  }
}

enum DefKind: String {
  case userDefined = "UserDefined"
  case builtIn = "BuiltIn"
  case moduleInstance = "ModuleInstance"
  case numberedProofStep = "NumberedProofStep"
}

final class OpDefNode {
  var fields: LevelFields
  let kind = "OpDef"
  var defKind: DefKind
  var name: String
  var arity: Int
  var params: [FormalParamNode]?
  var body: ExprNode?
  var isLocal: Bool
  var location: SanyLocation
  var module: ModuleNode?
  var source: OpDefNode?
  var preComments: [String]
  var isDefined: Bool
  var inRecursive: Bool
  var inRecursiveSection: Bool
  var recursiveSection: Int
  var letInLevel: Int
  var weights: [Int]
  var isLeibnizArg: [Bool]?
  var isLeibniz: Bool
  var opLevelCond: [[[Bool]]]?
  var maxLevels: [Int]
  var minMaxLevel: [[Int]]?
  var labels: OrderedMap<String, LabelNode>
  var step: ProofStepNode?

  init(
    fields: LevelFields, defKind: DefKind, name: String, arity: Int, params: [FormalParamNode]?,
    body: ExprNode?, isLocal: Bool, location: SanyLocation, module: ModuleNode?, source: OpDefNode?,
    preComments: [String], isDefined: Bool, inRecursive: Bool, inRecursiveSection: Bool,
    recursiveSection: Int, letInLevel: Int, weights: [Int], isLeibnizArg: [Bool]?, isLeibniz: Bool,
    opLevelCond: [[[Bool]]]?, maxLevels: [Int], minMaxLevel: [[Int]]?,
    labels: OrderedMap<String, LabelNode>, step: ProofStepNode?
  ) {
    self.fields = fields
    self.defKind = defKind
    self.name = name
    self.arity = arity
    self.params = params
    self.body = body
    self.isLocal = isLocal
    self.location = location
    self.module = module
    self.source = source
    self.preComments = preComments
    self.isDefined = isDefined
    self.inRecursive = inRecursive
    self.inRecursiveSection = inRecursiveSection
    self.recursiveSection = recursiveSection
    self.letInLevel = letInLevel
    self.weights = weights
    self.isLeibnizArg = isLeibnizArg
    self.isLeibniz = isLeibniz
    self.opLevelCond = opLevelCond
    self.maxLevels = maxLevels
    self.minMaxLevel = minMaxLevel
    self.labels = labels
    self.step = step
  }
}

final class ThmOrAssumpDefNode {
  var fields: LevelFields
  let kind = "ThmOrAssumpDef"
  var name: String
  var isTheorem: Bool
  var body: LevelNode
  var params: [FormalParamNode]
  var isLocal: Bool
  var location: SanyLocation
  var module: ModuleNode
  var source: ThmOrAssumpDefNode?
  var labels: OrderedMap<String, LabelNode>
  var isLeibnizArg: [Bool]
  var isLeibniz: Bool
  var opLevelCond: [[[Bool]]]
  var maxLevels: [Int]
  var weights: [Int]
  var minMaxLevel: [[Int]]

  init(
    fields: LevelFields, name: String, isTheorem: Bool, body: LevelNode,
    params: [FormalParamNode], isLocal: Bool, location: SanyLocation, module: ModuleNode,
    source: ThmOrAssumpDefNode?, labels: OrderedMap<String, LabelNode>, isLeibnizArg: [Bool],
    isLeibniz: Bool, opLevelCond: [[[Bool]]], maxLevels: [Int], weights: [Int], minMaxLevel: [[Int]]
  ) {
    self.fields = fields
    self.name = name
    self.isTheorem = isTheorem
    self.body = body
    self.params = params
    self.isLocal = isLocal
    self.location = location
    self.module = module
    self.source = source
    self.labels = labels
    self.isLeibnizArg = isLeibnizArg
    self.isLeibniz = isLeibniz
    self.opLevelCond = opLevelCond
    self.maxLevels = maxLevels
    self.weights = weights
    self.minMaxLevel = minMaxLevel
  }
}

final class ModuleNode {
  let kind = "Module"
  var id: Int
  var name: String
  var location: SanyLocation
  var extendees: [ModuleNode]
  var context: SanyContext
  var constantDecls: [OpDeclNode]?
  var variableDecls: [OpDeclNode]?
  var opDefs: [OpDefNode]?
  var thmOrAssDefs: [ThmOrAssumpDefNode]?
  var topLevel: [TopLevelNode]
  var definitions: [SemanticNode]
  var opDefsInRecursiveSection: [OpDefNode]
  var isLevelChecked: Bool
  var levelCorrect: Bool
  var argLevelParams: OrderedMap<String, ArgLevelParam>
  var levelConstraints: OrderedMap<SymbolNode, Int>
  var argLevelConstraints: OrderedMap<String, ArgLevelConstraint>
  var records: [OpApplNode]

  init(
    id: Int, name: String, location: SanyLocation, extendees: [ModuleNode], context: SanyContext,
    constantDecls: [OpDeclNode]?, variableDecls: [OpDeclNode]?, opDefs: [OpDefNode]?,
    thmOrAssDefs: [ThmOrAssumpDefNode]?, topLevel: [TopLevelNode], definitions: [SemanticNode],
    opDefsInRecursiveSection: [OpDefNode], isLevelChecked: Bool, levelCorrect: Bool,
    argLevelParams: OrderedMap<String, ArgLevelParam>,
    levelConstraints: OrderedMap<SymbolNode, Int>,
    argLevelConstraints: OrderedMap<String, ArgLevelConstraint>, records: [OpApplNode]
  ) {
    self.id = id
    self.name = name
    self.location = location
    self.extendees = extendees
    self.context = context
    self.constantDecls = constantDecls
    self.variableDecls = variableDecls
    self.opDefs = opDefs
    self.thmOrAssDefs = thmOrAssDefs
    self.topLevel = topLevel
    self.definitions = definitions
    self.opDefsInRecursiveSection = opDefsInRecursiveSection
    self.isLevelChecked = isLevelChecked
    self.levelCorrect = levelCorrect
    self.argLevelParams = argLevelParams
    self.levelConstraints = levelConstraints
    self.argLevelConstraints = argLevelConstraints
    self.records = records
  }
}

enum SymbolNode: Hashable {
  case formalParam(FormalParamNode)
  case opDecl(OpDeclNode)
  case opDef(OpDefNode)
  case thmOrAssumpDef(ThmOrAssumpDefNode)
  case module(ModuleNode)

  var name: String {
    switch self {
    case .formalParam(let node): return node.name
    case .opDecl(let node): return node.name
    case .opDef(let node): return node.name
    case .thmOrAssumpDef(let node): return node.name
    case .module(let node): return node.name
    }
  }

  static func == (left: SymbolNode, right: SymbolNode) -> Bool {
    switch (left, right) {
    case (.formalParam(let left), .formalParam(let right)): return left === right
    case (.opDecl(let left), .opDecl(let right)): return left === right
    case (.opDef(let left), .opDef(let right)): return left === right
    case (.thmOrAssumpDef(let left), .thmOrAssumpDef(let right)): return left === right
    case (.module(let left), .module(let right)): return left === right
    default: return false
    }
  }

  func hash(into hasher: inout Hasher) {
    switch self {
    case .formalParam(let node): hasher.combine(ObjectIdentifier(node))
    case .opDecl(let node): hasher.combine(ObjectIdentifier(node))
    case .opDef(let node): hasher.combine(ObjectIdentifier(node))
    case .thmOrAssumpDef(let node): hasher.combine(ObjectIdentifier(node))
    case .module(let node): hasher.combine(ObjectIdentifier(node))
    }
  }
}

enum NullKind: String {
  case null
  case absent
}

final class OpApplNode {
  var fields: LevelFields
  let kind = "OpAppl"
  var `operator`: SymbolNode
  var operands: [ExprOrOpArgNode?]
  var unbounded: [FormalParamNode]?
  var bounded: [[FormalParamNode]]?
  var tupleOrs: [Bool]?
  var ranges: [ExprNode]
  var location: SanyLocation
  var nullKind: NullKind?

  init(
    fields: LevelFields, operator: SymbolNode, operands: [ExprOrOpArgNode?],
    unbounded: [FormalParamNode]?, bounded: [[FormalParamNode]]?, tupleOrs: [Bool]?,
    ranges: [ExprNode], location: SanyLocation, nullKind: NullKind? = nil
  ) {
    self.fields = fields
    self.operator = `operator`
    self.operands = operands
    self.unbounded = unbounded
    self.bounded = bounded
    self.tupleOrs = tupleOrs
    self.ranges = ranges
    self.location = location
    self.nullKind = nullKind
  }
}

enum LevelOrSymbolNode {
  case opAppl(OpApplNode)
  case numeral(NumeralNode)
  case string(StringNode)
  case decimal(DecimalNode)
  case letIn(LetInNode)
  case label(LabelNode)
  case at(AtNode)
  case substIn(SubstInNode)
  case apSubstIn(SubstInNode)
  case opArg(OpArgNode)
  case assumeProve(AssumeProveNode)
  case newSymb(NewSymbNode)
  case formalParam(FormalParamNode)
  case opDecl(OpDeclNode)
  case opDef(OpDefNode)
  case thmOrAssumpDef(ThmOrAssumpDefNode)
  case module(ModuleNode)
}

func isAbsent(_ node: LevelOrSymbolNode?) -> Bool {
  if case .opAppl(let node) = node { return node.nullKind == .absent }
  return false
}

final class NumeralNode {
  var fields: LevelFields
  let kind = "Numeral"
  var value: String
  var location: SanyLocation

  init(fields: LevelFields, value: String, location: SanyLocation) {
    self.fields = fields
    self.value = value
    self.location = location
  }
}

final class StringNode {
  var fields: LevelFields
  let kind = "String"
  var value: String
  var location: SanyLocation

  init(fields: LevelFields, value: String, location: SanyLocation) {
    self.fields = fields
    self.value = value
    self.location = location
  }
}

final class DecimalNode {
  var fields: LevelFields
  let kind = "Decimal"
  var mantissa: String
  var exponent: String
  var integralPart: String
  var fractionalPart: String
  var location: SanyLocation

  init(
    fields: LevelFields, mantissa: String, exponent: String, integralPart: String,
    fractionalPart: String, location: SanyLocation
  ) {
    self.fields = fields
    self.mantissa = mantissa
    self.exponent = exponent
    self.integralPart = integralPart
    self.fractionalPart = fractionalPart
    self.location = location
  }
}

enum AnyDefNode {
  case opDef(OpDefNode)
  case thmOrAssumpDef(ThmOrAssumpDefNode)
}

final class LetInNode {
  var fields: LevelFields
  let kind = "LetIn"
  var opDefs: [AnyDefNode]
  var instances: [InstanceNode]
  var body: ExprNode
  var context: SanyContext
  var location: SanyLocation

  init(
    fields: LevelFields, opDefs: [AnyDefNode], instances: [InstanceNode], body: ExprNode,
    context: SanyContext, location: SanyLocation
  ) {
    self.fields = fields
    self.opDefs = opDefs
    self.instances = instances
    self.body = body
    self.context = context
    self.location = location
  }
}

final class LabelNode {
  var fields: LevelFields
  let kind = "Label"
  var name: String
  var params: [FormalParamNode]
  var body: LevelNode
  var labels: OrderedMap<String, LabelNode>
  var isAssumeProve: Bool
  var location: SanyLocation

  init(
    fields: LevelFields, name: String, params: [FormalParamNode], body: LevelNode,
    labels: OrderedMap<String, LabelNode>, isAssumeProve: Bool, location: SanyLocation
  ) {
    self.fields = fields
    self.name = name
    self.params = params
    self.body = body
    self.labels = labels
    self.isAssumeProve = isAssumeProve
    self.location = location
  }
}

final class OpArgNode {
  var fields: LevelFields
  let kind = "OpArg"
  var op: SymbolNode
  var location: SanyLocation

  init(fields: LevelFields, op: SymbolNode, location: SanyLocation) {
    self.fields = fields
    self.op = op
    self.location = location
  }
}

final class AtNode {
  var fields: LevelFields
  let kind = "At"
  var except: OpApplNode
  var component: OpApplNode
  var location: SanyLocation

  init(fields: LevelFields, except: OpApplNode, component: OpApplNode, location: SanyLocation) {
    self.fields = fields
    self.except = except
    self.component = component
    self.location = location
  }
}

struct Subst {
  var op: OpDeclNode
  var expr: ExprOrOpArgNode
  var isImplicit: Bool
}

enum SubstInKind: String {
  case substIn = "SubstIn"
  case apSubstIn = "APSubstIn"
}

final class SubstInNode {
  var fields: LevelFields
  var kind: SubstInKind
  var substs: [Subst]
  var body: LevelNode
  var instantiatingModule: ModuleNode
  var instantiatedModule: ModuleNode
  var location: SanyLocation

  init(
    fields: LevelFields, kind: SubstInKind, substs: [Subst], body: LevelNode,
    instantiatingModule: ModuleNode, instantiatedModule: ModuleNode, location: SanyLocation
  ) {
    self.fields = fields
    self.kind = kind
    self.substs = substs
    self.body = body
    self.instantiatingModule = instantiatingModule
    self.instantiatedModule = instantiatedModule
    self.location = location
  }
}

final class InstanceNode {
  var fields: LevelFields
  let kind = "Instance"
  var name: String?
  var isLocal: Bool
  var params: [FormalParamNode]
  var module: ModuleNode
  var substs: [Subst]
  var location: SanyLocation

  init(
    fields: LevelFields, name: String?, isLocal: Bool, params: [FormalParamNode],
    module: ModuleNode, substs: [Subst], location: SanyLocation
  ) {
    self.fields = fields
    self.name = name
    self.isLocal = isLocal
    self.params = params
    self.module = module
    self.substs = substs
    self.location = location
  }
}

final class AssumeNode {
  var fields: LevelFields
  let kind = "Assume"
  var definition: ThmOrAssumpDefNode?
  var body: ExprNode
  var location: SanyLocation

  init(
    fields: LevelFields, definition: ThmOrAssumpDefNode?, body: ExprNode, location: SanyLocation
  ) {
    self.fields = fields
    self.definition = definition
    self.body = body
    self.location = location
  }
}

final class TheoremNode {
  var fields: LevelFields
  let kind = "Theorem"
  var definition: ThmOrAssumpDefNode?
  var body: LevelNode
  var proof: ProofNode?
  var isSuffices: Bool
  var location: SanyLocation

  init(
    fields: LevelFields, definition: ThmOrAssumpDefNode?, body: LevelNode, proof: ProofNode?,
    isSuffices: Bool, location: SanyLocation
  ) {
    self.fields = fields
    self.definition = definition
    self.body = body
    self.proof = proof
    self.isSuffices = isSuffices
    self.location = location
  }
}

enum FactNode {
  case opAppl(OpApplNode)
  case numeral(NumeralNode)
  case string(StringNode)
  case decimal(DecimalNode)
  case letIn(LetInNode)
  case label(LabelNode)
  case at(AtNode)
  case substIn(SubstInNode)
  case apSubstIn(SubstInNode)
  case opArg(OpArgNode)
  case assumeProve(AssumeProveNode)
  case newSymb(NewSymbNode)
  case module(ModuleNode)
  case opDef(OpDefNode)
}

enum ProofDefNode {
  case opDef(OpDefNode)
  case thmOrAssumpDef(ThmOrAssumpDefNode)
  case module(ModuleNode)
}

final class LeafProofNode {
  var fields: LevelFields
  let kind = "LeafProof"
  var facts: [FactNode]
  var defs: [ProofDefNode]
  var isOmitted: Bool
  var isOnly: Bool
  var location: SanyLocation

  init(
    fields: LevelFields, facts: [FactNode], defs: [ProofDefNode], isOmitted: Bool, isOnly: Bool,
    location: SanyLocation
  ) {
    self.fields = fields
    self.facts = facts
    self.defs = defs
    self.isOmitted = isOmitted
    self.isOnly = isOnly
    self.location = location
  }
}

final class DefStepNode {
  var fields: LevelFields
  let kind = "DefStep"
  var defs: [OpDefNode]
  var location: SanyLocation

  init(fields: LevelFields, defs: [OpDefNode], location: SanyLocation) {
    self.fields = fields
    self.defs = defs
    self.location = location
  }
}

enum ProofStepNode {
  case theorem(TheoremNode)
  case defStep(DefStepNode)
  case useOrHide(UseOrHideNode)
  case instance(InstanceNode)
}

final class NonLeafProofNode {
  var fields: LevelFields
  let kind = "NonLeafProof"
  var steps: [ProofStepNode]
  var instances: [InstanceNode]
  var proofLevel: Int
  var location: SanyLocation

  init(
    fields: LevelFields, steps: [ProofStepNode], instances: [InstanceNode], proofLevel: Int,
    location: SanyLocation
  ) {
    self.fields = fields
    self.steps = steps
    self.instances = instances
    self.proofLevel = proofLevel
    self.location = location
  }
}

enum ProofNode {
  case leafProof(LeafProofNode)
  case nonLeafProof(NonLeafProofNode)
}

final class NewSymbNode {
  var fields: LevelFields
  let kind = "NewSymb"
  var declaration: OpDeclNode
  var set: ExprNode?
  var location: SanyLocation

  init(fields: LevelFields, declaration: OpDeclNode, set: ExprNode?, location: SanyLocation) {
    self.fields = fields
    self.declaration = declaration
    self.set = set
    self.location = location
  }
}

final class AssumeProveNode {
  var fields: LevelFields
  let kind = "AssumeProve"
  var assumptions: [LevelNode]
  var goal: ExprNode
  var isSuffices: Bool
  var isBoxed: Bool
  var location: SanyLocation

  init(
    fields: LevelFields, assumptions: [LevelNode], goal: ExprNode, isSuffices: Bool, isBoxed: Bool,
    location: SanyLocation
  ) {
    self.fields = fields
    self.assumptions = assumptions
    self.goal = goal
    self.isSuffices = isSuffices
    self.isBoxed = isBoxed
    self.location = location
  }
}

final class UseOrHideNode {
  var fields: LevelFields
  let kind = "UseOrHide"
  var facts: [FactNode]
  var defs: [ProofDefNode]
  var isOnly: Bool
  var isHide: Bool
  var location: SanyLocation

  init(
    fields: LevelFields, facts: [FactNode], defs: [ProofDefNode], isOnly: Bool, isHide: Bool,
    location: SanyLocation
  ) {
    self.fields = fields
    self.facts = facts
    self.defs = defs
    self.isOnly = isOnly
    self.isHide = isHide
    self.location = location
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
  case apSubstIn(SubstInNode)
}

enum ExprOrOpArgNode {
  case opAppl(OpApplNode)
  case numeral(NumeralNode)
  case string(StringNode)
  case decimal(DecimalNode)
  case letIn(LetInNode)
  case label(LabelNode)
  case at(AtNode)
  case substIn(SubstInNode)
  case apSubstIn(SubstInNode)
  case opArg(OpArgNode)
}

enum LevelNode {
  case opAppl(OpApplNode)
  case numeral(NumeralNode)
  case string(StringNode)
  case decimal(DecimalNode)
  case letIn(LetInNode)
  case label(LabelNode)
  case at(AtNode)
  case substIn(SubstInNode)
  case apSubstIn(SubstInNode)
  case opArg(OpArgNode)
  case assumeProve(AssumeProveNode)
  case newSymb(NewSymbNode)
}

enum ProofPartNode {
  case leafProof(LeafProofNode)
  case nonLeafProof(NonLeafProofNode)
  case defStep(DefStepNode)
}

enum TopLevelNode {
  case instance(InstanceNode)
  case assume(AssumeNode)
  case theorem(TheoremNode)
  case useOrHide(UseOrHideNode)
}

enum SemanticNode {
  case formalParam(FormalParamNode)
  case opDecl(OpDeclNode)
  case opDef(OpDefNode)
  case thmOrAssumpDef(ThmOrAssumpDefNode)
  case module(ModuleNode)
  case opAppl(OpApplNode)
  case numeral(NumeralNode)
  case string(StringNode)
  case decimal(DecimalNode)
  case letIn(LetInNode)
  case label(LabelNode)
  case at(AtNode)
  case substIn(SubstInNode)
  case apSubstIn(SubstInNode)
  case opArg(OpArgNode)
  case assumeProve(AssumeProveNode)
  case newSymb(NewSymbNode)
  case instance(InstanceNode)
  case assume(AssumeNode)
  case theorem(TheoremNode)
  case useOrHide(UseOrHideNode)
  case leafProof(LeafProofNode)
  case nonLeafProof(NonLeafProofNode)
  case defStep(DefStepNode)
}

final class SanyContext {
  var table: JavaHashtable
  var symbols: [SymbolNode]

  init(table: JavaHashtable, symbols: [SymbolNode]) {
    self.table = table
    self.symbols = symbols
  }
}

final class HashtableEntry {
  var hash: Int32
  var key: String
  var value: SymbolNode

  init(hash: Int32, key: String, value: SymbolNode) {
    self.hash = hash
    self.key = key
    self.value = value
  }
}

final class JavaHashtable {
  var buckets: [[HashtableEntry]]
  var count: Int
  var threshold: Int

  init(buckets: [[HashtableEntry]], count: Int, threshold: Int) {
    self.buckets = buckets
    self.count = count
    self.threshold = threshold
  }
}

private func createJavaHashtable() -> JavaHashtable {
  JavaHashtable(buckets: Array(repeating: [], count: 11), count: 0, threshold: 8)
}

private func getBucketIndex(_ hash: Int32, _ length: Int) -> Int {
  Int(hash & 0x7fff_ffff) % length
}

private func rehash(_ table: JavaHashtable) {
  let capacity = table.buckets.count * 2 + 1
  var buckets = [[HashtableEntry]](repeating: [], count: capacity)
  var index = table.buckets.count - 1
  while index >= 0 {
    for entry in table.buckets[index] {
      buckets[getBucketIndex(entry.hash, capacity)].insert(entry, at: 0)
    }
    index -= 1
  }
  table.buckets = buckets
  table.threshold = Int((Double(capacity) * 0.75).rounded(.down))
}

private func getHashtableValue(
  _ table: JavaHashtable, _ key: String, _ hashKey: String
) -> SymbolNode? {
  table.buckets[getBucketIndex(getJavaHashCode(TlaString.get(hashKey)), table.buckets.count)].first
  {
    $0.key.utf16.elementsEqual(key.utf16)
  }?.value
}

private func putHashtableValue(
  _ table: JavaHashtable, _ key: String, _ value: SymbolNode, _ hashKey: String
) {
  let hash = getJavaHashCode(TlaString.get(hashKey))
  let existing = table.buckets[getBucketIndex(hash, table.buckets.count)].first {
    $0.key.utf16.elementsEqual(key.utf16)
  }
  if let existing {
    existing.value = value
    return
  }
  if table.count >= table.threshold { rehash(table) }
  table.buckets[getBucketIndex(hash, table.buckets.count)].insert(
    HashtableEntry(hash: hash, key: key, value: value), at: 0)
  table.count += 1
}

func getHashtableValues(_ table: JavaHashtable) -> [SymbolNode] {
  table.buckets.reversed().flatMap { bucket in bucket.map { entry in entry.value } }
}

private let moduleKeyPrefix = "\u{0}module "

func createContext() -> SanyContext {
  SanyContext(table: createJavaHashtable(), symbols: [])
}

private func getSymbolKey(_ symbol: SymbolNode) -> String {
  if case .module(let module) = symbol { return moduleKeyPrefix + module.name }
  return symbol.name
}

func addToContext(_ context: SanyContext, _ symbol: SymbolNode) {
  putHashtableValue(context.table, getSymbolKey(symbol), symbol, symbol.name)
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
  getHashtableValue(context.table, name, name)
}

func getContextModule(_ context: SanyContext, _ name: String) -> SymbolNode? {
  getHashtableValue(context.table, moduleKeyPrefix + name, name)
}

// SANY's ModuleNode keeps each of these arrays as its first call finds the module's context.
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
    getHashtableValues(context.table).compactMap { symbol -> OpDeclNode? in
      guard case .opDecl(let node) = symbol, node.declKind == declKind else { return nil }
      return node
    }.reversed())
}

func getDeclarations(_ module: ModuleNode, _ declKind: Int) -> [OpDeclNode] {
  if declKind == constantDeclKind {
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

// Views of the node unions: TypeScript reads a shared field or widens a union without a conversion.

extension SymbolNode {
  var fields: LevelFields? {
    switch self {
    case .formalParam(let node): return node.fields
    case .opDecl(let node): return node.fields
    case .opDef(let node): return node.fields
    case .thmOrAssumpDef(let node): return node.fields
    case .module: return nil
    }
  }

  var location: SanyLocation? {
    switch self {
    case .formalParam(let node): return node.location
    case .opDecl(let node): return node.location
    case .opDef(let node): return node.location
    case .thmOrAssumpDef(let node): return node.location
    case .module(let node): return node.location
    }
  }

  var id: Int {
    switch self {
    case .formalParam(let node): return node.fields.id
    case .opDecl(let node): return node.fields.id
    case .opDef(let node): return node.fields.id
    case .thmOrAssumpDef(let node): return node.fields.id
    case .module(let node): return node.id
    }
  }

  var object: AnyObject {
    switch self {
    case .formalParam(let node): return node
    case .opDecl(let node): return node
    case .opDef(let node): return node
    case .thmOrAssumpDef(let node): return node
    case .module(let node): return node
    }
  }

  var asLevelOrSymbolNode: LevelOrSymbolNode {
    switch self {
    case .formalParam(let node): return .formalParam(node)
    case .opDecl(let node): return .opDecl(node)
    case .opDef(let node): return .opDef(node)
    case .thmOrAssumpDef(let node): return .thmOrAssumpDef(node)
    case .module(let node): return .module(node)
    }
  }

  var asSemanticNode: SemanticNode {
    switch self {
    case .formalParam(let node): return .formalParam(node)
    case .opDecl(let node): return .opDecl(node)
    case .opDef(let node): return .opDef(node)
    case .thmOrAssumpDef(let node): return .thmOrAssumpDef(node)
    case .module(let node): return .module(node)
    }
  }
}

extension LevelOrSymbolNode {
  var fields: LevelFields? {
    switch self {
    case .opAppl(let node): return node.fields
    case .numeral(let node): return node.fields
    case .string(let node): return node.fields
    case .decimal(let node): return node.fields
    case .letIn(let node): return node.fields
    case .label(let node): return node.fields
    case .at(let node): return node.fields
    case .substIn(let node): return node.fields
    case .apSubstIn(let node): return node.fields
    case .opArg(let node): return node.fields
    case .assumeProve(let node): return node.fields
    case .newSymb(let node): return node.fields
    case .formalParam(let node): return node.fields
    case .opDecl(let node): return node.fields
    case .opDef(let node): return node.fields
    case .thmOrAssumpDef(let node): return node.fields
    case .module: return nil
    }
  }

  var location: SanyLocation? {
    switch self {
    case .opAppl(let node): return node.location
    case .numeral(let node): return node.location
    case .string(let node): return node.location
    case .decimal(let node): return node.location
    case .letIn(let node): return node.location
    case .label(let node): return node.location
    case .at(let node): return node.location
    case .substIn(let node): return node.location
    case .apSubstIn(let node): return node.location
    case .opArg(let node): return node.location
    case .assumeProve(let node): return node.location
    case .newSymb(let node): return node.location
    case .formalParam(let node): return node.location
    case .opDecl(let node): return node.location
    case .opDef(let node): return node.location
    case .thmOrAssumpDef(let node): return node.location
    case .module(let node): return node.location
    }
  }

  var id: Int {
    switch self {
    case .opAppl(let node): return node.fields.id
    case .numeral(let node): return node.fields.id
    case .string(let node): return node.fields.id
    case .decimal(let node): return node.fields.id
    case .letIn(let node): return node.fields.id
    case .label(let node): return node.fields.id
    case .at(let node): return node.fields.id
    case .substIn(let node): return node.fields.id
    case .apSubstIn(let node): return node.fields.id
    case .opArg(let node): return node.fields.id
    case .assumeProve(let node): return node.fields.id
    case .newSymb(let node): return node.fields.id
    case .formalParam(let node): return node.fields.id
    case .opDecl(let node): return node.fields.id
    case .opDef(let node): return node.fields.id
    case .thmOrAssumpDef(let node): return node.fields.id
    case .module(let node): return node.id
    }
  }

  var object: AnyObject {
    switch self {
    case .opAppl(let node): return node
    case .numeral(let node): return node
    case .string(let node): return node
    case .decimal(let node): return node
    case .letIn(let node): return node
    case .label(let node): return node
    case .at(let node): return node
    case .substIn(let node): return node
    case .apSubstIn(let node): return node
    case .opArg(let node): return node
    case .assumeProve(let node): return node
    case .newSymb(let node): return node
    case .formalParam(let node): return node
    case .opDecl(let node): return node
    case .opDef(let node): return node
    case .thmOrAssumpDef(let node): return node
    case .module(let node): return node
    }
  }
}

extension AnyDefNode {
  var fields: LevelFields {
    switch self {
    case .opDef(let node): return node.fields
    case .thmOrAssumpDef(let node): return node.fields
    }
  }

  var location: SanyLocation {
    switch self {
    case .opDef(let node): return node.location
    case .thmOrAssumpDef(let node): return node.location
    }
  }

  var id: Int {
    switch self {
    case .opDef(let node): return node.fields.id
    case .thmOrAssumpDef(let node): return node.fields.id
    }
  }

  var object: AnyObject {
    switch self {
    case .opDef(let node): return node
    case .thmOrAssumpDef(let node): return node
    }
  }

  var asSymbolNode: SymbolNode {
    switch self {
    case .opDef(let node): return .opDef(node)
    case .thmOrAssumpDef(let node): return .thmOrAssumpDef(node)
    }
  }

  var asProofDefNode: ProofDefNode {
    switch self {
    case .opDef(let node): return .opDef(node)
    case .thmOrAssumpDef(let node): return .thmOrAssumpDef(node)
    }
  }

  var asSemanticNode: SemanticNode {
    switch self {
    case .opDef(let node): return .opDef(node)
    case .thmOrAssumpDef(let node): return .thmOrAssumpDef(node)
    }
  }
}

extension FactNode {
  var fields: LevelFields? {
    switch self {
    case .opAppl(let node): return node.fields
    case .numeral(let node): return node.fields
    case .string(let node): return node.fields
    case .decimal(let node): return node.fields
    case .letIn(let node): return node.fields
    case .label(let node): return node.fields
    case .at(let node): return node.fields
    case .substIn(let node): return node.fields
    case .apSubstIn(let node): return node.fields
    case .opArg(let node): return node.fields
    case .assumeProve(let node): return node.fields
    case .newSymb(let node): return node.fields
    case .module: return nil
    case .opDef(let node): return node.fields
    }
  }

  var location: SanyLocation {
    switch self {
    case .opAppl(let node): return node.location
    case .numeral(let node): return node.location
    case .string(let node): return node.location
    case .decimal(let node): return node.location
    case .letIn(let node): return node.location
    case .label(let node): return node.location
    case .at(let node): return node.location
    case .substIn(let node): return node.location
    case .apSubstIn(let node): return node.location
    case .opArg(let node): return node.location
    case .assumeProve(let node): return node.location
    case .newSymb(let node): return node.location
    case .module(let node): return node.location
    case .opDef(let node): return node.location
    }
  }

  var id: Int {
    switch self {
    case .opAppl(let node): return node.fields.id
    case .numeral(let node): return node.fields.id
    case .string(let node): return node.fields.id
    case .decimal(let node): return node.fields.id
    case .letIn(let node): return node.fields.id
    case .label(let node): return node.fields.id
    case .at(let node): return node.fields.id
    case .substIn(let node): return node.fields.id
    case .apSubstIn(let node): return node.fields.id
    case .opArg(let node): return node.fields.id
    case .assumeProve(let node): return node.fields.id
    case .newSymb(let node): return node.fields.id
    case .module(let node): return node.id
    case .opDef(let node): return node.fields.id
    }
  }

  var object: AnyObject {
    switch self {
    case .opAppl(let node): return node
    case .numeral(let node): return node
    case .string(let node): return node
    case .decimal(let node): return node
    case .letIn(let node): return node
    case .label(let node): return node
    case .at(let node): return node
    case .substIn(let node): return node
    case .apSubstIn(let node): return node
    case .opArg(let node): return node
    case .assumeProve(let node): return node
    case .newSymb(let node): return node
    case .module(let node): return node
    case .opDef(let node): return node
    }
  }

  var asSemanticNode: SemanticNode {
    switch self {
    case .opAppl(let node): return .opAppl(node)
    case .numeral(let node): return .numeral(node)
    case .string(let node): return .string(node)
    case .decimal(let node): return .decimal(node)
    case .letIn(let node): return .letIn(node)
    case .label(let node): return .label(node)
    case .at(let node): return .at(node)
    case .substIn(let node): return .substIn(node)
    case .apSubstIn(let node): return .apSubstIn(node)
    case .opArg(let node): return .opArg(node)
    case .assumeProve(let node): return .assumeProve(node)
    case .newSymb(let node): return .newSymb(node)
    case .module(let node): return .module(node)
    case .opDef(let node): return .opDef(node)
    }
  }
}

extension ProofDefNode {
  var fields: LevelFields? {
    switch self {
    case .opDef(let node): return node.fields
    case .thmOrAssumpDef(let node): return node.fields
    case .module: return nil
    }
  }

  var location: SanyLocation {
    switch self {
    case .opDef(let node): return node.location
    case .thmOrAssumpDef(let node): return node.location
    case .module(let node): return node.location
    }
  }

  var id: Int {
    switch self {
    case .opDef(let node): return node.fields.id
    case .thmOrAssumpDef(let node): return node.fields.id
    case .module(let node): return node.id
    }
  }

  var object: AnyObject {
    switch self {
    case .opDef(let node): return node
    case .thmOrAssumpDef(let node): return node
    case .module(let node): return node
    }
  }

  var asSemanticNode: SemanticNode {
    switch self {
    case .opDef(let node): return .opDef(node)
    case .thmOrAssumpDef(let node): return .thmOrAssumpDef(node)
    case .module(let node): return .module(node)
    }
  }
}

extension ProofStepNode {
  var fields: LevelFields {
    switch self {
    case .theorem(let node): return node.fields
    case .defStep(let node): return node.fields
    case .useOrHide(let node): return node.fields
    case .instance(let node): return node.fields
    }
  }

  var location: SanyLocation {
    switch self {
    case .theorem(let node): return node.location
    case .defStep(let node): return node.location
    case .useOrHide(let node): return node.location
    case .instance(let node): return node.location
    }
  }

  var id: Int {
    switch self {
    case .theorem(let node): return node.fields.id
    case .defStep(let node): return node.fields.id
    case .useOrHide(let node): return node.fields.id
    case .instance(let node): return node.fields.id
    }
  }

  var object: AnyObject {
    switch self {
    case .theorem(let node): return node
    case .defStep(let node): return node
    case .useOrHide(let node): return node
    case .instance(let node): return node
    }
  }

  var asSemanticNode: SemanticNode {
    switch self {
    case .theorem(let node): return .theorem(node)
    case .defStep(let node): return .defStep(node)
    case .useOrHide(let node): return .useOrHide(node)
    case .instance(let node): return .instance(node)
    }
  }
}

extension ProofNode {
  var fields: LevelFields {
    switch self {
    case .leafProof(let node): return node.fields
    case .nonLeafProof(let node): return node.fields
    }
  }

  var location: SanyLocation {
    switch self {
    case .leafProof(let node): return node.location
    case .nonLeafProof(let node): return node.location
    }
  }

  var id: Int {
    switch self {
    case .leafProof(let node): return node.fields.id
    case .nonLeafProof(let node): return node.fields.id
    }
  }

  var object: AnyObject {
    switch self {
    case .leafProof(let node): return node
    case .nonLeafProof(let node): return node
    }
  }

  var asProofPartNode: ProofPartNode {
    switch self {
    case .leafProof(let node): return .leafProof(node)
    case .nonLeafProof(let node): return .nonLeafProof(node)
    }
  }

  var asSemanticNode: SemanticNode {
    switch self {
    case .leafProof(let node): return .leafProof(node)
    case .nonLeafProof(let node): return .nonLeafProof(node)
    }
  }
}

extension ExprNode {
  var fields: LevelFields {
    switch self {
    case .opAppl(let node): return node.fields
    case .numeral(let node): return node.fields
    case .string(let node): return node.fields
    case .decimal(let node): return node.fields
    case .letIn(let node): return node.fields
    case .label(let node): return node.fields
    case .at(let node): return node.fields
    case .substIn(let node): return node.fields
    case .apSubstIn(let node): return node.fields
    }
  }

  var location: SanyLocation {
    switch self {
    case .opAppl(let node): return node.location
    case .numeral(let node): return node.location
    case .string(let node): return node.location
    case .decimal(let node): return node.location
    case .letIn(let node): return node.location
    case .label(let node): return node.location
    case .at(let node): return node.location
    case .substIn(let node): return node.location
    case .apSubstIn(let node): return node.location
    }
  }

  var id: Int {
    switch self {
    case .opAppl(let node): return node.fields.id
    case .numeral(let node): return node.fields.id
    case .string(let node): return node.fields.id
    case .decimal(let node): return node.fields.id
    case .letIn(let node): return node.fields.id
    case .label(let node): return node.fields.id
    case .at(let node): return node.fields.id
    case .substIn(let node): return node.fields.id
    case .apSubstIn(let node): return node.fields.id
    }
  }

  var object: AnyObject {
    switch self {
    case .opAppl(let node): return node
    case .numeral(let node): return node
    case .string(let node): return node
    case .decimal(let node): return node
    case .letIn(let node): return node
    case .label(let node): return node
    case .at(let node): return node
    case .substIn(let node): return node
    case .apSubstIn(let node): return node
    }
  }

  var asExprOrOpArgNode: ExprOrOpArgNode {
    switch self {
    case .opAppl(let node): return .opAppl(node)
    case .numeral(let node): return .numeral(node)
    case .string(let node): return .string(node)
    case .decimal(let node): return .decimal(node)
    case .letIn(let node): return .letIn(node)
    case .label(let node): return .label(node)
    case .at(let node): return .at(node)
    case .substIn(let node): return .substIn(node)
    case .apSubstIn(let node): return .apSubstIn(node)
    }
  }

  var asLevelNode: LevelNode {
    switch self {
    case .opAppl(let node): return .opAppl(node)
    case .numeral(let node): return .numeral(node)
    case .string(let node): return .string(node)
    case .decimal(let node): return .decimal(node)
    case .letIn(let node): return .letIn(node)
    case .label(let node): return .label(node)
    case .at(let node): return .at(node)
    case .substIn(let node): return .substIn(node)
    case .apSubstIn(let node): return .apSubstIn(node)
    }
  }

  var asSemanticNode: SemanticNode {
    switch self {
    case .opAppl(let node): return .opAppl(node)
    case .numeral(let node): return .numeral(node)
    case .string(let node): return .string(node)
    case .decimal(let node): return .decimal(node)
    case .letIn(let node): return .letIn(node)
    case .label(let node): return .label(node)
    case .at(let node): return .at(node)
    case .substIn(let node): return .substIn(node)
    case .apSubstIn(let node): return .apSubstIn(node)
    }
  }

  var asLevelOrSymbolNode: LevelOrSymbolNode {
    switch self {
    case .opAppl(let node): return .opAppl(node)
    case .numeral(let node): return .numeral(node)
    case .string(let node): return .string(node)
    case .decimal(let node): return .decimal(node)
    case .letIn(let node): return .letIn(node)
    case .label(let node): return .label(node)
    case .at(let node): return .at(node)
    case .substIn(let node): return .substIn(node)
    case .apSubstIn(let node): return .apSubstIn(node)
    }
  }
}

extension ExprOrOpArgNode {
  var fields: LevelFields {
    switch self {
    case .opAppl(let node): return node.fields
    case .numeral(let node): return node.fields
    case .string(let node): return node.fields
    case .decimal(let node): return node.fields
    case .letIn(let node): return node.fields
    case .label(let node): return node.fields
    case .at(let node): return node.fields
    case .substIn(let node): return node.fields
    case .apSubstIn(let node): return node.fields
    case .opArg(let node): return node.fields
    }
  }

  var location: SanyLocation {
    switch self {
    case .opAppl(let node): return node.location
    case .numeral(let node): return node.location
    case .string(let node): return node.location
    case .decimal(let node): return node.location
    case .letIn(let node): return node.location
    case .label(let node): return node.location
    case .at(let node): return node.location
    case .substIn(let node): return node.location
    case .apSubstIn(let node): return node.location
    case .opArg(let node): return node.location
    }
  }

  var id: Int {
    switch self {
    case .opAppl(let node): return node.fields.id
    case .numeral(let node): return node.fields.id
    case .string(let node): return node.fields.id
    case .decimal(let node): return node.fields.id
    case .letIn(let node): return node.fields.id
    case .label(let node): return node.fields.id
    case .at(let node): return node.fields.id
    case .substIn(let node): return node.fields.id
    case .apSubstIn(let node): return node.fields.id
    case .opArg(let node): return node.fields.id
    }
  }

  var object: AnyObject {
    switch self {
    case .opAppl(let node): return node
    case .numeral(let node): return node
    case .string(let node): return node
    case .decimal(let node): return node
    case .letIn(let node): return node
    case .label(let node): return node
    case .at(let node): return node
    case .substIn(let node): return node
    case .apSubstIn(let node): return node
    case .opArg(let node): return node
    }
  }

  var asLevelNode: LevelNode {
    switch self {
    case .opAppl(let node): return .opAppl(node)
    case .numeral(let node): return .numeral(node)
    case .string(let node): return .string(node)
    case .decimal(let node): return .decimal(node)
    case .letIn(let node): return .letIn(node)
    case .label(let node): return .label(node)
    case .at(let node): return .at(node)
    case .substIn(let node): return .substIn(node)
    case .apSubstIn(let node): return .apSubstIn(node)
    case .opArg(let node): return .opArg(node)
    }
  }

  var asSemanticNode: SemanticNode {
    switch self {
    case .opAppl(let node): return .opAppl(node)
    case .numeral(let node): return .numeral(node)
    case .string(let node): return .string(node)
    case .decimal(let node): return .decimal(node)
    case .letIn(let node): return .letIn(node)
    case .label(let node): return .label(node)
    case .at(let node): return .at(node)
    case .substIn(let node): return .substIn(node)
    case .apSubstIn(let node): return .apSubstIn(node)
    case .opArg(let node): return .opArg(node)
    }
  }

  var asLevelOrSymbolNode: LevelOrSymbolNode {
    switch self {
    case .opAppl(let node): return .opAppl(node)
    case .numeral(let node): return .numeral(node)
    case .string(let node): return .string(node)
    case .decimal(let node): return .decimal(node)
    case .letIn(let node): return .letIn(node)
    case .label(let node): return .label(node)
    case .at(let node): return .at(node)
    case .substIn(let node): return .substIn(node)
    case .apSubstIn(let node): return .apSubstIn(node)
    case .opArg(let node): return .opArg(node)
    }
  }
}

extension LevelNode {
  var fields: LevelFields {
    switch self {
    case .opAppl(let node): return node.fields
    case .numeral(let node): return node.fields
    case .string(let node): return node.fields
    case .decimal(let node): return node.fields
    case .letIn(let node): return node.fields
    case .label(let node): return node.fields
    case .at(let node): return node.fields
    case .substIn(let node): return node.fields
    case .apSubstIn(let node): return node.fields
    case .opArg(let node): return node.fields
    case .assumeProve(let node): return node.fields
    case .newSymb(let node): return node.fields
    }
  }

  var location: SanyLocation {
    switch self {
    case .opAppl(let node): return node.location
    case .numeral(let node): return node.location
    case .string(let node): return node.location
    case .decimal(let node): return node.location
    case .letIn(let node): return node.location
    case .label(let node): return node.location
    case .at(let node): return node.location
    case .substIn(let node): return node.location
    case .apSubstIn(let node): return node.location
    case .opArg(let node): return node.location
    case .assumeProve(let node): return node.location
    case .newSymb(let node): return node.location
    }
  }

  var id: Int {
    switch self {
    case .opAppl(let node): return node.fields.id
    case .numeral(let node): return node.fields.id
    case .string(let node): return node.fields.id
    case .decimal(let node): return node.fields.id
    case .letIn(let node): return node.fields.id
    case .label(let node): return node.fields.id
    case .at(let node): return node.fields.id
    case .substIn(let node): return node.fields.id
    case .apSubstIn(let node): return node.fields.id
    case .opArg(let node): return node.fields.id
    case .assumeProve(let node): return node.fields.id
    case .newSymb(let node): return node.fields.id
    }
  }

  var object: AnyObject {
    switch self {
    case .opAppl(let node): return node
    case .numeral(let node): return node
    case .string(let node): return node
    case .decimal(let node): return node
    case .letIn(let node): return node
    case .label(let node): return node
    case .at(let node): return node
    case .substIn(let node): return node
    case .apSubstIn(let node): return node
    case .opArg(let node): return node
    case .assumeProve(let node): return node
    case .newSymb(let node): return node
    }
  }

  var asLevelOrSymbolNode: LevelOrSymbolNode {
    switch self {
    case .opAppl(let node): return .opAppl(node)
    case .numeral(let node): return .numeral(node)
    case .string(let node): return .string(node)
    case .decimal(let node): return .decimal(node)
    case .letIn(let node): return .letIn(node)
    case .label(let node): return .label(node)
    case .at(let node): return .at(node)
    case .substIn(let node): return .substIn(node)
    case .apSubstIn(let node): return .apSubstIn(node)
    case .opArg(let node): return .opArg(node)
    case .assumeProve(let node): return .assumeProve(node)
    case .newSymb(let node): return .newSymb(node)
    }
  }

  var asFactNode: FactNode {
    switch self {
    case .opAppl(let node): return .opAppl(node)
    case .numeral(let node): return .numeral(node)
    case .string(let node): return .string(node)
    case .decimal(let node): return .decimal(node)
    case .letIn(let node): return .letIn(node)
    case .label(let node): return .label(node)
    case .at(let node): return .at(node)
    case .substIn(let node): return .substIn(node)
    case .apSubstIn(let node): return .apSubstIn(node)
    case .opArg(let node): return .opArg(node)
    case .assumeProve(let node): return .assumeProve(node)
    case .newSymb(let node): return .newSymb(node)
    }
  }

  var asSemanticNode: SemanticNode {
    switch self {
    case .opAppl(let node): return .opAppl(node)
    case .numeral(let node): return .numeral(node)
    case .string(let node): return .string(node)
    case .decimal(let node): return .decimal(node)
    case .letIn(let node): return .letIn(node)
    case .label(let node): return .label(node)
    case .at(let node): return .at(node)
    case .substIn(let node): return .substIn(node)
    case .apSubstIn(let node): return .apSubstIn(node)
    case .opArg(let node): return .opArg(node)
    case .assumeProve(let node): return .assumeProve(node)
    case .newSymb(let node): return .newSymb(node)
    }
  }
}

extension ProofPartNode {
  var fields: LevelFields {
    switch self {
    case .leafProof(let node): return node.fields
    case .nonLeafProof(let node): return node.fields
    case .defStep(let node): return node.fields
    }
  }

  var location: SanyLocation {
    switch self {
    case .leafProof(let node): return node.location
    case .nonLeafProof(let node): return node.location
    case .defStep(let node): return node.location
    }
  }

  var id: Int {
    switch self {
    case .leafProof(let node): return node.fields.id
    case .nonLeafProof(let node): return node.fields.id
    case .defStep(let node): return node.fields.id
    }
  }

  var object: AnyObject {
    switch self {
    case .leafProof(let node): return node
    case .nonLeafProof(let node): return node
    case .defStep(let node): return node
    }
  }

  var asSemanticNode: SemanticNode {
    switch self {
    case .leafProof(let node): return .leafProof(node)
    case .nonLeafProof(let node): return .nonLeafProof(node)
    case .defStep(let node): return .defStep(node)
    }
  }
}

extension TopLevelNode {
  var fields: LevelFields {
    switch self {
    case .instance(let node): return node.fields
    case .assume(let node): return node.fields
    case .theorem(let node): return node.fields
    case .useOrHide(let node): return node.fields
    }
  }

  var location: SanyLocation {
    switch self {
    case .instance(let node): return node.location
    case .assume(let node): return node.location
    case .theorem(let node): return node.location
    case .useOrHide(let node): return node.location
    }
  }

  var id: Int {
    switch self {
    case .instance(let node): return node.fields.id
    case .assume(let node): return node.fields.id
    case .theorem(let node): return node.fields.id
    case .useOrHide(let node): return node.fields.id
    }
  }

  var object: AnyObject {
    switch self {
    case .instance(let node): return node
    case .assume(let node): return node
    case .theorem(let node): return node
    case .useOrHide(let node): return node
    }
  }

  var asSemanticNode: SemanticNode {
    switch self {
    case .instance(let node): return .instance(node)
    case .assume(let node): return .assume(node)
    case .theorem(let node): return .theorem(node)
    case .useOrHide(let node): return .useOrHide(node)
    }
  }
}

extension SemanticNode {
  var fields: LevelFields? {
    switch self {
    case .formalParam(let node): return node.fields
    case .opDecl(let node): return node.fields
    case .opDef(let node): return node.fields
    case .thmOrAssumpDef(let node): return node.fields
    case .module: return nil
    case .opAppl(let node): return node.fields
    case .numeral(let node): return node.fields
    case .string(let node): return node.fields
    case .decimal(let node): return node.fields
    case .letIn(let node): return node.fields
    case .label(let node): return node.fields
    case .at(let node): return node.fields
    case .substIn(let node): return node.fields
    case .apSubstIn(let node): return node.fields
    case .opArg(let node): return node.fields
    case .assumeProve(let node): return node.fields
    case .newSymb(let node): return node.fields
    case .instance(let node): return node.fields
    case .assume(let node): return node.fields
    case .theorem(let node): return node.fields
    case .useOrHide(let node): return node.fields
    case .leafProof(let node): return node.fields
    case .nonLeafProof(let node): return node.fields
    case .defStep(let node): return node.fields
    }
  }

  var location: SanyLocation? {
    switch self {
    case .formalParam(let node): return node.location
    case .opDecl(let node): return node.location
    case .opDef(let node): return node.location
    case .thmOrAssumpDef(let node): return node.location
    case .module(let node): return node.location
    case .opAppl(let node): return node.location
    case .numeral(let node): return node.location
    case .string(let node): return node.location
    case .decimal(let node): return node.location
    case .letIn(let node): return node.location
    case .label(let node): return node.location
    case .at(let node): return node.location
    case .substIn(let node): return node.location
    case .apSubstIn(let node): return node.location
    case .opArg(let node): return node.location
    case .assumeProve(let node): return node.location
    case .newSymb(let node): return node.location
    case .instance(let node): return node.location
    case .assume(let node): return node.location
    case .theorem(let node): return node.location
    case .useOrHide(let node): return node.location
    case .leafProof(let node): return node.location
    case .nonLeafProof(let node): return node.location
    case .defStep(let node): return node.location
    }
  }

  var id: Int {
    switch self {
    case .formalParam(let node): return node.fields.id
    case .opDecl(let node): return node.fields.id
    case .opDef(let node): return node.fields.id
    case .thmOrAssumpDef(let node): return node.fields.id
    case .module(let node): return node.id
    case .opAppl(let node): return node.fields.id
    case .numeral(let node): return node.fields.id
    case .string(let node): return node.fields.id
    case .decimal(let node): return node.fields.id
    case .letIn(let node): return node.fields.id
    case .label(let node): return node.fields.id
    case .at(let node): return node.fields.id
    case .substIn(let node): return node.fields.id
    case .apSubstIn(let node): return node.fields.id
    case .opArg(let node): return node.fields.id
    case .assumeProve(let node): return node.fields.id
    case .newSymb(let node): return node.fields.id
    case .instance(let node): return node.fields.id
    case .assume(let node): return node.fields.id
    case .theorem(let node): return node.fields.id
    case .useOrHide(let node): return node.fields.id
    case .leafProof(let node): return node.fields.id
    case .nonLeafProof(let node): return node.fields.id
    case .defStep(let node): return node.fields.id
    }
  }

  var object: AnyObject {
    switch self {
    case .formalParam(let node): return node
    case .opDecl(let node): return node
    case .opDef(let node): return node
    case .thmOrAssumpDef(let node): return node
    case .module(let node): return node
    case .opAppl(let node): return node
    case .numeral(let node): return node
    case .string(let node): return node
    case .decimal(let node): return node
    case .letIn(let node): return node
    case .label(let node): return node
    case .at(let node): return node
    case .substIn(let node): return node
    case .apSubstIn(let node): return node
    case .opArg(let node): return node
    case .assumeProve(let node): return node
    case .newSymb(let node): return node
    case .instance(let node): return node
    case .assume(let node): return node
    case .theorem(let node): return node
    case .useOrHide(let node): return node
    case .leafProof(let node): return node
    case .nonLeafProof(let node): return node
    case .defStep(let node): return node
    }
  }
}
