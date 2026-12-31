/// tla-ts src/levels.ts, lines 54-250, 383-394 and 967-978: the types, the constants and the state

/// JavaScript's Set: shared by reference, and its items keep the order in which they came.
final class OrderedSet<Item: Hashable>: Sequence {
  private(set) var items: [Item] = []
  private var positions: [Item: Int] = [:]

  init() {}

  init<Items: Sequence>(_ items: Items) where Items.Element == Item {
    for item in items { add(item) }
  }

  var size: Int { items.count }

  func has(_ item: Item) -> Bool { positions[item] != nil }

  func add(_ item: Item) {
    if positions[item] != nil { return }
    positions[item] = items.count
    items.append(item)
  }

  func delete(_ item: Item) {
    guard let position = positions.removeValue(forKey: item) else { return }
    items.remove(at: position)
    for index in position..<items.count { positions[items[index]] = index }
  }

  func makeIterator() -> IndexingIterator<[Item]> { items.makeIterator() }
}

struct RequiredLeibnizArg {
  var param: String
  var position: Int
  var module: String
  var constant: String
}

struct ArgumentParam {
  let `operator`: String
  let index: Int
  let param: String
}

typealias ArgumentParams = OrderedMap<String, ArgumentParam>

class LevelData {
  final var level: Int
  final var isCorrect: Bool
  final var params: OrderedSet<String>
  final var constraints: OrderedMap<String, Int>
  final var argConstraints: OrderedMap<String, Int>
  final var argParams: ArgumentParams
  final var allParams: OrderedSet<String>
  final var nonLeibnizParams: OrderedSet<String>
  final var appliedParams: OrderedSet<String>?
  final var requiredLeibnizArgs: OrderedMap<String, RequiredLeibnizArg>

  init(
    level: Int, isCorrect: Bool, params: OrderedSet<String>,
    constraints: OrderedMap<String, Int>, argConstraints: OrderedMap<String, Int>,
    argParams: ArgumentParams, allParams: OrderedSet<String>,
    nonLeibnizParams: OrderedSet<String>, appliedParams: OrderedSet<String>?,
    requiredLeibnizArgs: OrderedMap<String, RequiredLeibnizArg>
  ) {
    self.level = level
    self.isCorrect = isCorrect
    self.params = params
    self.constraints = constraints
    self.argConstraints = argConstraints
    self.argParams = argParams
    self.allParams = allParams
    self.nonLeibnizParams = nonLeibnizParams
    self.appliedParams = appliedParams
    self.requiredLeibnizArgs = requiredLeibnizArgs
  }

  /// `{ ...data, isCorrect }`; the sets and maps stay shared.
  final func with(isCorrect: Bool) -> LevelData {
    LevelData(
      level: level, isCorrect: isCorrect, params: params, constraints: constraints,
      argConstraints: argConstraints, argParams: argParams, allParams: allParams,
      nonLeibnizParams: nonLeibnizParams, appliedParams: appliedParams,
      requiredLeibnizArgs: requiredLeibnizArgs)
  }
}

final class OperatorLevels: LevelData {
  var name: String
  var formals: [OperatorParam]
  var maxLevels: [Int]
  var weights: [Int]
  var minMaxLevels: [[Int]]
  var conditions: OrderedSet<String>
  var nonLeibniz: OrderedSet<Int>

  /// `{ ...data, name, formals, ... }`; the sets and maps of data stay shared.
  init(
    _ data: LevelData, name: String, formals: [OperatorParam], maxLevels: [Int], weights: [Int],
    minMaxLevels: [[Int]], conditions: OrderedSet<String>, nonLeibniz: OrderedSet<Int>
  ) {
    self.name = name
    self.formals = formals
    self.maxLevels = maxLevels
    self.weights = weights
    self.minMaxLevels = minMaxLevels
    self.conditions = conditions
    self.nonLeibniz = nonLeibniz
    super.init(
      level: data.level, isCorrect: data.isCorrect, params: data.params,
      constraints: data.constraints, argConstraints: data.argConstraints,
      argParams: data.argParams, allParams: data.allParams,
      nonLeibnizParams: data.nonLeibnizParams, appliedParams: data.appliedParams,
      requiredLeibnizArgs: data.requiredLeibnizArgs)
  }

  /// `{ ...levels }`; the sets and maps stay shared.
  func copy() -> OperatorLevels {
    OperatorLevels(
      self, name: name, formals: formals, maxLevels: maxLevels, weights: weights,
      minMaxLevels: minMaxLevels, conditions: conditions, nonLeibniz: nonLeibniz)
  }
}

class InstanceSubstitutes {
  final let params: [OperatorParam]
  final let substitutions: OrderedMap<String, Expression>

  init(params: [OperatorParam], substitutions: OrderedMap<String, Expression>) {
    self.params = params
    self.substitutions = substitutions
  }
}

