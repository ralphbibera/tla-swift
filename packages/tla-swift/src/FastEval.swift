import Foundation

struct FastFallback: Error {}

enum FastDiagnostics {
  static let enabled = ProcessInfo.processInfo.environment["TLA_FAST_STATS"] == "1"
  private static var counts: [String: Int] = [:]
  private static var registered = false
  private static let lock = NSLock()

  static func record(_ key: String) {
    guard enabled else { return }
    lock.lock()
    if !registered {
      registered = true
      atexit { FastDiagnostics.dump() }
    }
    counts[key, default: 0] += 1
    lock.unlock()
  }

  static func dump() {
    lock.lock()
    let snapshot = counts.sorted(by: { $0.value > $1.value })
    lock.unlock()
    for (key, count) in snapshot {
      FileHandle.standardError.write(Data("FAST_STATS \(count) \(key)\n".utf8))
    }
  }
}

private func isPlainSetOrInterval(_ value: Value) -> Bool {
  switch value {
  case .set, .interval: return true
  default: return false
  }
}

final class FastFrame {
  // A frame is used by one evaluator call chain at a time.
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
    do {
      return .bool(try leftValue.isEqual(to: rightValue) != isNegated)
    } catch {
      throw FastFallback()
    }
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


final class FastBound {
  let domain: FastNode
  let slots: [Int]
  let isTuple: Bool

  init(domain: FastNode, slots: [Int], isTuple: Bool) {
    self.domain = domain
    self.slots = slots
    self.isTuple = isTuple
  }
}

func enumerateBounds(
  _ bounds: [FastBound], _ frame: FastFrame, _ body: () throws -> Bool
) throws -> Bool {
  var lists: [[Value]] = []
  lists.reserveCapacity(bounds.count)
  for bound in bounds {
    let domain = try bound.domain.evaluate(frame)
    guard domain.isEnumerable else { throw FastFallback() }
    if case .interval = domain { throw FastFallback() }
    lists.append(try StreamedElements.collectBounded(domain))
  }
  func visit(_ index: Int) throws -> Bool {
    guard index < bounds.count else { return try body() }
    let bound = bounds[index]
    let elements = lists[index]
    guard !elements.isEmpty else { return true }
    for element in elements {
      if bound.isTuple {
        guard let tuple = try? element.toTuple(), tuple.elements.count == bound.slots.count else {
          throw FastFallback()
        }
        for (slot, item) in zip(bound.slots, tuple.elements) { frame.slots[slot] = item }
      } else {
        guard bound.slots.count == 1 else { throw FastFallback() }
        frame.slots[bound.slots[0]] = element
      }
      if try !visit(index + 1) { return false }
    }
    return true
  }
  return try visit(0)
}

private final class FastForall: FastNode {
  let bounds: [FastBound]
  let body: FastNode

  init(_ bounds: [FastBound], _ body: FastNode) {
    self.bounds = bounds
    self.body = body
  }

  override func evaluate(_ frame: FastFrame) throws -> Value {
    var result = true
    _ = try enumerateBounds(bounds, frame) {
      guard case .bool(let value) = try body.evaluate(frame) else { throw FastFallback() }
      if !value {
        result = false
        return false
      }
      return true
    }
    return .bool(result)
  }
}

private final class FastExists: FastNode {
  let bounds: [FastBound]
  let body: FastNode

  init(_ bounds: [FastBound], _ body: FastNode) {
    self.bounds = bounds
    self.body = body
  }

  override func evaluate(_ frame: FastFrame) throws -> Value {
    var result = false
    _ = try enumerateBounds(bounds, frame) {
      guard case .bool(let value) = try body.evaluate(frame) else { throw FastFallback() }
      if value {
        result = true
        return false
      }
      return true
    }
    return .bool(result)
  }
}

private final class FastChoose: FastNode {
  let bound: FastBound
  let body: FastNode

  init(_ bound: FastBound, _ body: FastNode) {
    self.bound = bound
    self.body = body
  }

