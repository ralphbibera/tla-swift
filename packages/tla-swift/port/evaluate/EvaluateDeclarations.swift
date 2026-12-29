/// tla-ts src/evaluate.ts, the types and constants beside its functions.

nonisolated(unsafe) let sourcedOperators = OrderedSet([
  "SUBSET", "UNION", "DOMAIN", "\\cup", "\\cap", "\\",
])
nonisolated(unsafe) let sourcedKinds = OrderedSet<ExpressionKind>([
  .setEnumeration, .setFilter, .setMap, .tuple, .functionSet, .record, .recordSet, .product,
])

/// The interface ExpressionCompiler without code generation, which only JavaScript has.
struct ExpressionCompiler {
  let compileEnabled: (_ action: Expression) throws -> Evaluator
  let holdsComposition:
    (_ first: Expression, _ second: Expression, _ context: Context) throws -> Bool
}

struct StartupOptions {
  var isDeferring: Bool? = nil
}

typealias ArgumentBinder = (Context) throws -> ScopeBinding

enum CompiledStep {
  case field(name: String)
  case index(args: [Evaluator])
}

enum GlobalName {
  case variable(index: Int)
  case value(value: Value)
  case definition(definition: Definition)
}

let temporalForms: [ExpressionKind: String] = [
  .always: "[]A",
  .eventually: "<>A",
  .weakFairness: "WF",
  .strongFairness: "SF",
]

enum OperandSide: String {
  case p = "P"
  case q = "Q"
}

struct UnchangedVariable {
  let index: Int
  let expression: Expression
}

enum BoundElements {
  case interval(IntervalValue)
  case values(ValueArray)
  case subsets(LazySubsets)
}

struct BoundScopes {
  let count: Int
  let getScopeAt: (Int) throws -> Scope?
}

struct LazyFunction {
  /// The value holds this lambda, so it is alive whenever the lambda is read.
  unowned let value: LazyFunctionValue
  let bounds: [Bound]
  let body: Expression
  let scope: Scope?
  let construction: Expression?
  let context: Context
}

/// The interfaces KeptLazyFunctionValue and RebindableLazyFunction.
final class KeptLazyFunctionValue: LazyFunctionValue {
  var lambda: LazyFunction?
  var rebind: ((_ environment: Environment) throws -> Value)?
}

struct LazyFunctionTemplate {
  let parameters: [(index: Int, name: String)]
  let body: String
}

enum ConstructedFunction {
  case definition(Definition)
  case construction(Expression)

  var bounds: [Bound] {
    switch self {
    case .definition(let definition): definition.bounds
    case .construction(let expression): expression.bounds
    }
  }

  var body: Expression? {
    switch self {
    case .definition(let definition): definition.body
    case .construction(let expression): expression.body
    }
  }
}

enum SetCostInput {
  case values(ValueArray)
  case value(Value)
}

nonisolated(unsafe) let callerScope = Scope(
  name: "", binding: .value(ValueBinding(value: .boolean(false), argument: nil, isSelf: false)),
  parent: nil)

struct StartupSubstitute {
  let key: String
  let target: String
  let definition: Definition
}

struct StartupDefinition {
  let definition: Definition
  let isOverride: Bool
}

struct StartupModule {
  let substitutes: [StartupSubstitute]
  let definitions: [StartupDefinition]
  var deferredIds: [Int]? = nil
  var getOrderedDefinitions: (() -> [StartupDefinition])? = nil
}

let tailCallLimit = 1 << 20

indirect enum TailStep {
  case ifThenElse(
    expression: Expression, condition: Evaluator, consequent: TailStep, alternative: TailStep)
  case caseOf(
    expression: Expression, arms: [(source: Expression, condition: Evaluator, body: TailStep)],
    other: TailStep?)
  case letIn(definitions: [Definition], sites: [CodeSite?]?, body: TailStep)
  case call(TailCallStep)
  case other(evaluator: Evaluator)
}

final class TailCallStep {
  let expression: Expression
  let binders: [ArgumentBinder]
  var values: [Evaluator?]
  let evaluator: Evaluator
  let entered: (body: Expression, step: TailStep)?

  init(
    expression: Expression, binders: [ArgumentBinder], values: [Evaluator?],
    evaluator: @escaping Evaluator,
    entered: (body: Expression, step: TailStep)?
  ) {
    self.expression = expression
    self.binders = binders
    self.values = values
    self.evaluator = evaluator
    self.entered = entered
  }
}

nonisolated(unsafe) let emptyTailOperators = OrderedMap<String, Definition>()
nonisolated(unsafe) let emptyTailEntries = OrderedMap<ObjectIdentifier, TailStep?>()

struct TailCallOverflow: Error {
  let message = "Maximum call stack size exceeded"
}

struct ReevaluatedDefinitions {
  let impure: OrderedSet<ObjectIdentifier>
  let streamed: OrderedSet<ObjectIdentifier>
  var isFunctionRebuilt: Bool? = nil
}

let noParams: [OperatorParam] = []

nonisolated(unsafe) let nullState: State = .unassignedState(1)

/// An Environment whose callStack is set.
typealias TracingEnvironment = Environment

enum BuiltFunction {
  case function(FunctionValue)
  case lazyFunction(LazyFunctionValue)
}

struct FunctionBuilder {
  let build: (Value, Context) throws -> BuiltFunction
  let createLazy: (Value, Context) throws -> LazyFunctionValue
  let buildCharged: (Value, Context, (Int?) throws -> Void) throws -> BuiltFunction
  let shouldStreamDomain: (Value) -> Bool
}

struct BoundRange {
  let expression: Expression
  let low: Double
  let high: Double
}
