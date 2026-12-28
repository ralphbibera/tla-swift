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
    copy.signature = signature
    return copy
  }
}
