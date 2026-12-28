import Foundation

/// A small typed execution tier for specifications whose state variables are plain values.
/// Anything outside the supported fragment declines, leaving the general checker to run.
final class TypedTier {
  struct Unsupported: Error {}

  struct Summary {
    let generated: Int
    let distinct: Int
    let depth: Int
    let fingerprints: Set<UInt64>
  }

  struct ShapeField: Equatable {
    let name: String
    let shape: Shape
  }

  struct FunctionShape: Equatable {
    let keyShape: Shape
    let keys: [Int64]
    let range: Shape
  }

  struct SetShape: Equatable {
    let element: Shape
    let universe: [[Int64]]
  }

  enum KeyDomain: Equatable {
    case ints([Int32])
    case bools([Bool])
    case strings([String])
    case models([String])
  }

  indirect enum Shape: Equatable {
    case int
    case bool
    case string
    case model
    case tuple([Shape])
    case record([ShapeField])
    case function(FunctionShape)
    case set(SetShape)

    var words: Int {
      switch self {
      case .int, .bool, .string, .model: return 1
      case .tuple(let elements): return elements.reduce(0) { $0 + $1.words }
      case .record(let fields): return fields.reduce(0) { $0 + $1.shape.words }
      case .function(let info): return info.keys.count * info.range.words
      case .set: return 1
      }
    }

    func matches(_ other: Shape) -> Bool { self == other }
  }

  final class InferredType {
    enum Kind {
      case unknown
      case int([Int32]?)
      case bool
      case string
      case model
      case tuple([InferredType])
      case record([String: InferredType])
      case function(KeyDomain?, InferredType)
      case set(InferredType)
    }

    var kind: Kind
    var link: InferredType?

    init(_ kind: Kind = .unknown) { self.kind = kind }

    func find() -> InferredType {
      var current = self
      while let next = current.link { current = next }
      var node = self
      while let next = node.link, next !== current {
        node.link = current
        node = next
      }
      return current
    }
  }

  final class Node {
    enum Kind {
      case constant(Int64)
      case constantWords([Int64])
      case variable(Int)
      case add(Node, Node)
      case subtract(Node, Node)
      case multiply(Node, Node)
      case divide(Node, Node)
      case modulo(Node, Node)
      case less(Node, Node)
      case lessEqual(Node, Node)
      case greater(Node, Node)
      case greaterEqual(Node, Node)
      case equal(Node, Node)
      case notEqual(Node, Node)
      case and(Node, Node)
      case or(Node, Node)
      case not(Node)
      case ifThenElse(Node, Node, Node)
      case record([Node])
      case recordSelect(Node, Int, Int)
      case tuple([Node])
      case tupleSelect(Node, Int, Int)
      case functionMap([Node])
      case functionApply(Node, Node, FunctionShape)
      case functionExcept(Node, Node, Node, FunctionShape)
      case recordExcept(Node, Int, Int, Node)
      case at(Int)
      case local(Int)
      case setLiteral([Node], SetShape)
      case isIn(Node, Node, SetShape, Bool)
      case setUnion(Node, Node)
      case setIntersection(Node, Node)
      case setDifference(Node, Node)
      case setIsSubset(Node, Node)
      case setQuantifier(Node, Node, Int, SetShape, Bool)
      case setChoose(Node, Node, Int, SetShape)
      case choose([(Node, Node)])
    }

    let kind: Kind
    let shape: Shape
    let tempOffset: Int
    var tempWords: Int

    init(_ kind: Kind, _ shape: Shape, tempOffset: Int = 0, tempWords: Int = 0) {
      self.kind = kind
      self.shape = shape
      self.tempOffset = tempOffset
      self.tempWords = tempWords
    }

    func evaluate(
      _ state: UnsafePointer<Int64>, _ locals: UnsafeMutablePointer<Int64>,
      _ scratch: UnsafeMutablePointer<Int64>, into out: UnsafeMutablePointer<Int64>
    ) throws {
      switch kind {
      case .constant(let value):
        out[0] = value
      case .constantWords(let words):
        for index in 0..<shape.words { out[index] = words[index] }
      case .variable(let offset):
        for index in 0..<shape.words { out[index] = state[offset + index] }
        switch shape {
        case .int:
          let word = out[0]
          guard word >= Int64(Int32.min), word <= Int64(Int32.max) else { throw Unsupported() }
        case .bool:
          guard out[0] == 0 || out[0] == 1 else { throw Unsupported() }
        case .string, .model:
          guard out[0] >= 0 else { throw Unsupported() }
        default:
          break
        }
      case .add(let left, let right):
        let (a, b) = (try left.integer(state, locals, scratch), try right.integer(state, locals, scratch))
        guard let result = Int32(exactly: Int64(a) + Int64(b)) else { throw Unsupported() }
        out[0] = Int64(result)
      case .subtract(let left, let right):
        let (a, b) = (try left.integer(state, locals, scratch), try right.integer(state, locals, scratch))
        guard let result = Int32(exactly: Int64(a) - Int64(b)) else { throw Unsupported() }
        out[0] = Int64(result)
      case .multiply(let left, let right):
        let (a, b) = (try left.integer(state, locals, scratch), try right.integer(state, locals, scratch))
        guard let result = Int32(exactly: Int64(a) * Int64(b)) else { throw Unsupported() }
        out[0] = Int64(result)
      case .divide(let left, let right):
        let (a, b) = (try left.integer(state, locals, scratch), try right.integer(state, locals, scratch))
        guard b != 0 else { throw Unsupported() }
        var quotient = a / b
        if (a < 0) != (b < 0) && quotient * b != a { quotient -= 1 }
        out[0] = Int64(quotient)
      case .modulo(let left, let right):
        let (a, b) = (try left.integer(state, locals, scratch), try right.integer(state, locals, scratch))
        guard b > 0 else { throw Unsupported() }
        let remainder = a % b
        out[0] = Int64(remainder < 0 ? remainder + b : remainder)
      case .less(let left, let right):
        out[0] = try left.integer(state, locals, scratch) < right.integer(state, locals, scratch) ? 1 : 0
      case .lessEqual(let left, let right):
        out[0] = try left.integer(state, locals, scratch) <= right.integer(state, locals, scratch) ? 1 : 0
      case .greater(let left, let right):
        out[0] = try left.integer(state, locals, scratch) > right.integer(state, locals, scratch) ? 1 : 0
      case .greaterEqual(let left, let right):
        out[0] = try left.integer(state, locals, scratch) >= right.integer(state, locals, scratch) ? 1 : 0
      case .equal(let left, let right):
        out[0] = try left.same(as: right, state, locals, scratch) ? 1 : 0
      case .notEqual(let left, let right):
        out[0] = try left.same(as: right, state, locals, scratch) ? 0 : 1
      case .and(let left, let right):
        guard try left.boolean(state, locals, scratch) else {
          out[0] = 0
          break
        }
        out[0] = try right.boolean(state, locals, scratch) ? 1 : 0
      case .or(let left, let right):
        if try left.boolean(state, locals, scratch) {
          out[0] = 1
          break
        }
        out[0] = try right.boolean(state, locals, scratch) ? 1 : 0
      case .not(let child):
        out[0] = try child.boolean(state, locals, scratch) ? 0 : 1
      case .ifThenElse(let condition, let whenTrue, let whenFalse):
        if try condition.boolean(state, locals, scratch) {
          try whenTrue.evaluate(state, locals, scratch, into: out)
        } else {
          try whenFalse.evaluate(state, locals, scratch, into: out)
        }
      case .record(let children):
        var offset = 0
        for child in children {
          if child.shape.words == 1 {
            out[offset] = try child.word(state, locals, scratch)
          } else {
            try child.evaluate(state, locals, scratch, into: out + offset)
          }
          offset += child.shape.words
        }
      case .recordSelect(let base, let fieldOffset, let fieldWords):
        let temp = scratch + tempOffset
        try base.evaluate(state, locals, scratch, into: temp)
        for index in 0..<fieldWords { out[index] = temp[fieldOffset + index] }
      case .tuple(let children):
        var offset = 0
        for child in children {
          if child.shape.words == 1 {
            out[offset] = try child.word(state, locals, scratch)
          } else {
            try child.evaluate(state, locals, scratch, into: out + offset)
          }
          offset += child.shape.words
        }
      case .tupleSelect(let base, let elementOffset, let elementWords):
        let temp = scratch + tempOffset
        try base.evaluate(state, locals, scratch, into: temp)
        for index in 0..<elementWords { out[index] = temp[elementOffset + index] }
      case .functionMap(let children):
        var offset = 0
        for child in children {
          if child.shape.words == 1 {
            out[offset] = try child.word(state, locals, scratch)
          } else {
            try child.evaluate(state, locals, scratch, into: out + offset)
          }
          offset += child.shape.words
        }
      case .functionApply(let base, let key, let info):
        let temp = scratch + tempOffset
        try base.evaluate(state, locals, scratch, into: temp)
        let keyWord = try key.evaluateWord(state, locals, scratch)
        guard let index = info.keys.firstIndex(of: keyWord) else { throw Unsupported() }
        let start = index * info.range.words
        for position in 0..<info.range.words { out[position] = temp[start + position] }
      case .functionExcept(let base, let key, let value, let info):
        let baseWords = info.keys.count * info.range.words
        let rangeWords = info.range.words
        let baseTemp = scratch + tempOffset
        let updateTemp = baseTemp + baseWords
        let oldTemp = updateTemp + rangeWords
        if case .variable(let stateOffset) = base.kind {
          for position in 0..<baseWords { out[position] = state[stateOffset + position] }
        } else {
          try base.evaluate(state, locals, scratch, into: baseTemp)
          for position in 0..<baseWords { out[position] = baseTemp[position] }
        }
        let keyWord = try key.word(state, locals, scratch)
        guard let index = info.keys.firstIndex(of: keyWord) else { throw Unsupported() }
        let start = index * rangeWords
        for position in 0..<rangeWords { oldTemp[position] = out[start + position] }
        try value.evaluate(state, locals, scratch, into: updateTemp)
        for position in 0..<rangeWords { out[start + position] = updateTemp[position] }
      case .recordExcept(let base, let fieldOffset, let fieldWords, let value):
        let baseWords = base.shape.words
        let baseTemp = scratch + tempOffset
        let updateTemp = baseTemp + baseWords
        let oldTemp = updateTemp + fieldWords
        if case .variable(let stateOffset) = base.kind {
          for position in 0..<baseWords { out[position] = state[stateOffset + position] }
        } else {
          try base.evaluate(state, locals, scratch, into: baseTemp)
          for position in 0..<baseWords { out[position] = baseTemp[position] }
        }
        for position in 0..<fieldWords { oldTemp[position] = out[fieldOffset + position] }
        try value.evaluate(state, locals, scratch, into: updateTemp)
        for position in 0..<fieldWords { out[fieldOffset + position] = updateTemp[position] }
      case .at(let offset):
        let source = scratch + offset
        for position in 0..<shape.words { out[position] = source[position] }
      case .local(let offset):
        for position in 0..<shape.words { out[position] = locals[offset + position] }
        switch shape {
        case .int:
          let word = out[0]
          guard word >= Int64(Int32.min), word <= Int64(Int32.max) else { throw Unsupported() }
        case .bool:
          guard out[0] == 0 || out[0] == 1 else { throw Unsupported() }
        default:
          break
        }
      case .setLiteral(let elements, let info):
        var mask: UInt64 = 0
        let elementWords = info.element.words
        for element in elements {
          let temp = scratch + tempOffset
          try element.evaluate(state, locals, scratch, into: temp)
          guard let index = Node.universeIndex(info.universe, temp, elementWords) else {
            throw Unsupported()
          }
          mask |= UInt64(1) << UInt64(index)
        }
        out[0] = Int64(bitPattern: mask)
      case .isIn(let element, let set, let info, let invert):
        let elementWords = info.element.words
        let temp = scratch + tempOffset
        try element.evaluate(state, locals, scratch, into: temp)
        guard let index = Node.universeIndex(info.universe, temp, elementWords) else {
          out[0] = invert ? 1 : 0
          break
        }
        let mask = UInt64(bitPattern: try set.evaluateWord(state, locals, scratch))
        let contains = mask & (UInt64(1) << UInt64(index)) != 0
        out[0] = (contains != invert) ? 1 : 0
      case .setUnion(let left, let right):
        let a = UInt64(bitPattern: try left.evaluateWord(state, locals, scratch))
        let b = UInt64(bitPattern: try right.evaluateWord(state, locals, scratch))
        out[0] = Int64(bitPattern: a | b)
      case .setIntersection(let left, let right):
        let a = UInt64(bitPattern: try left.evaluateWord(state, locals, scratch))
        let b = UInt64(bitPattern: try right.evaluateWord(state, locals, scratch))
        out[0] = Int64(bitPattern: a & b)
      case .setDifference(let left, let right):
        let a = UInt64(bitPattern: try left.evaluateWord(state, locals, scratch))
        let b = UInt64(bitPattern: try right.evaluateWord(state, locals, scratch))
        out[0] = Int64(bitPattern: a & ~b)
      case .setIsSubset(let left, let right):
        let a = UInt64(bitPattern: try left.evaluateWord(state, locals, scratch))
        let b = UInt64(bitPattern: try right.evaluateWord(state, locals, scratch))
        out[0] = a & ~b == 0 ? 1 : 0
      case .setQuantifier(let domain, let body, let offset, let info, let isForall):
        let mask = UInt64(bitPattern: try domain.evaluateWord(state, locals, scratch))
        let words = info.element.words
        var result = isForall
        for index in 0..<info.universe.count {
          guard mask & (UInt64(1) << UInt64(index)) != 0 else { continue }
          let element = info.universe[index]
          for position in 0..<words { locals[offset + position] = element[position] }
          let value = try body.boolean(state, locals, scratch)
          if value != isForall {
            result = value
            break
          }
        }
        out[0] = result ? 1 : 0
      case .setChoose(let domain, let body, let offset, let info):
        let mask = UInt64(bitPattern: try domain.evaluateWord(state, locals, scratch))
        let words = info.element.words
        for index in 0..<info.universe.count {
          guard mask & (UInt64(1) << UInt64(index)) != 0 else { continue }
          let element = info.universe[index]
          for position in 0..<words { locals[offset + position] = element[position] }
          if try body.boolean(state, locals, scratch) {
            for position in 0..<words { out[position] = element[position] }
            return
          }
        }
        throw Unsupported()
      case .choose(let cases):
        for (condition, value) in cases {
          if try condition.boolean(state, locals, scratch) {
            try value.evaluate(state, locals, scratch, into: out)
            return
          }
        }
        throw Unsupported()
      }
    }

