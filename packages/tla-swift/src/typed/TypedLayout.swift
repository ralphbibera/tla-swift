import Foundation

let maximumTypedUniverse = 4096
let maximumTypedSetUniverse = 1024

func isTypedDeclinable(_ error: any Error) -> Bool {
  error is TlaError || error is TypedDecline || isStackOverflow(error)
}

/// The sorted values that an expression can have. An element is stored as its position.
final class TypedUniverse {
  let values: [Value]
  let integers: ContiguousArray<Int64>
  let isInteger: Bool
  let isContiguous: Bool

  init(sorted values: [Value]) {
    self.values = values
    var integers = ContiguousArray<Int64>()
    integers.reserveCapacity(values.count)
    for value in values {
      guard case .number(let number) = value else { break }
      integers.append(Int64(number))
    }
    isInteger = !values.isEmpty && integers.count == values.count
    self.integers = isInteger ? integers : []
    isContiguous =
      isInteger && integers[integers.count - 1] &- integers[0] == Int64(integers.count - 1)
  }

  /// Whether a table can hold an entry for each integer between the first and the last.
  var hasNarrowSpan: Bool {
    let (span, isOverflow) = integers[count - 1].subtractingReportingOverflow(integers[0])
    return !isOverflow && span < 4096
  }

  var count: Int { values.count }
  var setWords: Int { max(1, (values.count + 63) >> 6) }
  var bits: Int {
    values.count <= 1 ? 0 : Int.bitWidth - (values.count - 1).leadingZeroBitCount
  }

  func findIndex(_ value: Value) -> Int? {
    if case .number(let number) = value, isInteger {
      if isContiguous {
        return number >= Int(integers[0]) && number <= Int(integers[count - 1])
          ? number - Int(integers[0]) : nil
      }
      return integers.firstIndex(of: Int64(number))
    }
    if isInteger { return nil }
    var low = 0
    var high = values.count - 1
    do {
      while low <= high {
        let middle = (low + high) >> 1
        let order = try compareLikeTlc(values[middle], value)
        if order == 0 { return try isEqualLikeTlc(values[middle], value) ? middle : nil }
        if order < 0 { low = middle + 1 } else { high = middle - 1 }
      }
      return nil
    } catch {
      return values.firstIndex { isSameTypedValue($0, value) }
    }
  }

  func isSame(_ other: TypedUniverse) -> Bool {
    if self === other { return true }
    guard count == other.count else { return false }
    for index in values.indices where !isSameTypedValue(values[index], other.values[index]) {
      return false
    }
    return true
  }
}

/// Values that TLC refuses to compare are not the same value.
func isSameTypedValue(_ left: Value, _ right: Value) -> Bool {
  do { return try isEqualLikeTlc(left, right) } catch { return false }
}

/// A tuple, or a record when it has names. It is one word when its components fit in 64 bits.
final class TypedProduct {
  let names: [String]?
  let components: [TypedShape]
  let offsets: [Int]
  let bits: Int?
  let wordCount: Int

  init(names: [String]?, components: [TypedShape]) {
    self.names = names
    self.components = components
    var bitOffsets: [Int] = []
    var bits: Int? = 0
    for component in components {
      guard let total = bits, let componentBits = component.bits else {
        bits = nil
        break
      }
      bitOffsets.append(total)
      bits = total + componentBits <= 64 ? total + componentBits : nil
    }
    self.bits = bits
    if bits != nil {
      offsets = bitOffsets
      wordCount = 1
      return
    }
    var wordOffsets: [Int] = []
    var words = 0
    for component in components {
      wordOffsets.append(words)
      words += component.wordCount
    }
    offsets = wordOffsets
    wordCount = words
  }

  func findComponent(_ name: String) -> Int? { names?.firstIndex(of: name) }
}

/// A function on a constant domain. Each word holds several entries when one fits in 32 bits.
final class TypedFunctionShape {
  let domain: TypedUniverse
  let range: TypedShape
  let rangeBits: Int?
  let entriesPerWord: Int
  let wordCount: Int

  init(domain: TypedUniverse, range: TypedShape) {
    self.domain = domain
    self.range = range
    if let bits = range.bits, bits <= 32 {
      rangeBits = bits
      entriesPerWord = bits == 0 ? 64 : 64 / bits
      wordCount = max(1, (domain.count + entriesPerWord - 1) / entriesPerWord)
    } else {
      rangeBits = nil
      entriesPerWord = 0
      wordCount = domain.count * range.wordCount
    }
  }

