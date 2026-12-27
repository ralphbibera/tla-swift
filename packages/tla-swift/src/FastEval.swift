import Foundation

struct FastFallback: Error {}

final class FastFrame {
  @exclusivity(unchecked) var state: State?
  @exclusivity(unchecked) var next: State?
  @exclusivity(unchecked) var control: Control = []
  @exclusivity(unchecked) var slots: [Value] = []
}

class FastNode {
  func evaluate(_ frame: FastFrame) throws -> Value { throw FastFallback() }
}

private final class FastValue: FastNode {
  let value: Value

  init(_ value: Value) { self.value = value }

  override func evaluate(_ frame: FastFrame) throws -> Value { value }
}

private final class FastVariable: FastNode {
  let slot: Int

  init(_ slot: Int) { self.slot = slot }

  override func evaluate(_ frame: FastFrame) throws -> Value {
    guard let state = frame.state, slot < state.values.count, let value = state.values[slot] else {
      throw FastFallback()
    }
    return value
  }
}

private final class FastSlot: FastNode {
  let index: Int

  init(_ index: Int) { self.index = index }

  override func evaluate(_ frame: FastFrame) throws -> Value {
    guard index < frame.slots.count else { throw FastFallback() }
    return frame.slots[index]
  }
}

private final class FastCall: FastNode {
  let slotIndices: [Int]
  let arguments: [FastNode]
  let body: FastNode

  init(_ slotIndices: [Int], _ arguments: [FastNode], _ body: FastNode) {
    self.slotIndices = slotIndices
    self.arguments = arguments
    self.body = body
  }

  override func evaluate(_ frame: FastFrame) throws -> Value {
    for (slot, argument) in zip(slotIndices, arguments) {
      frame.slots[slot] = try argument.evaluate(frame)
    }
    return try body.evaluate(frame)
  }
}

private final class FastPrime: FastNode {
  let child: FastNode

  init(_ child: FastNode) { self.child = child }

  override func evaluate(_ frame: FastFrame) throws -> Value {
    let savedState = frame.state
    let savedNext = frame.next
    let savedControl = frame.control
    frame.state = savedNext
    frame.next = nil
    frame.control = savedControl.priming
    defer {
      frame.state = savedState
      frame.next = savedNext
      frame.control = savedControl
    }
    return try child.evaluate(frame)
  }
}

enum FastIntOp {
  case plus, minus, times, divide, modulo
  case less, lessEqual, greater, greaterEqual
  case equal, notEqual
}

private final class FastIntBinary: FastNode {
  let op: FastIntOp
  let left: FastNode
  let right: FastNode

  init(_ op: FastIntOp, _ left: FastNode, _ right: FastNode) {
    self.op = op
    self.left = left
    self.right = right
  }

  override func evaluate(_ frame: FastFrame) throws -> Value {
    let leftValue = try left.evaluate(frame)
    let rightValue = try right.evaluate(frame)
    guard case .integer(let leftNumber) = leftValue,
      case .integer(let rightNumber) = rightValue
    else { throw FastFallback() }
    switch op {
    case .plus:
      guard let result = Int32(exactly: Int(leftNumber) + Int(rightNumber)) else {
        throw FastFallback()
      }
      return .integer(result)
    case .minus:
      guard let result = Int32(exactly: Int(leftNumber) - Int(rightNumber)) else {
        throw FastFallback()
      }
      return .integer(result)
    case .times:
      guard let result = Int32(exactly: Int(leftNumber) * Int(rightNumber)) else {
        throw FastFallback()
      }
      return .integer(result)
    case .divide:
      guard rightNumber != 0, !(leftNumber == Int32.min && rightNumber == -1) else {
        throw FastFallback()
      }
      var quotient = leftNumber / rightNumber
      if ((leftNumber < 0 && rightNumber > 0) || (leftNumber > 0 && rightNumber < 0))
        && quotient * rightNumber != leftNumber
      {
        quotient -= 1
      }
      return .integer(quotient)
    case .modulo:
      guard rightNumber > 0 else { throw FastFallback() }
      let remainder = leftNumber % rightNumber
      return .integer(remainder < 0 ? remainder + rightNumber : remainder)
    case .less: return .bool(leftNumber < rightNumber)
    case .lessEqual: return .bool(leftNumber <= rightNumber)
    case .greater: return .bool(leftNumber > rightNumber)
    case .greaterEqual: return .bool(leftNumber >= rightNumber)
    case .equal: return .bool(leftNumber == rightNumber)
    case .notEqual: return .bool(leftNumber != rightNumber)
    }
  }
}