    func word(
      _ state: UnsafePointer<Int64>, _ locals: UnsafeMutablePointer<Int64>,
      _ scratch: UnsafeMutablePointer<Int64>
    ) throws -> Int64 {
      switch kind {
      case .constant(let value):
        return value
      case .variable(let offset):
        let word = state[offset]
        switch shape {
        case .int:
          guard word >= Int64(Int32.min), word <= Int64(Int32.max) else { throw Unsupported() }
        case .bool:
          guard word == 0 || word == 1 else { throw Unsupported() }
        case .string, .model:
          guard word >= 0 else { throw Unsupported() }
        default:
          break
        }
        return word
      case .local(let offset):
        let word = locals[offset]
        switch shape {
        case .int:
          guard word >= Int64(Int32.min), word <= Int64(Int32.max) else { throw Unsupported() }
        case .bool:
          guard word == 0 || word == 1 else { throw Unsupported() }
        default:
          break
        }
        return word
      case .add(let left, let right):
        let (a, b) = (try left.integer(state, locals, scratch), try right.integer(state, locals, scratch))
        guard let result = Int32(exactly: Int64(a) + Int64(b)) else { throw Unsupported() }
        return Int64(result)
      case .subtract(let left, let right):
        let (a, b) = (try left.integer(state, locals, scratch), try right.integer(state, locals, scratch))
        guard let result = Int32(exactly: Int64(a) - Int64(b)) else { throw Unsupported() }
        return Int64(result)
      case .multiply(let left, let right):
        let (a, b) = (try left.integer(state, locals, scratch), try right.integer(state, locals, scratch))
        guard let result = Int32(exactly: Int64(a) * Int64(b)) else { throw Unsupported() }
        return Int64(result)
      case .divide(let left, let right):
        let (a, b) = (try left.integer(state, locals, scratch), try right.integer(state, locals, scratch))
        guard b != 0 else { throw Unsupported() }
        var quotient = a / b
        if (a < 0) != (b < 0) && quotient * b != a { quotient -= 1 }
        return Int64(quotient)
      case .modulo(let left, let right):
        let (a, b) = (try left.integer(state, locals, scratch), try right.integer(state, locals, scratch))
        guard b > 0 else { throw Unsupported() }
        let remainder = a % b
        return Int64(remainder < 0 ? remainder + b : remainder)
      case .less(let left, let right):
        return try left.integer(state, locals, scratch) < right.integer(state, locals, scratch) ? 1 : 0
      case .lessEqual(let left, let right):
        return try left.integer(state, locals, scratch) <= right.integer(state, locals, scratch) ? 1 : 0
      case .greater(let left, let right):
        return try left.integer(state, locals, scratch) > right.integer(state, locals, scratch) ? 1 : 0
      case .greaterEqual(let left, let right):
        return try left.integer(state, locals, scratch) >= right.integer(state, locals, scratch) ? 1 : 0
      case .equal(let left, let right):
        if left.shape.words == 1 {
          return try left.word(state, locals, scratch) == right.word(state, locals, scratch) ? 1 : 0
        }
        return try left.same(as: right, state, locals, scratch) ? 1 : 0
      case .notEqual(let left, let right):
        if left.shape.words == 1 {
          return try left.word(state, locals, scratch) == right.word(state, locals, scratch) ? 0 : 1
        }
        return try left.same(as: right, state, locals, scratch) ? 0 : 1
      case .and(let left, let right):
        guard try left.word(state, locals, scratch) != 0 else { return 0 }
        return try right.word(state, locals, scratch) != 0 ? 1 : 0
      case .or(let left, let right):
        if try left.word(state, locals, scratch) != 0 { return 1 }
        return try right.word(state, locals, scratch) != 0 ? 1 : 0
      case .not(let child):
        return try child.word(state, locals, scratch) == 0 ? 1 : 0
      case .ifThenElse(let condition, let whenTrue, let whenFalse):
        return try condition.word(state, locals, scratch) != 0
          ? try whenTrue.word(state, locals, scratch)
          : try whenFalse.word(state, locals, scratch)
      case .recordSelect(let base, let fieldOffset, _):
        let temp = scratch + tempOffset
        try base.evaluate(state, locals, scratch, into: temp)
        return temp[fieldOffset]
      case .tupleSelect(let base, let elementOffset, _):
        let temp = scratch + tempOffset
        try base.evaluate(state, locals, scratch, into: temp)
        return temp[elementOffset]
      case .functionApply(let base, let key, let info):
        let temp = scratch + tempOffset
        try base.evaluate(state, locals, scratch, into: temp)
        let keyWord = try key.word(state, locals, scratch)
        guard let index = info.keys.firstIndex(of: keyWord) else { throw Unsupported() }
        return temp[index * info.range.words]
      case .at(let offset):
        return scratch[offset]
      default:
        var result: Int64 = 0
        try withUnsafeMutablePointer(to: &result) { pointer in
          try evaluate(state, locals, scratch, into: pointer)
        }
        return result
      }
    }

    func evaluateWord(
      _ state: UnsafePointer<Int64>, _ locals: UnsafeMutablePointer<Int64>,
      _ scratch: UnsafeMutablePointer<Int64>
    ) throws -> Int64 {
      try word(state, locals, scratch)
    }

    func integerForFold(_ word: Int64) throws -> Int32 {
      guard word >= Int64(Int32.min), word <= Int64(Int32.max) else { throw Unsupported() }
      return Int32(word)
    }

    func integer(
      _ state: UnsafePointer<Int64>, _ locals: UnsafeMutablePointer<Int64>,
      _ scratch: UnsafeMutablePointer<Int64>
    ) throws -> Int32 {
      guard shape == .int else { throw Unsupported() }
      let word = try evaluateWord(state, locals, scratch)
      guard word >= Int64(Int32.min), word <= Int64(Int32.max) else { throw Unsupported() }
      return Int32(word)
    }

    func boolean(
      _ state: UnsafePointer<Int64>, _ locals: UnsafeMutablePointer<Int64>,
      _ scratch: UnsafeMutablePointer<Int64>
    ) throws -> Bool {
      guard shape == .bool else { throw Unsupported() }
      let word = try evaluateWord(state, locals, scratch)
      guard word == 0 || word == 1 else { throw Unsupported() }
      return word == 1
    }

    static func universeIndex(_ universe: [[Int64]], _ words: UnsafePointer<Int64>, _ count: Int) -> Int? {
      for (index, element) in universe.enumerated() {
        var matches = true
        for position in 0..<count where element[position] != words[position] {
          matches = false
          break
        }
        if matches { return index }
      }
      return nil
    }

    func same(
      as other: Node, _ state: UnsafePointer<Int64>, _ locals: UnsafeMutablePointer<Int64>,
      _ scratch: UnsafeMutablePointer<Int64>
    ) throws -> Bool {
      if shape.words == 1 {
        return try evaluateWord(state, locals, scratch) == other.evaluateWord(state, locals, scratch)
      }
      let buffer = scratch + tempOffset
      try evaluate(state, locals, scratch, into: buffer)
      try other.evaluate(state, locals, scratch, into: buffer + shape.words)
      for index in 0..<shape.words where buffer[index] != buffer[shape.words + index] {
        return false
      }
      return true
    }
  }

  struct RuntimeBinder {
    let offset: Int
    let shape: Shape
    let domain: Node
    let info: SetShape
  }

  struct Branch {
    var binders: [RuntimeBinder] = []
    var guards: [Node] = []
    var assignments: [(slot: Int, value: Node)] = []
  }

  final class Compiler {
    let variables: [String: Int]
    let variableCount: Int
    let evaluator: Evaluator
    var atoms = TypedAtoms()
    var expressionTypes: [ObjectIdentifier: InferredType] = [:]
    var variableTypes: [InferredType]
    var layouts: [Shape]
    var offsets: [Int]
    var width = 0
    var tempLimit = 0
    var localLimit = 0
    var actionExpressions: [Expression] = []
    enum InitialExpression {
      case value(Expression)
      case membership(Expression)
    }
    enum CompiledInitial {
      case value(Int, Node)
      case membership(Int, Value)
    }
    var slots = Set<Int>()
    var initialExpressions: [(slot: Int, expression: InitialExpression)] = []
    var invariantExpressions: [Expression] = []
    var initializers: [CompiledInitial] = []
    var branches: [Branch] = []
    var invariants: [Node] = []
    var visiting: Set<ObjectIdentifier> = []
    var currentAtType: InferredType?
    var currentAtOffset: Int?
    var localSymbols: [ObjectIdentifier: Symbol] = [:]
    enum LocalBinding {
      case constant(Int64, Shape)
      case constantWords([Int64], Shape)
      case local(Int, Shape)
    }

    init(variables: [String: Int], variableCount: Int, evaluator: Evaluator) {
      self.variables = variables
      self.variableCount = variableCount
      self.evaluator = evaluator
      variableTypes = (0..<variableCount).map { _ in InferredType() }
      layouts = [Shape](repeating: .int, count: variableCount)
      offsets = Array(0..<variableCount)
    }

    func collectAtoms(_ specification: Specification) {
      var visitedSymbols = Set<ObjectIdentifier>()
      func visit(_ raw: Expression) {
        let expression = unwrap(raw)
        if let symbol = expression.symbol {
          if case .value(let value)? = symbol.replacement {
            atoms.collect(value)
          }
          if let definition = symbol.definition, definition.builtin == nil,
            visitedSymbols.insert(ObjectIdentifier(definition)).inserted
          {
            visit(definition.body)
          }
        }
        if expression.operation == .string {
          atoms.addString(expression.text)
        }
        for argument in expression.arguments { visit(argument) }
        for bound in expression.bounds {
          if let domain = bound.domain { visit(domain) }
        }
        for update in expression.updates {
          for step in update.path { visit(step) }
          visit(update.value)
        }
        if let other = expression.other { visit(other) }
      }
      for initial in specification.initial { visit(initial.expression) }
      for action in specification.actions { visit(action.expression) }
      for invariant in specification.invariants { visit(invariant.action.expression) }
    }

    func unwrap(_ expression: Expression) -> Expression {
      var current = expression
      while current.operation == .label, let first = current.arguments.first {
        current = first
      }
      return current
    }

    func allocateTemp(_ words: Int) -> (offset: Int, count: Int) {
      let offset = tempLimit
      tempLimit += words
      return (offset, words)
    }

    func allocateLocal(_ words: Int) -> Int {
      let offset = localLimit
      localLimit += words
      return offset
    }

    func makeNode(_ kind: Node.Kind, _ shape: Shape, temp: Int = 0) -> Node {
      if temp > 0 {
        let allocation = allocateTemp(temp)
        return Node(kind, shape, tempOffset: allocation.offset, tempWords: allocation.count)
      }
      return Node(kind, shape)
    }

    func canonicalFieldOrder(_ names: [String]) -> [String] {
      names.sorted { InternedString.get($0).compare(InternedString.get($1)) < 0 }
    }

    func resolve(_ type: InferredType) throws -> Shape {
      switch type.find().kind {
      case .unknown: throw Unsupported()
      case .int: return .int
      case .bool: return .bool
      case .string: return .string
      case .model: return .model
      case .tuple(let elements):
        return .tuple(try elements.map { try resolve($0) })
      case .record(let fields):
        let names = canonicalFieldOrder(Array(fields.keys))
        return .record(
          try names.map { ShapeField(name: $0, shape: try resolve(fields[$0]!)) })
      case .function(let keys, let range):
        guard let keys else { throw Unsupported() }
        let (keyShape, words) = try resolveKeyDomain(keys)
        guard !words.isEmpty else { throw Unsupported() }
        return .function(
          FunctionShape(keyShape: keyShape, keys: words, range: try resolve(range)))
      case .set(let element):
        let elementShape = try resolve(element)
        let universe = try valueUniverse(element)
        guard !universe.isEmpty, universe.count <= 64 else { throw Unsupported() }
        return .set(SetShape(element: elementShape, universe: universe))
      }
    }

    func valueUniverse(_ type: InferredType) throws -> [[Int64]] {
      switch type.find().kind {
      case .int(let domain):
        guard let domain, !domain.isEmpty, domain.count <= 64 else { throw Unsupported() }
        return domain.map { [Int64($0)] }
      case .bool:
        return [[0], [1]]
      case .string:
        guard !atoms.strings.isEmpty, atoms.strings.count <= 64 else { throw Unsupported() }
        return atoms.strings.indices.map { [Int64($0)] }
      case .model:
        guard !atoms.models.isEmpty, atoms.models.count <= 64 else { throw Unsupported() }
        return atoms.models.indices.map { [Int64($0)] }
      case .tuple(let elements):
        return try product(elements)
      case .record(let fields):
        let names = canonicalFieldOrder(Array(fields.keys))
        return try product(names.map { fields[$0]! })
      default:
        throw Unsupported()
      }
    }

    func product(_ parts: [InferredType]) throws -> [[Int64]] {
      var result: [[Int64]] = [[]]
      for part in parts {
        let next = try valueUniverse(part)
        guard !next.isEmpty else { throw Unsupported() }
        var combined: [[Int64]] = []
        combined.reserveCapacity(result.count * next.count)
        guard result.count * next.count <= 64 else { throw Unsupported() }
        for prefix in result {
          for suffix in next {
            combined.append(prefix + suffix)
          }
        }
        result = combined
      }
      return result
    }

    func resolveKeyDomain(_ domain: KeyDomain) throws -> (Shape, [Int64]) {
      switch domain {
      case .ints(let values):
        return (.int, values.map { Int64($0) })
      case .bools(let values):
        return (.bool, values.map { $0 ? 1 : 0 })
      case .strings(let values):
        return (.string, try values.map { text in
          guard let index = atoms.stringIndex[text] else { throw Unsupported() }
          return Int64(index)
        })
      case .models(let values):
        return (.model, try values.map { name in
          guard let index = atoms.modelIndex[name] else { throw Unsupported() }
          return Int64(index)
        })
      }
    }

    func scalarType(for domain: KeyDomain) -> InferredType {
      switch domain {
      case .ints(let values): return InferredType(.int(values))
      case .bools: return InferredType(.bool)
      case .strings: return InferredType(.string)
      case .models: return InferredType(.model)
      }
    }

    func makeKeyDomain(_ value: Value) throws -> KeyDomain {
      guard value.isEnumerable else { throw Unsupported() }
      var elements: [Value] = []
      let complete = try value.forEachElement { element in
        elements.append(element)
        return elements.count <= 64
      }
      guard complete, elements.count <= 64 else { throw Unsupported() }
      if elements.count > 1 {
        for first in 0..<elements.count {
          for second in first + 1..<elements.count {
            if try elements[first].compare(elements[second]) == 0 { throw Unsupported() }
          }
        }
      }
      elements.sort { ((try? $0.compare($1)) ?? 0) < 0 }
      if elements.isEmpty { return .ints([]) }
      switch elements[0] {
      case .integer:
        var values: [Int32] = []
        for element in elements {
          guard case .integer(let number) = element else { throw Unsupported() }
          values.append(number)
        }
        return .ints(values)
      case .bool:
        var values: [Bool] = []
        for element in elements {
          guard case .bool(let flag) = element else { throw Unsupported() }
          values.append(flag)
        }
        return .bools(values)
      case .string:
        var values: [String] = []
        for element in elements {
          guard case .string(let text) = element else { throw Unsupported() }
          values.append(text.text)
        }
        return .strings(values)
      case .model:
        var values: [String] = []
        for element in elements {
          guard case .model(let model) = element else { throw Unsupported() }
          values.append(model.name.text)
        }
        return .models(values)
      default:
        throw Unsupported()
      }
    }

    func inferConstantValue(_ value: Value) throws -> InferredType {
      switch value {
      case .bool: return InferredType(.bool)
      case .integer: return InferredType(.int(nil))
      case .string: return InferredType(.string)
      case .model: return InferredType(.model)
      case .tuple(let tuple):
        return InferredType(.tuple(try tuple.elements.map { try inferConstantValue($0) }))
      case .record(let record):
        record.normalize()
        var fields: [String: InferredType] = [:]
        for (name, item) in zip(record.names, record.values) {
          fields[name.text] = try inferConstantValue(item)
        }
        return InferredType(.record(fields))
      case .set(let set):
        try set.normalize()
        let element = InferredType()
        for item in set.elements {
          try unify(element, try inferConstantValue(item))
        }
        return InferredType(.set(element))
      case .interval(let interval):
        guard interval.low <= interval.high else {
          return InferredType(.set(InferredType(.int([]))))
        }
        let size = Int(interval.high) - Int(interval.low) + 1
        guard size <= 64 else { throw Unsupported() }
        let values = (interval.low...interval.high).map { $0 }
        return InferredType(.set(InferredType(.int(values))))
      case .functionSet(let set):
        let keys = try makeKeyDomain(set.domain)
        let range = try setElementType(set.range)
        return InferredType(.set(InferredType(.function(keys, range))))
      case .recordSet(let set):
        var fields: [String: InferredType] = [:]
        for (name, item) in zip(set.names, set.values) {
          fields[name.text] = try setElementType(item)
        }
        return InferredType(.set(InferredType(.record(fields))))
      case .tupleSet(let set):
        return InferredType(.set(InferredType(.tuple(try set.sets.map { try setElementType($0) }))))
      case .powerset(let set):
        return InferredType(.set(InferredType(.set(try setElementType(set.base)))))
      case .union(let pair), .intersection(let pair), .difference(let pair):
        let left = try setElementType(pair.left)
        let right = try setElementType(pair.right)
        try unify(left, right)
        return InferredType(.set(left))
      default:
        throw Unsupported()
      }
    }

