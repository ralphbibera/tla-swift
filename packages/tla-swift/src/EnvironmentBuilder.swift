/// tla-ts src/environment.ts, lines 186-275, 1331-1470 and 1490-1821: the types, the helpers without state and the state of createEnvironment

struct EnvironmentOptions {
  var source: ModuleSource
  var loadModule: ModuleLoader?
  var order: TlcOrder? = nil
  var loadClass: ((_ name: String) throws -> [UInt8]?)? = nil
  // The modules whose operators TLC overrides in Java, as the class path's override classes name them.
  var overriddenModules: OrderedSet<String>? = nil
  var print: (_ text: String) -> Void
  var files: FileSystem
  var seed: Int? = nil
  var workers: Int? = nil
  var isTool: Bool? = nil
  var hasUserFile: Bool? = nil
  var traceFile: String? = nil
  var isSanyReported: Bool? = nil
  // Whether SANY's checks accepted the spec, whose levels a check then doesn't check again.
  var isSanyAccepted: Bool? = nil
  var onFrontEnd: ((_ hasWarnings: Bool) throws -> Void)? = nil
  var isWarningEnabled: Bool? = nil
  var version: TlcVersion? = nil
  var moduleOperators: [ModuleOperator]? = nil
  var readLine: (() throws -> String?)? = nil
  var printPrompt: ((_ text: String, _ code: Int?) -> Void)? = nil
  var maxHeapObjects: Int? = nil
  var systemProperties: OrderedMap<String, String>? = nil
  var environmentVariables: OrderedMap<String, String>? = nil
  var runtimeInvariants: [RuntimeInvariant]? = nil
}

struct RuntimeInvariant {
  let name: String
  let module: String?
  let failure: TlaEvaluationError?
}

let runtimeVariableNames = ["TLCGet", "Trace", "CounterExample"]

struct ResolvedModuleOperator {
  let kind: ModuleOperatorKind
  let module: String
  let `operator`: String
  let constants: OrderedMap<String, String>?
  let key: String?
}

struct Specification {
  let environment: Environment
  let assumptions: [Assumption]
  let instanceActions: OrderedMap<String, InstanceAction>
  let startupModules: [StartupModule]
  let javaOverrides: [JavaOverride]
  let moduleOperators: [ResolvedModuleOperator]
  let runtimeInvariants: [RuntimeInvariant]
  let rootName: String
  let linkTraceOperator: (() throws -> ResolvedModuleOperator)?
  let linkPossibleTracker: (() throws -> String)?
}

let annotatedOverrideModules: Set<String> = ["IOUtils", "Json", "TLCExt"]

// TLC evaluates the definitions of these modules that it doesn't override, such as Bags' SubBag.
let sourceStandardModules: Set<String> = ["Bags", "Randomization", "TLCExt"]

// SANY level-checks an instance's substitutes with the first definition it instances, an operator before a theorem, or else with the instance itself.
func getSubstitutesCheck(_ exported: any Symbols) -> SubstitutesCheck {
  let kinds = exported.entries.map(\.value.kind)
  if kinds.contains(.definition) || kinds.contains(.builtin) { return .definition }
  return kinds.contains(.theorem) ? .theorem : .instance
}

// SANY's SubstInNode and APSubstInNode word the error for a body they can't substitute in apart.
let substitutionErrors: [(kind: SymbolKind, message: String)] = [
  (
    kind: .definition,
    message: "Substitution error, probably due to error \nin module being instantiated."
  ),
  (
    kind: .theorem,
    message: "Substitution error, probably due to error in module being instantiated."
  ),
]

struct ModuleScope {
  let id: String
  let isHidden: Bool
  let symbols: any Symbols
  let recursiveCount: RecursiveCount
  let getDefinition: (_ name: String) -> Definition?
  let modules: OrderedMap<String, LinkedModule>
  let nested: SharedList<Module>
  let errors: ErrorList
  let warnings: ErrorList
  let levelChecks: SharedList<ModuleLevelCheck>
}