  override func evaluate(_ frame: FastFrame) throws -> Value {
    let domain = try bound.domain.evaluate(frame)
    guard domain.isEnumerable else { throw FastFallback() }
    if case .interval = domain { throw FastFallback() }
    let elements = try StreamedElements.collectBounded(domain)
    guard !elements.isEmpty else { throw FastFallback() }
    for element in elements {
      if bound.isTuple {
        guard let tuple = try? element.toTuple(), tuple.elements.count == bound.slots.count else {
          throw FastFallback()
        }
        for (slot, item) in zip(bound.slots, tuple.elements) { frame.slots[slot] = item }
      } else {
        guard bound.slots.count == 1 else { throw FastFallback() }
        frame.slots[bound.slots[0]] = element
      }
      guard case .bool(let isTrue) = try body.evaluate(frame) else { throw FastFallback() }
      if isTrue { return element }
    }
    throw FastFallback()
  }
}

private final class FastFunctionConstruction: FastNode {
  let bound: FastBound
  let body: FastNode

  init(_ bound: FastBound, _ body: FastNode) {
    self.bound = bound
    self.body = body
  }

  override func evaluate(_ frame: FastFrame) throws -> Value {
    guard !frame.control.contains(.keepsLazy) else { throw FastFallback() }
    let domain = try bound.domain.evaluate(frame)
    guard domain.isEnumerable else { throw FastFallback() }
    if case .interval(let interval) = domain {
      guard interval.low <= interval.high,
        Int64(interval.high) - Int64(interval.low) + 1 <= 2000
      else { throw FastFallback() }
    }
    let elements = try StreamedElements.collect(domain)
    guard elements.count <= 2000 else { throw FastFallback() }
    var values: [Value] = []
    values.reserveCapacity(elements.count)
    for element in elements {
      if bound.isTuple {
        guard let tuple = try? element.toTuple(), tuple.elements.count == bound.slots.count else {
          throw FastFallback()
        }
        for (slot, item) in zip(bound.slots, tuple.elements) { frame.slots[slot] = item }
      } else {
        guard bound.slots.count == 1 else { throw FastFallback() }
        frame.slots[bound.slots[0]] = element
      }
      values.append(try body.evaluate(frame))
    }
    if case .interval(let interval) = domain, !bound.isTuple, bound.slots.count == 1 {
      return .function(FunctionValue(interval: interval, values: values))
    }
    let isNormalized: Bool
    if case .set(let set) = domain { isNormalized = set.isNormalized } else { isNormalized = false }
    return .function(
      FunctionValue(domain: elements, values: values, isNormalized: isNormalized))
  }
}

private final class FastFunctionApply: FastNode {
  let function: FastNode
  let argument: FastNode

  init(_ function: FastNode, _ argument: FastNode) {
    self.function = function
    self.argument = argument
  }

  override func evaluate(_ frame: FastFrame) throws -> Value {
    let saveControl = frame.control
    frame.control.insert(.keepsLazy)
    defer { frame.control = saveControl }
    let target = try function.evaluate(frame)
    frame.control = saveControl
    let key = try argument.evaluate(frame)
    guard let result = try? target.apply(key, control: frame.control) else { throw FastFallback() }
    return result
  }
}

private final class FastRecord: FastNode {
  let names: [InternedString]
  let values: [FastNode]

  init(_ names: [InternedString], _ values: [FastNode]) {
    self.names = names
    self.values = values
  }

  override func evaluate(_ frame: FastFrame) throws -> Value {
    var evaluated: [Value] = []
    evaluated.reserveCapacity(values.count)
    for value in values { evaluated.append(try value.evaluate(frame)) }
    return .record(RecordValue(names: names, values: evaluated, isNormalized: false))
  }
}

private final class FastRecordSelect: FastNode {
  let base: FastNode
  let name: InternedString

  init(_ base: FastNode, _ name: InternedString) {
    self.base = base
    self.name = name
  }

  override func evaluate(_ frame: FastFrame) throws -> Value {
    let value = try base.evaluate(frame)
    guard case .record(let record) = value, let field = record.get(name) else {
      throw FastFallback()
    }
    return field
  }
}

private final class FastTuple: FastNode {
  let elements: [FastNode]