    func setElementType(_ value: Value) throws -> InferredType {
      switch value {
      case .set(let set):
        try set.normalize()
        let element = InferredType()
        for item in set.elements {
          try unify(element, try inferConstantValue(item))
        }
        return element
      case .interval(let interval):
        guard interval.low <= interval.high else { return InferredType(.int([])) }
        let size = Int(interval.high) - Int(interval.low) + 1
        guard size <= 64 else { throw Unsupported() }
        return InferredType(.int((interval.low...interval.high).map { $0 }))
      case .union(let pair), .intersection(let pair), .difference(let pair):
        let left = try setElementType(pair.left)
        let right = try setElementType(pair.right)
        try unify(left, right)
        return left
      default:
        throw Unsupported()
      }
    }

    func findUniverseIndex(_ universe: [[Int64]], _ words: [Int64]) -> Int? {
      for (index, element) in universe.enumerated() {
        if element.count != words.count { continue }
        var matches = true
        for position in 0..<words.count where element[position] != words[position] {
          matches = false
          break
        }
        if matches { return index }
      }
      return nil
    }

    func encodeConstant(_ value: Value, _ shape: Shape, into words: inout [Int64]) throws {
      switch (value, shape) {
      case (.bool(let isTrue), .bool): words.append(isTrue ? 1 : 0)
      case (.integer(let number), .int): words.append(Int64(number))
      case (.string(let string), .string):
        guard let index = atoms.stringIndex[string.text] else { throw Unsupported() }
        words.append(Int64(index))
      case (.model(let model), .model):
        guard let index = atoms.modelIndex[model.name.text] else { throw Unsupported() }
        words.append(Int64(index))
      case (.tuple(let tuple), .tuple(let elements)):
        guard tuple.elements.count == elements.count else { throw Unsupported() }
        for (item, element) in zip(tuple.elements, elements) {
          try encodeConstant(item, element, into: &words)
        }
      case (.record(let record), .record(let fields)):
        record.normalize()
        guard record.names.count == fields.count else { throw Unsupported() }
        for field in fields {
          guard let index = record.names.firstIndex(where: { $0.text == field.name }) else {
            throw Unsupported()
          }
          try encodeConstant(record.values[index], field.shape, into: &words)
        }
      case (.set(let set), .set(let info)):
        try set.normalize()
        var mask: UInt64 = 0
        for element in set.elements {
          var elementWords: [Int64] = []
          try encodeConstant(element, info.element, into: &elementWords)
          guard elementWords.count == info.element.words else { throw Unsupported() }
          guard let index = findUniverseIndex(info.universe, elementWords) else {
            throw Unsupported()
          }
          mask |= UInt64(1) << UInt64(index)
        }
        words.append(Int64(bitPattern: mask))
      case (.interval(let interval), .set(let info)):
        var mask: UInt64 = 0
        if interval.low <= interval.high {
          guard Int(interval.high) - Int(interval.low) + 1 <= 64 else { throw Unsupported() }
          for number in interval.low...interval.high {
            var elementWords: [Int64] = []
            try encodeConstant(.integer(number), info.element, into: &elementWords)
            guard let index = findUniverseIndex(info.universe, elementWords) else {
              throw Unsupported()
            }
            mask |= UInt64(1) << UInt64(index)
          }
        }
        words.append(Int64(bitPattern: mask))
      case (.function(let function), .function(let info)):
        try function.normalize()
        guard function.domainElements.count == info.keys.count,
          function.values.count == info.keys.count
        else { throw Unsupported() }
        var slots: [[Int64]] = Array(repeating: [], count: info.keys.count)
        for (key, value) in zip(function.domainElements, function.values) {
          var keyWords: [Int64] = []
          try encodeConstant(key, info.keyShape, into: &keyWords)
          guard keyWords.count == 1, let index = info.keys.firstIndex(of: keyWords[0]) else {
            throw Unsupported()
          }
          var rangeWords: [Int64] = []
          try encodeConstant(value, info.range, into: &rangeWords)
          guard rangeWords.count == info.range.words else { throw Unsupported() }
          slots[index] = rangeWords
        }
        for slot in slots {
          guard slot.count == info.range.words else { throw Unsupported() }
          words.append(contentsOf: slot)
        }
      default: throw Unsupported()
      }
    }

    func unify(_ left: InferredType, _ right: InferredType) throws {
      let a = left.find()
      let b = right.find()
      if a === b { return }
      switch (a.kind, b.kind) {
      case (.unknown, _):
        a.link = b
        return
      case (_, .unknown):
        b.link = a
        return
      case (.int(var first), .int(let second)):
        if let second {
          if let existing = first {
            first = Array(Set(existing).union(second)).sorted()
          } else {
            first = second
          }
        }
        a.kind = .int(first)
        b.link = a
      case (.bool, .bool), (.string, .string), (.model, .model):
        b.link = a
      case (.tuple(let first), .tuple(let second)):
        guard first.count == second.count else { throw Unsupported() }
        for (one, other) in zip(first, second) { try unify(one, other) }
        b.link = a
      case (.record(var first), .record(let second)):
        for (name, other) in second {
          if let existing = first[name] {
            try unify(existing, other)
          } else {
            first[name] = other
          }
        }
        a.kind = .record(first)
        b.link = a
      case (.function(var leftKeys, let leftRange), .function(let rightKeys, let rightRange)):
        if let rightKeys {
          if let existing = leftKeys {
            guard existing == rightKeys else { throw Unsupported() }
          } else {
            leftKeys = rightKeys
          }
        }
        try unify(leftRange, rightRange)
        a.kind = .function(leftKeys, leftRange)
        b.link = a
      case (.set(let first), .set(let second)):
        try unify(first, second)
        b.link = a
      default:
        throw Unsupported()
      }
    }

    func shape(of expression: Expression) throws -> Shape {
      let expression = unwrap(expression)
      guard let type = expressionTypes[ObjectIdentifier(expression)] else {
        throw Unsupported()
      }
      return try resolve(type)
    }

    func infer(
      _ raw: Expression, env: [ObjectIdentifier: InferredType] = [:],
      allowedVariables: Set<Int>? = nil
    ) throws -> InferredType {
      let expression = unwrap(raw)
      if let existing = expressionTypes[ObjectIdentifier(expression)] {
        return existing
      }
      if let value = expression.value {
        let type = try inferConstantValue(value)
        expressionTypes[ObjectIdentifier(expression)] = type
        return type
      }
      if !expression.bounds.isEmpty {
      } else if let value = try constantValue(expression, env: env) {
        let type = try inferConstantValue(value)
        expressionTypes[ObjectIdentifier(expression)] = type
        return type
      }
      let type: InferredType
      switch expression.operation {
      case .numeral:
        guard Int32(expression.text) != nil else { throw Unsupported() }
        type = InferredType(.int(nil))
      case .string:
        type = InferredType(.string)
      case .tuple:
        let elements = try expression.arguments.map {
          try infer($0, env: env, allowedVariables: allowedVariables)
        }
        type = InferredType(.tuple(elements))
      case .record:
        var fields: [String: InferredType] = [:]
        for (name, argument) in zip(expression.fields, expression.arguments) {
          fields[name] = try infer(argument, env: env, allowedVariables: allowedVariables)
        }
        type = InferredType(.record(fields))
      case .recordSelect:
        guard expression.arguments.count == 1 else { throw Unsupported() }
        let base = try infer(
          expression.arguments[0], env: env, allowedVariables: allowedVariables)
        let root = base.find()
        switch root.kind {
        case .record(let fields):
          guard let field = fields[expression.text] else { throw Unsupported() }
          type = field
        case .unknown:
          let field = InferredType()
          root.kind = .record([expression.text: field])
          type = field
        default:
          throw Unsupported()
        }
      case .functionApply:
        guard expression.arguments.count == 2 else { throw Unsupported() }
        let base = try infer(
          expression.arguments[0], env: env, allowedVariables: allowedVariables)
        switch base.find().kind {
        case .tuple(let elements):
          guard let index = tupleIndex(expression.arguments[1]),
            index >= 1, index <= elements.count
          else { throw Unsupported() }
          type = elements[index - 1]
        case .function(let keys, let range):
          guard let keys else { throw Unsupported() }
          let argument = try infer(
            expression.arguments[1], env: env, allowedVariables: allowedVariables)
          try unify(argument, scalarType(for: keys))
          type = range
        default:
          throw Unsupported()
        }
      case .function:
        guard expression.bounds.count == 1, let bound = expression.bounds.first,
          !bound.isTuple, bound.symbols.count == 1, let domainExpression = bound.domain
        else { throw Unsupported() }
        let domainValue = try evaluator.evaluate(domainExpression)
        let keys = try makeKeyDomain(domainValue)
        var extended = env
        localSymbols[ObjectIdentifier(bound.symbols[0])] = bound.symbols[0]
        extended[ObjectIdentifier(bound.symbols[0])] = scalarType(for: keys)
        let range = try infer(
          expression.arguments[0], env: extended, allowedVariables: allowedVariables)
        type = InferredType(.function(keys, range))
      case .except:
        guard expression.arguments.count == 1, expression.updates.count == 1,
          let update = expression.updates.first, update.path.count == 1
        else { throw Unsupported() }
        let base = try infer(
          expression.arguments[0], env: env, allowedVariables: allowedVariables)
        let step = unwrap(update.path[0])
        let oldType: InferredType
        switch base.find().kind {
        case .record(let fields):
          guard step.operation == .string, let field = fields[step.text] else {
            throw Unsupported()
          }
          oldType = field
        case .function(let keys, let range):
          guard let keys else { throw Unsupported() }
          let indexType = try infer(step, env: env, allowedVariables: allowedVariables)
          try unify(indexType, scalarType(for: keys))
          oldType = range
        case .tuple(let elements):
          guard let index = tupleIndex(step), index >= 1, index <= elements.count else {
            throw Unsupported()
          }
          oldType = elements[index - 1]
        default:
          throw Unsupported()
        }
        let previous = currentAtType
        currentAtType = oldType
        defer { currentAtType = previous }
        let valueType = try infer(
          update.value, env: env, allowedVariables: allowedVariables)
        try unify(valueType, oldType)
        type = base
      case .at:
        guard let currentAtType else { throw Unsupported() }
        type = currentAtType
      case .setEnumeration:
        let element = InferredType()
        for argument in expression.arguments {
          try unify(
            try infer(argument, env: env, allowedVariables: allowedVariables), element)
        }
        type = InferredType(.set(element))
      case .union, .intersection, .difference:
        guard expression.arguments.count == 2 else { throw Unsupported() }
        let left = try infer(
          expression.arguments[0], env: env, allowedVariables: allowedVariables)
        let right = try infer(
          expression.arguments[1], env: env, allowedVariables: allowedVariables)
        let leftElement = try setElement(left)
        let rightElement = try setElement(right)
        try unify(leftElement, rightElement)
        type = left
      case .isIn, .isNotIn:
        guard expression.arguments.count == 2 else { throw Unsupported() }
        let left = try infer(
          expression.arguments[0], env: env, allowedVariables: allowedVariables)
        let right = try infer(
          expression.arguments[1], env: env, allowedVariables: allowedVariables)
        let element = try setElement(right)
        try unify(left, element)
        type = InferredType(.bool)
      case .isSubset:
        guard expression.arguments.count == 2 else { throw Unsupported() }
        let left = try infer(
          expression.arguments[0], env: env, allowedVariables: allowedVariables)
        let right = try infer(
          expression.arguments[1], env: env, allowedVariables: allowedVariables)
        let leftElement = try setElement(left)
        let rightElement = try setElement(right)
        try unify(leftElement, rightElement)
        type = InferredType(.bool)
      case .boundedForall, .boundedExists:
        guard expression.arguments.count == 1 else { throw Unsupported() }
        var extended = env
        for bound in expression.bounds {
          guard !bound.isTuple, bound.symbols.count == 1, let domain = bound.domain else {
            throw Unsupported()
          }
          let domainType = try infer(domain, env: extended, allowedVariables: allowedVariables)
          extended[ObjectIdentifier(bound.symbols[0])] = try setElement(domainType)
        }
        let body = try infer(
          expression.arguments[0], env: extended, allowedVariables: allowedVariables)
        try unify(body, InferredType(.bool))
        type = InferredType(.bool)
      case .boundedChoose:
        guard expression.arguments.count == 1, expression.bounds.count == 1,
          let bound = expression.bounds.first, !bound.isTuple, bound.symbols.count == 1,
          let domain = bound.domain
        else { throw Unsupported() }
        let domainType = try infer(domain, env: env, allowedVariables: allowedVariables)
        let element = try setElement(domainType)
        var extended = env
        extended[ObjectIdentifier(bound.symbols[0])] = element
        let body = try infer(
          expression.arguments[0], env: extended, allowedVariables: allowedVariables)
        try unify(body, InferredType(.bool))
        type = element
      case .apply:
        guard let symbol = expression.symbol else { throw Unsupported() }
        if let bound = env[ObjectIdentifier(symbol)] {
          type = bound
          break
        }
        if expression.arguments.isEmpty, case .value(let value)? = symbol.replacement {
          type = try inferConstantValue(value)
          break
        }
        guard symbol.replacement == nil else { throw Unsupported() }
        if expression.arguments.isEmpty, symbol.name == "TRUE" || symbol.name == "FALSE" {
          type = InferredType(.bool)
          break
        }
        if expression.arguments.isEmpty, symbol.kind == .variable, symbol.index >= 0 {
          if let allowedVariables, !allowedVariables.contains(symbol.index) {
            throw Unsupported()
          }
          type = variableTypes[symbol.index]
          break
        }
        if expression.arguments.isEmpty, symbol.definition == nil {
          throw Unsupported()
        }
        if let definition = symbol.definition, !definition.isRecursive,
          definition.builtin == nil, definition.module != "TLC"
        {
          if !definition.parameters.isEmpty {
            guard expression.arguments.count == definition.parameters.count else {
              throw Unsupported()
            }
            var extended = env
            for (parameter, argument) in zip(definition.parameters, expression.arguments) {
              extended[ObjectIdentifier(parameter)] = try infer(
                argument, env: env, allowedVariables: allowedVariables)
            }
            let key = ObjectIdentifier(definition)
            if visiting.contains(key) { throw Unsupported() }
            visiting.insert(key)
            defer { visiting.remove(key) }
            type = try infer(
              definition.body, env: extended, allowedVariables: allowedVariables)
            break
          }
          if definition.parameters.isEmpty {
            let key = ObjectIdentifier(definition)
            if visiting.contains(key) { throw Unsupported() }
            visiting.insert(key)
            defer { visiting.remove(key) }
            type = try infer(
              definition.body, env: env, allowedVariables: allowedVariables)
            break
          }
        }
        if expression.arguments.count == 2 {
          let left = try infer(
            expression.arguments[0], env: env, allowedVariables: allowedVariables)
          let right = try infer(
            expression.arguments[1], env: env, allowedVariables: allowedVariables)
          switch symbol.name {
          case "+", "-", "*", "\\div", "%":
            let int = InferredType(.int(nil))
            try unify(left, int)
            try unify(right, int)
            type = InferredType(.int(nil))
          case "<", "\\leq", ">", "\\geq":
            let int = InferredType(.int(nil))
            try unify(left, int)
            try unify(right, int)
            type = InferredType(.bool)
          default:
            throw Unsupported()
          }
          break
        }
        throw Unsupported()
      case .equal, .notEqual:
        guard expression.arguments.count == 2 else { throw Unsupported() }
        let left = try infer(
          expression.arguments[0], env: env, allowedVariables: allowedVariables)
        let right = try infer(
          expression.arguments[1], env: env, allowedVariables: allowedVariables)
        try unify(left, right)
        type = InferredType(.bool)
      case .implies, .equivalent:
        guard expression.arguments.count == 2 else { throw Unsupported() }
        let left = try infer(
          expression.arguments[0], env: env, allowedVariables: allowedVariables)
        let right = try infer(
          expression.arguments[1], env: env, allowedVariables: allowedVariables)
        try unify(left, InferredType(.bool))
        try unify(right, InferredType(.bool))
        type = InferredType(.bool)
      case .not:
        guard expression.arguments.count == 1 else { throw Unsupported() }
        let child = try infer(
          expression.arguments[0], env: env, allowedVariables: allowedVariables)
        try unify(child, InferredType(.bool))
        type = InferredType(.bool)
      case .ifThenElse:
        guard expression.arguments.count == 3 else { throw Unsupported() }
        let condition = try infer(
          expression.arguments[0], env: env, allowedVariables: allowedVariables)
        try unify(condition, InferredType(.bool))
        let whenTrue = try infer(
          expression.arguments[1], env: env, allowedVariables: allowedVariables)
        let whenFalse = try infer(
          expression.arguments[2], env: env, allowedVariables: allowedVariables)
        try unify(whenTrue, whenFalse)
        type = whenTrue
      case .and, .conjunctionList, .or, .disjunctionList:
        guard !expression.arguments.isEmpty else { throw Unsupported() }
        let boolean = InferredType(.bool)
        for argument in expression.arguments {
          try unify(
            try infer(argument, env: env, allowedVariables: allowedVariables), boolean)
        }
        type = InferredType(.bool)
      default:
        throw Unsupported()
      }
      expressionTypes[ObjectIdentifier(expression)] = type
      return type
    }