private final class FastEqual: FastNode {
  let isNegated: Bool
  let left: FastNode
  let right: FastNode

  init(_ isNegated: Bool, _ left: FastNode, _ right: FastNode) {
    self.isNegated = isNegated
    self.left = left
    self.right = right
  }

  override func evaluate(_ frame: FastFrame) throws -> Value {
    let leftValue = try left.evaluate(frame)
    let rightValue = try right.evaluate(frame)
    if case .integer(let leftNumber) = leftValue, case .integer(let rightNumber) = rightValue {
      return .bool((leftNumber == rightNumber) != isNegated)
    }
    if case .bool(let leftBool) = leftValue, case .bool(let rightBool) = rightValue {
      return .bool((leftBool == rightBool) != isNegated)
    }
    if case .string(let leftString) = leftValue, case .string(let rightString) = rightValue {
      return .bool((leftString === rightString) != isNegated)
    }
    throw FastFallback()
  }
}

private final class FastNot: FastNode {
  let child: FastNode

  init(_ child: FastNode) { self.child = child }

  override func evaluate(_ frame: FastFrame) throws -> Value {
    guard case .bool(let value) = try child.evaluate(frame) else { throw FastFallback() }
    return .bool(!value)
  }
}

private final class FastLogical: FastNode {
  enum Kind { case and, or, implies, equivalent }

  let kind: Kind
  let left: FastNode
  let right: FastNode

  init(_ kind: Kind, _ left: FastNode, _ right: FastNode) {
    self.kind = kind
    self.left = left
    self.right = right
  }

  override func evaluate(_ frame: FastFrame) throws -> Value {
    guard case .bool(let leftValue) = try left.evaluate(frame) else { throw FastFallback() }
    switch kind {
    case .and:
      if !leftValue { return .bool(false) }
      guard case .bool(let rightValue) = try right.evaluate(frame) else { throw FastFallback() }
      return .bool(rightValue)
    case .or:
      if leftValue { return .bool(true) }
      guard case .bool(let rightValue) = try right.evaluate(frame) else { throw FastFallback() }
      return .bool(rightValue)
    case .implies:
      if !leftValue { return .bool(true) }
      guard case .bool(let rightValue) = try right.evaluate(frame) else { throw FastFallback() }
      return .bool(rightValue)
    case .equivalent:
      guard case .bool(let rightValue) = try right.evaluate(frame) else { throw FastFallback() }
      return .bool(leftValue == rightValue)
    }
  }
}

private final class FastIf: FastNode {
  let condition: FastNode
  let whenTrue: FastNode
  let whenFalse: FastNode

  init(_ condition: FastNode, _ whenTrue: FastNode, _ whenFalse: FastNode) {
    self.condition = condition
    self.whenTrue = whenTrue
    self.whenFalse = whenFalse
  }

  override func evaluate(_ frame: FastFrame) throws -> Value {
    guard case .bool(let value) = try condition.evaluate(frame) else { throw FastFallback() }
    return try (value ? whenTrue : whenFalse).evaluate(frame)
  }
}

enum FastCompilation {
  case unchecked, unsupported, program(FastProgram)
}

final class FastProgram {
  private let root: FastNode
  let slotCount: Int

  fileprivate init(_ root: FastNode, slotCount: Int) {
    self.root = root
    self.slotCount = slotCount
  }

  func evaluate(_ frame: FastFrame) throws -> Value {
    if frame.slots.count < slotCount {
      frame.slots = Array(repeating: .bool(false), count: slotCount)
    }
    return try root.evaluate(frame)
  }
}

final class FastCompiler {
  private var budget = 256
  private var active: Set<ObjectIdentifier> = []
  private var parameterSlots: [ObjectIdentifier: Int] = [:]
  private var slotCount = 0

  static func compile(_ expression: Expression) -> FastProgram? {
    let compiler = FastCompiler()
    guard let node = compiler.compileNode(expression) else { return nil }
    return FastProgram(node, slotCount: compiler.slotCount)
  }