final class InstanceCopy: InstanceSubstitutes {
  let source: Definition
  let module: String

  init(
    params: [OperatorParam], substitutions: OrderedMap<String, Expression>, source: Definition,
    module: String
  ) {
    self.source = source
    self.module = module
    super.init(params: params, substitutions: substitutions)
  }
}

struct ModuleLevels {
  let isConstant: Bool
  let constants: OrderedMap<String, Int>
  let variables: OrderedSet<String>
  let constraints: OrderedMap<String, Int>
  let argConstraints: OrderedMap<String, Int>
  let argParams: ArgumentParams
}

struct InstancedDefinition {
  let levels: ModuleLevels
  let source: OperatorLevels
}

struct SubstitutedSource {
  let constraints: [(key: String, value: Int)]
  let argConstraints: [(key: String, value: Int)]
  let argParams: [ArgumentParam]
}

struct SubstitutedBody {
  let level: Int
  let isCorrect: Bool
  let params: [String]
  let allParams: OrderedSet<String>
  let nonLeibnizParams: OrderedSet<String>
  let appliedParams: OrderedSet<String>?
  let requiredLeibnizArgs: [RequiredLeibnizArg]
  let source: SubstitutedSource
}

struct Instanced {
  let definition: Definition
  let copy: InstanceCopy
  let params: [String]
}

struct FoundOriginal {
  let expression: Expression
  let scope: LevelScope
  let instanced: Instanced?
}

enum SubstitutesCheck { case definition, theorem, instance }

final class LetInstance: InstanceSubstitutes {
  let copies: OrderedMap<String, InstanceCopy>
  let getArgParams: () throws -> ArgumentParams
  let getSubstitutionNames: () -> [String]
  let substitutesCheck: SubstitutesCheck

  init(
    params: [OperatorParam], substitutions: OrderedMap<String, Expression>,
    copies: OrderedMap<String, InstanceCopy>, getArgParams: @escaping () throws -> ArgumentParams,
    getSubstitutionNames: @escaping () -> [String], substitutesCheck: SubstitutesCheck
  ) {
    self.copies = copies
    self.getArgParams = getArgParams
    self.getSubstitutionNames = getSubstitutionNames
    self.substitutesCheck = substitutesCheck
    super.init(params: params, substitutions: substitutions)
  }
}

struct InstanceLevels {
  let getCopy: (_ definition: Definition) -> InstanceCopy?
  let getSelectedDefinition: (_ expression: Expression) -> SelectedDefinition?
  let getOriginalName: (_ name: String) -> String?
  let getLetInstance: (_ instance: Instance) throws -> LetInstance?
  let getInstanced: (_ copy: InstanceCopy) throws -> InstancedDefinition
  let getOriginal: (_ copy: InstanceCopy, _ target: Expression) throws -> LevelData
  let checkInstantiation:
    (_ instance: Instance, _ instancer: String, _ scope: LevelScope) throws -> [SanyError]
  let getInstanceDefinitions: (_ instance: Instance) throws -> [Definition]
  let getSubstitutes: (_ instance: Instance) throws -> InstanceSubstitutes?
  let getModuleLevels: (_ module: String) throws -> ModuleLevels
}

struct LevelContext {
  var module: String? = nil
  let constants: OrderedMap<String, Int>
  let variables: OrderedSet<String>
  let getDefinition: (_ name: String) -> Definition?
  var getQualifiedName: ((_ name: String) -> String?)? = nil
  var getPreparedLevels: ((_ name: String) throws -> OperatorLevels?)? = nil
  let instances: InstanceLevels
  let recursiveSections: WeakMap<Definition, SectionMembers>
  /// SANY keeps each node's first level check, though a label checked again, here or in a module it sees, is level-correct.
  var checkedNodes: WeakMap<Expression, Bool>? = nil
  var goalSelections: WeakMap<Expression, Expression>? = nil
  /// Keyed by the Expression or AssumeProve.
  var statementLevels: WeakMap<AnyObject, LevelData>? = nil
}

struct InstanceLevelCheck {
  let location: SourceLocation
  let check: () throws -> [SanyError]
  let substitutes: InstanceSubstitutes
  let substitutesCheck: SubstitutesCheck
}

enum ScopeEntryKind { case formal, letIn, exceptAt }

/// Two entries are the same only when they are the same object.
final class ScopeEntry {
  let kind: ScopeEntryKind
  var arity = 0
  var level = 0
  var binder: AnyObject?
  var definition: Definition?
  var scope: LevelScope?
  var operands: [Operand] = []

  /// `{ kind: "Formal", arity, level, binder }`
  init(arity: Int, level: Int, binder: AnyObject? = nil) {
    kind = .formal
    self.arity = arity
    self.level = level
    self.binder = binder
  }