    func isConstant(
      _ raw: Expression, bound: Set<ObjectIdentifier>,
      visited: inout Set<ObjectIdentifier>
    ) -> Bool {
      let expression = unwrap(raw)
      if expression.value != nil { return true }
      if !expression.bounds.isEmpty { return false }
      switch expression.operation {
      case .numeral, .string:
        return true
      case .at, .prime:
        return false
      case .apply:
        guard let symbol = expression.symbol else { return false }
        if bound.contains(ObjectIdentifier(symbol)) { return false }
        if symbol.kind == .variable { return false }
        if case .value? = symbol.replacement {
        } else if let definition = symbol.definition {
          if definition.builtin == nil && definition.module != "TLC" {
            if definition.isRecursive || !definition.parameters.isEmpty { return false }
            let key = ObjectIdentifier(definition)
            if visited.contains(key) { return false }
            visited.insert(key)
            let inner = isConstant(
              definition.body, bound: [], visited: &visited)
            visited.remove(key)
            if !inner { return false }
          }
        } else {
          return false
        }
      default:
        break
      }
      for argument in expression.arguments
      where !isConstant(argument, bound: bound, visited: &visited) { return false }
      for update in expression.updates {
        for step in update.path where !isConstant(step, bound: bound, visited: &visited) {
          return false
        }
        if !isConstant(update.value, bound: bound, visited: &visited) { return false }
      }
      if let other = expression.other, !isConstant(other, bound: bound, visited: &visited) {
        return false
      }
      return true
    }

    func constantValue(
      _ expression: Expression, env: [ObjectIdentifier: LocalBinding]
    ) -> Value? {
      do {
        return try constantValue(expression, bound: Set(env.keys))
      } catch {
        return nil
      }
    }

    func constantValue(
      _ expression: Expression, bound: Set<ObjectIdentifier>
    ) throws -> Value? {
      var visited = Set<ObjectIdentifier>()
      guard isConstant(expression, bound: bound, visited: &visited) else { return nil }
      return try evaluator.evaluate(expression)
    }

    func constantValue(
      _ expression: Expression, env: [ObjectIdentifier: InferredType]
    ) throws -> Value? {
      var visited = Set<ObjectIdentifier>()
      guard isConstant(expression, bound: Set(env.keys), visited: &visited) else { return nil }
      return try evaluator.evaluate(expression)
    }

    func scalarValue(_ words: [Int64], _ shape: Shape) -> Value? {
      guard words.count == 1 else { return nil }
      let word = words[0]
      switch shape {
      case .int:
        guard word >= Int64(Int32.min), word <= Int64(Int32.max) else { return nil }
        return .integer(Int32(word))
      case .bool:
        guard word == 0 || word == 1 else { return nil }
        return .bool(word == 1)
      case .string:
        guard word >= 0, Int(word) < atoms.strings.count else { return nil }
        return Value.string(atoms.strings[Int(word)])
      case .model:
        guard word >= 0, Int(word) < atoms.models.count else { return nil }
        return .model(ModelValue(atoms.models[Int(word)]))
      default:
        return nil
      }
    }

    func contextFor(_ env: [ObjectIdentifier: LocalBinding]) -> Context? {
      var context: Context?
      for (id, binding) in env {
        guard let symbol = localSymbols[id] else { continue }
        let words: [Int64]
        let shape: Shape
        switch binding {
        case .constant(let word, let boundShape):
          words = [word]
          shape = boundShape
        case .constantWords(let stored, let boundShape):
          words = stored
          shape = boundShape
        case .local:
          return nil
        }
        guard let value = scalarValue(words, shape) else { return nil }
        context = Context(symbol, .value(value), context)
      }
      return context
    }

    func constantSet(
      _ expression: Expression, env: [ObjectIdentifier: LocalBinding]
    ) throws -> (UInt64, SetShape)? {
      var value = constantValue(expression, env: env)
      if value == nil, let context = contextFor(env) {
        value = try? evaluator.evaluate(expression, context)
      }
      guard let value else { return nil }
      let domainShape = try shape(of: expression)
      guard case .set(let info) = domainShape else { throw Unsupported() }
      var words: [Int64] = []
      try encodeConstant(value, domainShape, into: &words)
      guard words.count == 1 else { throw Unsupported() }
      return (UInt64(bitPattern: words[0]), info)
    }

    func setElement(_ type: InferredType) throws -> InferredType {
      guard case .set(let element) = type.find().kind else { throw Unsupported() }
      return element
    }

    func tupleIndex(_ raw: Expression) -> Int? {
      let expression = unwrap(raw)
      guard expression.operation == .numeral, let value = Int(expression.text), value > 0 else {
        return nil
      }
      return value
    }

    func flattenConjunction(_ expression: Expression, _ body: (Expression) -> Bool) -> Bool {
      let expression = unwrap(expression)
      if expression.operation == .and || expression.operation == .conjunctionList {
        for argument in expression.arguments where !flattenConjunction(argument, body) {
          return false
        }
        return true
      }
      return body(expression)
    }

    func primedIndex(_ expression: Expression) -> Int? {
      let expression = unwrap(expression)
      guard expression.operation == .prime, let inner = expression.arguments.first else {
        return nil
      }
      let target = unwrap(inner)
      guard target.operation == .apply, target.arguments.isEmpty, let symbol = target.symbol,
        symbol.kind == .variable, symbol.index >= 0
      else { return nil }
      return symbol.index
    }

    func inferInitial(_ expression: Expression) -> Bool {
      var initialized = Set<Int>()
      let ok = flattenConjunction(expression) { conjunct in
        let conjunct = unwrap(conjunct)
        if conjunct.operation == .isIn, conjunct.arguments.count == 2 {
          let left = unwrap(conjunct.arguments[0])
          guard left.operation == .apply, left.arguments.isEmpty, let symbol = left.symbol,
            symbol.kind == .variable, symbol.index >= 0, !initialized.contains(symbol.index),
            let domainType = try? infer(
              conjunct.arguments[1], allowedVariables: initialized),
            let element = try? setElement(domainType),
            (try? unify(variableTypes[symbol.index], element)) != nil
          else { return false }
          initialExpressions.append((symbol.index, .membership(conjunct.arguments[1])))
          initialized.insert(symbol.index)
          return true
        }
        guard conjunct.operation == .equal, conjunct.arguments.count == 2 else { return false }
        let left = unwrap(conjunct.arguments[0])
        guard left.operation == .apply, left.arguments.isEmpty, let symbol = left.symbol,
          symbol.kind == .variable, symbol.index >= 0, !initialized.contains(symbol.index)
        else { return false }
        guard let valueType = try? infer(conjunct.arguments[1], allowedVariables: initialized),
          (try? unify(variableTypes[symbol.index], valueType)) != nil
        else { return false }
        initialExpressions.append((symbol.index, .value(conjunct.arguments[1])))
        initialized.insert(symbol.index)
        return true
      }
      return ok && initialized.count == variableCount
    }

    func inferAction(
      _ raw: Expression, env: [ObjectIdentifier: InferredType] = [:]
    ) -> Bool {
      let expression = unwrap(raw)
      switch expression.operation {
      case .or, .disjunctionList, .and, .conjunctionList:
        for argument in expression.arguments where !inferAction(argument, env: env) {
          return false
        }
        return true
      case .boundedExists, .boundedForall:
        if expression.level < .action { return inferGuard(expression, env: env) }
        guard expression.arguments.count == 1 else { return false }
        var extended = env
        for bound in expression.bounds {
          guard !bound.isTuple, bound.symbols.count == 1, let domain = bound.domain,
            let domainType = try? infer(domain, env: extended),
            let element = try? setElement(domainType)
          else { return false }
          extended[ObjectIdentifier(bound.symbols[0])] = element
        }
        return inferAction(expression.arguments[0], env: extended)
      case .apply:
        if let symbol = expression.symbol, let definition = symbol.definition,
          !definition.isRecursive, definition.builtin == nil, definition.module != "TLC"
        {
          var extended = env
          if !definition.parameters.isEmpty {
            guard expression.arguments.count == definition.parameters.count else {
              return false
            }
            for (parameter, argument) in zip(definition.parameters, expression.arguments) {
              guard let argumentType = try? infer(argument, env: env) else { return false }
              extended[ObjectIdentifier(parameter)] = argumentType
            }
          }
          let key = ObjectIdentifier(definition)
          if visiting.contains(key) { return false }
          visiting.insert(key)
          defer { visiting.remove(key) }
          return inferAction(definition.body, env: extended)
        }
        return inferGuard(expression, env: env)
      case .equal, .notEqual:
        if expression.arguments.count == 2, let slot = primedIndex(expression.arguments[0]) {
          guard let valueType = try? infer(expression.arguments[1], env: env),
            (try? unify(variableTypes[slot], valueType)) != nil
          else { return false }
          return true
        }
        return inferGuard(expression, env: env)
      case .unchanged:
        return true
      default:
        return inferGuard(expression, env: env)
      }
    }

    func inferGuard(_ expression: Expression, env: [ObjectIdentifier: InferredType]) -> Bool {
      guard let type = try? infer(expression, env: env),
        (try? unify(type, InferredType(.bool))) != nil
      else { return false }
      return true
    }

    func compileAction(
      _ raw: Expression, rest: [Expression],
      env: [ObjectIdentifier: LocalBinding] = [:],
      binders: [RuntimeBinder] = [],
      guards: [Node] = [],
      assignments: [(slot: Int, value: Node)] = [],
      into result: inout [Branch]
    ) throws {
      let expression = unwrap(raw)
      if expression.operation == .or || expression.operation == .disjunctionList {
        for argument in expression.arguments {
          try compileAction(
            argument, rest: rest, env: env, binders: binders, guards: guards,
            assignments: assignments, into: &result)
        }
        return
      }
      var items: [Expression] = []
      if expression.operation == .and || expression.operation == .conjunctionList {
        _ = flattenConjunction(expression) { conjunct in
          items.append(conjunct)
          return true
        }
      } else {
        items.append(expression)
      }
      try compileItemQueue(
        items + rest, env: env, binders: binders, guards: guards, assignments: assignments,
        into: &result)
    }

    func compileItemQueue(
      _ queue: [Expression],
      env: [ObjectIdentifier: LocalBinding],
      binders: [RuntimeBinder],
      guards: [Node],
      assignments: [(slot: Int, value: Node)],
      into result: inout [Branch]
    ) throws {
      guard let first = queue.first else {
        let assigned = Set(assignments.map(\.slot))
        guard assigned.count == variableCount else { throw Unsupported() }
        result.append(Branch(binders: binders, guards: guards, assignments: assignments))
        return
      }
      let rest = Array(queue.dropFirst())
      let item = unwrap(first)
      if item.operation == .or || item.operation == .disjunctionList {
        for argument in item.arguments {
          try compileAction(
            argument, rest: rest, env: env, binders: binders, guards: guards,
            assignments: assignments, into: &result)
        }
        return
      }
      if item.operation == .and || item.operation == .conjunctionList {
        var items: [Expression] = []
        _ = flattenConjunction(item) { conjunct in
          items.append(conjunct)
          return true
        }
        try compileItemQueue(
          items + rest, env: env, binders: binders, guards: guards, assignments: assignments,
          into: &result)
        return
      }
      if item.operation == .boundedExists, item.level >= .action {
        guard item.arguments.count == 1 else { throw Unsupported() }
        try compileActionBinders(
          item.bounds, 0, item.arguments[0], rest, env: env, binders: binders, guards: guards,
          assignments: assignments, into: &result)
        return
      }
      if item.operation == .boundedForall, item.level >= .action {
        throw Unsupported()
      }
      if item.operation == .unchanged {
        var next = assignments
        var targets: [Expression] = []
        if item.arguments.count == 1 {
          let argument = unwrap(item.arguments[0])
          if argument.operation == .tuple {
            targets = argument.arguments
          } else {
            targets = [argument]
          }
        }
        for target in targets {
          let variable = unwrap(target)
          guard variable.operation == .apply, variable.arguments.isEmpty,
            let symbol = variable.symbol, symbol.kind == .variable, symbol.index >= 0
          else { throw Unsupported() }
          let node = Node(.variable(offsets[symbol.index]), layouts[symbol.index])
          next.append((symbol.index, node))
        }
        try compileItemQueue(
          rest, env: env, binders: binders, guards: guards, assignments: next, into: &result)
        return
      }
      if item.operation == .equal, item.arguments.count == 2,
        let slot = primedIndex(item.arguments[0])
      {
        let node = try compileExpression(item.arguments[1], env: env)
        guard node.shape.matches(layouts[slot]) else { throw Unsupported() }
        var next = assignments
        next.append((slot, node))
        try compileItemQueue(
          rest, env: env, binders: binders, guards: guards, assignments: next, into: &result)
        return
      }
      if item.operation == .apply, let symbol = item.symbol, let definition = symbol.definition,
        !definition.isRecursive, definition.builtin == nil, definition.module != "TLC"
      {
        var extended = env
        if !definition.parameters.isEmpty {
          guard item.arguments.count == definition.parameters.count else {
            throw Unsupported()
          }
          for (parameter, argument) in zip(definition.parameters, item.arguments) {
            let (words, argumentShape) = try constantArgument(argument, env: env)
            localSymbols[ObjectIdentifier(parameter)] = parameter
            extended[ObjectIdentifier(parameter)] = .constantWords(words, argumentShape)
          }
        }
        let key = ObjectIdentifier(definition)
        if visiting.contains(key) { throw Unsupported() }
        visiting.insert(key)
        defer { visiting.remove(key) }
        try compileAction(
          definition.body, rest: rest, env: extended, binders: binders, guards: guards,
          assignments: assignments, into: &result)
        return
      }
      let guardNode = try compileExpression(item, env: env)
      guard guardNode.shape == .bool else { throw Unsupported() }
      var nextGuards = guards
      nextGuards.append(guardNode)
      try compileItemQueue(
        rest, env: env, binders: binders, guards: nextGuards, assignments: assignments,
        into: &result)
    }