  private func compileNode(_ expression: Expression) -> FastNode? {
    budget -= 1
    guard budget >= 0 else { return nil }
    if let value = expression.value { return FastValue(value) }
    switch expression.operation {
    case .label:
      return compileNode(expression.arguments[0])
    case .numeral:
      guard let number = Int32(expression.text) else { return nil }
      return FastValue(.integer(number))
    case .string:
      return FastValue(.string(expression.text))
    case .apply:
      return compileApply(expression)
    case .equal, .notEqual:
      guard expression.arguments.count == 2,
        let left = compileNode(expression.arguments[0]),
        let right = compileNode(expression.arguments[1])
      else { return nil }
      return FastEqual(expression.operation == .notEqual, left, right)
    case .and, .or, .implies, .equivalent:
      guard expression.arguments.count == 2,
        let left = compileNode(expression.arguments[0]),
        let right = compileNode(expression.arguments[1])
      else { return nil }
      let kind: FastLogical.Kind =
        switch expression.operation {
        case .and: .and
        case .or: .or
        case .implies: .implies
        default: .equivalent
        }
      return FastLogical(kind, left, right)
    case .not:
      guard expression.arguments.count == 1, let child = compileNode(expression.arguments[0])
      else { return nil }
      return FastNot(child)
    case .ifThenElse:
      guard expression.arguments.count == 3,
        let condition = compileNode(expression.arguments[0]),
        let whenTrue = compileNode(expression.arguments[1]),
        let whenFalse = compileNode(expression.arguments[2])
      else { return nil }
      return FastIf(condition, whenTrue, whenFalse)
    case .prime:
      guard expression.arguments.count == 1, let child = compileNode(expression.arguments[0])
      else { return nil }
      return FastPrime(child)
    default:
      return nil
    }
  }

  private func compileApply(_ expression: Expression) -> FastNode? {
    guard let symbol = expression.symbol, symbol.replacement == nil else { return nil }
    if let definition = symbol.definition, definition.builtin != nil {
      return compileBuiltin(expression, symbol, definition)
    }
    if let definition = symbol.definition {
      guard symbol.kind == .definition, !definition.isRecursive, definition.builtin == nil,
        symbol.name != "Trace", symbol.name != "AssertError", symbol.name != "TLCCache",
        symbol.name != "TLCEvalDefinition", symbol.name != "TLCDefer",
        symbol.name != "TLCEval", symbol.name != "TLCGet", symbol.name != "TLCSet",
        definition.module != "TLCExt", definition.module != "TLC",
        definition.parameters.count == expression.arguments.count,
        definition.parameters.allSatisfy({ $0.arity == 0 })
      else { return nil }
      let key = ObjectIdentifier(definition)
      guard !active.contains(key) else { return nil }
      active.insert(key)
      defer { active.remove(key) }
      if definition.parameters.isEmpty { return compileNode(definition.body) }
      var arguments: [FastNode] = []
      for argument in expression.arguments {
        guard let compiled = compileNode(argument) else { return nil }
        arguments.append(compiled)
      }
      var slots: [Int] = []
      var saved: [(ObjectIdentifier, Int?)] = []
      for parameter in definition.parameters {
        let key = ObjectIdentifier(parameter)
        saved.append((key, parameterSlots[key]))
        parameterSlots[key] = slotCount
        slots.append(slotCount)
        slotCount += 1
      }
      let body = compileNode(definition.body)
      for (key, previous) in saved { parameterSlots[key] = previous }
      guard let body else { return nil }
      return FastCall(slots, arguments, body)
    }
    if symbol.kind == .parameter, symbol.arity == 0 {
      guard let index = parameterSlots[ObjectIdentifier(symbol)] else { return nil }
      return FastSlot(index)
    }
    guard symbol.kind == .variable, symbol.arity == 0, symbol.index >= 0 else { return nil }
    return FastVariable(symbol.index)
  }

  private func compileBuiltin(
    _ expression: Expression, _ symbol: Symbol, _ definition: OperatorDefinition
  ) -> FastNode? {
    guard definition.parameters.count == 2, expression.arguments.count == 2,
      definition.module == "Naturals" || definition.module == "Integers",
      let left = compileNode(expression.arguments[0]),
      let right = compileNode(expression.arguments[1])
    else { return nil }
    let op: FastIntOp
    switch symbol.name {
    case "+": op = .plus
    case "-": op = .minus
    case "*": op = .times
    case "\\div": op = .divide
    case "%": op = .modulo
    case "<": op = .less
    case "\\leq": op = .lessEqual
    case ">": op = .greater
    case "\\geq": op = .greaterEqual
    default: return nil
    }
    return FastIntBinary(op, left, right)
  }
}
