/// tla-ts src/evaluate.ts, the types of lines 146-535 and 575-585.

struct KeptEvaluation {
  let accepts: (_ first: Value) throws -> Bool
  let evaluate: (_ first: Value, _ second: Value, _ context: Context) throws -> Value
}

final class Closure {
  let name: String
  let params: [OperatorParam]
  let body: Expression
  let scope: Scope?
  let site: CodeSite?
  let definition: Definition?

  init(
    name: String, params: [OperatorParam], body: Expression, scope: Scope?, site: CodeSite?,
    definition: Definition? = nil
  ) {
    self.name = name
    self.params = params
    self.body = body
    self.scope = scope
    self.site = site
    self.definition = definition
  }
}

enum Operator {
  case closure(Closure)
  case builtin(Builtin)
  case value(OperatorValue)
}

/// `TailStep | null | undefined`
enum CodeTail {
  case undecided
  case none
  case step(TailStep)
}

final class CodeSite {
  let expression: Expression
  var evaluator: Evaluator?
  var tail = CodeTail.undecided

  init(_ expression: Expression) { self.expression = expression }
}

func createCodeSite(_ expression: Expression) -> CodeSite { CodeSite(expression) }

enum StartupDeferral {
  case deferred
  case withheld
}

/// `CodeSite | number | undefined`
enum ThunkSite {
  case code(CodeSite)
  case node(Int)
}

final class Thunk {
  let expression: Expression
  var site: ThunkSite?
  var scope: Scope?
  var state: State?
  var next: State?
  var control: EvalControl
  var cache: Value?
  var isStreamed: Bool
  var isRebuilt: Bool
  var isUncached: Bool
  var isReleased: Bool
  var isNamed: Bool
  var code: Evaluator?

  init(
    expression: Expression, site: ThunkSite?, scope: Scope?, state: State?, next: State?,
    control: EvalControl, cache: Value? = nil, isStreamed: Bool = false, isRebuilt: Bool = false,
    isUncached: Bool = false, isReleased: Bool = false, isNamed: Bool = false,
    code: Evaluator? = nil
  ) {
    self.expression = expression
    self.site = site
    self.scope = scope
    self.state = state
    self.next = next
    self.control = control
    self.cache = cache
    self.isStreamed = isStreamed
    self.isRebuilt = isRebuilt
    self.isUncached = isUncached
    self.isReleased = isReleased
    self.isNamed = isNamed
    self.code = code
  }
}

final class ValueBinding {
  var value: Value
  let argument: Expression?
  let isSelf: Bool

  init(value: Value, argument: Expression?, isSelf: Bool) {
    self.value = value
    self.argument = argument
    self.isSelf = isSelf
  }
}

/// The interface Binding of evaluate.ts; resolve.ts has another one.
enum ScopeBinding {
  case value(ValueBinding)
  case thunk(Thunk)
  case `operator`(Operator)
}

enum ArgumentBinding {
  case value(ValueBinding)
  case thunk(Thunk)

  /// The same binding as a Binding.
  var scopeBinding: ScopeBinding {
    switch self {
    case .value(let value): .value(value)
    case .thunk(let thunk): .thunk(thunk)
    }
  }
}

struct OperatorHead {
  let reads: [HeadRead]
  let isTotal: Bool
}

struct HeadRead {
  let index: Int
  let isKeptLazy: Bool
}

enum StrictArgument {
  case value(Value)
  case binding(ArgumentBinding)
}

final class OperatorCode {
  let call: (_ context: Context, _ bindings: [ArgumentBinding]) throws -> Value
  let strict: (_ context: Context, _ args: [StrictArgument]) throws -> Value
  let head: OperatorHead?
  let isInterpreted: Bool

  init(
    call: @escaping (Context, [ArgumentBinding]) throws -> Value,
    strict: @escaping (Context, [StrictArgument]) throws -> Value, head: OperatorHead?,
    isInterpreted: Bool
  ) {
    self.call = call
    self.strict = strict
    self.head = head
    self.isInterpreted = isInterpreted
  }
}

/// A name bound for evaluation. levels.ts has another Scope, LevelScope here.
final class Scope {
  let name: String
  var binding: ScopeBinding
  var parent: Scope?

  init(name: String, binding: ScopeBinding, parent: Scope?) {
    self.name = name
    self.binding = binding
    self.parent = parent
  }
}

let deferredNone: UInt8 = 0
let deferredPending: UInt8 = 1
let deferredWithheld: UInt8 = 2

final class DeferredStartupTable {
  var states: [UInt8]
  let ids: OrderedMap<ObjectIdentifier, Int>
  var count = 0
  private var fallback: [ObjectIdentifier: StartupDeferral]?

  init(_ ids: OrderedMap<ObjectIdentifier, Int>) {
    self.ids = ids
    states = [UInt8](repeating: deferredNone, count: ids.size)
  }

  var size: Int { count + (fallback?.count ?? 0) }

  func get(_ definition: Definition) -> StartupDeferral? {
    if let id = ids.get(ObjectIdentifier(definition)) {
      let code = states[id]
      return code == deferredNone ? nil : code == deferredPending ? .deferred : .withheld
    }
    return fallback?[ObjectIdentifier(definition)]
  }

  func has(_ definition: Definition) -> Bool {
    if let id = ids.get(ObjectIdentifier(definition)) { return states[id] != deferredNone }
    return fallback?[ObjectIdentifier(definition)] != nil
  }

  func set(_ definition: Definition, _ value: StartupDeferral) {
    if let id = ids.get(ObjectIdentifier(definition)) {
      let previous = states[id]
      states[id] = value == .deferred ? deferredPending : deferredWithheld
      if previous == deferredNone { count += 1 }
      return
    }
    if fallback == nil { fallback = [:] }
    fallback![ObjectIdentifier(definition)] = value
  }

  @discardableResult
  func delete(_ definition: Definition) -> Bool {
    if let id = ids.get(ObjectIdentifier(definition)) {
      if states[id] == deferredNone { return false }
      states[id] = deferredNone
      count -= 1
      return true
    }
    return fallback?.removeValue(forKey: ObjectIdentifier(definition)) != nil
  }
}

/// A JavaScript array that several environments share.
final class SharedList<Item> {
  var items: [Item]

  init(_ items: [Item] = []) { self.items = items }
}

final class CallStack {
  var expressions: [Expression] = []
  var isFrozen = false
  var isSourcing = false
  let sources = WeakMap<ObjectValue, Expression>()
  var childExpressions: [Expression] = []
  var childValues: [Value] = []
  var childStart = 0
  let failures = WeakMap<TlaError, Expression>()
  var fingerprint: FingerprintFailure?
}

struct FingerprintFailure {
  let sources: [Expression]
  let reason: String
}

typealias Evaluator = (_ context: Context) throws -> Value

struct Context {
  var environment: Environment
  var scope: Scope?
  var state: State?
  var next: State?
  var isKeepLazy = false
  var isNaming = false
  // Whether the context evaluates a primed expression, which TLC evaluates with no next state.
  var isPrimed = false
}