    func compileActionBinders(
      _ bounds: [Bound], _ index: Int, _ body: Expression, _ rest: [Expression],
      env: [ObjectIdentifier: LocalBinding],
      binders: [RuntimeBinder],
      guards: [Node],
      assignments: [(slot: Int, value: Node)],
      into result: inout [Branch]
    ) throws {
      if index == bounds.count {
        try compileAction(
          body, rest: rest, env: env, binders: binders, guards: guards,
          assignments: assignments, into: &result)
        return
      }
      let bound = bounds[index]
      guard !bound.isTuple, bound.symbols.count == 1, let domain = bound.domain else {
        throw Unsupported()
      }
      let symbolId = ObjectIdentifier(bound.symbols[0])
      localSymbols[symbolId] = bound.symbols[0]
      if let (mask, info) = try constantSet(domain, env: env) {
        for bit in 0..<info.universe.count {
          guard mask & (UInt64(1) << UInt64(bit)) != 0 else { continue }
          var extended = env
          extended[symbolId] = .constantWords(info.universe[bit], info.element)
          try compileActionBinders(
            bounds, index + 1, body, rest, env: extended, binders: binders, guards: guards,
            assignments: assignments, into: &result)
        }
        return
      }
      let domainNode = try compileExpression(domain, env: env)
      guard case .set(let info) = domainNode.shape else { throw Unsupported() }
      let offset = allocateLocal(info.element.words)
      var extended = env
      extended[symbolId] = .local(offset, info.element)
      var nextBinders = binders
      nextBinders.append(
        RuntimeBinder(offset: offset, shape: info.element, domain: domainNode, info: info))
      try compileActionBinders(
        bounds, index + 1, body, rest, env: extended, binders: nextBinders, guards: guards,
        assignments: assignments, into: &result)
    }

    func compileProgram() -> Bool {
      for index in 0..<variableCount {
        guard let layout = try? resolve(variableTypes[index]) else { return false }
        layouts[index] = layout
      }
      var cursor = 0
      for index in 0..<variableCount {
        offsets[index] = cursor
        cursor += layouts[index].words
      }
      width = cursor
      for (slot, item) in initialExpressions {
        switch item {
        case .value(let expression):
          guard let node = try? compileExpression(expression),
            node.shape.matches(layouts[slot])
          else { return false }
          initializers.append(.value(slot, node))
        case .membership(let expression):
          var visited = Set<ObjectIdentifier>()
          guard isConstant(expression, bound: [], visited: &visited),
            let value = try? evaluator.evaluate(expression), value.isEnumerable
          else { return false }
          initializers.append(.membership(slot, value))
        }
        slots.insert(slot)
      }
      guard slots.count == variableCount else { return false }
      for expression in actionExpressions {
        do {
          try compileAction(expression, rest: [], into: &branches)
        } catch {
          return false
        }
      }
      for expression in invariantExpressions {
        guard let node = try? compileExpression(expression), node.shape == .bool else {
          return false
        }
        invariants.append(node)
      }
      return true
    }

    func constantArgument(
      _ expression: Expression, env: [ObjectIdentifier: LocalBinding]
    ) throws -> ([Int64], Shape) {
      let shape = try shape(of: expression)
      if expression.operation == .apply, let symbol = expression.symbol,
        let binding = env[ObjectIdentifier(symbol)]
      {
        switch binding {
        case .constant(let word, let boundShape):
          guard boundShape.matches(shape) else { throw Unsupported() }
          return ([word], shape)
        case .constantWords(let words, let boundShape):
          guard boundShape.matches(shape) else { throw Unsupported() }
          return (words, shape)
        case .local:
          throw Unsupported()
        }
      }
      guard let value = constantValue(expression, env: env) else { throw Unsupported() }
      var words: [Int64] = []
      try encodeConstant(value, shape, into: &words)
      guard words.count == shape.words else { throw Unsupported() }
      return (words, shape)
    }

    func compileQuantifier(
      _ bounds: [Bound], _ index: Int, _ body: Expression, _ isForall: Bool,
      _ env: [ObjectIdentifier: LocalBinding]
    ) throws -> Node {
      if index == bounds.count {
        let node = try compileExpression(body, env: env)
        guard node.shape == .bool else { throw Unsupported() }
        return node
      }
      let bound = bounds[index]
      guard !bound.isTuple, bound.symbols.count == 1, let domain = bound.domain else {
        throw Unsupported()
      }
      let symbolId = ObjectIdentifier(bound.symbols[0])
      localSymbols[symbolId] = bound.symbols[0]
      if let (mask, info) = try constantSet(domain, env: env) {
        let words = info.element.words
        var nodes: [Node] = []
        for bit in 0..<info.universe.count {
          guard mask & (UInt64(1) << UInt64(bit)) != 0 else { continue }
          var extended = env
          extended[symbolId] = .constantWords(info.universe[bit], info.element)
          nodes.append(try compileQuantifier(bounds, index + 1, body, isForall, extended))
        }
        if nodes.isEmpty {
          return Node(.constant(isForall ? 1 : 0), .bool)
        }
        var result = nodes[0]
        for node in nodes.dropFirst() {
          result = Node(isForall ? .and(result, node) : .or(result, node), .bool)
        }
        _ = words
        return result
      }
      let domainNode = try compileExpression(domain, env: env)
      guard case .set(let info) = domainNode.shape else { throw Unsupported() }
      let offset = allocateLocal(info.element.words)
      var extended = env
      extended[symbolId] = .local(offset, info.element)
      let bodyNode = try compileQuantifier(bounds, index + 1, body, isForall, extended)
      return Node(.setQuantifier(domainNode, bodyNode, offset, info, isForall), .bool)
    }

    func compileChoose(
      _ expression: Expression, _ shape: Shape, _ env: [ObjectIdentifier: LocalBinding]
    ) throws -> Node {
      guard expression.arguments.count == 1, expression.bounds.count == 1,
        let bound = expression.bounds.first, !bound.isTuple, bound.symbols.count == 1,
        let domain = bound.domain
      else { throw Unsupported() }
      let symbolId = ObjectIdentifier(bound.symbols[0])
      localSymbols[symbolId] = bound.symbols[0]
      if let (mask, info) = try constantSet(domain, env: env) {
        guard info.element.matches(shape) else { throw Unsupported() }
        var cases: [(Node, Node)] = []
        for bit in 0..<info.universe.count {
          guard mask & (UInt64(1) << UInt64(bit)) != 0 else { continue }
          var extended = env
          extended[symbolId] = .constantWords(info.universe[bit], info.element)
          let condition = try compileExpression(expression.arguments[0], env: extended)
          guard condition.shape == .bool else { throw Unsupported() }
          let words = info.universe[bit]
          let value =
            words.count == 1
            ? Node(.constant(words[0]), shape) : Node(.constantWords(words), shape)
          cases.append((condition, value))
        }
        return Node(.choose(cases), shape)
      }
      let domainNode = try compileExpression(domain, env: env)
      guard case .set(let info) = domainNode.shape, info.element.matches(shape) else {
        throw Unsupported()
      }
      let offset = allocateLocal(info.element.words)
      var extended = env
      extended[symbolId] = .local(offset, info.element)
      let bodyNode = try compileExpression(expression.arguments[0], env: extended)
      guard bodyNode.shape == .bool else { throw Unsupported() }
      return Node(.setChoose(domainNode, bodyNode, offset, info), shape)
    }

    func foldBinary(_ name: String, _ left: Node, _ right: Node) throws -> Node? {
      guard case .constant(let a) = left.kind, case .constant(let b) = right.kind else {
        return nil
      }
      switch name {
      case "+", "-", "*", "\\div", "%":
        let x = try left.integerForFold(a)
        let y = try right.integerForFold(b)
        switch name {
        case "+":
          guard let r = Int32(exactly: Int64(x) + Int64(y)) else { throw Unsupported() }
          return Node(.constant(Int64(r)), .int)
        case "-":
          guard let r = Int32(exactly: Int64(x) - Int64(y)) else { throw Unsupported() }
          return Node(.constant(Int64(r)), .int)
        case "*":
          guard let r = Int32(exactly: Int64(x) * Int64(y)) else { throw Unsupported() }
          return Node(.constant(Int64(r)), .int)
        case "\\div":
          guard y != 0 else { throw Unsupported() }
          var quotient = x / y
          if (x < 0) != (y < 0) && quotient * y != x { quotient -= 1 }
          return Node(.constant(Int64(quotient)), .int)
        default:
          guard y > 0 else { throw Unsupported() }
          let remainder = x % y
          return Node(.constant(Int64(remainder < 0 ? remainder + y : remainder)), .int)
        }
      case "<", "\\leq", ">", "\\geq":
        let x = try left.integerForFold(a)
        let y = try right.integerForFold(b)
        let result: Bool
        switch name {
        case "<": result = x < y
        case "\\leq": result = x <= y
        case ">": result = x > y
        default: result = x >= y
        }
        return Node(.constant(result ? 1 : 0), .bool)
      default:
        return nil
      }
    }

    func foldBoolean(_ kind: Node.Kind, _ shape: Shape, _ left: Node, _ right: Node) -> Node? {
      guard case .constant(let a) = left.kind, case .constant(let b) = right.kind else {
        return nil
      }
      switch kind {
      case .equal:
        return Node(.constant(a == b ? 1 : 0), .bool)
      case .notEqual:
        return Node(.constant(a == b ? 0 : 1), .bool)
      case .and:
        return Node(.constant(a != 0 && b != 0 ? 1 : 0), .bool)
      case .or:
        return Node(.constant(a != 0 || b != 0 ? 1 : 0), .bool)
      default:
        return nil
      }
    }