  var bits: Int? {
    guard let rangeBits, rangeBits * domain.count <= 64 else { return nil }
    return rangeBits * domain.count
  }
}

/// A sequence. With an alphabet it is one word: its length in 4 bits, then the position of each element.
final class TypedSequence {
  let element: TypedShape
  let alphabet: TypedUniverse?
  let elementBits: Int
  let maximumLength: Int

  init(element: TypedShape, alphabet: TypedUniverse?) {
    self.element = element
    let bits = alphabet.map { max(1, $0.bits) }
    let isPacked = bits.map { $0 <= 8 } ?? false
    self.alphabet = isPacked ? alphabet : nil
    elementBits = isPacked ? bits ?? 0 : 0
    maximumLength = isPacked ? min(15, 60 / elementBits) : 0
  }
}

indirect enum TypedShape {
  case int(TypedUniverse?)
  case bool
  case element(TypedUniverse)
  case product(TypedProduct)
  case function(TypedFunctionShape)
  case set(TypedUniverse)
  case sequence(TypedSequence)

  /// How many bits the shape takes inside a word, when all of its values fit in one.
  var bits: Int? {
    switch self {
    case .int(let universe): return universe?.bits
    case .bool: return 1
    case .element(let universe): return universe.bits
    case .product(let product): return product.bits
    case .function(let function): return function.bits
    case .set(let universe): return universe.count <= 64 ? universe.count : nil
    case .sequence(let sequence):
      guard let alphabet = sequence.alphabet else { return nil }
      return alphabet.count == 0 ? 0 : 64
    }
  }

  /// How many registers hold a value.
  var wordCount: Int {
    switch self {
    case .int, .bool, .element, .sequence: return 1
    case .product(let product): return product.wordCount
    case .function(let function): return function.wordCount
    case .set(let universe): return universe.setWords
    }
  }

  var hasPooledSequence: Bool {
    switch self {
    case .int, .bool, .element, .set: return false
    case .product(let product): return product.components.contains(where: \.hasPooledSequence)
    case .function(let function): return function.range.hasPooledSequence
    case .sequence(let sequence): return sequence.alphabet == nil
    }
  }
}

func isSameShape(_ left: TypedShape, _ right: TypedShape) -> Bool {
  switch (left, right) {
  case (.int(let first), .int(let second)):
    guard let first, let second else { return first == nil && second == nil }
    return first.isSame(second)
  case (.bool, .bool): return true
  case (.element(let first), .element(let second)): return first.isSame(second)
  case (.set(let first), .set(let second)): return first.isSame(second)
  case (.product(let first), .product(let second)):
    return first === second
      || (first.names == second.names && first.components.count == second.components.count
        && zip(first.components, second.components).allSatisfy(isSameShape))
  case (.function(let first), .function(let second)):
    return first === second
      || (first.domain.isSame(second.domain) && isSameShape(first.range, second.range))
  case (.sequence(let first), .sequence(let second)):
    if let alphabet = first.alphabet, let other = second.alphabet { return alphabet.isSame(other) }
    return first.alphabet == nil && second.alphabet == nil
      && isSameShape(first.element, second.element)
  default: return false
  }
}

@inline(__always)
func getTypedMask(_ bits: Int) -> UInt64 {
  bits >= 64 ? UInt64.max : (UInt64(1) << UInt64(bits)) - 1
}

func getTypedShift(_ word: Int64, _ shift: Int, _ bits: Int) -> Int64 {
  shift >= 64 ? 0 : Int64(bitPattern: (UInt64(bitPattern: word) >> shift) & getTypedMask(bits))
}

