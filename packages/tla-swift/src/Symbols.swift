import Foundation

enum Level: Int, Comparable {
  case constant, state, action, temporal

  static func < (left: Level, right: Level) -> Bool { left.rawValue < right.rawValue }
}

final class Symbol: Hashable {
  enum Kind { case constant, variable, parameter, definition }

  let name: String
  let kind: Kind
  let arity: Int
  // Symbols are resolved before evaluation starts.
  @exclusivity(unchecked) var location: Location
  // Symbols are resolved before evaluation starts.
  @exclusivity(unchecked) var definition: OperatorDefinition?
  // Symbols are resolved before evaluation starts.
  @exclusivity(unchecked) var instanceSource: Symbol?
  // Symbols are resolved before evaluation starts.
  @exclusivity(unchecked) var isTheoremOrAssumption = false
  /// The position of a variable in a state.
  // Symbols are resolved before evaluation starts.
  @exclusivity(unchecked) var index = -1
  /// What the config file or a built-in module puts in place of this symbol.
  // Symbols are resolved before evaluation starts.
  @exclusivity(unchecked) var replacement: Binding?
  /// A constant definition that is safe to evaluate once on first use.
  var isMemoizableConstant = false

  static let exceptBase = Symbol("@", .parameter, at: .unknown)

  init(_ name: String, _ kind: Kind, arity: Int = 0, at location: Location) {
    self.name = name
    self.kind = kind
    self.arity = arity
    self.location = location
  }

  static func == (left: Symbol, right: Symbol) -> Bool { left === right }

  func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
}

struct BuiltinArguments: RandomAccessCollection {
  private let storage: [Value]?
  private let first: Value?
  private let second: Value?
  private let third: Value?
  private let length: Int

  var startIndex: Int { 0 }
  var endIndex: Int { length }

  init() {
    storage = nil
    first = nil
    second = nil
    third = nil
    length = 0
  }

  init(_ first: Value) {
    storage = nil
    self.first = first
    second = nil
    third = nil
    length = 1
  }

  init(_ first: Value, _ second: Value) {
    storage = nil
    self.first = first
    self.second = second
    third = nil
    length = 2
  }

  init(_ first: Value, _ second: Value, _ third: Value) {
    storage = nil
    self.first = first
    self.second = second
    self.third = third
    length = 3
  }

  init(_ values: [Value]) {
    storage = values
    first = nil
    second = nil
    third = nil
    length = values.count
  }

  subscript(index: Int) -> Value {
    if let storage { return storage[index] }
    switch index {
    case 0: return first!
    case 1: return second!
    default: return third!
    }
  }
}

typealias Builtin = (BuiltinArguments) throws -> Value

final class OperatorDefinition {
  let name: String
  let parameters: [Symbol]
  let location: Location
  let module: String
  let isLocal: Bool
  // Definitions are frozen once the specification is built.
  @exclusivity(unchecked) var body: Expression
  // Definitions are frozen once the specification is built.
  @exclusivity(unchecked) var isRecursive = false
  // Definitions are frozen once the specification is built.
  @exclusivity(unchecked) var isFunctionDefinition = false
  // Definitions are frozen once the specification is built.
  @exclusivity(unchecked) var isInstance = false
  // Definitions are frozen once the specification is built.
  @exclusivity(unchecked) var isTheorem = false
  // Definitions are frozen once the specification is built.
  @exclusivity(unchecked) var isSelection = false
  // Definitions are frozen once the specification is built.
  @exclusivity(unchecked) var builtin: Builtin?

  init(
    name: String, parameters: [Symbol], body: Expression, location: Location, module: String,
    isLocal: Bool
  ) {
    self.name = name
    self.parameters = parameters
    self.body = body
    self.location = location
    self.module = module
    self.isLocal = isLocal
  }
}

enum Binding {
  case value(Value)
  case lazy(LazyValue)
  case symbol(Symbol)
}

final class EnabledBranch {
  let base: Int
  private var symbols: [Symbol: Symbol] = [:]
  private var count = 0

  init(base: Int) { self.base = base }
  var enabledCount: Int { count }

  func reserve(_ symbol: Symbol) {
    guard symbols[symbol] == nil else { return }
    let fresh = Symbol("\(symbol.name)@ENABLED", .variable, at: symbol.location)
    fresh.index = base + count
    symbols[symbol] = fresh
    count += 1
  }

  func slot(for symbol: Symbol) -> Symbol? { symbols[symbol] }
}

final class Context {
  /// Nil marks where `ENABLED` starts, beyond which primed variables ignore substitutions.
  let symbol: Symbol?
  let binding: Binding?
  let next: Context?
  private let definitionNext: Context?
  private let variableNext: Context?
  private let enabledBranch: EnabledBranch?

  init(_ symbol: Symbol, _ binding: Binding, _ next: Context?) {
    self.symbol = symbol
    self.binding = binding
    self.next = next
    definitionNext = next?.definitionStart
    variableNext = next?.variableStart
    enabledBranch = nil
  }

  private init(branch next: Context?, enabled: EnabledBranch) {
    symbol = nil
    binding = nil
    self.next = next
    definitionNext = next?.definitionStart
    variableNext = next?.variableStart
    enabledBranch = enabled
  }

  private var definitionStart: Context? {
    symbol?.kind == .definition ? self : definitionNext
  }

  private var variableStart: Context? {
    symbol == nil || symbol?.kind == .variable ? self : variableNext
  }

  static func branch(_ context: Context?, base: Int = 0) -> Context {
    let enabled = EnabledBranch(base: base)
    var current = context
    while let context = current {
      if let symbol = context.symbol, symbol.kind == .variable { enabled.reserve(symbol) }
      current = context.next
    }
    return Context(branch: context, enabled: enabled)
  }

