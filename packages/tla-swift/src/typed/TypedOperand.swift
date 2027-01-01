import Foundation

/// Why the typed engine leaves a spec to the interpreter.
struct TypedDecline: Error {
  let reason: String

  init(_ reason: String = "unsupported expression", file: String = #fileID, line: Int = #line) {
    self.reason = "\(reason) (\(file):\(line))"
  }
}

/// A variable whose values the inference has not met yet.
struct TypedUnknownVariable: Error {}

enum TypedOperand {
  case constant(Value)
  case register(Int32, TypedShape)
  /// The code before it always hands the search to the interpreter.
  case unreachable
}

enum TypedTruth {
  case constant(Bool)
  case dynamic
  case unreachable
}

struct TypedThunk {
  let flag: Int32
  let start: Int32
  let end: Int32
  let operand: TypedOperand
  let reads: TypedReads
  let isKept: Bool
}

struct TypedReads {
  var current: UInt64 = 0
  var next: UInt64 = 0
}

/// The value of @, which another state gives when a prime encloses it.
struct TypedAt {
  let operand: TypedOperand
  let isPrimed: Bool
}

/// What a local name stands for. TLC evaluates an argument or a LET definition when it is first read.
final class TypedBinding {
  enum Kind {
    case operand(TypedOperand)
    case expression(Expression)
    case `operator`(params: [OperatorParam], body: Expression)
    case function(Expression)
  }

  let kind: Kind
  let scope: TypedScope
  let at: TypedAt?
  let flags: [Int32]
  var thunks: [TypedThunk?] = [nil, nil]

  init(_ kind: Kind, scope: TypedScope = [:], at: TypedAt? = nil, flags: [Int32] = []) {
    self.kind = kind
    self.scope = scope
    self.at = at
    self.flags = flags
  }

  var constant: Value? {
    if case .operand(.constant(let value)) = kind { return value }
    return nil
  }
}

typealias TypedScope = [String: TypedBinding]

struct TypedContext {
  var scope: TypedScope = [:]
  var at: TypedAt?
  var isPrimedAllowed = false
  var isPrimed = false
  var isInit = false
  var isConstraint = false
  var assigned: UInt64 = .max
  var callDepth = 0
  var calls: [ObjectIdentifier: TypedCall] = [:]
}

struct TypedCall {
  var constants: [Value?]
  var depth: Int
}

/// The names an expression takes from its scope, and whether it reads a state.
struct TypedFreeNames {
  var names: Set<String> = []
  var isDynamic = false

  mutating func merge(_ other: TypedFreeNames) {
    names.formUnion(other.names)
    isDynamic = isDynamic || other.isDynamic
  }
}

/// Where a quantifier, a CHOOSE or a set constructor takes its elements from.
enum TypedSource {
  case values([Value])
  case set(Int32, TypedUniverse)
  case range(Int32, Int32)
  case operands([TypedOperand])
  case ordered(Int32)
  case unreachable
}

typealias TypedJump = (_ isTaken: Bool, _ jumps: inout [Int32]) throws -> TypedTruth