// SANY looks up a function's name among its bound names, so x[x \in S] defines nothing.
func isDefining(_ definition: Definition) -> Bool {
  definition.kind != .function || definition.isRecursive
    || !getBoundNames(definition.bounds).contains(definition.name)
}

func createModuleRedefinedError(_ module: Module) -> TlaSyntaxError {
  TlaSyntaxError(
    "Multiply-defined module '\(module.name)' at line \(module.location.line), column \(module.location.column)"
  )
}

func getModuleRedefinition(_ module: Module, _ existing: Module) -> SanyError? {
  guard let range = module.location.range, let existingRange = existing.location.range else {
    return nil
  }
  return SanyError(
    location: formatRange(range),
    message:
      "Multiply-defined module '\(module.name)': this definition or declaration conflicts \nwith the one at \(formatRange(existingRange))."
  )
}

func getNodeWord(_ kind: SymbolKind) -> String {
  [.builtin, .definition, .instance, .parameter].contains(kind) ? "definition" : "declaration"
}

func getNodeClass(_ kind: SymbolKind) -> String {
  kind == .theorem ? "ThmOrAssumpDefNode" : getNodeWord(kind)
}

func createLocalFunction(_ definition: Definition, _ key: String) -> Definition {
  let copy = getOperatorDefinition(definition).copy()
  copy.name = key
  copy.isLocal = true
  return copy
}

func getInstanceRange(_ instance: Instance) -> SourceRange {
  instance.location.range ?? instance.instanceRange
}

func getSubstitutionFrame(_ instance: Instance) -> Expression {
  let range = getInstanceRange(instance)
  let frame = Expression(
    kind: .identifier,
    location: Point(line: range.start.line, column: range.start.column, range: range))
  frame.name = instance.name ?? instance.module
  return frame
}

func getVariableRanges(_ linked: LinkedModule) -> OrderedMap<String, SourceRange?> {
  let ranges = OrderedMap<String, SourceRange?>()
  for (index, name) in linked.variables.enumerated() {
    ranges.set(name, linked.variableLocations[index].range)
  }
  return ranges
}

func getVariableIndex(_ variables: [String], _ declared: [String]) -> OrderedMap<String, Int> {
  let index = OrderedMap<String, Int>()
  for (position, name) in variables.enumerated() { index.set(name, position) }
  for name in OrderedSet(declared) { index.set(getEnabledVariableName(name), index.size) }
  return index
}

func getProofInstances(_ proof: Proof?) -> [Instance] {
  guard let proof, proof.kind == .steps else { return [] }
  return proof.steps.flatMap { step -> [Instance] in
    var instances: [Instance] = []
    if step.body.kind == .instance, let instance = step.body.instance { instances.append(instance) }
    if step.body.kind == .define {
      for item in step.body.definitions {
        if case .instance(let instance) = item { instances.append(instance) }
      }
    }
    return instances + getProofInstances(step.proof)
  }
}

// SANY keeps a bounded operator's body in its OpApplNode's args, which SpecProcessor#processConstants walks before the bounds.
func getConstantChildren(_ expression: Expression) -> [Expression] {
  switch expression.kind {
  case .forall, .exists, .functionConstruction:
    return [expression.body!] + expression.bounds.map(\.set)
  case .choose:
    return expression.set.map { [expression.body!, $0] } ?? [expression.body!]
  case .setFilter:
    return [expression.predicate!, expression.bound!.set]
  default:
    return getChildren(expression)
  }
}

/// `Definition | Instance`
enum ConstantUnit {
  case definition(Definition)
  case instance(Instance)
}

func getConstantOrder(
  _ definitions: [Definition], _ instances: [Instance], _ recursive: [Declaration]
) throws -> [ConstantUnit] {
  let units: [(location: SourceLocation, unit: ConstantUnit)] =
    definitions.map { definition in
      (
        location: recursive.first { $0.name == definition.name }?.location ?? definition.location,
        unit: .definition(definition)
      )
    } + instances.map { (location: $0.location, unit: .instance($0)) }
  return try ArraySort.sort(units) { compareLocations($0.location, $1.location) }.map(\.unit)
}

