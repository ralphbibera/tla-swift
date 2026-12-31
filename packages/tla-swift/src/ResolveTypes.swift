/// The types and tables of tla-ts src/resolve.ts, lines 37-261.

enum SymbolKind: Equatable {
  case builtin, constant, variable, definition, instance, theorem, parameter
  case new(SymbolLevel)

  var isNew: Bool {
    if case .new = self { return true }
    return false
  }
}

enum NonFactStep {
  case use, hide, instance, define
}

/// Binding, ModuleSymbol, LocalName and ModuleBinding of resolve.ts: one class, because the same
/// object is read as more than one of them and resolving changes it in place.
final class Binding {
  var kind: SymbolKind
  var arity: Int
  var params: [Int]?
  var range: SourceRange?
  var functionArity: Int?
  var goal: Goal?
  var isSubstituted = false
  var sourceRange: SourceRange?
  var nonFactStep: NonFactStep?
  var isCopiedTheorem = false
  /// Of a ModuleSymbol, and of a ModuleBinding that is one.
  var key: String?
  /// Of a LocalName.
  var name = ""
  var isSelf = false
  var parent: LocalName?
  var isPending = false
  /// Of a ModuleBinding.
  var position: SourceLocation

  init(
    kind: SymbolKind, arity: Int, params: [Int]? = nil, range: SourceRange? = nil,
    functionArity: Int? = nil, goal: Goal? = nil, nonFactStep: NonFactStep? = nil,
    key: String? = nil, name: String = "", isSelf: Bool = false, parent: LocalName? = nil,
    isPending: Bool = false, position: SourceLocation = moduleStart
  ) {
    self.kind = kind
    self.arity = arity
    self.params = params
    self.range = range
    self.functionArity = functionArity
    self.goal = goal
    self.nonFactStep = nonFactStep
    self.key = key
    self.name = name
    self.isSelf = isSelf
    self.parent = parent
    self.isPending = isPending
    self.position = position
  }

  /// `{ ...binding }`
  func copy() -> Binding {
    let copy = Binding(
      kind: kind, arity: arity, params: params, range: range, functionArity: functionArity,
      goal: goal, nonFactStep: nonFactStep, key: key, name: name, isSelf: isSelf, parent: parent,
      isPending: isPending, position: position)
    copy.isSubstituted = isSubstituted
    copy.sourceRange = sourceRange
    copy.isCopiedTheorem = isCopiedTheorem
    return copy
  }
}

typealias ModuleSymbol = Binding
typealias LocalName = Binding
typealias ModuleBinding = Binding

protocol Symbols: AnyObject {
  var size: Int { get }
  var entries: [(key: String, value: ModuleSymbol)] { get }
  func get(_ key: String) -> ModuleSymbol?
  func has(_ key: String) -> Bool
  func set(_ key: String, _ value: ModuleSymbol)
}

extension OrderedMap: Symbols where Key == String, Item == ModuleSymbol {}

final class Goal {
  let statement: TheoremStatement
  let isSuffices: Bool
  var isInProof: Bool
  let keyword: String?

  init(statement: TheoremStatement, isSuffices: Bool, isInProof: Bool, keyword: String?) {
    self.statement = statement
    self.isSuffices = isSuffices
    self.isInProof = isInProof
    self.keyword = keyword
  }
}

/// ModuleBindings and MutableModuleBindings.
protocol ModuleBindings: AnyObject {
  func get(_ name: String) -> ModuleBinding?
  func set(_ name: String, _ value: ModuleBinding)
  func keys() -> [String]
}

typealias SymbolLookup = (String) -> ModuleSymbol?

/// An array of errors that several units share.
final class ErrorList {
  private(set) var items: [SanyError] = []

  func push(_ error: SanyError) { items.append(error) }

  func push(contentsOf errors: [SanyError]) { items.append(contentsOf: errors) }
}

/// A set of labels that several units share.
final class LabelSet {
  private var names: Set<String> = []

  func has(_ name: String) -> Bool { names.contains(name) }

  func add(_ name: String) { names.insert(name) }
}

/// Unit of resolve.ts. `{ ...unit, isGenerated: true }` is a copy whose field is then changed.
struct ResolveUnit {
  var imported: SymbolLookup
  var linkSymbol: (String) -> Void
  var getInstance: (Instance) throws -> InstancedModule
  var definitions: OrderedMap<String, Definition>
  var getKey: (String) -> String
  var isModuleKnown: (String, SourceLocation) -> Bool
  var location: SourceLocation
  var selfDefinition: Definition?
  var bindings: any ModuleBindings
  var recursive: WeakSet<Binding>
  var errors: ErrorList
  var warnings: ErrorList
  var hasLabelScope = false
  var isLabelForbidden = false
  var isInExcept = false
  var stepAt: Expression?
  var labelParams: [String] = []
  var labels = LabelSet()
  var isGenerated = false
  var goalOperands: WeakMap<Expression, [Expression]>
  var goalSelections: WeakMap<Expression, Expression>
}