extension TypedShape {
  /// The registers of a value, or nil when the shape does not hold it.
  func encode(_ value: Value, _ pool: TypedSeqPool? = nil) throws -> [Int64]? {
    switch self {
    case .int(let universe):
      guard case .number(let number) = value, isTlcInteger(number) else { return nil }
      if let universe, universe.findIndex(value) == nil { return nil }
      return [Int64(number)]
    case .bool:
      guard case .boolean(let flag) = value else { return nil }
      return [flag ? 1 : 0]
    case .element(let universe):
      return universe.findIndex(value).map { [Int64($0)] }
    case .set(let universe):
      guard isSetValue(value), !isInfiniteTypedSet(value) else { return nil }
      var words = [Int64](repeating: 0, count: universe.setWords)
      for element in try getSortedFiniteElements(value) {
        guard let index = universe.findIndex(element) else { return nil }
        words[index >> 6] |= Int64(bitPattern: UInt64(1) << (index & 63))
      }
      return words
    case .product(let product):
      guard let parts = try getTypedComponents(value, product) else { return nil }
      var words: [Int64] = []
      var packed: UInt64 = 0
      for (index, shape) in product.components.enumerated() {
        guard let part = try shape.encode(parts[index], pool) else { return nil }
        if product.bits == nil {
          words.append(contentsOf: part)
        } else if let bits = shape.bits, bits > 0 {
          packed |= UInt64(bitPattern: shape.store(part[0])) << product.offsets[index]
        }
      }
      return product.bits == nil ? words : [Int64(bitPattern: packed)]
    case .function(let function):
      guard isFunctionValue(value) else { return nil }
      let finite = try toFiniteFunction(value)
      guard finite.domain.length == function.domain.count else { return nil }
      var words = [Int64](repeating: 0, count: function.wordCount)
      for index in 0..<finite.domain.length {
        guard let slot = function.domain.findIndex(finite.domain[index]),
          let part = try function.range.encode(finite.range[index], pool)
        else { return nil }
        if let bits = function.rangeBits {
          if bits == 0 { continue }
          let shift = slot % function.entriesPerWord * bits
          words[slot / function.entriesPerWord] |= function.range.store(part[0]) << shift
        } else {
          for (offset, word) in part.enumerated() { words[slot * part.count + offset] = word }
        }
      }
      return words
    case .sequence(let sequence):
      guard isFunctionValue(value), let elements = try getSequenceElements(value) else {
        return nil
      }
      if let alphabet = sequence.alphabet {
        guard elements.length <= sequence.maximumLength else { return nil }
        var packed = UInt64(elements.length)
        for index in 0..<elements.length {
          guard let letter = alphabet.findIndex(elements[index]) else { return nil }
          packed |= UInt64(letter) << (4 + index * sequence.elementBits)
        }
        return [Int64(bitPattern: packed)]
      }
      if elements.length == 0 { return [0] }
      guard let pool else { return nil }
      var words: [Int64] = []
      for index in 0..<elements.length {
        guard let part = try sequence.element.encode(elements[index], pool) else { return nil }
        words.append(contentsOf: part)
      }
      return [
        words.withUnsafeBufferPointer {
          pool.intern(
            words: $0.baseAddress, length: elements.length,
            elementWordCount: sequence.element.wordCount)
        }
      ]
    }
  }

  /// The bits of a register inside a word: a bounded integer is stored as its position.
  func store(_ word: Int64) -> Int64 {
    guard case .int(let bound) = self, let universe = bound else { return word }
    if universe.isContiguous { return word - universe.integers[0] }
    return Int64(universe.integers.firstIndex(of: word) ?? 0)
  }

  func load(_ stored: Int64) -> Int64 {
    guard case .int(let bound) = self, let universe = bound else { return stored }
    return universe.integers[Int(stored)]
  }

