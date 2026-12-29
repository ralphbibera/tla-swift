/// tla-ts src/evaluate.ts, the types of lines 146-535 and 575-585.

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#elseif canImport(Musl)
  import Musl
#endif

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
  /// An operator of a LET whose scope lookupScope gives, see Scope.frame.
  let isScopedAtLookup: Bool

  init(
    name: String, params: [OperatorParam], body: Expression, scope: Scope?, site: CodeSite?,
    definition: Definition? = nil, isScopedAtLookup: Bool = false
  ) {
    self.name = name
    self.params = params
    self.body = body
    self.scope = scope
    self.site = site
    self.definition = definition
    self.isScopedAtLookup = isScopedAtLookup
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

/// JavaScript collects a chain of a million thunks without recursion; Swift releases each scope inside the release of the thunk that holds it, which would run out of stack.
private enum ScopeRelease {
  private final class Buffer {
    var pending: [Unmanaged<Scope>] = []
    var isReleasing = false
  }

  private static let key: pthread_key_t = {
    var value = pthread_key_t()
    #if canImport(Darwin)
      let status = pthread_key_create(&value) { pointer in
        Unmanaged<Buffer>.fromOpaque(pointer).release()
      }
    #else
      let status = pthread_key_create(&value) { pointer in
        guard let pointer else { return }
        Unmanaged<Buffer>.fromOpaque(pointer).release()
      }
    #endif
    precondition(status == 0, "pthread_key_create failed with status \(status)")
    return value
  }()

  @inline(never) static func release(_ scope: Unmanaged<Scope>) {
    let buffer: Buffer
    if let pointer = pthread_getspecific(key) {
      buffer = Unmanaged<Buffer>.fromOpaque(pointer).takeUnretainedValue()
    } else {
      let created = Buffer()
      let retained = Unmanaged.passRetained(created)
      if pthread_setspecific(key, retained.toOpaque()) != 0 { retained.release() }
      buffer = created
    }
    buffer.pending.append(scope)
    if buffer.isReleasing { return }
    buffer.isReleasing = true
    defer { buffer.isReleasing = false }
    while let next = buffer.pending.popLast() { next.release() }
  }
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

  deinit {
    if isKnownUniquelyReferenced(&scope), let last = takeScope() { ScopeRelease.release(last) }
  }

  @inline(never) private func takeScope() -> Unmanaged<Scope>? {
    let taken = scope.map(Unmanaged.passRetained)
    scope = nil
    return taken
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

/// A name bound for evaluation. levels.ts has another Scope, LevelScope here.
final class Scope {
  let name: String
  var binding: ScopeBinding
  var parent: Scope?
  /// Not 0 for a definition of a LET: the number that all definitions of one evaluation of that LET share.
  /// Swift counts references, so a LET operator does not hold the scope that holds it: its closure has no
  /// scope here, and lookupScope gives it the scope where the walk entered this frame.
  let frame: Int

  init(name: String, binding: ScopeBinding, parent: Scope?, frame: Int = 0) {
    self.name = name
    self.binding = binding
    self.parent = parent
    self.frame = frame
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
  var sources = WeakMap<ObjectValue, Expression>()
  var childExpressions: [Expression] = []
  var childValues: [Value] = []
  var childStart = 0
  let failures = WeakMap<TlaError, Expression>()
  var fingerprint: FingerprintFailure?
}

final class FingerprintFailure {
  let sources: [Expression]
  let reason: String

  init(sources: [Expression], reason: String) {
    self.sources = sources
    self.reason = reason
  }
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