struct SelectionArguments {
  let operatorName: String
  let range: SourceRange?
  let args: [Expression]
  let params: [Int]
}

struct SelectionError {
  let applications: [SelectionArguments]
  let nulls: [NullSelection]
  let error: SanyError
}

enum SelectionUse {
  case expression, fact, definition
}

let localResolution = LocalResolution()
let substituteResolution = LocalResolution(isSubstitute: true)
let selfResolution = LocalResolution(isSelf: true)
let definitionResolution = LocalResolution(isDefinition: true)

// SANY names the operator that a selection with arguments applies LAMBDA.
let selectionName = "LAMBDA"

struct NullSelection {
  let node: Expression
  let error: SanyError
  let isEmpty: Bool
  let applications: [SelectionArguments]
}

struct SelectionArgument {
  let operatorName: String
  let index: Int
  let range: SourceRange?
}

struct InstancePrefix {
  let name: String
  let arity: Int
  let params: [Int]?
  let range: SourceRange?
}

struct SelectorArgumentError {
  let index: Int
  let range: SourceRange?
  let message: String
}

struct SelectedDefinition {
  let definition: Definition
  let params: [String]
}

final class SubexpressionRecords {
  let selectedDefinitions = WeakMap<Expression, SelectedDefinition>()
  let instanceReferences = WeakMap<Instance, Instance>()
  let instanceArguments = WeakSet<Expression>()
  let instanceOperators = WeakSet<Expression>()
  let declaredArities = WeakMap<Definition, Int>()
}

// The resolver tables below use WeakMap locks for workers and apiCheckLock for serial API checks.
nonisolated(unsafe) let selections = WeakMap<Expression, Expression>()
nonisolated(unsafe) let selectionErrors = WeakMap<Expression, SelectionError>()
nonisolated(unsafe) let operatorSelectionErrors = WeakMap<Expression, SanyError>()
nonisolated(unsafe) let operatorParamSelections = WeakSet<Expression>()
/// Keyed by the UseOrHide or Proof that holds the resolved facts; tla-ts keys it by their array.
nonisolated(unsafe) let factReferences = WeakMap<AnyObject, [Fact]>()
nonisolated(unsafe) let selectionArguments = WeakMap<Expression, SelectionArgument>()
nonisolated(unsafe) let nullSelections = WeakMap<Expression, [NullSelection]>()
nonisolated(unsafe) let generatedArgumentCounts = WeakMap<Expression, Int>()
nonisolated(unsafe) let operandApplications = WeakMap<Expression, [Expression]>()
nonisolated(unsafe) let untracedExpressions = WeakSet<Expression>()
nonisolated(unsafe) let variableDeclarations = WeakMap<Expression, SourceRange>()
nonisolated(unsafe) let unresolvedExpressions = WeakSet<Expression>()
nonisolated(unsafe) let emptyExpressions = WeakSet<Expression>()
nonisolated(unsafe) let renamedSymbols = WeakMap<Expression, ModuleSymbol>()

let keySeparator: Character = "@"

// Resolution reads these builtins and adds bindings to module-local maps.
nonisolated(unsafe) let coreSymbols: any Symbols = {
  let symbols = OrderedMap<String, ModuleSymbol>()
  for name in ["~>", "-+->", "\\cdot", "\\X"] {
    symbols.set(name, ModuleSymbol(kind: .builtin, arity: 2, key: name))
  }
  for name in ["'", "[]", "<>", "ENABLED", "UNCHANGED"] {
    symbols.set(name, ModuleSymbol(kind: .builtin, arity: 1, key: name))
  }
  return symbols
}()

let builtinLocation = "In module --TLA+ BUILTINS--"

func isSelectableKind(_ kind: SymbolKind) -> Bool {
  kind == .definition || kind == .instance || kind == .theorem
}

let scopeMessage = "within the scope of a declaration\n from outside that declaration's scope."

/// The name that resolveAssumeProve binds inside an ordinary ASSUME.
let inAssume = "$$InAssume"

// This Point has immutable coordinates and no range referencing mutable token locations.
nonisolated(unsafe) let moduleStart: SourceLocation = Point(line: 0, column: 0)

/// `UseOrHide | Extract<Proof, { kind: "By" }>`
struct FactStatement {
  enum Kind {
    case use, hide, by
  }

  let kind: Kind
  let owner: AnyObject
  let isOnly: Bool
  let facts: [Fact]
  let defs: [Fact]
  let defErrors: [Int: [DefEntryError]]?
  let location: SourceLocation