  init(_ elements: [FastNode]) { self.elements = elements }

  override func evaluate(_ frame: FastFrame) throws -> Value {
    var evaluated: [Value] = []
    evaluated.reserveCapacity(elements.count)
    for element in elements { evaluated.append(try element.evaluate(frame)) }
    return .tuple(TupleValue(evaluated))
  }
}

private final class FastSetEnum: FastNode {
  let elements: [FastNode]

  init(_ elements: [FastNode]) { self.elements = elements }

  override func evaluate(_ frame: FastFrame) throws -> Value {
    var evaluated: [Value] = []
    evaluated.reserveCapacity(elements.count)
    for element in elements { evaluated.append(try element.evaluate(frame)) }
    return .set(EnumeratedSet(evaluated, isNormalized: false))
  }
}

private final class FastBinaryValue: FastNode {
  enum Kind { case isIn, isNotIn, union, intersection, difference, isSubset }

  let kind: Kind
  let left: FastNode
  let right: FastNode

  init(_ kind: Kind, _ left: FastNode, _ right: FastNode) {
    self.kind = kind
    self.left = left
    self.right = right
  }

  override func evaluate(_ frame: FastFrame) throws -> Value {
    let leftValue = try left.evaluate(frame)
    let rightValue = try right.evaluate(frame)
    do {
      if !frame.control.contains(.keepsLazy) {
        var checkIntervals = true
        if kind == .union, leftValue.isReducible {
          checkIntervals = try !leftValue.isEmptySet()
        }
        if checkIntervals {
          try leftValue.checkIntervalSize()
          try rightValue.checkIntervalSize()
        }
      }
      switch kind {
      case .isIn: return .bool(try rightValue.contains(leftValue))
      case .isNotIn: return .bool(try !rightValue.contains(leftValue))
      case .union: return try leftValue.unite(rightValue)
      case .intersection: return try leftValue.intersect(rightValue)
      case .difference: return try leftValue.subtract(rightValue)
      case .isSubset:
        // EnumerableValue.isSubsetEq is a plain enumeration; other operand kinds
        // take the general evaluator before the fast node evaluates them twice.
        guard isPlainSetOrInterval(leftValue), isPlainSetOrInterval(rightValue) else {
          throw FastFallback()
        }
        return .bool(try leftValue.isSubset(of: rightValue))
      }
    } catch {
      throw FastFallback()
    }
  }
}

private final class FastExcept: FastNode {
  let base: FastNode
  let updates: [(path: [FastNode], value: FastNode)]

  init(_ base: FastNode, _ updates: [(path: [FastNode], value: FastNode)]) {
    self.base = base
    self.updates = updates
  }

  override func evaluate(_ frame: FastFrame) throws -> Value {
    var result = try base.evaluate(frame)
    for update in updates {
      var path: [Value] = []
      for element in update.path { path.append(try element.evaluate(frame)) }
      var baseValue: Value? = result
      for key in path { baseValue = try? baseValue?.select(key) }
      guard baseValue != nil else { throw FastFallback() }
      let replacement = try update.value.evaluate(frame)
      result = try result.updating(Update(path: path[...], value: replacement))
    }
    return result
  }
}

private final class FastBuiltinCall: FastNode {
  let builtin: Builtin
  let arguments: [FastNode]

  init(_ builtin: @escaping Builtin, _ arguments: [FastNode]) {
    self.builtin = builtin
    self.arguments = arguments
  }

  override func evaluate(_ frame: FastFrame) throws -> Value {
    var evaluated: [Value] = []
    evaluated.reserveCapacity(arguments.count)
    for argument in arguments { evaluated.append(try argument.evaluate(frame)) }
    do {
      return try builtin(BuiltinArguments(evaluated))
    } catch {
      throw FastFallback()
    }
  }
}

private final class FastInterval: FastNode {
  let left: FastNode
  let right: FastNode

  init(left: FastNode, right: FastNode) {
    self.left = left
    self.right = right
  }