  /// `{ kind: "Let", definition, scope }`
  init(definition: Definition, scope: LevelScope) {
    kind = .letIn
    self.definition = definition
    self.scope = scope
  }

  /// `{ kind: "ExceptAt", operands, count: operands.length }`
  init(operands: [Operand]) {
    kind = .exceptAt
    self.operands = operands
  }
}

let exceptAt = "@"

enum ConstantLocalKind { case formal, bound, letIn, pending }

struct ConstantLocal {
  let kind: ConstantLocalKind
  let name: String
  var bit = 0
  var params = 0
  var applied: Int? = nil
  var allParams: OrderedSet<String>? = nil
  var nonLeibnizParams: OrderedSet<String>? = nil
}

let maximumConstantNames = 30

typealias LevelScope = OrderedMap<String, ScopeEntry>

enum Resolved {
  case declared(name: String, level: Int, arity: Int)
  case defined(OperatorLevels)
  case unknown(name: String)
}

struct SectionMember {
  let definition: Definition
  let scope: LevelScope
  let isRechecked: Bool
}

/// The members of one section, shared by reference.
final class SectionMembers {
  var items: [SectionMember] = []
}

struct RecursiveSection {
  let location: SourceLocation
  let members: SectionMembers
}

enum ScopeFrame {
  case definition(Definition)
  case letIn(Expression)
  case bound(names: [String], binder: AnyObject?)
}

enum RecursiveRoot {
  case units([ModuleUnit])
  case letIn(Expression)
}

enum Operand {
  case value(LevelData)
  case `operator`(OperatorLevels)
  case declared(LevelData, OperatorParam)

  var data: LevelData {
    switch self {
    case .value(let data): return data
    case .operator(let data): return data
    case .declared(let data, _): return data
    }
  }

  var asOperator: OperatorLevels? {
    if case .operator(let data) = self { return data }
    return nil
  }

  var asDeclared: OperatorParam? {
    if case .declared(_, let declared) = self { return declared }
    return nil
  }
}

func getNewSymbolLevel(_ level: SymbolLevel) -> Int {
  switch level {
  case .constant: return constantLevel
  case .variable, .state: return variableLevel
  case .action: return actionLevel
  case .temporal: return temporalLevel
  }
}

// CONSTANT_LEVEL and the other three are in sany/Nodes.swift.
let levelSeparator: Character = "\u{0}"

// Shared empty parameter sets are read-only. Merges allocate their own sets.
nonisolated(unsafe) let emptyParams = OrderedSet<String>()

// Level analysis allocates a separate map before adding requirements.
nonisolated(unsafe) let noRequiredLeibnizArgs = OrderedMap<String, RequiredLeibnizArg>()

func createData(_ level: Int = 0) -> LevelData {
  LevelData(
    level: level, isCorrect: true, params: OrderedSet(), constraints: OrderedMap(),
    argConstraints: OrderedMap(), argParams: OrderedMap(), allParams: emptyParams,
    nonLeibnizParams: emptyParams, appliedParams: nil, requiredLeibnizArgs: noRequiredLeibnizArgs)
}

enum LevelMessageKind { case level, leibniz }

struct LevelMessage {
  let kind: LevelMessageKind
  let message: String
  var code: String? = nil
}

/// `list.splice(start)`: takes the items from start out of the list and returns them.
func splice<Item>(_ list: inout [Item], _ start: Int) -> [Item] {
  let taken = Array(list[start...])
  list.removeSubrange(start...)
  return taken
}

extension TheoremStatement {
  /// The Expression or AssumeProve itself.
  var object: AnyObject {
    switch self {
    case .expression(let expression): return expression
    case .assumeProve(let assumeProve): return assumeProve
    }
  }
}

