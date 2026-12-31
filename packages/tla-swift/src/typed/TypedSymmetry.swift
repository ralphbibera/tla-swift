import Foundation

private let maximumPermutedBits = 12

/// What a permutation of model values does to the registers of a value.
private indirect enum TypedMove {
  case none
  /// Indexed by the bits of the register.
  case table([Int64])
  case set(TypedRemapDesc)
  case product(TypedProduct, [TypedMove])
  case function(TypedFunctionShape, slots: [Int], TypedMove)
}

/// What a permutation does to a variable, without references that the workers would count.
private struct TypedVariableMove {
  enum Move {
    case none
    case table(UnsafePointer<Int64>)
    case set(TypedRemapDesc)
    /// The position of a move with parts.
    case parts(Int)
  }

  enum Order {
    case number
    case set
    /// The first entries of a function are in the low bits, and this many bits hold one.
    case entries(UInt64)
    case shape(Int)
  }

  let offset: Int
  let words: Int
  let move: Move
  let order: Order
}

/// One permutation of a SYMMETRY, in the order TLC compares variables.
final class TypedPermutation: @unchecked Sendable {
  // Nothing changes after the initializer, and the buffers live as long as the object.
  private let steps: UnsafeMutableBufferPointer<TypedVariableMove>
  private var moves: [TypedMove] = []
  private var shapes: [TypedShape] = []
  private var buffers: [UnsafeMutablePointer<Int64>] = []

  init(_ images: Images, _ layout: TypedLayout, _ environment: Environment) throws {
    if hasTypedModelValues() { throw TypedDecline("symmetry with typed model values") }
    steps = .allocate(capacity: layout.tlcOrder.count)
    for (position, index) in layout.tlcOrder.enumerated() {
      let shape = layout.shapes[index]
      let move: TypedVariableMove.Move
      switch try getMove(shape, images) {
      case .none: move = .none
      case .table(let table): move = .table(own(ContiguousArray(table)))
      case .set(let remap): move = .set(remap)
      case let parts:
        moves.append(parts)
        move = .parts(moves.count - 1)
      }
      shapes.append(shape)
      steps.initializeElement(
        at: position,
        to: TypedVariableMove(
          offset: layout.wordOffsets[index], words: shape.wordCount, move: move,
          order: Self.getOrder(shape, position)))
    }
  }

  private static func getOrder(_ shape: TypedShape, _ position: Int) -> TypedVariableMove.Order {
    switch shape {
    case .int, .bool, .element: return .number
    case .set: return .set
    case .function(let function):
      guard let bits = function.rangeBits, bits > 0, function.wordCount == 1 else { break }
      switch function.range {
      case .int, .bool, .element: return .entries(UInt64(bits))
      default: break
      }
    default: break
    }
    return .shape(position)
  }

  deinit {
    steps.deallocate()
    for buffer in buffers { buffer.deallocate() }
  }

  private func own(_ words: ContiguousArray<Int64>) -> UnsafePointer<Int64> {
    let buffer = UnsafeMutablePointer<Int64>.allocate(capacity: words.count)
    for (index, word) in words.enumerated() { buffer[index] = word }
    buffers.append(buffer)
    return UnsafePointer(buffer)
  }

  private func getTargets(_ universe: TypedUniverse, _ images: Images) throws -> [Int] {
    try universe.values.map { value in
      guard let target = universe.findIndex(try permuteValue(value, images)) else {
        throw TypedDecline("values that the symmetry leaves")
      }
      return target
    }
  }

