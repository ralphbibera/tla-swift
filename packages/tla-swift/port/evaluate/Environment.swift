/// tla-ts src/evaluate.ts, the interface Environment, and src/root-key.ts.
/// The fields that belong to files not ported yet come with those files.

final class Environment {
  let runtime: CheckerRuntime
  var definitions = OrderedMap<String, Definition>()
  /// The names of the parameters that parameterized instances add, which end in "#" and a number of their own.
  var instanceParams = OrderedSet<String>()
  var theorems = OrderedMap<String, SourceRange>()
  var rootKeys = OrderedMap<String, String>()
  var builtins = OrderedMap<String, Builtin>()
  var replacedDefinitions = OrderedMap<String, Definition>()
  var constants = OrderedMap<String, Value>()
  var bodyValues = WeakMap<Expression, Value>()
  var substitutions = OrderedMap<String, String>()
  var overriddenOperatorConstants = OrderedMap<String, Declaration>()
  var configuredDefinitions = OrderedMap<String, Definition>()
  var reevaluatedSubstitutes = OrderedMap<String, Definition>()
  var evaluatedSubstitutes = WeakSet<Definition>()
  var evaluatedOverrides = WeakSet<Definition>()
  var instanceNames = OrderedMap<String, String>()
  var standardAliasBodies = WeakSet<Expression>()
  var variables: [String] = []
  var variableIndex = OrderedMap<String, Int>()
  var originalNames = OrderedMap<String, String>()
  var variableLocations: [SourceLocation] = []
  var compiler: ExpressionCompiler!
  var facts: DefinitionFacts!
  var deferredStartup = DeferredStartupTable(OrderedMap())
  var initRunners = WeakMap<Expression, Runner>()
  var nextRunners = WeakMap<Expression, Runner>()
  var getOperatorLevels: (_ name: String) throws -> OperatorLevels? = { _ in nil }
  var getPreparedLevels: (_ name: String) -> OperatorLevels? = { _ in nil }
  var sanyLevels: LevelAnalyzer!
  var instances: InstanceLevels!
  var startupValues = SharedList<Value?>()
  var startupErrors = SharedList<TlaAssertionError?>()
  var tlcEvalValues = WeakMap<Expression, Value>()
  var substitutedDefinitions = WeakSet<Definition>()
  var enabledSubstitutions = WeakSet<Expression>()
  var boundSubstitutions = BoundSubstitutions()
  var evaluators = WeakMap<Expression, Evaluator>()
  var entryEvaluators = WeakMap<Expression, Evaluator>()
  var definitionEvaluators = WeakMap<Definition, Evaluator>()
  var levelBounds = WeakMap<Definition, Int>()
  var recursiveSections = WeakMap<Definition, SectionMembers>()
  var runtimeModules = OrderedSet<String>()
  var getLetOrder: (_ definitions: [Definition], _ instances: [Instance]) throws -> [String]
  var definitionThunks = WeakSet<Thunk>()
  var recursiveLetBodies = WeakSet<Expression>()
  var keptLazyExpressions = WeakSet<Expression>()
  var unchangedWrappers = WeakMap<Expression, Expression>()
  var enabledUnchangedWrappers = WeakMap<Expression, Expression>()
  var recordedStartupIds: SharedList<Int>?
  var callStack: CallStack?
  var coverage: Coverage?

  init(
    runtime: CheckerRuntime,
    getLetOrder: @escaping (_ definitions: [Definition], _ instances: [Instance]) throws -> [String]
  ) {
    self.runtime = runtime
    self.getLetOrder = getLetOrder
  }

  /// `{ ...environment }`
  func copy() -> Environment {
    let copy = Environment(runtime: runtime, getLetOrder: getLetOrder)
    copy.definitions = definitions
    copy.theorems = theorems
    copy.rootKeys = rootKeys
    copy.builtins = builtins
    copy.replacedDefinitions = replacedDefinitions
    copy.constants = constants
    copy.bodyValues = bodyValues
    copy.substitutions = substitutions
    copy.overriddenOperatorConstants = overriddenOperatorConstants
    copy.configuredDefinitions = configuredDefinitions
    copy.reevaluatedSubstitutes = reevaluatedSubstitutes
    copy.evaluatedSubstitutes = evaluatedSubstitutes
    copy.evaluatedOverrides = evaluatedOverrides
    copy.instanceNames = instanceNames
    copy.standardAliasBodies = standardAliasBodies
    copy.variables = variables
    copy.variableIndex = variableIndex
    copy.originalNames = originalNames
    copy.variableLocations = variableLocations
    copy.compiler = compiler
    copy.facts = facts
    copy.deferredStartup = deferredStartup
    copy.initRunners = initRunners
    copy.nextRunners = nextRunners
    copy.getOperatorLevels = getOperatorLevels
    copy.getPreparedLevels = getPreparedLevels
    copy.sanyLevels = sanyLevels
    copy.instances = instances
    copy.startupValues = startupValues
    copy.startupErrors = startupErrors
    copy.tlcEvalValues = tlcEvalValues
    copy.substitutedDefinitions = substitutedDefinitions
    copy.enabledSubstitutions = enabledSubstitutions
    copy.boundSubstitutions = boundSubstitutions
    copy.evaluators = evaluators
    copy.entryEvaluators = entryEvaluators
    copy.definitionEvaluators = definitionEvaluators
    copy.levelBounds = levelBounds
    copy.recursiveSections = recursiveSections
    copy.runtimeModules = runtimeModules
    copy.definitionThunks = definitionThunks
    copy.recursiveLetBodies = recursiveLetBodies
    copy.keptLazyExpressions = keptLazyExpressions
    copy.unchangedWrappers = unchangedWrappers
    copy.enabledUnchangedWrappers = enabledUnchangedWrappers
    copy.recordedStartupIds = recordedStartupIds
    copy.callStack = callStack
    copy.coverage = coverage
    return copy
  }
}

func getRootKey(_ name: String, _ environment: Environment) -> String {
  environment.rootKeys.get(name) ?? name
}
