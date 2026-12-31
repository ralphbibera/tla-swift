/// tla-ts src/evaluate.ts, the interface Builtin.

final class Builtin {
  let name: String
  let arity: Int
  var evaluate: (ValueArray, Context?) throws -> Value
  var evaluateUnary: ((Value) throws -> Value)?
  var evaluateBinary: ((Value, Value) throws -> Value)?
  var isStateLevel = false
  var isLevelConstant = false
  var isActionLevel = false
  var isLazy = false
  var isReplacedBodyAnalyzed = false
  var evaluateLazy: ((_ args: [Expression], _ context: Context) throws -> Value)?
  var kept: KeptEvaluation?
  var evaluateValues: ((_ args: ValueArray, _ context: Context) throws -> Value?)?
  var signature: String?

  init(
    name: String, arity: Int, evaluate: @escaping (ValueArray, Context?) throws -> Value,
    evaluateUnary: ((Value) throws -> Value)? = nil,
    evaluateBinary: ((Value, Value) throws -> Value)? = nil
  ) {
    self.name = name
    self.arity = arity
    self.evaluate = evaluate
    self.evaluateUnary = evaluateUnary
    self.evaluateBinary = evaluateBinary
  }

  /// `{ ...builtin }`
  func copy() -> Builtin {
    let copy = Builtin(
      name: name, arity: arity, evaluate: evaluate, evaluateUnary: evaluateUnary,
      evaluateBinary: evaluateBinary)
    copy.isStateLevel = isStateLevel
    copy.isLevelConstant = isLevelConstant
    copy.isActionLevel = isActionLevel
    copy.isLazy = isLazy
    copy.isReplacedBodyAnalyzed = isReplacedBodyAnalyzed
    copy.evaluateLazy = evaluateLazy
    copy.kept = kept
    copy.evaluateValues = evaluateValues
    copy.signature = signature
    return copy
  }
}

/// `(Value | undefined)[]`: a variable without a value holds `unassigned`.
typealias State = ValueArray

/// The `undefined` in a state. No specification can make this object.
// State access only compares this sentinel by identity.
nonisolated(unsafe) private let unassigned = OperatorValue(
  name: "undefined", arity: 0, javaClass: .opLambdaValue
) { _ in throw TlaEvaluationError("undefined") }

extension ValueArray {
  /// `Array(count).fill(undefined)`
  static func unassignedState(_ count: Int) -> State {
    State(repeating: .object(unassigned), count: count)
  }

  /// `state[index]`, which can be undefined.
  @inline(__always) func getAssigned(_ index: Int) -> Value? {
    guard index < items.count else { return nil }
    if case .object(let object) = items[index], object === unassigned { return nil }
    return items[index]
  }

  /// `state[index] = value`, where the value can be undefined. A JavaScript array grows on a write past its end.
  @inline(__always) func setAssigned(_ index: Int, _ value: Value?) {
    while index >= items.count { items.append(.object(unassigned)) }
    items[index] = value ?? .object(unassigned)
  }
}

func isComplete(_ partial: State) -> Bool {
  for index in 0..<partial.length where partial.getAssigned(index) == nil { return false }
  return true
}

// LazyValue#getCachedValue ignores TLC's KeepLazy, Init and Const flags.
enum EvalControl {
  case clear
  case enabled
  case primed
}