  private func getMove(_ shape: TypedShape, _ images: Images) throws -> TypedMove {
    switch shape {
    case .int, .bool: return .none
    case .element(let universe):
      let targets = try getTargets(universe, images)
      return targets == Array(targets.indices) ? .none : .table(targets.map { Int64($0) })
    default: break
    }
    if let bits = shape.bits, bits <= maximumPermutedBits {
      let table = try (0..<(1 << bits)).map { stored -> Int64 in
        guard let value = decodeTypedWord(shape, Int64(stored)) else { return 0 }
        guard let words = try shape.encode(permuteValue(value, images)) else {
          throw TypedDecline("values that the symmetry leaves")
        }
        return words[0]
      }
      return table.enumerated().allSatisfy({ $0.offset == Int($0.element) }) ? .none : .table(table)
    }
    switch shape {
    case .int, .bool, .element: return .none
    case .set(let universe):
      let targets = try getTargets(universe, images)
      if targets == Array(targets.indices) { return .none }
      let words = universe.setWords
      var table = ContiguousArray<Int64>(repeating: 0, count: words * 2048 * words)
      for (index, target) in targets.enumerated() {
        for byte in 0..<256 where byte >> (index & 7) & 1 != 0 {
          table[((index >> 3) * 256 + byte) * words + target >> 6] |=
            Int64(bitPattern: 1 << UInt64(target & 63))
        }
      }
      return .set(
        TypedRemapDesc(
          sourceWords: words, targetWords: words, table: own(table), missing: own([0])))
    case .product(let product):
      return .product(product, try product.components.map { try getMove($0, images) })
    case .function(let function):
      return .function(
        function, slots: try getTargets(function.domain, images),
        try getMove(function.range, images))
    case .sequence: throw TypedDecline("symmetry with a sequence")
    }
  }

  /// Writes the permuted state when it is smaller than `smallest`.
  func apply(
    _ state: UnsafePointer<Int64>, _ smallest: UnsafeMutablePointer<Int64>,
    _ permuted: UnsafeMutablePointer<Int64>, _ words: Int
  ) {
    var comparison = 0
    for position in 0..<steps.count {
      let step = steps[position]
      let source = state + step.offset
      let target = permuted + step.offset
      switch step.move {
      case .none:
        if step.words == 1 {
          target[0] = source[0]
        } else {
          target.update(from: source, count: step.words)
        }
      case .table(let table): target[0] = table[Int(source[0])]
      case .set(let remap): remapTypedSet(remap, source, target)
      case .parts(let index): moves[index].apply(source, target, shapes[position])
      }
      if comparison == 0 {
        comparison = compare(step, target, smallest + step.offset)
        if comparison > 0 { return }
      }
    }
    if comparison < 0 { smallest.update(from: permuted, count: words) }
  }
}

extension TypedPermutation {
  private func compare(
    _ step: TypedVariableMove, _ left: UnsafePointer<Int64>, _ right: UnsafePointer<Int64>
  ) -> Int {
    switch step.order {
    case .number: return left[0] == right[0] ? 0 : left[0] < right[0] ? -1 : 1
    case .set: return compareTypedSets(left, right, step.words)
    case .entries(let bits):
      let difference = UInt64(bitPattern: left[0] ^ right[0])
      if difference == 0 { return 0 }
      let shift = UInt64(difference.trailingZeroBitCount) / bits * bits
      let mask = getTypedMask(Int(bits))
      let first = (UInt64(bitPattern: left[0]) >> shift) & mask
      return first < (UInt64(bitPattern: right[0]) >> shift) & mask ? -1 : 1
    case .shape(let position): return compareTypedWords(shapes[position], left, right)
    }
  }
}

/// TLC orders sets by size, then by their first different element.
private func compareTypedSets(
  _ left: UnsafePointer<Int64>, _ right: UnsafePointer<Int64>, _ words: Int
) -> Int {
  var size = 0
  for word in 0..<words { size += left[word].nonzeroBitCount - right[word].nonzeroBitCount }
  if size != 0 { return size }
  for word in 0..<words where left[word] != right[word] {
    let bit = (left[word] ^ right[word]).trailingZeroBitCount
    return (left[word] >> Int64(bit)) & 1 != 0 ? -1 : 1
  }
  return 0
}