/// What createLevelAnalyzer returns. Its functions are in the other files of this folder.
final class LevelAnalyzer {
  lazy var primeLevels = createSignature("'", 2, [1], [0])
  lazy var unchangedLevels = createSignature("UNCHANGED", 2, [1], [0])
  lazy var enabledLevels = createSignature("ENABLED", 1, [2], [0])
  lazy var alwaysLevels = createSignature("[]", 3, [3], [0])
  lazy var eventuallyLevels = createSignature("<>", 3, [3], [0])
  lazy var andLevels = createSignature("$ConjList", 0, [3], [1])
  lazy var orLevels = createSignature("$DisjList", 0, [3], [1])
  lazy var ifLevels = createSignature("$IfThenElse", 0, [3], [1])
  lazy var caseLevels = createSignature("$Case", 0, [3], [1])
  lazy var forallLevels = createSignature("$BoundedForall", 0, [3], [1])
  lazy var existsLevels = createSignature("$BoundedExists", 0, [3], [1])
  lazy var unboundedForallLevels = createSignature("$UnboundedForall", 0, [3], [1])
  lazy var unboundedExistsLevels = createSignature("$UnboundedExists", 0, [3], [1])
  lazy var temporalForallLevels = createSignature("$TemporalForall", 3, [3], [0])
  lazy var temporalExistsLevels = createSignature("$TemporalExists", 3, [3], [0])
  lazy var boundedChooseLevels = createSignature("$BoundedChoose", 0, [2], [1])
  lazy var unboundedChooseLevels = createSignature("$UnboundedChoose", 0, [2], [1])
  lazy var setEnumerateLevels = createSignature("$SetEnumerate", 0, [2], [1])
  lazy var tupleLevels = createSignature("$Tuple", 0, [2], [1])
  lazy var setOfFcnsLevels = createSignature("$SetOfFcns", 0, [2], [1])
  lazy var cartesianProdLevels = createSignature("$CartesianProd", 0, [2], [1])
  lazy var subsetOfLevels = createSignature("$SubsetOf", 0, [2], [1])
  lazy var setOfAllLevels = createSignature("$SetOfAll", 0, [2], [1])
  lazy var fcnConstructorLevels = createSignature("$FcnConstructor", 0, [3], [1])
  lazy var rcdConstructorLevels = createSignature("$RcdConstructor", 0, [3], [1])
  lazy var setOfRcdsLevels = createSignature("$SetOfRcds", 0, [2], [1])
  lazy var exceptLevels = createSignature("$Except", 0, [2], [1])
  lazy var pairLevels = createSignature("$Pair", 0, [3], [1])
  lazy var seqLevels = createSignature("$Seq", 0, [2], [1])
  lazy var applyLevels = createSignature("$FcnApply", 0, [2, 2], [1, 1])
  lazy var selectLevels = createSignature("$RcdSelect", 0, [2, 0], [1, 1])
  lazy var squareActLevels = createSignature("$SquareAct", 2, [2, 1], [0, 0])
  lazy var angleActLevels = createSignature("$AngleAct", 2, [2, 1], [0, 0])
  lazy var wfLevels = createSignature("$WF", 3, [1, 2], [0, 0])
  lazy var sfLevels = createSignature("$SF", 3, [1, 2], [0, 0])

  let context: LevelContext
  let definitionLevels = WeakMap<Definition, OperatorLevels>()
  /// SANY level-checks a LAMBDA once, so a recursive section's second pass keeps its first levels.
  let lambdaLevels = WeakMap<Expression, OperatorLevels>()
  let selectionLevels = WeakMap<Expression, LevelData>()
  let checkedNodes: WeakMap<Expression, Bool>
  let statementLevels: WeakMap<AnyObject, LevelData>
  var labelChecks = 0
  var errors: [SanyError] = []
  var messages: [LevelMessage] = []
  let foreignParams = OrderedMap<String, (name: String, binder: AnyObject)>()
  /// Keyed by the binder, which foreignParams keeps alive.
  let binderNumbers = OrderedMap<ObjectIdentifier, Int>()
  let letCopies = WeakMap<Definition, InstanceCopy>()
  let substitutes = WeakMap<OrderedMap<String, Expression>, OrderedMap<String, Operand>>()
  var staleDefinitions: Set<ObjectIdentifier> = []
  let sectionBodies = WeakMap<Definition, OperatorLevels?>()

  init(_ context: LevelContext) {
    self.context = context
    checkedNodes = context.checkedNodes ?? WeakMap()
    statementLevels = context.statementLevels ?? WeakMap()
  }

  var constants: OrderedMap<String, Int> { context.constants }
}

struct ModuleLevelCheck {
  let module: Module
  /// The levels of each definition of the module, filled in by the checks.
  let levels: DefinitionLevelList
  let sections: [SemanticUnit]
  let check: (_ isInner: Bool) throws -> [SanyError]
}

final class DefinitionLevelList {
  var items: [OperatorLevels?]

  init(count: Int) { items = Array(repeating: nil, count: count) }
}

/// The state of analyzeConstantOperator, lines 2395-2407: a cheap analysis for constant operators.
/// The numbers called params and applied are sets of bits, one bit for each name in names.
final class ConstantOperatorAnalysis {
  let analyzer: LevelAnalyzer
  let context: LevelContext
  var bits: [String: Int] = [:]
  var names: [String] = []
  var maxima = [Int](repeating: temporalLevel, count: maximumConstantNames)
  var constrained = 0
  let argConstraints = OrderedMap<String, Int>()
  let argParams = ArgumentParams()
  var allParams: OrderedSet<String>?
  var ownAllParams: OrderedSet<String>?
  var nonLeibnizParams: OrderedSet<String>?
  var applied: Int?
  var locals: [ConstantLocal] = []
  var boundCount = 0

  init(_ analyzer: LevelAnalyzer) {
    self.analyzer = analyzer
    context = analyzer.context
  }
}