func getModuleConstantOrder(_ module: Module) throws -> [ConstantUnit] {
  try getConstantOrder(
    module.units.compactMap { $0.kind == .definition ? $0.definition : nil }, module.instances,
    getRecursiveDeclarations(module))
}

func getModuleScope(_ module: Module, _ enclosing: OrderedMap<String, Module>)
  -> OrderedMap<String, Module>
{
  let scope = enclosing.copy()
  for inner in module.modules { scope.set(inner.name, inner) }
  return scope
}

/// `items.toSorted((left, right) => getOrder(left) - getOrder(right))`, which keeps equal items in order.
func sortByOrder<Item>(_ items: [Item], _ getOrder: (Item) -> Int) -> [Item] {
  items.enumerated()
    .map { (order: getOrder($0.element), index: $0.offset, item: $0.element) }
    .sorted { ($0.order, $0.index) < ($1.order, $1.index) }
    .map(\.item)
}

/// createEnvironment of environment.ts: its constants are the fields, its inner functions are the methods, here and in the other files.
/// Left out because they only save time: prepared modules and their levels, layered symbols and definitions, plain modules.
final class EnvironmentBuilder {
  let config: ModelConfig
  let options: EnvironmentOptions
  let order: TlcOrder
  let root: Module
  let definitions = OrderedMap<String, Definition>()
  let theorems = OrderedMap<String, SourceRange>()
  let unlinkedDefinitions = OrderedMap<String, () -> Void>()
  let parameterized = OrderedMap<String, Bool>()
  let unresolvedBodyKeys = OrderedSet<String>()
  let copySources = OrderedMap<String, CopySource>()
  let exportedCopies = OrderedSet<String>()
  let substitutedDefinitions = WeakSet<Definition>()
  let enabledSubstitutions = WeakSet<Expression>()
  let boundSubstitutions = BoundSubstitutions()
  let goalOperands = WeakMap<Expression, [Expression]>()
  let goalSelections = WeakMap<Expression, Expression>()
  let subexpressionRecords = SubexpressionRecords()
  let instanceParams = OrderedSet<String>()
  let substitutedNames: Set<String>
  let builtins = OrderedMap<String, Builtin>()
  let standardExports = OrderedMap<String, any Symbols>()
  let standardSources = OrderedMap<String, LinkedModule>()
  let replacedDefinitions = OrderedMap<String, Definition>()
  let builtinAliases = OrderedMap<String, String>()
  let standardAliasBodies = SharedList<Expression>()
  let runtime: CheckerRuntime
  let linkedModules = OrderedMap<String, LinkedModule>()
  let checkedModules = OrderedMap<String, LinkedModule>()
  var linkOrder: [LinkedModule] = []
  let dependencies = OrderedMap<String, OrderedSet<String>>()
  var loading: [OrderedSet<String>] = []
  var linking: [String] = []
  let usedModules = OrderedSet<String>()
  var copyCount = 0
  let originalNames = OrderedMap<String, String>()
  var instanceChecks: [InstanceLevelCheck] = []
  var semanticErrors: [SanyError] = []
  let warnings = ErrorList()
  let instanceCopies = WeakMap<Definition, InstanceCopy>()
  let letInstances = OrderedMap<String, LetInstance>()
  let locallyInstantiated = OrderedSet<String>()
  let recursiveSections = WeakMap<Definition, SectionMembers>()
  let checkedNodes = WeakMap<Expression, Bool>()
  let statementLevels = WeakMap<AnyObject, LevelData>()
  let resolvedSubstitutions = WeakMap<Instance, OrderedMap<String, Expression>>()
  let instanceActions = OrderedMap<String, InstanceAction>()
  let instanceNames = OrderedMap<String, String>()
  let qualifiedNames = OrderedMap<String, String>()
  var uncheckedModules: [Module] = []
  private(set) lazy var instanceLevels = createInstanceLevels()
  /// An error of a lookup that cannot throw; the caller of the lookup throws it.
  var lookupError: (any Error)?