  func decode(_ words: UnsafePointer<Int64>, _ pool: TypedSeqPool?) -> Value {
    switch self {
    case .int: return .number(Int(words[0]))
    case .bool: return .boolean(words[0] != 0)
    case .element(let universe): return universe.values[Int(words[0])]
    case .set(let universe):
      let elements = ValueArray()
      for index in 0..<universe.count
      where (UInt64(bitPattern: words[index >> 6]) >> (index & 63)) & 1 != 0 {
        elements.push(universe.values[index])
      }
      return .object(createSortedSet(elements))
    case .product(let product):
      let parts = ValueArray()
      for (index, shape) in product.components.enumerated() {
        if product.bits == nil {
          parts.push(shape.decode(words.advanced(by: product.offsets[index]), pool))
        } else {
          let stored = getTypedShift(words[0], product.offsets[index], shape.bits ?? 0)
          parts.push(shape.decodeWord(shape.load(stored), pool))
        }
      }
      guard let names = product.names else { return .object(createTuple(parts)) }
      return .object(
        createSortedRecord(ValueArray(names.map { .string(TlaString.get($0)) }), parts))
    case .function(let function):
      let range = ValueArray()
      for slot in 0..<function.domain.count {
        if let bits = function.rangeBits {
          let stored = getTypedShift(
            words[slot / function.entriesPerWord], slot % function.entriesPerWord * bits, bits)
          range.push(function.range.decodeWord(function.range.load(stored), pool))
        } else {
          range.push(
            function.range.decode(words.advanced(by: slot * function.range.wordCount), pool))
        }
      }
      return .object(createSortedFunction(ValueArray(function.domain.values), range))
    case .sequence(let sequence):
      let items = ValueArray()
      if let alphabet = sequence.alphabet {
        let packed = words[0]
        for index in 0..<Int(packed & 15) {
          let letter = getTypedShift(
            packed, 4 + index * sequence.elementBits, sequence.elementBits)
          items.push(alphabet.values[Int(letter)])
        }
      } else if let pool {
        let handle = Int(words[0])
        for index in 0..<pool.length(of: handle) {
          pool.withElementPointer(
            handle: handle, index: index, elementWordCount: sequence.element.wordCount
          ) { items.push(sequence.element.decode($0, pool)) }
        }
      }
      return .object(createTuple(items))
    }
  }

  func decodeWord(_ word: Int64, _ pool: TypedSeqPool? = nil) -> Value {
    withUnsafePointer(to: word) { decode($0, pool) }
  }
}

/// The value that a shape stores as `stored`, or nil when no value has these bits.
func decodeTypedWord(_ shape: TypedShape, _ stored: Int64) -> Value? {
  switch shape {
  case .int(let universe):
    guard let universe, stored < universe.count else { return nil }
    return universe.values[Int(stored)]
  case .element(let universe): return stored < universe.count ? universe.values[Int(stored)] : nil
  case .bool, .set: return shape.decodeWord(stored)
  case .product(let product):
    for (index, component) in product.components.enumerated() {
      let part = getTypedShift(stored, product.offsets[index], component.bits ?? 0)
      if decodeTypedWord(component, part) == nil { return nil }
    }
    return shape.decodeWord(stored)
  case .function(let function):
    let bits = function.rangeBits ?? 0
    for slot in 0..<function.domain.count
    where decodeTypedWord(function.range, getTypedShift(stored, slot * bits, bits)) == nil {
      return nil
    }
    return shape.decodeWord(stored)
  case .sequence(let sequence): return sequence.alphabet?.count == 0 ? shape.decodeWord(0) : nil
  }
}

func isInfiniteTypedSet(_ value: Value) -> Bool {
  value.kind == .infiniteSet || value.kind == .sequenceSet
}

private func getTypedComponents(_ value: Value, _ product: TypedProduct) throws -> [Value]? {
  guard isFunctionValue(value) else { return nil }
  guard let names = product.names else {
    guard let elements = try getSequenceElements(value),
      elements.length == product.components.count
    else { return nil }
    return Array(elements.items)
  }
  let finite = try toFiniteFunction(value)
  guard finite.domain.length == names.count else { return nil }
  var parts: [Value] = []
  for name in names {
    let position = (0..<finite.domain.length).first {
      if case .string(let key) = finite.domain[$0] { return key.text == name }
      return false
    }
    guard let position else { return nil }
    parts.append(finite.range[position])
  }
  return parts
}

final class TypedLayout {
  let shapes: [TypedShape]
  let wordOffsets: [Int]
  let totalWords: Int
  let tlcOrder: [Int]

  init(shapes: [TypedShape], tlcOrder: [Int]) {
    self.shapes = shapes
    self.tlcOrder = tlcOrder
    var offsets: [Int] = []
    var words = 0
    for shape in shapes {
      offsets.append(words)
      words += shape.wordCount
    }
    wordOffsets = offsets
    totalWords = words
  }

  func decodeState(_ words: UnsafePointer<Int64>, seqPool: TypedSeqPool?) -> ValueArray {
    let state = ValueArray()
    for index in shapes.indices {
      state.push(shapes[index].decode(words.advanced(by: wordOffsets[index]), seqPool))
    }
    return state
  }
}

func sortTypedFieldNames(_ names: [String]) -> [String] {
  names.sorted { compareStrings(TlaString.get($0), TlaString.get($1)) < 0 }
}