    func compileExpression(
      _ raw: Expression, env: [ObjectIdentifier: LocalBinding] = [:]
    ) throws -> Node {
      let expression = unwrap(raw)
      let shape = try shape(of: expression)
      if let value = expression.value {
        var words: [Int64] = []
        try encodeConstant(value, shape, into: &words)
        guard words.count == shape.words else { throw Unsupported() }
        if shape.words == 1 { return Node(.constant(words[0]), shape) }
        return Node(.constantWords(words), shape)
      }
      if expression.operation == .numeral {
        guard let value = Int32(expression.text) else { throw Unsupported() }
        return Node(.constant(Int64(value)), .int)
      }
      if expression.operation != .string, expression.bounds.isEmpty,
        let value = constantValue(expression, env: env)
      {
        var words: [Int64] = []
        try encodeConstant(value, shape, into: &words)
        guard words.count == shape.words else { throw Unsupported() }
        if shape.words == 1 { return Node(.constant(words[0]), shape) }
        return Node(.constantWords(words), shape)
      }
      switch expression.operation {
      case .string:
        guard shape == .string, let index = atoms.stringIndex[expression.text] else {
          throw Unsupported()
        }
        return Node(.constant(Int64(index)), .string)
      case .tuple:
        var children: [Node] = []
        for argument in expression.arguments {
          children.append(try compileExpression(argument, env: env))
        }
        guard shape == .tuple(children.map(\.shape)) else { throw Unsupported() }
        return makeNode(.tuple(children), shape)
      case .record:
        guard case .record(let fields) = shape else { throw Unsupported() }
        var byName: [String: Node] = [:]
        for (name, argument) in zip(expression.fields, expression.arguments) {
          byName[name] = try compileExpression(argument, env: env)
        }
        var children: [Node] = []
        for field in fields {
          guard let child = byName[field.name], child.shape == field.shape else {
            throw Unsupported()
          }
          children.append(child)
        }
        return makeNode(.record(children), shape)
      case .recordSelect:
        guard expression.arguments.count == 1,
          let base = try? compileExpression(expression.arguments[0], env: env),
          case .record(let fields) = base.shape
        else { throw Unsupported() }
        var offset = 0
        for field in fields {
          if field.name == expression.text {
            if case .variable(let stateOffset) = base.kind {
              return Node(.variable(stateOffset + offset), field.shape)
            }
            return makeNode(
              .recordSelect(base, offset, field.shape.words), shape, temp: base.shape.words)
          }
          offset += field.shape.words
        }
        throw Unsupported()
      case .function:
        guard expression.bounds.count == 1, let bound = expression.bounds.first,
          !bound.isTuple, bound.symbols.count == 1, let domainExpression = bound.domain,
          case .function(let info) = shape
        else { throw Unsupported() }
        let domainValue = try evaluator.evaluate(domainExpression)
        let keys = try makeKeyDomain(domainValue)
        let (keyShape, words) = try resolveKeyDomain(keys)
        guard keyShape == info.keyShape, words == info.keys else { throw Unsupported() }
        var children: [Node] = []
        for word in info.keys {
          var extended = env
          extended[ObjectIdentifier(bound.symbols[0])] = .constant(word, info.keyShape)
          let child = try compileExpression(expression.arguments[0], env: extended)
          guard child.shape.matches(info.range) else { throw Unsupported() }
          children.append(child)
        }
        return makeNode(.functionMap(children), shape)
      case .functionApply:
        guard expression.arguments.count == 2 else { throw Unsupported() }
        let base = try compileExpression(expression.arguments[0], env: env)
        switch base.shape {
        case .tuple(let elements):
          guard let index = tupleIndex(expression.arguments[1]),
            index >= 1, index <= elements.count
          else { throw Unsupported() }
          var offset = 0
          for element in elements.prefix(index - 1) { offset += element.words }
          let element = elements[index - 1]
          if case .variable(let stateOffset) = base.kind {
            return Node(.variable(stateOffset + offset), element)
          }
          return makeNode(
            .tupleSelect(base, offset, element.words), element, temp: base.shape.words)
        case .function(let info):
          let key = try compileExpression(expression.arguments[1], env: env)
          guard key.shape == info.keyShape else { throw Unsupported() }
          if case .variable(let stateOffset) = base.kind,
            case .constant(let keyWord) = key.kind,
            let index = info.keys.firstIndex(of: keyWord)
          {
            return Node(.variable(stateOffset + index * info.range.words), info.range)
          }
          return makeNode(
            .functionApply(base, key, info), info.range, temp: base.shape.words)
        default:
          throw Unsupported()
        }
      case .except:
        guard expression.arguments.count == 1, expression.updates.count == 1,
          let update = expression.updates.first, update.path.count == 1,
          let base = try? compileExpression(expression.arguments[0], env: env)
        else { throw Unsupported() }
        let step = unwrap(update.path[0])
        switch base.shape {
        case .record(let fields):
          guard step.operation == .string else { throw Unsupported() }
          var offsetCursor = 0
          var found: (offset: Int, shape: Shape)?
          for field in fields {
            if field.name == step.text {
              found = (offsetCursor, field.shape)
              break
            }
            offsetCursor += field.shape.words
          }
          guard let found else { throw Unsupported() }
          let fieldShape = found.shape
          let fieldOffset = found.offset
          let fieldWords = fieldShape.words
          let baseWords = base.shape.words
          let total = baseWords + 2 * fieldWords
          let allocation = allocateTemp(total)
          let oldOffset = allocation.offset + baseWords + fieldWords
          let previous = currentAtOffset
          currentAtOffset = oldOffset
          defer { currentAtOffset = previous }
          let value = try compileExpression(update.value, env: env)
          guard value.shape.matches(fieldShape) else { throw Unsupported() }
          return Node(
            .recordExcept(base, fieldOffset, fieldWords, value), base.shape,
            tempOffset: allocation.offset, tempWords: total)
        case .function(let info):
          let key = try compileExpression(step, env: env)
          guard key.shape == info.keyShape else { throw Unsupported() }
          let baseWords = info.keys.count * info.range.words
          let rangeWords = info.range.words
          let total = baseWords + 2 * rangeWords
          let allocation = allocateTemp(total)
          let oldOffset = allocation.offset + baseWords + rangeWords
          let previous = currentAtOffset
          currentAtOffset = oldOffset
          defer { currentAtOffset = previous }
          let value = try compileExpression(update.value, env: env)
          guard value.shape.matches(info.range) else { throw Unsupported() }
          return Node(
            .functionExcept(base, key, value, info), base.shape,
            tempOffset: allocation.offset, tempWords: total)
        default:
          throw Unsupported()
        }
      case .at:
        guard let offset = currentAtOffset else { throw Unsupported() }
        return Node(.at(offset), shape)
      case .setEnumeration:
        guard case .set(let info) = shape else { throw Unsupported() }
        var elements: [Node] = []
        for argument in expression.arguments {
          let node = try compileExpression(argument, env: env)
          guard node.shape.matches(info.element) else { throw Unsupported() }
          elements.append(node)
        }
        return makeNode(.setLiteral(elements, info), shape, temp: info.element.words)
      case .union, .intersection, .difference:
        guard expression.arguments.count == 2,
          let left = try? compileExpression(expression.arguments[0], env: env),
          let right = try? compileExpression(expression.arguments[1], env: env),
          case .set = left.shape, left.shape == right.shape
        else { throw Unsupported() }
        let kind: Node.Kind
        switch expression.operation {
        case .union: kind = .setUnion(left, right)
        case .intersection: kind = .setIntersection(left, right)
        default: kind = .setDifference(left, right)
        }
        return Node(kind, left.shape)
      case .isIn, .isNotIn:
        guard expression.arguments.count == 2,
          let element = try? compileExpression(expression.arguments[0], env: env),
          let set = try? compileExpression(expression.arguments[1], env: env),
          case .set(let info) = set.shape, element.shape.matches(info.element)
        else { throw Unsupported() }
        return makeNode(
          .isIn(element, set, info, expression.operation == .isNotIn), .bool,
          temp: info.element.words)
      case .isSubset:
        guard expression.arguments.count == 2,
          let left = try? compileExpression(expression.arguments[0], env: env),
          let right = try? compileExpression(expression.arguments[1], env: env),
          case .set = left.shape, left.shape == right.shape
        else { throw Unsupported() }
        return Node(.setIsSubset(left, right), .bool)
      case .boundedForall, .boundedExists:
        guard expression.arguments.count == 1 else { throw Unsupported() }
        let isForall = expression.operation == .boundedForall
        let node = try compileQuantifier(
          expression.bounds, 0, expression.arguments[0], isForall, env)
        guard node.shape == .bool else { throw Unsupported() }
        return node
      case .boundedChoose:
        return try compileChoose(expression, shape, env)
      case .apply:
        guard let symbol = expression.symbol else { throw Unsupported() }
        if let bound = env[ObjectIdentifier(symbol)] {
          switch bound {
          case .constant(let word, let boundShape):
            guard boundShape.matches(shape) else { throw Unsupported() }
            return Node(.constant(word), shape)
          case .constantWords(let words, let boundShape):
            guard boundShape.matches(shape), words.count == shape.words else {
              throw Unsupported()
            }
            if shape.words == 1 { return Node(.constant(words[0]), shape) }
            return Node(.constantWords(words), shape)
          case .local(let offset, let boundShape):
            guard boundShape.matches(shape) else { throw Unsupported() }
            return Node(.local(offset), shape)
          }
        }
        if expression.arguments.isEmpty, case .value(let value)? = symbol.replacement {
          var words: [Int64] = []
          try encodeConstant(value, shape, into: &words)
          guard words.count == shape.words else { throw Unsupported() }
          if shape.words == 1 {
            return Node(.constant(words[0]), shape)
          }
          return Node(.constantWords(words), shape)
        }
        guard symbol.replacement == nil else { throw Unsupported() }
        if expression.arguments.isEmpty, symbol.name == "TRUE" {
          return Node(.constant(1), .bool)
        }
        if expression.arguments.isEmpty, symbol.name == "FALSE" {
          return Node(.constant(0), .bool)
        }
        if expression.arguments.isEmpty, symbol.kind == .variable, symbol.index >= 0 {
          return Node(.variable(offsets[symbol.index]), shape)
        }
        if let definition = symbol.definition, !definition.isRecursive,
          definition.builtin == nil, definition.module != "TLC"
        {
          var extended = env
          if !definition.parameters.isEmpty {
            guard expression.arguments.count == definition.parameters.count else {
              throw Unsupported()
            }
            for (parameter, argument) in zip(definition.parameters, expression.arguments) {
              let (words, argumentShape) = try constantArgument(argument, env: env)
              localSymbols[ObjectIdentifier(parameter)] = parameter
              extended[ObjectIdentifier(parameter)] = .constantWords(words, argumentShape)
            }
          }
          let key = ObjectIdentifier(definition)
          if visiting.contains(key) { throw Unsupported() }
          visiting.insert(key)
          defer { visiting.remove(key) }
          return try compileExpression(definition.body, env: extended)
        }
        guard expression.arguments.count == 2,
          let left = try? compileExpression(expression.arguments[0], env: env),
          let right = try? compileExpression(expression.arguments[1], env: env)
        else { throw Unsupported() }
        if let folded = try foldBinary(symbol.name, left, right) { return folded }
        switch symbol.name {
        case "+":
          guard left.shape == .int, right.shape == .int else { throw Unsupported() }
          return Node(.add(left, right), .int)
        case "-":
          guard left.shape == .int, right.shape == .int else { throw Unsupported() }
          return Node(.subtract(left, right), .int)
        case "*":
          guard left.shape == .int, right.shape == .int else { throw Unsupported() }
          return Node(.multiply(left, right), .int)
        case "\\div":
          guard left.shape == .int, right.shape == .int else { throw Unsupported() }
          return Node(.divide(left, right), .int)
        case "%":
          guard left.shape == .int, right.shape == .int else { throw Unsupported() }
          return Node(.modulo(left, right), .int)
        case "<":
          guard left.shape == .int, right.shape == .int else { throw Unsupported() }
          return Node(.less(left, right), .bool)
        case "\\leq":
          guard left.shape == .int, right.shape == .int else { throw Unsupported() }
          return Node(.lessEqual(left, right), .bool)
        case ">":
          guard left.shape == .int, right.shape == .int else { throw Unsupported() }
          return Node(.greater(left, right), .bool)
        case "\\geq":
          guard left.shape == .int, right.shape == .int else { throw Unsupported() }
          return Node(.greaterEqual(left, right), .bool)
        default:
          throw Unsupported()
        }
      case .equal:
        guard expression.arguments.count == 2,
          let left = try? compileExpression(expression.arguments[0], env: env),
          let right = try? compileExpression(expression.arguments[1], env: env),
          left.shape.matches(right.shape)
        else { throw Unsupported() }
        if left.shape.words == 1,
          let folded = foldBoolean(.equal(left, right), .bool, left, right) { return folded }
        let temp = left.shape.words == 1 ? 0 : left.shape.words * 2
        return makeNode(.equal(left, right), .bool, temp: temp)
      case .notEqual:
        guard expression.arguments.count == 2,
          let left = try? compileExpression(expression.arguments[0], env: env),
          let right = try? compileExpression(expression.arguments[1], env: env),
          left.shape.matches(right.shape)
        else { throw Unsupported() }
        if left.shape.words == 1,
          let folded = foldBoolean(.notEqual(left, right), .bool, left, right) { return folded }
        let temp = left.shape.words == 1 ? 0 : left.shape.words * 2
        return makeNode(.notEqual(left, right), .bool, temp: temp)
      case .implies:
        guard expression.arguments.count == 2,
          let left = try? compileExpression(expression.arguments[0], env: env),
          let right = try? compileExpression(expression.arguments[1], env: env),
          left.shape == .bool, right.shape == .bool
        else { throw Unsupported() }
        return Node(.or(Node(.not(left), .bool), right), .bool)
      case .equivalent:
        guard expression.arguments.count == 2,
          let left = try? compileExpression(expression.arguments[0], env: env),
          let right = try? compileExpression(expression.arguments[1], env: env),
          left.shape == .bool, right.shape == .bool
        else { throw Unsupported() }
        return Node(.equal(left, right), .bool)
      case .not:
        guard expression.arguments.count == 1,
          let child = try? compileExpression(expression.arguments[0], env: env),
          child.shape == .bool
        else { throw Unsupported() }
        if case .constant(let value) = child.kind {
          return Node(.constant(value == 0 ? 1 : 0), .bool)
        }
        return Node(.not(child), .bool)
      case .ifThenElse:
        guard expression.arguments.count == 3,
          let condition = try? compileExpression(expression.arguments[0], env: env),
          let whenTrue = try? compileExpression(expression.arguments[1], env: env),
          let whenFalse = try? compileExpression(expression.arguments[2], env: env),
          condition.shape == .bool, whenTrue.shape.matches(whenFalse.shape)
        else { throw Unsupported() }
        if case .constant(let value) = condition.kind {
          return value != 0 ? whenTrue : whenFalse
        }
        return Node(.ifThenElse(condition, whenTrue, whenFalse), whenTrue.shape)
      case .and, .conjunctionList, .or, .disjunctionList:
        guard !expression.arguments.isEmpty else { throw Unsupported() }
        let isAnd = expression.operation == .and || expression.operation == .conjunctionList
        var nodes: [Node] = []
        for argument in expression.arguments {
          guard let compiled = try? compileExpression(argument, env: env),
            compiled.shape == .bool
          else { throw Unsupported() }
          nodes.append(compiled)
        }
        var result = nodes[0]
        for node in nodes.dropFirst() {
          if let folded = foldBoolean(isAnd ? .and(result, node) : .or(result, node), .bool, result, node) {
            result = folded
          } else {
            result = Node(isAnd ? .and(result, node) : .or(result, node), .bool)
          }
        }
        if nodes.count == 1 {
          return Node(
            isAnd ? .and(result, Node(.constant(1), .bool))
              : .or(result, Node(.constant(0), .bool)), .bool)
        }
        return result
      default:
        throw Unsupported()
      }
    }
  }

  private static func isSafeSpecification(_ specification: Specification) -> Bool {
    guard specification.supportsTypedSearch else { return false }
    let safeModules: Set<String> = ["Naturals", "Integers", "Sequences", "FiniteSets"]
    let allowedOperations: Set<Operation> = [
      .apply, .name, .numeral, .decimal, .string, .at, .lambda, .operatorArgument,
      .label, .substitution, .tuple, .setEnumeration, .setFilter, .setMap,
      .setOfFunctions, .setOfRecords, .record, .function, .recursiveFunction,
      .functionApply, .recordSelect, .except, .product, .ifThenElse, .caseOf,
      .letIn, .conjunctionList, .disjunctionList, .boundedExists, .boundedForall,
      .boundedChoose, .unboundedExists, .unboundedForall, .unboundedChoose,
      .temporalExists, .temporalForall, .squareAction, .angleAction, .weakFairness,
      .strongFairness, .and, .or, .implies, .equivalent, .not, .equal, .notEqual,
      .isIn, .isNotIn, .isSubset, .union, .intersection, .difference, .powerset,
      .bigUnion, .domain, .prime, .unchanged, .always, .eventually, .leadsTo,
      .guarantees, .compose,
    ]
    var visitedDefinitions = Set<ObjectIdentifier>()
    var safe = true
    func visitDefinition(_ definition: OperatorDefinition) {
      guard safe else { return }
      if definition.builtin != nil {
        if !safeModules.contains(definition.module) { safe = false }
        return
      }
      let key = ObjectIdentifier(definition)
      guard visitedDefinitions.insert(key).inserted else { return }
      visit(definition.body)
    }
    func visitSymbol(_ symbol: Symbol) {
      guard safe else { return }
      if let definition = symbol.definition {
        visitDefinition(definition)
      } else if let replacement = symbol.replacement {
        if case .symbol(let target) = replacement { visitSymbol(target) }
      }
    }
    func visit(_ expression: Expression) {
      guard safe else { return }
      if !allowedOperations.contains(expression.operation) {
        safe = false
        return
      }
      if let symbol = expression.symbol { visitSymbol(symbol) }
      for argument in expression.arguments { visit(argument) }
      for part in expression.parts {
        for argument in part.arguments { visit(argument) }
      }
      for bound in expression.bounds {
        if let domain = bound.domain { visit(domain) }
      }
      for update in expression.updates {
        for step in update.path { visit(step) }
        visit(update.value)
      }
      if let other = expression.other { visit(other) }
      for substitution in expression.substitutions { visit(substitution.expression) }
      for defined in expression.definedSymbols { visitSymbol(defined) }
    }
    for assumption in specification.module.assumptions where !assumption.isAxiom {
      visit(assumption.expression)
    }
    for initial in specification.initial { visit(initial.expression) }
    for action in specification.actions { visit(action.expression) }
    if let next = specification.next { visit(next.expression) }
    for invariant in specification.invariants { visit(invariant.action.expression) }
    return safe
  }