  init(_ config: ModelConfig, _ options: EnvironmentOptions) throws {
    self.config = config
    self.options = options
    order = try options.order ?? createTlcOrder(options.source, options.loadModule)
    switch options.source {
    case .text(let text): root = try order.getModule(nil, text)
    case .module(let module): root = module
    }
    substitutedNames = Set(config.substitutions.compactMap { $0.module == nil ? $0.name : nil })
    for builtin in coreOperators { builtins.set(builtin.name, builtin) }
    let runtime = createRuntime(config.checkDeadlock, options.seed ?? 0)
    self.runtime = runtime
    runtime.workers = options.workers ?? 1
    runtime.isWarningEnabled = options.isWarningEnabled ?? true
    runtime.isTool = options.isTool ?? false
    runtime.hasUserFile = options.hasUserFile ?? false
    runtime.version = options.version ?? .master
    runtime.files = options.files
    runtime.readLine = options.readLine
    runtime.maxHeapObjects = options.maxHeapObjects
    runtime.printPrompt =
      options.printPrompt
      ?? { [unowned runtime] text, code in
        options.print(formatPrompt(runtime.isTool, text, code))
      }
    runtime.properties = options.systemProperties?.copy() ?? OrderedMap()
  }

  func getLinkedDefinition(_ key: String) -> Definition? {
    unlinkedDefinitions.get(key)?()
    return definitions.get(key)
  }

  func setParameterized(_ key: String, _ value: Bool) { parameterized.set(key, value) }

  func isKeyParameterized(_ key: String) -> Bool { parameterized.get(key) ?? false }

  func getReplacedLevelDefinition(_ key: String, _ name: String) -> Definition? {
    getSignatureLevels(name) == nil ? replacedDefinitions.get(key) : nil
  }

  // SANY levels the source definition of an operator that a Java override replaces.
  func getParsedDefinition(_ key: String, _ name: String) -> Definition? {
    getLinkedDefinition(key) ?? getReplacedLevelDefinition(key, name)
  }

  func getInstanceDefinition(_ key: String) -> Definition? {
    getLinkedDefinition(key) ?? (isKeyParameterized(key) ? replacedDefinitions.get(key) : nil)
  }

  func print(_ text: String) {
    runtime.printed += 1
    options.print(text)
  }

  func useModule(_ name: String, _ used: [String]) {
    for closure in [usedModules] + loading {
      closure.add(name)
      for dependency in used { closure.add(dependency) }
    }
  }

  func takeCopyNumber() -> Int {
    defer { copyCount += 1 }
    return copyCount
  }

  func createName(_ name: String) -> String { "\(name)#\(takeCopyNumber())" }

  func getInstanceKey(_ instance: Instance) -> Instance {
    subexpressionRecords.instanceReferences.get(instance) ?? instance
  }

  func getInstanceSubstitute(_ instance: Instance, _ name: String) -> Expression {
    if let resolved = resolvedSubstitutions.get(getInstanceKey(instance))?.get(name) {
      return resolved
    }
    if let written = instance.substitutions.first(where: { $0.name == name }) {
      return written.expression
    }
    let identifier = Expression(kind: .identifier, location: instance.location)
    identifier.name = name
    return identifier
  }

  func getSubstitutedDeclarations(_ instance: Instance, _ declarations: [KeyedDeclaration])
    -> [KeyedDeclaration]
  {
    let names =
      resolvedSubstitutions.get(getInstanceKey(instance))?.entries.map(\.key) ?? []
    return sortByOrder(declarations) { names.firstIndex(of: $0.name) ?? names.count }
  }

  func createInstanceCopy(
    _ sourceKey: String, _ module: String, _ substitutes: InstanceSubstitutes
  ) -> InstanceCopy? {
    getLinkedDefinition(sourceKey).map {
      InstanceCopy(
        params: substitutes.params, substitutions: substitutes.substitutions, source: $0,
        module: module)
    }
  }