  override func evaluate(_ frame: FastFrame) throws -> Value {
    guard case .integer(let low) = try left.evaluate(frame),
      case .integer(let high) = try right.evaluate(frame)
    else { throw FastFallback() }
    return .interval(Interval(low, high))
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

  var totalSlots: Int { slotCount }

  func saveBinding(_ symbol: Symbol, _ slot: Int) -> Int? {
    let key = ObjectIdentifier(symbol)
    let previous = parameterSlots[key]
    parameterSlots[key] = slot
    return previous
  }

  func restoreBinding(_ symbol: Symbol, _ previous: Int?) {
    parameterSlots[ObjectIdentifier(symbol)] = previous
  }

  func allocateSlot() -> Int {
    defer { slotCount += 1 }
    return slotCount
  }

  func compileNode(_ expression: Expression) -> FastNode? {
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
    case .conjunctionList, .disjunctionList:
      var nodes: [FastNode] = []
      for argument in expression.arguments {
        guard let compiled = compileNode(argument) else { return nil }
        nodes.append(compiled)
      }
      let isConjunction = expression.operation == .conjunctionList
      guard var result = nodes.first else { return FastValue(.bool(isConjunction)) }
      let kind: FastLogical.Kind = isConjunction ? .and : .or
      if nodes.count == 1 {
        return FastLogical(kind, result, FastValue(.bool(isConjunction)))
      }
      for node in nodes.dropFirst() {
        result = FastLogical(kind, result, node)
      }
      return result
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
    case .record:
      var names: [InternedString] = []
      var values: [FastNode] = []
      for (field, argument) in zip(expression.fields, expression.arguments) {
        names.append(InternedString.get(field))
        guard let compiled = compileNode(argument) else { return nil }
        values.append(compiled)
      }
      return FastRecord(names, values)
    case .recordSelect:
      guard expression.arguments.count == 1, let base = compileNode(expression.arguments[0])
      else { return nil }
      return FastRecordSelect(base, InternedString.get(expression.text))
    case .functionApply:
      guard expression.arguments.count == 2,
        let target = compileNode(expression.arguments[0]),
        let argument = compileNode(expression.arguments[1])
      else { return nil }
      return FastFunctionApply(target, argument)
    case .tuple:
      var elements: [FastNode] = []
      for argument in expression.arguments {
        guard let compiled = compileNode(argument) else { return nil }
        elements.append(compiled)
      }
      return FastTuple(elements)
    case .setEnumeration:
      var elements: [FastNode] = []
      for argument in expression.arguments {
        guard let compiled = compileNode(argument) else { return nil }
        elements.append(compiled)
      }
      return FastSetEnum(elements)
    case .isIn, .isNotIn, .isSubset:
      guard expression.arguments.count == 2,
        let left = compileNode(expression.arguments[0]),
        let right = compileNode(expression.arguments[1])
      else { return nil }
      let kind: FastBinaryValue.Kind =
        switch expression.operation {
        case .isIn: .isIn
        case .isNotIn: .isNotIn
        default: .isSubset
        }
      return FastBinaryValue(kind, left, right)
    case .except:
      guard let base = compileNode(expression.arguments[0]) else { return nil }
      var updates: [(path: [FastNode], value: FastNode)] = []
      for update in expression.updates {
        var path: [FastNode] = []
        for element in update.path {
          guard let compiled = compileNode(element) else { return nil }
          path.append(compiled)
        }
        guard let value = compileNode(update.value) else { return nil }
        updates.append((path, value))
      }
      return FastExcept(base, updates)
    case .boundedForall, .boundedExists:
      guard expression.arguments.count == 1,
        let bounds = compileBounds(expression), !bounds.isEmpty,
        let body = compileNode(expression.arguments[0])
      else { return nil }
      if expression.operation == .boundedForall {
        return FastForall(bounds, body)
      }
      return FastExists(bounds, body)
    case .boundedChoose:
      guard expression.arguments.count == 1, expression.bounds.count == 1,
        let bounds = compileBounds(expression), bounds.count == 1,
        let body = compileNode(expression.arguments[0])
      else { return nil }
      return FastChoose(bounds[0], body)
    case .function:
      guard expression.bounds.count == 1, expression.arguments.count == 1,
        let bounds = compileBounds(expression), bounds.count == 1,
        let body = compileNode(expression.arguments[0])
      else { return nil }
      return FastFunctionConstruction(bounds[0], body)
    default:
      return nil
    }
  }