  static func run(
    _ specification: Specification, _ options: CheckOptions, _ reporter: Reporter
  ) -> Int? {
    let environment = ProcessInfo.processInfo.environment
    if environment["TLA_DISABLE_TYPED"] == "1" { return nil }
    let diagnostics = environment["TLA_TYPED_DIAGNOSTICS"] == "1"
    guard options.workers == 1, !options.isSimulation,
      options.depthFirstDepth == nil,
      options.loadTracePath == nil, options.loadTraceFormat == nil,
      options.coverage == nil, options.dumpPath == nil,
      options.traceExports.isEmpty,
      !options.diffTrace, options.onProgress == nil, options.onPrint == nil,
      !options.checksSwiftDeadlock, !options.printsFrame, !options.continuesAfterViolation,
      options.userFile == nil, !options.terse, !options.useView, options.maxSetSize == nil,
      options.postConditions.isEmpty, !options.checkTypes, options.referenceTrace == nil,
      specification.impliedTemporals.isEmpty, specification.impliedActions.isEmpty,
      specification.impliedInitials.isEmpty,
      !specification.hasPostconditions,
      specification.possibleChecks.isEmpty,
      specification.constraints.isEmpty, specification.actionConstraints.isEmpty,
      specification.symmetry == nil, specification.view == nil, specification.alias == nil,
      specification.postconditions.isEmpty, specification.periodic == nil,
      specification.rlReward == nil,
      isSafeSpecification(specification)
    else { return nil }
    let temporalsAreFairness = specification.temporals.allSatisfy {
      let operation = $0.action.expression.operation
      return operation == .weakFairness || operation == .strongFairness
    }
    let assumptionsHold = specification.module.assumptions.allSatisfy { assumption in
      assumption.isAxiom
        || (try? specification.evaluator.evaluateBoolean(
          assumption.expression, nil, nil, nil) { _ in EvaluationError("expected boolean") })
          == true
    }
    guard temporalsAreFairness, assumptionsHold else { return nil }
    let variables = specification.module.variables
    guard !variables.isEmpty, variables.count <= 16 else { return nil }
    var byName: [String: Int] = [:]
    for variable in variables { byName[variable.name] = variable.index }
    let compiler = Compiler(
      variables: byName, variableCount: variables.count, evaluator: specification.evaluator)
    let initialActions = specification.initial
    guard !initialActions.isEmpty, initialActions.allSatisfy({ $0.context == nil })
    else { return nil }
    let initialExpression: Expression
    if initialActions.count == 1 {
      initialExpression = initialActions[0].expression
    } else {
      initialExpression = Expression(
        .and, initialActions.map(\.expression), at: initialActions[0].expression.location)
    }
    compiler.collectAtoms(specification)
    guard (try? compiler.atoms.finalize()) != nil else { return nil }
    guard compiler.inferInitial(initialExpression) else { return nil }
    guard let nextAction = specification.next ?? (specification.actions.count == 1 ? specification.actions.first : nil)
    else { return nil }
    guard compiler.inferAction(nextAction.expression) else { return nil }
    compiler.actionExpressions.append(nextAction.expression)
    for invariant in specification.invariants {
      _ = invariant
      guard invariant.action.context == nil,
        let node = try? compiler.infer(invariant.action.expression),
        (try? compiler.unify(node, InferredType(.bool))) != nil
      else { return nil }
      compiler.invariantExpressions.append(invariant.action.expression)
    }
    guard compiler.compileProgram(), !compiler.branches.isEmpty,
      compiler.slots.count == variables.count
    else { return nil }

    do {
      if ProcessInfo.processInfo.environment["TLA_VERIFY_FAST"] == "1" {
        var typedOutput = ""
        let typedReporter = Reporter { typedOutput += $0 }
        typedReporter.isToolMode = reporter.isToolMode
        typedReporter.showsWarnings = reporter.showsWarnings
        typedReporter.suppressedCodes = reporter.suppressedCodes
        let (code, typedSummary) = try search(
          specification, options, typedReporter, compiler)
        var generalOutput = ""
        let generalReporter = Reporter { generalOutput += $0 }
        generalReporter.isToolMode = reporter.isToolMode
        generalReporter.showsWarnings = reporter.showsWarnings
        generalReporter.suppressedCodes = reporter.suppressedCodes
        let checker = Checker(specification, options, generalReporter)
        let generalCode = checker.run()
        let generalSummary = checker.verificationSummary
        func normalize(_ text: String) -> String {
          text.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.hasPrefix("Progress") }
            .map { line in
              String(line).replacingOccurrences(
                of: #"\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}"#, with: "(time)",
                options: .regularExpression)
            }
            .joined(separator: "\n")
        }
        var problems: [String] = []
        if code != generalCode {
          problems.append("exit code typed \(code) vs general \(generalCode)")
        }
        if typedSummary.generated != generalSummary.generated {
          problems.append(
            "generated typed \(typedSummary.generated) vs general \(generalSummary.generated)")
        }
        if typedSummary.distinct != generalSummary.distinct {
          problems.append(
            "distinct typed \(typedSummary.distinct) vs general \(generalSummary.distinct)")
        }
        if typedSummary.depth != generalSummary.depth {
          problems.append("depth typed \(typedSummary.depth) vs general \(generalSummary.depth)")
        }
        if typedSummary.fingerprints != generalSummary.fingerprints {
          let missing = typedSummary.fingerprints.subtracting(generalSummary.fingerprints).first
          let extra = generalSummary.fingerprints.subtracting(typedSummary.fingerprints).first
          problems.append(
            "state sets differ; first typed-only \(missing.map { String($0, radix: 16) } ?? "none"), general-only \(extra.map { String($0, radix: 16) } ?? "none")")
        }
        if normalize(typedOutput) != normalize(generalOutput) {
          problems.append("output differs:\ntyped:\n\(typedOutput)\ngeneral:\n\(generalOutput)")
        }
        if !problems.isEmpty {
          fatalError("TLA_VERIFY_FAST typed mismatch: " + problems.joined(separator: "; "))
        }
        reporter.append(generalOutput)
        if let outcome = options.outcome, code == 0 {
          outcome.generatedStates = generalSummary.generated
          outcome.distinctStates = generalSummary.distinct
          outcome.queuedStates = 0
          outcome.depth = generalSummary.depth
          outcome.status = .success
        }
        if diagnostics {
          FileHandle.standardError.write(Data("TLA_TYPED_ACCEPTED\n".utf8))
        }
        return code
      }
      let (code, _) = try search(specification, options, reporter, compiler)
      if diagnostics {
        FileHandle.standardError.write(Data("TLA_TYPED_ACCEPTED\n".utf8))
      }
      return code
    } catch {
      return nil
    }
  }

  private static func search(
    _ specification: Specification, _ options: CheckOptions, _ reporter: Reporter,
    _ compiler: Compiler
  ) throws -> (Int, Summary) {
    let width = compiler.width
    reporter.report(Code.computingInit)
    let locals = UnsafeMutablePointer<Int64>.allocate(capacity: max(1, compiler.localLimit))
    defer { locals.deallocate() }
    let scratch = UnsafeMutablePointer<Int64>.allocate(capacity: max(1, compiler.tempLimit))
    defer { scratch.deallocate() }

    var hasher = try TypedFingerprint(polynomialIndex: options.fingerprintPolynomial)
    let fingerprintVariables = specification.module.variables.sorted { $0.index < $1.index }
      .map { (offset: compiler.offsets[$0.index], shape: compiler.layouts[$0.index]) }
    let fingerprintPlan = try compileFingerprintPlan(fingerprintVariables, atoms: compiler.atoms)
    let fixedFingerprint = try compileFixedFingerprint(
      fingerprintPlan, atoms: compiler.atoms, polynomialIndex: options.fingerprintPolynomial)
    let stringUnits = compiler.atoms.stringUnits
    let modelTokens = compiler.atoms.modelTokens
    func stateFingerprint(_ words: UnsafePointer<Int64>) throws -> UInt64 {
      if let fixed = fixedFingerprint {
        var value = fixed.baseline
        for op in fixed.ops {
          switch op {
          case .int(let offset, let base):
            let word = words[offset]
            guard word >= Int64(Int32.min), word <= Int64(Int32.max) else { throw Unsupported() }
            let number = UInt32(bitPattern: Int32(word))
            value ^= fixed.tables[base + Int(number & 0xFF)]
            value ^= fixed.tables[base + 256 + Int((number >> 8) & 0xFF)]
            value ^= fixed.tables[base + 512 + Int((number >> 16) & 0xFF)]
            value ^= fixed.tables[base + 768 + Int((number >> 24) & 0xFF)]
          case .bool(let offset, let falseValue, let trueValue):
            let word = words[offset]
            guard word == 0 || word == 1 else { throw Unsupported() }
            value ^= word == 1 ? trueValue : falseValue
          case .string(let offset, let contributions):
            let word = words[offset]
            guard word >= 0, Int(word) < contributions.count else { throw Unsupported() }
            value ^= contributions[Int(word)]
          case .model(let offset, let contributions):
            let word = words[offset]
            guard word >= 0, Int(word) < contributions.count else { throw Unsupported() }
            value ^= contributions[Int(word)]
          }
        }
        return value
      }
      hasher.reset()
      for step in fingerprintPlan {
        switch step {
        case .chunk(let word, let length):
          hasher.extendWord(word, length: length)
        case .int(let offset):
          let word = words[offset]
          guard word >= Int64(Int32.min), word <= Int64(Int32.max) else { throw Unsupported() }
          hasher.extendTaggedInt(1, Int32(word))
        case .bool(let offset):
          let word = words[offset]
          guard word == 0 || word == 1 else { throw Unsupported() }
          hasher.extendBool(word == 1)
        case .string(let offset):
          let word = words[offset]
          guard word >= 0, Int(word) < stringUnits.count else { throw Unsupported() }
          hasher.extendAtomName(units: stringUnits[Int(word)])
        case .model(let offset):
          let word = words[offset]
          guard word >= 0, Int(word) < modelTokens.count else { throw Unsupported() }
          hasher.extendModel(token: modelTokens[Int(word)])
        case .set(let offset, let shape):
          try encodeFingerprint(words + offset, shape, compiler.atoms, &hasher)
        }
      }
      return hasher.fingerprint
    }

    var arena = UnsafeMutablePointer<Int64>.allocate(capacity: max(1, width) * 64)
    var capacity = 64
    var count = 0
    var seenCapacity = 64
    var seenCount = 0
    var seenFingerprints: [UInt64] = []
    var seenKeys = UnsafeMutablePointer<UInt64>.allocate(capacity: seenCapacity)
    var seenValues = UnsafeMutablePointer<Int32>.allocate(capacity: seenCapacity)
    for index in 0..<seenCapacity { seenValues[index] = -1 }
    defer {
      seenKeys.deallocate()
      seenValues.deallocate()
    }
    var queue: [Int] = []
    var head = 0
    var generated = 0
    var levels: [Int] = []
    var outDegreeCounts: [Int: Int] = [:]

    @inline(__always) func seenIndex(_ key: UInt64) -> Int {
      var index = Int(truncatingIfNeeded: key) & (seenCapacity - 1)
      while true {
        if seenValues[index] < 0 { return index }
        if seenKeys[index] == key { return index }
        index = (index + 1) & (seenCapacity - 1)
      }
    }

    @inline(__always) func seenLookup(_ key: UInt64) -> Int {
      let index = seenIndex(key)
      return seenValues[index] < 0 ? -1 : Int(seenValues[index])
    }

    func seenInsert(_ key: UInt64, _ value: Int32) {
      if (seenCount + 1) * 2 >= seenCapacity {
        let oldKeys = seenKeys
        let oldValues = seenValues
        let oldCapacity = seenCapacity
        seenCapacity *= 2
        seenKeys = UnsafeMutablePointer<UInt64>.allocate(capacity: seenCapacity)
        seenValues = UnsafeMutablePointer<Int32>.allocate(capacity: seenCapacity)
        for index in 0..<seenCapacity { seenValues[index] = -1 }
        for index in 0..<oldCapacity where oldValues[index] >= 0 {
          let old = oldValues[index]
          var slot = Int(truncatingIfNeeded: oldKeys[index]) & (seenCapacity - 1)
          while seenValues[slot] >= 0 { slot = (slot + 1) & (seenCapacity - 1) }
          seenKeys[slot] = oldKeys[index]
          seenValues[slot] = old
        }
        oldKeys.deallocate()
        oldValues.deallocate()
      }
      let index = seenIndex(key)
      seenKeys[index] = key
      seenValues[index] = value
      seenCount += 1
    }

    func store(_ words: UnsafePointer<Int64>) -> Int {
      if count == capacity {
        let newCapacity = capacity * 2
        let next = UnsafeMutablePointer<Int64>.allocate(capacity: max(1, width) * newCapacity)
        next.initialize(from: arena, count: width * count)
        arena.deallocate()
        arena = next
        capacity = newCapacity
      }
      let base = arena.advanced(by: count * width)
      for index in 0..<width { base[index] = words[index] }
      let id = count
      count += 1
      return id
    }

    var initialWords = [Int64](repeating: 0, count: width)
    var initialGenerated = 0
    var initialDistinct = 0
    func enumerateInitial(_ index: Int) throws {
      if index == compiler.initializers.count {
        if initialGenerated > 1, initialGenerated & (initialGenerated - 1) == 0 {
          reporter.report(Code.computingInitProgress, .none, [String(initialGenerated)])
        }
        initialGenerated += 1
        let value = try initialWords.withUnsafeBufferPointer { try stateFingerprint($0.baseAddress!) }
        if seenLookup(value) < 0 {
          let newID = initialWords.withUnsafeBufferPointer { store($0.baseAddress!) }
          seenInsert(value, Int32(newID))
          seenFingerprints.append(value)
          queue.append(newID)
          levels.append(1)
          initialDistinct += 1
        }
        return
      }
      switch compiler.initializers[index] {
      case .value(let slot, let node):
        try initialWords.withUnsafeMutableBufferPointer { pointer in
          try node.evaluate(
            pointer.baseAddress!, locals, scratch,
            into: pointer.baseAddress! + compiler.offsets[slot])
        }
        try enumerateInitial(index + 1)
      case .membership(let slot, let domain):
        var elements: [Value] = []
        let complete = try domain.forEachElement { element in
          elements.append(element)
          return elements.count <= 65536
        }
        guard complete ~= true, elements.count <= 65536 else { throw Unsupported() }
        elements.sort { ((try? $0.compare($1)) ?? 0) < 0 }
        let layout = compiler.layouts[slot]
        let offset = compiler.offsets[slot]
        for element in elements {
          var words: [Int64] = []
          try compiler.encodeConstant(element, layout, into: &words)
          guard words.count == layout.words else { throw Unsupported() }
          for position in 0..<words.count { initialWords[offset + position] = words[position] }
          try enumerateInitial(index + 1)
        }
      }
    }
    try enumerateInitial(0)
    generated = initialGenerated
    let plural = initialDistinct == 1 ? "" : "s"
    if initialGenerated == initialDistinct {
      reporter.report(Code.initGenerated1, .none, [String(initialGenerated), plural])
    } else {
      reporter.report(
        Code.initGenerated2, .none, [String(initialGenerated), plural, String(initialDistinct)])
    }

    var assigned = [Bool](repeating: false, count: compiler.variableCount)
    let successorWords = UnsafeMutablePointer<Int64>.allocate(capacity: max(1, width))
    successorWords.initialize(repeating: 0, count: max(1, width))
    defer { successorWords.deallocate() }
    let assignmentTemp = UnsafeMutablePointer<Int64>.allocate(capacity: max(1, width))
    defer { assignmentTemp.deallocate() }

    func visitLeaf(_ branch: Branch, _ id: Int) throws -> Int {
      let state = arena.advanced(by: id * width)
      for guardNode in branch.guards {
        if try !guardNode.boolean(state, locals, scratch) { return 0 }
      }
      for index in 0..<compiler.variableCount { assigned[index] = false }
      var assignedCount = 0
      var consistent = true
      for assignment in branch.assignments {
        let offset = compiler.offsets[assignment.slot]
        let words = compiler.layouts[assignment.slot].words
        if assigned[assignment.slot] {
          try assignment.value.evaluate(state, locals, scratch, into: assignmentTemp)
          for index in 0..<words where successorWords[offset + index] != assignmentTemp[index] {
            consistent = false
            break
          }
          if !consistent { break }
        } else if words == 1 {
          successorWords[offset] = try assignment.value.word(state, locals, scratch)
          assigned[assignment.slot] = true
          assignedCount += 1
        } else {
          try assignment.value.evaluate(state, locals, scratch, into: successorWords + offset)
          assigned[assignment.slot] = true
          assignedCount += 1
        }
      }
      if !consistent { return 0 }
      guard assignedCount == compiler.variableCount else { throw Unsupported() }
      let value = try stateFingerprint(successorWords)
      if seenLookup(value) < 0 {
        let newID = store(successorWords)
        seenInsert(value, Int32(newID))
        seenFingerprints.append(value)
        queue.append(newID)
        levels.append(levels[id] + 1)
      }
      return 1
    }

    func visit(_ branch: Branch, _ binderIndex: Int, _ id: Int) throws -> Int {
      if binderIndex == branch.binders.count { return try visitLeaf(branch, id) }
      let state = arena.advanced(by: id * width)
      let binder = branch.binders[binderIndex]
      let mask = UInt64(bitPattern: try binder.domain.word(state, locals, scratch))
      let words = binder.info.element.words
      var produced = 0
      for bit in 0..<binder.info.universe.count {
        guard mask & (UInt64(1) << UInt64(bit)) != 0 else { continue }
        let element = binder.info.universe[bit]
        for position in 0..<words { locals[binder.offset + position] = element[position] }
        produced += try visit(branch, binderIndex + 1, id)
      }
      return produced
    }

    do {
      while head < queue.count {
        let id = queue[head]
        head += 1
        var state = arena.advanced(by: id * width)
        var produced = 0
        let countBefore = count
        for branch in compiler.branches {
          if branch.binders.isEmpty {
            produced += try visitLeaf(branch, id)
          } else {
            produced += try visit(branch, 0, id)
          }
        }
        generated += produced
        let newlySeen = count - countBefore
        if produced == 0, options.checksDeadlock { throw Unsupported() }
        outDegreeCounts[newlySeen, default: 0] += 1
        state = arena.advanced(by: id * width)
        for invariant in compiler.invariants {
          if try !invariant.boolean(state, locals, scratch) { throw Unsupported() }
        }
      }
    }
    let distinct = seenCount
    let depth = count == 0 ? 0 : (levels.max() ?? 1)
    reporter.report(
      Code.success, .none,
      Reporter.successParameters(
        distinct: distinct, generated: generated, fingerprints: seenFingerprints))
    reporter.report(
      Code.stats, .none, [String(generated), String(distinct), "0"])
    reporter.report(Code.searchDepth, .none, [String(depth)])
    if let minimum = outDegreeCounts.keys.min(), let maximum = outDegreeCounts.keys.max() {
      let totalCount = outDegreeCounts.values.reduce(0, +)
      let total = outDegreeCounts.reduce(0) { $0 + $1.key * $1.value }
      var cumulative = 0
      let percentile = outDegreeCounts.keys.sorted().first { degree in
        cumulative += outDegreeCounts[degree, default: 0]
        return cumulative > totalCount * 95 / 100
      } ?? maximum
      reporter.report(Code.stateGraphOutdegree, .none, [
        String(minimum), String((total + totalCount / 2) / totalCount), String(percentile),
        String(maximum),
      ])
    }
    if let outcome = options.outcome {
      outcome.generatedStates = generated
      outcome.distinctStates = distinct
      outcome.queuedStates = 0
      outcome.depth = depth
      outcome.status = .success
    }
    arena.deallocate()
    return (0, Summary(
      generated: generated, distinct: distinct, depth: depth, fingerprints: Set(seenFingerprints)))
  }

  private static func fingerprint(
    _ words: [Int64], _ specification: Specification, _ options: CheckOptions,
    _ compiler: Compiler
  ) throws -> UInt64 {
    var fingerprint = try TypedFingerprint(polynomialIndex: options.fingerprintPolynomial)
    fingerprint.reset()
    let variables = specification.module.variables.sorted { $0.index < $1.index }
    for variable in variables {
      let offset = compiler.offsets[variable.index]
      try words.withUnsafeBufferPointer { buffer in
        try encodeFingerprint(
          buffer.baseAddress! + offset, compiler.layouts[variable.index], compiler.atoms,
          &fingerprint)
      }
    }
    return fingerprint.fingerprint
  }

  private enum FingerprintStep {
    case chunk(UInt64, Int)
    case int(Int)
    case bool(Int)
    case string(Int)
    case model(Int)
    case set(Int, Shape)
  }

  private static func compileFingerprintPlan(
    _ variables: [(offset: Int, shape: Shape)], atoms: TypedAtoms
  ) throws -> [FingerprintStep] {
    var steps: [FingerprintStep] = []
    var pending: [UInt8] = []
    func flush() {
      guard !pending.isEmpty else { return }
      var word: UInt64 = 0
      for (index, byte) in pending.enumerated() { word |= UInt64(byte) << UInt64(index * 8) }
      steps.append(.chunk(word, pending.count))
      pending.removeAll(keepingCapacity: true)
    }
    func append(_ byte: UInt8) {
      pending.append(byte)
      if pending.count == 8 { flush() }
    }
    func appendInt(_ number: Int32) {
      for index in 0..<4 {
        append(UInt8(truncatingIfNeeded: UInt32(bitPattern: number) >> UInt32(index * 8)))
      }
    }
    func appendName(_ text: String) {
      append(3)
      appendInt(Int32(text.utf16.count))
      for unit in text.utf16 { append(UInt8(truncatingIfNeeded: unit)) }
    }
    func addKey(_ word: Int64, _ shape: Shape) throws {
      switch shape {
      case .int:
        guard word >= Int64(Int32.min), word <= Int64(Int32.max) else { throw Unsupported() }
        append(1)
        appendInt(Int32(word))
      case .bool:
        guard word == 0 || word == 1 else { throw Unsupported() }
        append(0)
        append(word == 1 ? 0x74 : 0x66)
      case .string:
        guard word >= 0, Int(word) < atoms.strings.count else { throw Unsupported() }
        appendName(atoms.strings[Int(word)])
      case .model:
        guard word >= 0, Int(word) < atoms.modelTokens.count else { throw Unsupported() }
        append(21)
        appendInt(Int32(atoms.modelTokens[Int(word)] + 1))
      default:
        throw Unsupported()
      }
    }
    func addShape(_ shape: Shape, _ offset: Int) throws {
      switch shape {
      case .int:
        flush()
        steps.append(.int(offset))
      case .bool:
        flush()
        steps.append(.bool(offset))
      case .string:
        flush()
        steps.append(.string(offset))
      case .model:
        flush()
        steps.append(.model(offset))
      case .tuple(let elements):
        append(9)
        appendInt(Int32(elements.count))
        var elementOffset = offset
        for (index, element) in elements.enumerated() {
          append(1)
          appendInt(Int32(index + 1))
          try addShape(element, elementOffset)
          elementOffset += element.words
        }
      case .record(let fields):
        append(9)
        appendInt(Int32(fields.count))
        var fieldOffset = offset
        for field in fields {
          appendName(field.name)
          try addShape(field.shape, fieldOffset)
          fieldOffset += field.shape.words
        }
      case .function(let info):
        append(9)
        appendInt(Int32(info.keys.count))
        var valueOffset = offset
        for key in info.keys {
          try addKey(key, info.keyShape)
          try addShape(info.range, valueOffset)
          valueOffset += info.range.words
        }
      case .set:
        flush()
        steps.append(.set(offset, shape))
      }
    }
    for variable in variables {
      try addShape(variable.shape, variable.offset)
    }
    flush()
    return steps
  }

  private enum FixedFingerprintField {
    case int(Int, Int)
    case bool(Int, Int)
    case string(Int, Int, Int)
    case model(Int, Int)
  }

  private enum FixedFingerprintOp {
    case int(Int, Int)
    case bool(Int, UInt64, UInt64)
    case string(Int, [UInt64])
    case model(Int, [UInt64])
  }

  private struct FixedFingerprint {
    let baseline: UInt64
    let tables: [UInt64]
    let ops: [FixedFingerprintOp]
  }

  private static func nameBytes(_ text: String) -> [UInt8] {
    var bytes: [UInt8] = [3]
    let length = Int32(text.utf16.count)
    for index in 0..<4 {
      bytes.append(UInt8(truncatingIfNeeded: UInt32(bitPattern: length) >> UInt32(index * 8)))
    }
    for unit in text.utf16 { bytes.append(UInt8(truncatingIfNeeded: unit)) }
    return bytes
  }

  private static func modelBytes(_ token: Int) -> [UInt8] {
    var bytes: [UInt8] = [21]
    let number = Int32(token + 1)
    for index in 0..<4 {
      bytes.append(UInt8(truncatingIfNeeded: UInt32(bitPattern: number) >> UInt32(index * 8)))
    }
    return bytes
  }

  private static func compileFixedFingerprint(
    _ plan: [FingerprintStep], atoms: TypedAtoms, polynomialIndex: Int
  ) throws -> FixedFingerprint? {
    var stringUnitCount: Int?
    var needsString = false
    var needsModel = false
    for step in plan {
      switch step {
      case .set:
        return nil
      case .string:
        needsString = true
      case .model:
        needsModel = true
      default:
        break
      }
    }
    if needsString {
      guard !atoms.strings.isEmpty else { return nil }
      let count = atoms.strings[0].utf16.count
      guard atoms.strings.allSatisfy({ $0.utf16.count == count }) else { return nil }
      stringUnitCount = count
    }
    if needsModel, atoms.modelTokens.isEmpty { return nil }

    var bytes: [UInt8] = []
    var fields: [FixedFingerprintField] = []
    for step in plan {
      switch step {
      case .chunk(let word, let length):
        for index in 0..<length {
          bytes.append(UInt8(truncatingIfNeeded: word >> UInt64(index * 8)))
        }
      case .int(let offset):
        bytes.append(1)
        fields.append(.int(offset, bytes.count))
        bytes.append(contentsOf: [UInt8](repeating: 0, count: 4))
      case .bool(let offset):
        bytes.append(0)
        fields.append(.bool(offset, bytes.count))
        bytes.append(0)
      case .string(let offset):
        guard let count = stringUnitCount else { return nil }
        fields.append(.string(offset, bytes.count, 5 + count))
        bytes.append(contentsOf: [UInt8](repeating: 0, count: 5 + count))
      case .model(let offset):
        fields.append(.model(offset, bytes.count))
        bytes.append(contentsOf: [UInt8](repeating: 0, count: 5))
      case .set:
        return nil
      }
    }
    let total = bytes.count
    var baselineHasher = try TypedFingerprint(polynomialIndex: polynomialIndex)
    baselineHasher.reset()
    for byte in bytes { baselineHasher.extend(byte: byte) }
    let baseline = baselineHasher.fingerprint

    var cache: [Int: [UInt64]] = [:]
    func table(for position: Int) throws -> [UInt64] {
      if let existing = cache[position] { return existing }
      var basis = [UInt64](repeating: 0, count: 8)
      for bit in 0..<8 {
        var hasher = try TypedFingerprint(polynomialIndex: polynomialIndex)
        hasher.resetToZero()
        for index in 0..<total {
          hasher.extend(byte: index == position ? UInt8(1 << bit) : 0)
        }
        basis[bit] = hasher.fingerprint
      }
      var result = [UInt64](repeating: 0, count: 256)
      for value in 1..<256 {
        let lowest = value & -value
        var bit = 0
        while lowest & (1 << bit) == 0 { bit += 1 }
        result[value] = result[value ^ lowest] ^ basis[bit]
      }
      cache[position] = result
      return result
    }

    var tables: [UInt64] = []
    var ops: [FixedFingerprintOp] = []
    for field in fields {
      switch field {
      case .int(let offset, let start):
        let base = tables.count
        for position in start..<(start + 4) {
          let entries = try table(for: position)
          tables.append(contentsOf: entries)
        }
        ops.append(.int(offset, base))
      case .bool(let offset, let position):
        let entries = try table(for: position)
        ops.append(.bool(offset, entries[0x66], entries[0x74]))
      case .string(let offset, let start, let length):
        var contributions: [UInt64] = []
        for text in atoms.strings {
          let encoded = nameBytes(text)
          guard encoded.count == length else { return nil }
          var contribution: UInt64 = 0
          for index in 0..<length {
            let entries = try table(for: start + index)
            contribution ^= entries[Int(encoded[index])]
          }
          contributions.append(contribution)
        }
        ops.append(.string(offset, contributions))
      case .model(let offset, let start):
        var contributions: [UInt64] = []
        for token in atoms.modelTokens {
          let encoded = modelBytes(token)
          var contribution: UInt64 = 0
          for index in 0..<5 {
            let entries = try table(for: start + index)
            contribution ^= entries[Int(encoded[index])]
          }
          contributions.append(contribution)
        }
        ops.append(.model(offset, contributions))
      }
    }
    return FixedFingerprint(baseline: baseline, tables: tables, ops: ops)
  }

  private static func encodeFingerprint(
    _ words: UnsafePointer<Int64>, _ shape: Shape, _ atoms: TypedAtoms,
    _ fingerprint: inout TypedFingerprint
  ) throws {
    switch shape {
    case .int:
      let word = words[0]
      guard word >= Int64(Int32.min), word <= Int64(Int32.max) else { throw Unsupported() }
      fingerprint.extend(byte: 1)
      fingerprint.extend(int: Int32(word))
    case .bool:
      let word = words[0]
      guard word == 0 || word == 1 else { throw Unsupported() }
      fingerprint.extendBool(word == 1)
    case .string:
      let word = words[0]
      guard word >= 0, Int(word) < atoms.stringUnits.count else { throw Unsupported() }
      fingerprint.extendAtomName(units: atoms.stringUnits[Int(word)])
    case .model:
      let word = words[0]
      guard word >= 0, Int(word) < atoms.models.count else { throw Unsupported() }
      fingerprint.extendModel(token: atoms.modelTokens[Int(word)])
    case .tuple(let elements):
      fingerprint.extend(byte: 9)
      fingerprint.extend(int: Int32(elements.count))
      var offset = 0
      for (index, element) in elements.enumerated() {
        fingerprint.extend(byte: 1)
        fingerprint.extend(int: Int32(index + 1))
        try encodeFingerprint(words + offset, element, atoms, &fingerprint)
        offset += element.words
      }
    case .record(let fields):
      fingerprint.extend(byte: 9)
      fingerprint.extend(int: Int32(fields.count))
      var offset = 0
      for field in fields {
        fingerprint.extendName(field.name)
        try encodeFingerprint(words + offset, field.shape, atoms, &fingerprint)
        offset += field.shape.words
      }
    case .function(let info):
      fingerprint.extend(byte: 9)
      fingerprint.extend(int: Int32(info.keys.count))
      var offset = 0
      for key in info.keys {
        try encodeFingerprintKey(key, info.keyShape, atoms, &fingerprint)
        try encodeFingerprint(words + offset, info.range, atoms, &fingerprint)
        offset += info.range.words
      }
    case .set(let info):
      let mask = UInt64(bitPattern: words[0])
      fingerprint.extend(byte: 5)
      fingerprint.extend(int: Int32(mask.nonzeroBitCount))
      for bit in 0..<info.universe.count {
        guard mask & (UInt64(1) << UInt64(bit)) != 0 else { continue }
        try info.universe[bit].withUnsafeBufferPointer { buffer in
          try encodeFingerprint(buffer.baseAddress!, info.element, atoms, &fingerprint)
        }
      }
    }
  }

  private static func encodeFingerprintKey(
    _ word: Int64, _ shape: Shape, _ atoms: TypedAtoms, _ fingerprint: inout TypedFingerprint
  ) throws {
    switch shape {
    case .int:
      guard word >= Int64(Int32.min), word <= Int64(Int32.max) else { throw Unsupported() }
      fingerprint.extend(byte: 1)
      fingerprint.extend(int: Int32(word))
    case .bool:
      guard word == 0 || word == 1 else { throw Unsupported() }
      fingerprint.extendBool(word == 1)
    case .string:
      guard word >= 0, Int(word) < atoms.stringUnits.count else { throw Unsupported() }
      fingerprint.extendAtomName(units: atoms.stringUnits[Int(word)])
    case .model:
      guard word >= 0, Int(word) < atoms.models.count else { throw Unsupported() }
      fingerprint.extendModel(token: atoms.modelTokens[Int(word)])
    default:
      throw Unsupported()
    }
  }
}