  init(_ use: UseOrHide) {
    kind = use.kind == .hide ? .hide : .use
    owner = use
    isOnly = use.isOnly
    facts = use.facts
    defs = use.defs
    defErrors = use.defErrors
    location = use.location
  }

  init(_ proof: Proof) {
    kind = .by
    owner = proof
    isOnly = proof.isOnly
    facts = proof.facts
    defs = proof.defs
    defErrors = proof.defErrors
    location = proof.location
  }
}

final class InstancedModule {
  let declarations: [Declaration]
  let symbols: any Symbols
  let instancer: String
  let getSubstitutionErrors: (Int) throws -> [SanyError]
  let setSubstitutions: (OrderedMap<String, Expression>) throws -> Void

  init(
    declarations: [Declaration], symbols: any Symbols, instancer: String,
    getSubstitutionErrors: @escaping (Int) throws -> [SanyError],
    setSubstitutions: @escaping (OrderedMap<String, Expression>) throws -> Void
  ) {
    self.declarations = declarations
    self.symbols = symbols
    self.instancer = instancer
    self.getSubstitutionErrors = getSubstitutionErrors
    self.setSubstitutions = setSubstitutions
  }
}

struct ModuleReport {
  let location: SourceLocation
  let errors = ErrorList()
  let warnings = ErrorList()
}

/// ModuleUnit of resolve.ts; ast.ts has a ModuleUnit too.
final class ModuleResolution {
  let imported: any Symbols
  let linkSymbol: (String) -> Void
  let getInstance: (Instance) throws -> InstancedModule
  let bound: any Symbols
  let definitions: OrderedMap<String, Definition>
  let getKey: (String) -> String
  let isModuleKnown: (String, SourceLocation) -> Bool
  let instanced: WeakMap<Instance, any Symbols>
  let reports: SharedList<ModuleReport>
  let warnings: ErrorList
  let goalOperands: WeakMap<Expression, [Expression]>
  let goalSelections: WeakMap<Expression, Expression>
  let recursiveCount: RecursiveCount
  let nestedRecursion: [NestedRecursion]

  init(
    imported: any Symbols, linkSymbol: @escaping (String) -> Void,
    getInstance: @escaping (Instance) throws -> InstancedModule, bound: any Symbols,
    definitions: OrderedMap<String, Definition>, getKey: @escaping (String) -> String,
    isModuleKnown: @escaping (String, SourceLocation) -> Bool,
    instanced: WeakMap<Instance, any Symbols>, reports: SharedList<ModuleReport>,
    warnings: ErrorList,
    goalOperands: WeakMap<Expression, [Expression]>,
    goalSelections: WeakMap<Expression, Expression>, recursiveCount: RecursiveCount,
    nestedRecursion: [NestedRecursion]
  ) {
    self.imported = imported
    self.linkSymbol = linkSymbol
    self.getInstance = getInstance
    self.bound = bound
    self.definitions = definitions
    self.getKey = getKey
    self.isModuleKnown = isModuleKnown
    self.instanced = instanced
    self.reports = reports
    self.warnings = warnings
    self.goalOperands = goalOperands
    self.goalSelections = goalSelections
    self.recursiveCount = recursiveCount
    self.nestedRecursion = nestedRecursion
  }
}

final class RecursiveDeclaration {
  let declaration: Declaration
  let isTaken: Bool

  init(declaration: Declaration, isTaken: Bool) {
    self.declaration = declaration
    self.isTaken = isTaken
  }
}

struct RecursiveCount {
  let declarations: [RecursiveDeclaration]
  let closed: Int
}

struct NestedRecursion {
  let location: SourceLocation
  let definitions: [Definition]
  let declarations: [Declaration]
  let closed: Int
}

struct SemanticUnit {
  let location: SourceLocation
  let check: (_ reported: ErrorList, _ warned: ErrorList) throws -> Void
}

struct BoundTheorem {
  let name: String
  let location: SourceLocation
  let goal: Goal
}

/// The result of resolveModule.
struct ResolvedModule {
  let errors: [SanyError]
  let boundDefinitions: [Definition]
  let boundRecursive: [Declaration]
  let boundTheorems: [BoundTheorem]
  let recursion: NestedRecursion
}

/// The result of checkReference, whose `false` and `undefined` are both nil.
struct CheckedReference {
  let node: AssumeProveItem?
}

/// `items?.[index]`
@inline(__always) func getItem<Item>(_ items: [Item]?, _ index: Int) -> Item? {
  guard let items, items.indices.contains(index) else { return nil }
  return items[index]
}

/// `name.split("!")`
func splitName(_ name: String) -> [String] {
  name.split(separator: "!", omittingEmptySubsequences: false).map(String.init)
}