extension TypedMove {
  fileprivate func apply(
    _ source: UnsafePointer<Int64>, _ target: UnsafeMutablePointer<Int64>, _ shape: TypedShape
  ) {
    switch self {
    case .none: target.update(from: source, count: shape.wordCount)
    case .table(let table): target[0] = table[Int(source[0])]
    case .set(let remap): remapTypedSet(remap, source, target)
    case .product(let product, let moves):
      if product.bits == nil {
        for (index, move) in moves.enumerated() {
          let offset = product.offsets[index]
          move.apply(source + offset, target + offset, product.components[index])
        }
        return
      }
      target[0] = 0
      for (index, move) in moves.enumerated() {
        let component = product.components[index]
        let stored = getTypedShift(source[0], product.offsets[index], component.bits ?? 0)
        target[0] |= move.applyStored(stored, component) << Int64(product.offsets[index])
      }
    case .function(let function, let slots, let move):
      let range = function.range
      guard let bits = function.rangeBits else {
        for (slot, moved) in slots.enumerated() {
          move.apply(
            source + slot * range.wordCount, target + moved * range.wordCount, range)
        }
        return
      }
      for word in 0..<function.wordCount { target[word] = 0 }
      if bits == 0 { return }
      for (slot, moved) in slots.enumerated() {
        let stored = getTypedShift(
          source[slot / function.entriesPerWord], slot % function.entriesPerWord * bits, bits)
        target[moved / function.entriesPerWord] |=
          move.applyStored(stored, range) << Int64(moved % function.entriesPerWord * bits)
      }
    }
  }

  /// No permutation moves an integer, so stored bits and registers agree on everything that moves.
  private func applyStored(_ stored: Int64, _ shape: TypedShape) -> Int64 {
    if case .none = self { return stored }
    var result: Int64 = 0
    withUnsafePointer(to: stored) { apply($0, &result, shape) }
    return result
  }
}

/// TLC's order of two values of one shape. The elements of a universe are in TLC's order.
func compareTypedWords(
  _ shape: TypedShape, _ left: UnsafePointer<Int64>, _ right: UnsafePointer<Int64>
) -> Int {
  if typedWordsEqual(left, right, shape.wordCount) { return 0 }
  func compareStored(_ shape: TypedShape, _ left: Int64, _ right: Int64) -> Int {
    if left == right { return 0 }
    switch shape {
    case .int, .bool, .element: return left < right ? -1 : 1
    default:
      return withUnsafePointer(to: left) { first in
        withUnsafePointer(to: right) { compareTypedWords(shape, first, $0) }
      }
    }
  }
  switch shape {
  case .int, .bool, .element: return left[0] < right[0] ? -1 : 1
  case .set(let universe): return compareTypedSets(left, right, universe.setWords)
  case .product(let product):
    for (index, component) in product.components.enumerated() {
      let offset = product.offsets[index]
      let order: Int
      if product.bits == nil {
        order = compareTypedWords(component, left + offset, right + offset)
      } else {
        let bits = component.bits ?? 0
        order = compareStored(
          component, getTypedShift(left[0], offset, bits), getTypedShift(right[0], offset, bits))
      }
      if order != 0 { return order }
    }
    return 0
  case .function(let function):
    for slot in 0..<function.domain.count {
      let order: Int
      if let bits = function.rangeBits {
        let word = slot / function.entriesPerWord
        let shift = slot % function.entriesPerWord * bits
        order = compareStored(
          function.range, getTypedShift(left[word], shift, bits),
          getTypedShift(right[word], shift, bits))
      } else {
        let offset = slot * function.range.wordCount
        order = compareTypedWords(function.range, left + offset, right + offset)
      }
      if order != 0 { return order }
    }
    return 0
  case .sequence: return 0
  }
}

/// Finds the state that stands for all of those a SYMMETRY gives.
final class TypedCanonicalizer {
  private let permutations: [TypedPermutation]
  private let words: Int
  private let permuted: UnsafeMutablePointer<Int64>
  private let smallest: UnsafeMutablePointer<Int64>

  init(_ permutations: [TypedPermutation], words: Int) {
    self.permutations = permutations
    self.words = words
    permuted = .allocate(capacity: words)
    smallest = .allocate(capacity: words)
  }

  deinit {
    permuted.deallocate()
    smallest.deallocate()
  }

  func findSmallest(_ state: UnsafePointer<Int64>) -> UnsafePointer<Int64> {
    smallest.update(from: state, count: words)
    permutations.withUnsafeBufferPointer { permutations in
      for position in 0..<permutations.count {
        permutations[position].apply(state, smallest, permuted, words)
      }
    }
    return UnsafePointer(smallest)
  }
}