  func getInstanceSubstitutes(_ instance: Instance) -> InstanceSubstitutes? {
    guard let linked = checkedModules.get(instance.module) else { return nil }
    let substitutions = OrderedMap<String, Expression>()
    for declaration in getSubstitutedDeclarations(instance, linked.declarations) {
      substitutions.set(declaration.key, getInstanceSubstitute(instance, declaration.name))
    }
    return InstanceSubstitutes(params: instance.params, substitutions: substitutions)
  }

  private func createInstanceLevels() -> InstanceChecker {
    InstanceChecker(
      { [self] name in
        try getModuleContext(checkedModules.get(name) ?? getLinkedModule(name, name))
      },
      InstanceLevelCopies(
        getCopy: { [self] in instanceCopies.get($0) },
        getSelectedDefinition: { [self] in subexpressionRecords.selectedDefinitions.get($0) },
        getOriginalName: { [self] in originalNames.get($0) },
        getLetInstance: { [self] instance in
          instance.location.range.flatMap { letInstances.get(formatRange($0)) }
        },
        checkInstantiation: { [self] instance, instancer, scope in
          guard let linked = checkedModules.get(instance.module) else { return [] }
          let substitutions = OrderedMap<String, Expression>()
          for declaration in getSubstitutedDeclarations(instance, linked.declarations) {
            substitutions.set(declaration.name, getInstanceSubstitute(instance, declaration.name))
          }
          return try instanceLevels.checkInstance(
            InstanceCheck(
              module: instance.module, instancer: instancer, scope: scope,
              substitutions: substitutions, location: instance.location))
        },
        getInstanceDefinitions: { [self] in getCheckedInstanceDefinitions($0) },
        getSubstitutes: { [self] in getInstanceSubstitutes($0) }),
      recursiveSections, goalSelections)
  }

  /// The getModule that createEnvironment gives createInstanceChecker.
  private func getModuleContext(_ linked: LinkedModule) -> ModuleContext {
    ModuleContext(
      constants: linked.constants,
      variables: linked.variables,
      levelConstants: linked.levelConstants,
      levelVariables: linked.levelVariables,
      // SANY starts an inner module's Context empty, so it reads the enclosing module's symbols through the symbol table alone.
      getDefinitions: { [self] in
        var seen: Set<ObjectIdentifier> = []
        return linked.visible.entries.compactMap { entry -> Definition? in
          let key = entry.value.key!
          if entry.value.kind == .theorem
            || (linked.enclosing.has(entry.key) && !linked.exported.has(entry.key))
            || (builtinAliases.has(key) && unlinkedDefinitions.has(key))
          {
            return nil
          }
          return getParsedDefinition(key, entry.key)
        }.filter { seen.insert(ObjectIdentifier($0)).inserted }
      },
      assumptions: linked.module.assumptions.map(\.expression),
      theorems: linked.module.theorems,
      instances: linked.module.instances,
      uses: linked.module.uses,
      extended: linked.extended.map(\.module.name),
      getDefinition: { [self] symbol in
        getParsedDefinition(linked.visible.get(symbol)?.key ?? symbol, symbol)
      },
      getQualifiedName: { [self] symbol in
        qualifiedNames.get(linked.visible.get(symbol)?.key ?? symbol)
      })
  }

  /// The getInstanceDefinitions that createEnvironment gives createInstanceChecker.
  private func getCheckedInstanceDefinitions(_ instance: Instance) -> [Definition] {
    guard let linked = checkedModules.get(instance.module),
      let substitutes = getInstanceSubstitutes(instance)
    else { return [] }
    return linked.exported.entries.compactMap { entry in
      guard entry.value.kind == .definition || entry.value.kind == .theorem,
        let copy = createInstanceCopy(entry.value.key!, instance.module, substitutes)
      else { return nil }
      let definition = withInstanceParams(copy.source, instance.params).copy()
      definition.name = instance.name.map { "\($0)!\(entry.key)" } ?? entry.key
      instanceCopies.set(definition, copy)
      return definition
    }
  }
}