  var enabledCount: Int { enabledBranch?.enabledCount ?? 0 }

  func lookup(_ symbol: Symbol, stopsAtBranch: Bool = false) -> Binding? {
    switch symbol.kind {
    case .definition:
      var current = symbol.kind == .definition && self.symbol?.kind == .definition
        ? self : definitionNext
      while let context = current {
        if context.symbol === symbol { return context.binding }
        current = context.definitionNext
      }
      return nil
    case .variable:
      var current = self.symbol == nil || self.symbol?.kind == .variable ? self : variableNext
      var branchSlot: Symbol?
      while let context = current {
        if context.symbol === symbol { return context.binding }
        if stopsAtBranch && context.symbol == nil, branchSlot == nil {
          branchSlot = context.enabledBranch?.slot(for: symbol)
        }
        current = context.variableNext
      }
      return branchSlot.map { .symbol($0) }
    default:
      var current: Context? = self
      while let context = current {
        if context.symbol === symbol { return context.binding }
        if stopsAtBranch && context.symbol == nil {
          if let slot = context.enabledBranch?.slot(for: symbol) { return .symbol(slot) }
          return nil
        }
        current = context.next
      }
      return nil
    }
  }
}

final class LazyValue {
  private struct Cache {
    let value: Value
    let state: State?
    let next: State?
    let control: Control
  }

  let expression: Expression
  let context: Context?
  private let isCachable: Bool
  private var cache: Cache?
  private let lock = NSLock()

  init(_ expression: Expression, _ context: Context?, isCachable: Bool = true) {
    self.expression = expression
    self.context = context
    self.isCachable = isCachable
  }

  private func agrees(_ cached: State?, _ current: State?) -> Bool {
    guard let cached else { return current == nil }
    guard let current else { return false }
    for item in cached.others {
      guard let other = current.others.first(where: { $0.symbol === item.symbol })?.value,
        (try? item.value.isEqual(to: other)) == true
      else { return false }
    }
    for (index, value) in cached.values.enumerated() {
      guard let value else { continue }
      guard index < current.values.count, let other = current.values[index],
        (try? value.isEqual(to: other)) == true
      else { return false }
    }
    return true
  }

  func cachedValue(_ state: State?, _ next: State?, _ control: Control) -> Value? {
    lock.lock()
    let cache = self.cache
    lock.unlock()
    guard let cache, cache.control == control,
      agrees(cache.state, state), agrees(cache.next, next)
    else { return nil }
    return cache.value
  }

  func evaluate(
    _ evaluator: Evaluator, _ state: State?, _ next: State?, _ control: Control
  ) throws -> Value {
    if let value = cachedValue(state, next, control) { return value }
    let version = CheckSession.current.dynamicVersion
    let value = try evaluator.evaluate(expression, context, state, next, control)
    if isCachable, CheckSession.current.dynamicVersion == version {
      lock.lock()
      cache = Cache(
        value: value, state: state?.copy(), next: next?.copy(), control: control)
      lock.unlock()
    }
    return value
  }
}

final class State {
  // Only the checker thread owning this scope touches the field.
  @exclusivity(unchecked) private(set) var values: [Value?]
  @exclusivity(unchecked) var others: [(symbol: Symbol, value: Value)] = []
  /// Changes with every assignment, so that cached values know when they are stale.
  // Only the checker thread owning this scope touches the field.
  @exclusivity(unchecked) private(set) var version = 0

  init(count: Int) { values = Array(repeating: nil, count: count) }

  private init(values: [Value?], others: [(symbol: Symbol, value: Value)] = []) {
    self.values = values
    self.others = others
  }

  var isComplete: Bool { !values.contains { $0 == nil } }

  func copy() -> State { State(values: values, others: others) }

  func extended(by count: Int) -> State {
    State(values: values + Array(repeating: nil, count: count))
  }

  func overlay(on base: State) -> State {
    var merged = base.values
    for index in values.indices where values[index] != nil {
      merged[index] = values[index]
    }
    var mergedOthers = base.others
    for item in others {
      if let position = mergedOthers.firstIndex(where: { $0.symbol === item.symbol }) {
        mergedOthers[position] = item
      } else {
        mergedOthers.append(item)
      }
    }
    return State(values: merged, others: mergedOthers)
  }

  func assign(_ value: Value?, to variable: Symbol) {
    defer { version += 1 }
    if variable.index < 0 {
      others.removeAll { $0.symbol === variable }
      if let value { others.append((variable, value)) }
      return
    }
    values[variable.index] = value
  }

  func assignValue(_ value: Value?, at index: Int) {
    values[index] = value
    version += 1
  }

  subscript(variable: Symbol) -> Value? {
    if variable.index < 0 {
      return others.first { $0.symbol === variable }?.value
    }
    return variable.index < values.count ? values[variable.index] : nil
  }
}

struct Control: OptionSet {
  let rawValue: Int

  static let keepsLazy = Control(rawValue: 1)
  static let primed = Control(rawValue: 2)
  static let enabled = Control(rawValue: 4)

  /// How `x'` is evaluated.
  var priming: Control { contains(.enabled) ? union(.primed) : self }
}

final class Closure {
  let evaluator: Evaluator
  let body: Expression
  let context: Context?
  let state: State?
  let next: State?
  let control: Control

  init(
    _ evaluator: Evaluator, _ body: Expression, _ context: Context?, _ state: State?,
    _ next: State?, _ control: Control
  ) {
    self.evaluator = evaluator
    self.body = body
    self.context = context
    self.state = state?.copy()
    self.next = next?.copy()
    self.control = control
  }

  func evaluate(in context: Context?, control: Control? = nil) throws -> Value {
    try evaluator.evaluate(body, context, state, next, control ?? self.control)
  }
}