  func compileBounds(_ expression: Expression) -> [FastBound]? {
    var result: [FastBound] = []
    for bound in expression.bounds {
      guard let domainExpression = bound.domain, let domain = compileNode(domainExpression) else {
        return nil
      }
      if !bound.isTuple && bound.symbols.count != 1 { return nil }
      var slots: [Int] = []
      for symbol in bound.symbols {
        let slot = allocateSlot()
        _ = saveBinding(symbol, slot)
        slots.append(slot)
      }
      result.append(FastBound(domain: domain, slots: slots, isTuple: bound.isTuple))
    }
    return result
  }

  private static func containsPrime(_ expression: Expression) -> Bool {
    if expression.operation == .prime { return true }
    if expression.arguments.contains(where: containsPrime) { return true }
    if expression.bounds.contains(where: { $0.domain.map(containsPrime) ?? false }) { return true }
    if let other = expression.other, containsPrime(other) { return true }
    return expression.updates.contains {
      $0.path.contains(where: containsPrime) || containsPrime($0.value)
    }
  }

  private func compileApply(_ expression: Expression) -> FastNode? {
    guard let symbol = expression.symbol else { return nil }
    if let replacement = symbol.replacement {
      switch replacement {
      case .value(let value): return FastValue(value)
      case .lazy(let lazy):
        guard lazy.context == nil else { return nil }
        return compileNode(lazy.expression)
      case .symbol: return nil
      }
    }
    if let definition = symbol.definition, definition.builtin != nil {
      return compileBuiltin(expression, symbol, definition)
    }
    if let definition = symbol.definition {
      guard symbol.kind == .definition, !definition.isRecursive, definition.builtin == nil,
        !Self.containsPrime(definition.body),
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

  private static let impureBuiltins: Set<String> = [
    "Print", "PrintT", "RandomSubset", "RandomSetOfSubsets", "RandomElement", "JavaTime",
    "TLCSet", "TLCGet", "TLCGetOrDefault", "TLCFP", "TLCModelValue", "TLCEval", "Trace",
    "CounterExample", "ToTrace", "AssertError", "TLCCache", "TLCEvalDefinition", "TLCDefer",
    "TLCGetOr", "Randomization",
  ]

  private func compileBuiltin(
    _ expression: Expression, _ symbol: Symbol, _ definition: OperatorDefinition
  ) -> FastNode? {
    if definition.module == "Naturals" || definition.module == "Integers",
      definition.parameters.count == 2, expression.arguments.count == 2,
      let left = compileNode(expression.arguments[0]),
      let right = compileNode(expression.arguments[1])
    {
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
      case "..":
        return FastInterval(left: left, right: right)
      default: return nil
      }
      return FastIntBinary(op, left, right)
    }
    if definition.parameters.count == 2, expression.arguments.count == 2,
      let left = compileNode(expression.arguments[0]),
      let right = compileNode(expression.arguments[1])
    {
      let kind: FastBinaryValue.Kind?
      switch symbol.name {
      case "\\cup": kind = .union
      case "\\cap": kind = .intersection
      case "\\": kind = .difference
      case "\\subseteq": kind = .isSubset
      default: kind = nil
      }
      if let kind {
        if kind == .isSubset {
          guard isPlainSetOrInterval(expression.arguments[0]),
            isPlainSetOrInterval(expression.arguments[1])
          else { return nil }
        }
        return FastBinaryValue(kind, left, right)
      }
    }
    return nil
  }

  private func isPlainSetOrInterval(_ expression: Expression) -> Bool {
    if expression.operation == .setEnumeration { return true }
    guard expression.operation == .apply, expression.arguments.count == 2,
      let name = expression.symbol?.name
    else { return false }
    return name == ".." || name == "interval"
  }
}
