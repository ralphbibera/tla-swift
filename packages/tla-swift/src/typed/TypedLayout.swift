import Foundation

final class TypedSeqPool {
  private var data: ContiguousArray<Int64> = []
  private var offsets: ContiguousArray<Int32> = [0]
  private var lengths: ContiguousArray<Int32> = [0]
  private var hashSlots: ContiguousArray<Int32>
  private var entryHashes: ContiguousArray<UInt64> = [0]
  private var size = 1

  init(initialCapacity: Int = 1024) {
    var slotCount = 16
    while slotCount < initialCapacity * 2 { slotCount <<= 1 }
    hashSlots = ContiguousArray<Int32>(repeating: -1, count: slotCount)
    hashSlots[Int(Self.hashSlice(nil, 0) & UInt64(slotCount - 1))] = 0
  }

  @inline(__always)
  func length(of handle: Int) -> Int {
    Int(lengths[handle])
  }

  @inline(__always)
  func withElementPointer<R>(
    handle: Int, index: Int, elementWordCount: Int, _ body: (UnsafePointer<Int64>) -> R
  ) -> R {
    let start = Int(offsets[handle]) + index * elementWordCount
    return data.withUnsafeBufferPointer { buffer in
      guard let base = buffer.baseAddress else {
        var dummy: Int64 = 0
        return withUnsafePointer(to: &dummy, body)
      }
      return body(base.advanced(by: start))
    }
  }

  @inline(__always)
  func readWord(handle: Int, wordIndex: Int) -> Int64 {
    data[Int(offsets[handle]) + wordIndex]
  }

  @inline(__always)
  func copyWords(handle: Int, into destination: UnsafeMutablePointer<Int64>, count: Int) {
    let start = Int(offsets[handle])
    data.withUnsafeBufferPointer { buffer in
      guard let base = buffer.baseAddress, count > 0 else { return }
      destination.update(from: base.advanced(by: start), count: count)
    }
  }

  func intern(words: UnsafePointer<Int64>?, length: Int, elementWordCount: Int) -> Int64 {
    if length == 0 { return 0 }
    guard let words else { return 0 }
    let totalWords = length * elementWordCount
    let hash = Self.hashSlice(words, totalWords)
    let mask = hashSlots.count - 1
    var slot = Int(truncatingIfNeeded: hash) & mask
    while true {
      let existing = hashSlots[slot]
      if existing == -1 { break }
      let idx = Int(existing)
      if Int(lengths[idx]) == length && entryHashes[idx] == hash {
        let start = Int(offsets[idx])
        var equal = true
        for offset in 0..<totalWords {
          if data[start + offset] != words[offset] {
            equal = false
            break
          }
        }
        if equal { return Int64(idx) }
      }
      slot = (slot + 1) & mask
    }
    if size * 2 >= hashSlots.count {
      grow()
      return intern(words: words, length: length, elementWordCount: elementWordCount)
    }
    let handle = size
    size += 1
    let start = Int32(data.count)
    offsets.append(start)
    lengths.append(Int32(length))
    entryHashes.append(hash)
    for offset in 0..<totalWords { data.append(words[offset]) }
    hashSlots[slot] = Int32(handle)
    return Int64(handle)
  }

  private func grow() {
    let nextCount = hashSlots.count * 2
    var nextSlots = ContiguousArray<Int32>(repeating: -1, count: nextCount)
    let mask = nextCount - 1
    for handle in 0..<size {
      var slot = Int(entryHashes[handle]) & mask
      while nextSlots[slot] != -1 { slot = (slot + 1) & mask }
      nextSlots[slot] = Int32(handle)
    }
    hashSlots = nextSlots
  }

  @inline(__always)
  private static func hashSlice(_ words: UnsafePointer<Int64>?, _ count: Int) -> UInt64 {
    var h: UInt64 = 0xcbf2_9ce4_8422_2325 ^ UInt64(count)
    if let words {
      for index in 0..<count {
        h ^= UInt64(bitPattern: words[index])
        h &*= 0x100_0000_01b3
      }
    }
    h ^= h >> 30
    h &*= 0xbf58_476d_1ce4_e5b9
    h ^= h >> 27
    h &*= 0x94d0_49bb_1331_11eb
    h ^= h >> 31
    return h
  }
}

struct TypedField: Equatable {
  let name: String
  let shape: TypedShape
  let wordOffset: Int
}

final class TypedFunctionShape: Equatable {
  let domainShape: TypedShape
  let domainValues: [Value]
  let domainKeys: [Int64]
  let range: TypedShape
  let isPacked: Bool
  let bitsPerEntry: Int
  let packedRangeValues: [Value]
  let packedRangeIDs: [Int64]
  let packedMinInt: Int64
  let packedMaxInt: Int64
  let packedIsContiguousInt: Bool
  let isScalarDomainContiguous: Bool
  let minScalarKey: Int64
  let keyWordCount: Int
  let keyLookup: [Int64: Int32]
  let keyMap: ContiguousArray<Int32>
  let keyMapMin: Int64
  let flatDomainKeys: ContiguousArray<Int64>
  let valueToPacked: ContiguousArray<Int32>
  let valueToPackedMin: Int64

  init(
    domainShape: TypedShape,
    domainValues: [Value],
    domainKeys: [Int64],
    flatDomainKeys: ContiguousArray<Int64>,
    range: TypedShape,
    packedRangeValues: [Value] = [],
    packedRangeIDs: [Int64] = [],
    bitsPerEntry: Int = 0
  ) {
    self.domainShape = domainShape
    self.domainValues = domainValues
    self.domainKeys = domainKeys
    self.flatDomainKeys = flatDomainKeys
    self.range = range
    keyWordCount = domainShape.wordCount
    let canPack =
      bitsPerEntry > 0
      && !packedRangeIDs.isEmpty
      && domainValues.count * bitsPerEntry <= 64
      && packedRangeIDs.count <= (1 << bitsPerEntry)
    isPacked = canPack
    self.bitsPerEntry = canPack ? bitsPerEntry : 0
    self.packedRangeValues = canPack ? packedRangeValues : []
    self.packedRangeIDs = canPack ? packedRangeIDs : []

    if keyWordCount == 1, !domainKeys.isEmpty {
      var minKey = domainKeys[0]
      var maxKey = domainKeys[0]
      var lookup: [Int64: Int32] = [:]
      var contiguous = true
      for (index, key) in domainKeys.enumerated() {
        if key < minKey { minKey = key }
        if key > maxKey { maxKey = key }
        lookup[key] = Int32(index)
      }
      if maxKey - minKey + 1 == Int64(domainKeys.count) {
        for (index, key) in domainKeys.enumerated() where key != minKey + Int64(index) {
          contiguous = false
          break
        }
      } else {
        contiguous = false
      }
      isScalarDomainContiguous = contiguous
      minScalarKey = minKey
      keyLookup = lookup
      let span = maxKey - minKey
      if span >= 0 && span <= 1024 {
        var map = ContiguousArray<Int32>(repeating: -1, count: Int(span) + 1)
        for (index, key) in domainKeys.enumerated() {
          map[Int(key - minKey)] = Int32(index)
        }
        keyMap = map
        keyMapMin = minKey
      } else {
        keyMap = []
        keyMapMin = 0
      }
    } else {
      isScalarDomainContiguous = false
      minScalarKey = 0
      keyLookup = [:]
      keyMap = []
      keyMapMin = 0
    }

    if canPack, !packedRangeIDs.isEmpty {
      var minVal = packedRangeIDs[0]
      var maxVal = packedRangeIDs[0]
      var contiguous = true
      for (index, item) in packedRangeIDs.enumerated() {
        if item < minVal { minVal = item }
        if item > maxVal { maxVal = item }
        if item != packedRangeIDs[0] + Int64(index) { contiguous = false }
      }
      packedMinInt = minVal
      packedMaxInt = maxVal
      packedIsContiguousInt = contiguous
      let span = maxVal - minVal
      if span >= 0 && span <= 1024 {
        var map = ContiguousArray<Int32>(repeating: -1, count: Int(span) + 1)
        for (index, item) in packedRangeIDs.enumerated() {
          map[Int(item - minVal)] = Int32(index)
        }
        valueToPacked = map
        valueToPackedMin = minVal
      } else {
        valueToPacked = []
        valueToPackedMin = 0
      }
    } else {
      packedMinInt = 0
      packedMaxInt = 0
      packedIsContiguousInt = false
      valueToPacked = []
      valueToPackedMin = 0
    }
  }

  var wordCount: Int {
    isPacked ? 1 : domainValues.count * range.wordCount
  }

  @inline(__always)
  func keyIndex(scalarKey: Int64) -> Int32 {
    if isScalarDomainContiguous {
      let delta = scalarKey - minScalarKey
      if delta >= 0 && delta < Int64(domainKeys.count) { return Int32(delta) }
      return -1
    }
    if !keyMap.isEmpty {
      let delta = scalarKey - keyMapMin
      if delta >= 0 && delta < Int64(keyMap.count) { return keyMap[Int(delta)] }
      return -1
    }
    return keyLookup[scalarKey] ?? -1
  }

  @inline(__always)
  func keyIndex(words: UnsafePointer<Int64>) -> Int32 {
    if keyWordCount == 1 { return keyIndex(scalarKey: words[0]) }
    let count = domainValues.count
    for index in 0..<count {
      let start = index * keyWordCount
      var matched = true
      for offset in 0..<keyWordCount where flatDomainKeys[start + offset] != words[offset] {
        matched = false
        break
      }
      if matched { return Int32(index) }
    }
    return -1
  }

  @inline(__always)
  func packScalar(_ raw: Int64) -> Int64 {
    if packedIsContiguousInt {
      let delta = raw - packedMinInt
      if delta >= 0 && delta < Int64(packedRangeIDs.count) { return delta }
      return -1
    }
    if !valueToPacked.isEmpty {
      let delta = raw - valueToPackedMin
      if delta >= 0 && delta < Int64(valueToPacked.count) {
        return Int64(valueToPacked[Int(delta)])
      }
      return -1
    }
    for index in 0..<packedRangeIDs.count where packedRangeIDs[index] == raw {
      return Int64(index)
    }
    return -1
  }

  @inline(__always)
  func unpackScalar(_ slot: Int64) -> Int64 {
    if packedIsContiguousInt { return packedMinInt + slot }
    return packedRangeIDs[Int(slot)]
  }

  static func == (lhs: TypedFunctionShape, rhs: TypedFunctionShape) -> Bool {
    lhs === rhs
      || (lhs.domainShape == rhs.domainShape
        && lhs.range == rhs.range
        && lhs.isPacked == rhs.isPacked
        && lhs.bitsPerEntry == rhs.bitsPerEntry
        && lhs.domainKeys == rhs.domainKeys
        && lhs.flatDomainKeys == rhs.flatDomainKeys
        && lhs.packedRangeIDs == rhs.packedRangeIDs)
  }
}

final class TypedSetShape: Equatable {
  let values: [Value]
  let elementShapes: [TypedShape]
  let perElementShapeID: ContiguousArray<Int32>
  let keyOffsets: ContiguousArray<Int32>
  let keyLengths: ContiguousArray<Int32>
  let flatKeys: ContiguousArray<Int64>
  let isWide: Bool
  let isHomogeneous: Bool
  let isScalarDirect: Bool
  let scalarDirectMin: Int64
  let scalarDirectMap: ContiguousArray<Int32>
  let fieldColumns: [String: ContiguousArray<Int64>]
  let fieldPresentLo: [String: UInt64]
  let fieldPresentHi: [String: UInt64]
  let lookupSlots: ContiguousArray<Int32>
  let lookupMask: Int
  let elementHashes: ContiguousArray<UInt64>
  let recordShapeFields: [[String]]

  init(
    values: [Value],
    elementShapes: [TypedShape],
    perElementShapeID: ContiguousArray<Int32>,
    flatKeys: ContiguousArray<Int64>,
    keyOffsets: ContiguousArray<Int32>,
    keyLengths: ContiguousArray<Int32>,
    recordShapeFields: [[String]]
  ) {
    self.values = values
    self.elementShapes = elementShapes
    self.perElementShapeID = perElementShapeID
    self.flatKeys = flatKeys
    self.keyOffsets = keyOffsets
    self.keyLengths = keyLengths
    self.recordShapeFields = recordShapeFields
    isWide = values.count > 64
    isHomogeneous = elementShapes.count == 1

    if elementShapes.count == 1, elementShapes[0].isScalar, !values.isEmpty {
      var minVal = flatKeys[0]
      var maxVal = flatKeys[0]
      for key in flatKeys {
        if key < minVal { minVal = key }
        if key > maxVal { maxVal = key }
      }
      let span = maxVal - minVal
      if span >= 0 && span <= 1024 {
        var map = ContiguousArray<Int32>(repeating: -1, count: Int(span) + 1)
        for index in values.indices {
          map[Int(flatKeys[index] - minVal)] = Int32(index)
        }
        isScalarDirect = true
        scalarDirectMin = minVal
        scalarDirectMap = map
      } else {
        isScalarDirect = false
        scalarDirectMin = 0
        scalarDirectMap = []
      }
    } else {
      isScalarDirect = false
      scalarDirectMin = 0
      scalarDirectMap = []
    }

    var columns: [String: ContiguousArray<Int64>] = [:]
    var presentLo: [String: UInt64] = [:]
    var presentHi: [String: UInt64] = [:]
    for elemIndex in values.indices {
      let shapeID = Int(perElementShapeID[elemIndex])
      if case .record(let fields) = elementShapes[shapeID] {
        let base = Int(keyOffsets[elemIndex])
        for field in fields {
          if columns[field.name] == nil {
            columns[field.name] = ContiguousArray<Int64>(repeating: 0, count: values.count)
            presentLo[field.name] = 0
            presentHi[field.name] = 0
          }
          if field.shape.wordCount == 1 {
            columns[field.name]?[elemIndex] = flatKeys[base + field.wordOffset]
            if elemIndex < 64 {
              presentLo[field.name] = (presentLo[field.name] ?? 0) | (UInt64(1) << elemIndex)
            } else {
              presentHi[field.name] =
                (presentHi[field.name] ?? 0) | (UInt64(1) << (elemIndex - 64))
            }
          }
        }
      }
    }
    fieldColumns = columns
    fieldPresentLo = presentLo
    fieldPresentHi = presentHi

    var slotCount = 16
    while slotCount < max(1, values.count) * 4 { slotCount <<= 1 }
    var slots = ContiguousArray<Int32>(repeating: 0, count: slotCount)
    var hashes = ContiguousArray<UInt64>(repeating: 0, count: values.count)
    let mask = slotCount - 1
    for elemIndex in values.indices {
      let shapeID = perElementShapeID[elemIndex]
      let offset = Int(keyOffsets[elemIndex])
      let length = Int(keyLengths[elemIndex])
      let hash = flatKeys.withUnsafeBufferPointer { buffer in
        Self.hashElement(
          shapeID: shapeID, words: buffer.baseAddress?.advanced(by: offset), count: length)
      }
      hashes[elemIndex] = hash
      var slot = Int(truncatingIfNeeded: hash) & mask
      while slots[slot] != 0 { slot = (slot + 1) & mask }
      slots[slot] = Int32(elemIndex + 1)
    }
    lookupSlots = slots
    lookupMask = mask
    elementHashes = hashes
  }

  var count: Int { values.count }
  var wordCount: Int { isWide ? 2 : 1 }

  @inline(__always)
  func lookupScalar(_ word: Int64) -> Int32 {
    if isScalarDirect {
      let delta = word - scalarDirectMin
      if delta >= 0 && delta < Int64(scalarDirectMap.count) {
        return scalarDirectMap[Int(delta)]
      }
      return -1
    }
    var single = word
    return withUnsafePointer(to: &single) { ptr in
      lookupElement(shapeID: 0, words: ptr, count: 1)
    }
  }

  @inline(__always)
  func lookupElement(shapeID: Int32, words: UnsafePointer<Int64>?, count: Int) -> Int32 {
    let hash = Self.hashElement(shapeID: shapeID, words: words, count: count)
    var slot = Int(truncatingIfNeeded: hash) & lookupMask
    while true {
      let stored = lookupSlots[slot]
      if stored == 0 { return -1 }
      let index = Int(stored - 1)
      if elementHashes[index] == hash
        && perElementShapeID[index] == shapeID
        && Int(keyLengths[index]) == count
      {
        let start = Int(keyOffsets[index])
        var matched = true
        if let words {
          for offset in 0..<count where flatKeys[start + offset] != words[offset] {
            matched = false
            break
          }
        }
        if matched { return Int32(index) }
      }
      slot = (slot + 1) & lookupMask
    }
  }

  @inline(__always)
  private static func hashElement(
    shapeID: Int32, words: UnsafePointer<Int64>?, count: Int
  ) -> UInt64 {
    var h: UInt64 =
      0x9e37_79b9_7f4a_7c15 ^ UInt64(bitPattern: Int64(shapeID)) &* 0xbf58_476d_1ce4_e5b9
    if let words {
      for offset in 0..<count {
        h ^= UInt64(bitPattern: words[offset]) &+ 0x9e37_79b9_7f4a_7c15 &+ (h << 6) &+ (h >> 2)
      }
    }
    h ^= h >> 30
    h &*= 0xbf58_476d_1ce4_e5b9
    h ^= h >> 27
    return h
  }

  static func == (lhs: TypedSetShape, rhs: TypedSetShape) -> Bool {
    lhs === rhs
      || (lhs.isWide == rhs.isWide
        && lhs.elementShapes == rhs.elementShapes
        && lhs.perElementShapeID == rhs.perElementShapeID
        && lhs.flatKeys == rhs.flatKeys
        && lhs.keyOffsets == rhs.keyOffsets)
  }
}

final class TypedSeqShape: Equatable {
  let elementShape: TypedShape
  let isPacked: Bool
  let bitsPerElement: Int
  let maxPackedLength: Int
  let alphabetValues: [Value]
  let alphabetIDs: [Int64]
  let alphabetLookup: ContiguousArray<Int32>
  let alphabetMin: Int64
  let alphabetIsContiguous: Bool

  init(
    elementShape: TypedShape,
    isPacked: Bool,
    bitsPerElement: Int = 0,
    maxPackedLength: Int = 0,
    alphabetValues: [Value] = [],
    alphabetIDs: [Int64] = []
  ) {
    self.elementShape = elementShape
    self.isPacked = isPacked
    self.bitsPerElement = bitsPerElement
    self.maxPackedLength = maxPackedLength
    self.alphabetValues = alphabetValues
    self.alphabetIDs = alphabetIDs
    if isPacked, !alphabetIDs.isEmpty {
      var minVal = alphabetIDs[0]
      var maxVal = alphabetIDs[0]
      var contiguous = true
      for (index, item) in alphabetIDs.enumerated() {
        if item < minVal { minVal = item }
        if item > maxVal { maxVal = item }
        if item != alphabetIDs[0] + Int64(index) { contiguous = false }
      }
      alphabetMin = minVal
      alphabetIsContiguous = contiguous
      let span = maxVal - minVal
      if span >= 0 && span <= 1024 {
        var map = ContiguousArray<Int32>(repeating: -1, count: Int(span) + 1)
        for (index, item) in alphabetIDs.enumerated() {
          map[Int(item - minVal)] = Int32(index)
        }
        alphabetLookup = map
      } else {
        alphabetLookup = []
      }
    } else {
      alphabetMin = 0
      alphabetIsContiguous = false
      alphabetLookup = []
    }
  }

  @inline(__always)
  func packElement(_ raw: Int64) -> Int64 {
    if alphabetIsContiguous {
      let delta = raw - alphabetMin
      if delta >= 0 && delta < Int64(alphabetIDs.count) { return delta }
      return -1
    }
    if !alphabetLookup.isEmpty {
      let delta = raw - alphabetMin
      if delta >= 0 && delta < Int64(alphabetLookup.count) {
        return Int64(alphabetLookup[Int(delta)])
      }
      return -1
    }
    for index in 0..<alphabetIDs.count where alphabetIDs[index] == raw {
      return Int64(index)
    }
    return -1
  }

  @inline(__always)
  func unpackElement(_ packedID: Int64) -> Int64 {
    if alphabetIsContiguous { return alphabetMin + packedID }
    return alphabetIDs[Int(packedID)]
  }

  static func == (lhs: TypedSeqShape, rhs: TypedSeqShape) -> Bool {
    lhs === rhs
      || (lhs.isPacked == rhs.isPacked
        && lhs.bitsPerElement == rhs.bitsPerElement
        && lhs.maxPackedLength == rhs.maxPackedLength
        && lhs.elementShape == rhs.elementShape
        && lhs.alphabetIDs == rhs.alphabetIDs)
  }
}

indirect enum TypedShape: Equatable {
  case int
  case bool
  case string
  case model
  case tuple([TypedShape])
  case record([TypedField])
  case function(TypedFunctionShape)
  case bitSet(TypedSetShape)
  case bitSet128(TypedSetShape)
  case smallSeq(TypedSeqShape)
  case pooledSeq(TypedSeqShape)

  var isScalar: Bool {
    switch self {
    case .int, .bool, .string, .model: return true
    default: return false
    }
  }

  var wordCount: Int {
    switch self {
    case .int, .bool, .string, .model, .smallSeq, .pooledSeq: return 1
    case .bitSet: return 1
    case .bitSet128: return 2
    case .tuple(let elements): return elements.reduce(0) { $0 + $1.wordCount }
    case .record(let fields): return fields.reduce(0) { $0 + $1.shape.wordCount }
    case .function(let fn): return fn.wordCount
    }
  }

  func encodeValue(
    _ value: Value, atoms: TypedAtoms, seqPool: TypedSeqPool?
  ) -> [Int64]? {
    switch self {
    case .int:
      guard case .number(let n) = value, isTlcInteger(n) else { return nil }
      return [Int64(n)]
    case .bool:
      guard case .boolean(let flag) = value else { return nil }
      return [flag ? 1 : 0]
    case .string:
      guard case .string(let text) = value else { return nil }
      return [Int64(atoms.internString(text))]
    case .model:
      guard case .object(let obj) = value, obj.kind == .modelValue else { return nil }
      return [Int64(atoms.internModel(obj.asModelValue))]
    case .tuple(let shapes):
      guard let elements = try? getSequenceElements(value), elements.length == shapes.count else {
        return nil
      }
      var words: [Int64] = []
      words.reserveCapacity(wordCount)
      for index in shapes.indices {
        guard let part = shapes[index].encodeValue(elements[index], atoms: atoms, seqPool: seqPool)
        else { return nil }
        words.append(contentsOf: part)
      }
      return words
    case .record(let fields):
      guard case .object(let obj) = value, obj.kind == .function,
        obj.asFunction.functionClass == .record
      else { return nil }
      let fn = obj.asFunction
      guard fn.domain.length == fields.count else { return nil }
      var words: [Int64] = []
      words.reserveCapacity(wordCount)
      for field in fields {
        var found: Value?
        for index in 0..<fn.domain.length {
          if case .string(let key) = fn.domain[index], key.text == field.name {
            found = fn.range[index]
            break
          }
        }
        guard let val = found,
          let part = field.shape.encodeValue(val, atoms: atoms, seqPool: seqPool)
        else { return nil }
        words.append(contentsOf: part)
      }
      return words
    case .function(let fnShape):
      guard let finite = (value.kind == .function ? value.object?.asFunction : nil) else {
        return nil
      }
      guard finite.domain.length == fnShape.domainValues.count else { return nil }
      if fnShape.isPacked {
        var packed: UInt64 = 0
        let bits = fnShape.bitsPerEntry
        for slot in fnShape.domainValues.indices {
          guard let val = findMatchingValue(in: finite, key: fnShape.domainValues[slot]),
            let raw = fnShape.range.encodeValue(val, atoms: atoms, seqPool: seqPool)?.first
          else { return nil }
          let idx = fnShape.packScalar(raw)
          guard idx >= 0 else { return nil }
          packed |= UInt64(idx) << (slot * bits)
        }
        return [Int64(bitPattern: packed)]
      }
      var words: [Int64] = []
      words.reserveCapacity(wordCount)
      for slot in fnShape.domainValues.indices {
        guard let val = findMatchingValue(in: finite, key: fnShape.domainValues[slot]),
          let part = fnShape.range.encodeValue(val, atoms: atoms, seqPool: seqPool)
        else { return nil }
        words.append(contentsOf: part)
      }
      return words
    case .bitSet(let setShape):
      guard let elements = try? getSortedFiniteElements(value) else { return nil }
      var mask: UInt64 = 0
      for element in elements {
        guard let bit = findSetElementIndex(element, in: setShape, atoms: atoms, seqPool: seqPool),
          bit < 64
        else { return nil }
        mask |= UInt64(1) << bit
      }
      return [Int64(bitPattern: mask)]
    case .bitSet128(let setShape):
      guard let elements = try? getSortedFiniteElements(value) else { return nil }
      var low: UInt64 = 0
      var high: UInt64 = 0
      for element in elements {
        guard let bit = findSetElementIndex(element, in: setShape, atoms: atoms, seqPool: seqPool)
        else { return nil }
        if bit < 64 {
          low |= UInt64(1) << bit
        } else {
          high |= UInt64(1) << (bit - 64)
        }
      }
      return [Int64(bitPattern: low), Int64(bitPattern: high)]
    case .smallSeq(let seqShape):
      guard let elements = try? getSequenceElements(value),
        elements.length <= seqShape.maxPackedLength
      else { return nil }
      var packed = UInt64(elements.length)
      for index in 0..<elements.length {
        guard
          let raw = seqShape.elementShape.encodeValue(
            elements[index], atoms: atoms, seqPool: seqPool)?.first
        else { return nil }
        let elemID = seqShape.packElement(raw)
        guard elemID >= 0 else { return nil }
        packed |= UInt64(elemID) << (4 + index * seqShape.bitsPerElement)
      }
      return [Int64(bitPattern: packed)]
    case .pooledSeq(let seqShape):
      guard let seqPool, let elements = try? getSequenceElements(value) else { return nil }
      let elemWords = seqShape.elementShape.wordCount
      var buffer: [Int64] = []
      buffer.reserveCapacity(elements.length * elemWords)
      for index in 0..<elements.length {
        guard
          let part = seqShape.elementShape.encodeValue(
            elements[index], atoms: atoms, seqPool: seqPool)
        else { return nil }
        buffer.append(contentsOf: part)
      }
      let handle = buffer.withUnsafeBufferPointer { ptr in
        seqPool.intern(words: ptr.baseAddress, length: elements.length, elementWordCount: elemWords)
      }
      return [handle]
    }
  }

  func decodeValue(
    _ words: UnsafePointer<Int64>, atoms: TypedAtoms, seqPool: TypedSeqPool?
  ) -> Value {
    switch self {
    case .int:
      return .number(Int(words[0]))
    case .bool:
      return .boolean(words[0] != 0)
    case .string:
      return .string(atoms.strings[Int(words[0])])
    case .model:
      return .object(atoms.models[Int(words[0])])
    case .tuple(let shapes):
      let items = ValueArray()
      var offset = 0
      for shape in shapes {
        items.push(shape.decodeValue(words.advanced(by: offset), atoms: atoms, seqPool: seqPool))
        offset += shape.wordCount
      }
      return .object(createTuple(items))
    case .record(let fields):
      let names = ValueArray()
      let values = ValueArray()
      for field in fields {
        names.push(.string(TlaString.get(field.name)))
        values.push(
          field.shape.decodeValue(
            words.advanced(by: field.wordOffset), atoms: atoms, seqPool: seqPool))
      }
      return .object(createSortedRecord(names, values))
    case .function(let fnShape):
      let domain = ValueArray()
      let range = ValueArray()
      if fnShape.isPacked {
        let packed = UInt64(bitPattern: words[0])
        let bits = fnShape.bitsPerEntry
        let mask: UInt64 = (1 << bits) - 1
        for slot in fnShape.domainValues.indices {
          domain.push(fnShape.domainValues[slot])
          let valueIndex = Int((packed >> (slot * bits)) & mask)
          range.push(fnShape.packedRangeValues[valueIndex])
        }
      } else {
        let stride = fnShape.range.wordCount
        for slot in fnShape.domainValues.indices {
          domain.push(fnShape.domainValues[slot])
          range.push(
            fnShape.range.decodeValue(
              words.advanced(by: slot * stride), atoms: atoms, seqPool: seqPool))
        }
      }
      return .object(createSortedFunction(domain, range))
    case .bitSet(let setShape):
      let elements = ValueArray()
      var remaining = UInt64(bitPattern: words[0])
      while remaining != 0 {
        let bit = remaining.trailingZeroBitCount
        remaining &= remaining - 1
        elements.push(setShape.values[bit])
      }
      return .object(createSortedSet(elements))
    case .bitSet128(let setShape):
      let elements = ValueArray()
      var remaining = UInt64(bitPattern: words[0])
      while remaining != 0 {
        let bit = remaining.trailingZeroBitCount
        remaining &= remaining - 1
        elements.push(setShape.values[bit])
      }
      remaining = UInt64(bitPattern: words[1])
      while remaining != 0 {
        let bit = remaining.trailingZeroBitCount
        remaining &= remaining - 1
        elements.push(setShape.values[64 + bit])
      }
      return .object(createSortedSet(elements))
    case .smallSeq(let seqShape):
      let packed = UInt64(bitPattern: words[0])
      let length = Int(packed & 0xf)
      let mask: UInt64 = (1 << seqShape.bitsPerElement) - 1
      let items = ValueArray()
      for index in 0..<length {
        let elemID = Int((packed >> (4 + index * seqShape.bitsPerElement)) & mask)
        items.push(seqShape.alphabetValues[elemID])
      }
      return .object(createTuple(items))
    case .pooledSeq(let seqShape):
      let items = ValueArray()
      if let seqPool {
        let handle = Int(words[0])
        let length = seqPool.length(of: handle)
        let elemWords = seqShape.elementShape.wordCount
        for index in 0..<length {
          seqPool.withElementPointer(
            handle: handle, index: index, elementWordCount: elemWords
          ) { ptr in
            items.push(seqShape.elementShape.decodeValue(ptr, atoms: atoms, seqPool: seqPool))
          }
        }
      }
      return .object(createTuple(items))
    }
  }
}

private func findMatchingValue(in fn: FunctionValue, key: Value) -> Value? {
  for index in 0..<fn.domain.length {
    if (try? isEqualLikeTlc(fn.domain[index], key)) == true {
      return fn.range[index]
    }
  }
  return nil
}

private func findSetElementIndex(
  _ element: Value, in setShape: TypedSetShape, atoms: TypedAtoms, seqPool: TypedSeqPool?
) -> Int? {
  for shapeID in setShape.elementShapes.indices {
    if let words = setShape.elementShapes[shapeID].encodeValue(
      element, atoms: atoms, seqPool: seqPool)
    {
      let bit = words.withUnsafeBufferPointer { ptr in
        setShape.lookupElement(
          shapeID: Int32(shapeID), words: ptr.baseAddress, count: ptr.count)
      }
      if bit >= 0 { return Int(bit) }
    }
  }
  return nil
}

final class TypedLayout {
  let variables: [String]
  let shapes: [TypedShape]
  let wordOffsets: [Int]
  let totalWords: Int
  let tlcOrder: [Int]
  let atoms: TypedAtoms
  let setShapes: [TypedSetShape]
  let fnShapes: [TypedFunctionShape]
  let seqShapes: [TypedSeqShape]
  let recShapes: [[TypedField]]
  let usesSeqPool: Bool

  init(
    variables: [String],
    shapes: [TypedShape],
    tlcOrder: [Int],
    atoms: TypedAtoms,
    setShapes: [TypedSetShape],
    fnShapes: [TypedFunctionShape],
    seqShapes: [TypedSeqShape],
    recShapes: [[TypedField]]
  ) {
    self.variables = variables
    self.shapes = shapes
    self.tlcOrder = tlcOrder
    self.atoms = atoms
    self.setShapes = setShapes
    self.fnShapes = fnShapes
    self.seqShapes = seqShapes
    self.recShapes = recShapes
    var offsets = [Int](repeating: 0, count: shapes.count)
    var cursor = 0
    var hasPool = false
    for index in shapes.indices {
      offsets[index] = cursor
      cursor += shapes[index].wordCount
      if case .pooledSeq = shapes[index] { hasPool = true }
    }
    wordOffsets = offsets
    totalWords = cursor
    usesSeqPool = hasPool
  }

  func decodeState(_ words: UnsafePointer<Int64>, seqPool: TypedSeqPool?) -> ValueArray {
    let state = ValueArray()
    for index in variables.indices {
      state.push(
        shapes[index].decodeValue(
          words.advanced(by: wordOffsets[index]), atoms: atoms, seqPool: seqPool))
    }
    return state
  }
}

func makeTypedSetShape(
  from sortedValues: [Value], atoms: TypedAtoms, seqPool: TypedSeqPool?
) -> TypedSetShape? {
  guard sortedValues.count <= 128 else { return nil }
  var uniqueShapes: [TypedShape] = []
  var recordShapeFields: [[String]] = []
  var perElemShapeID = ContiguousArray<Int32>()
  var flatKeys = ContiguousArray<Int64>()
  var keyOffsets = ContiguousArray<Int32>()
  var keyLengths = ContiguousArray<Int32>()
  perElemShapeID.reserveCapacity(sortedValues.count)
  keyOffsets.reserveCapacity(sortedValues.count)
  keyLengths.reserveCapacity(sortedValues.count)

  for value in sortedValues {
    guard let shape = inferExactValueShape(value, atoms: atoms) else { return nil }
    let shapeID: Int32
    if let existing = uniqueShapes.firstIndex(of: shape) {
      shapeID = Int32(existing)
    } else {
      shapeID = Int32(uniqueShapes.count)
      uniqueShapes.append(shape)
      if case .record(let fields) = shape {
        recordShapeFields.append(fields.map(\.name))
      } else {
        recordShapeFields.append([])
      }
    }
    guard let words = shape.encodeValue(value, atoms: atoms, seqPool: seqPool) else { return nil }
    perElemShapeID.append(shapeID)
    keyOffsets.append(Int32(flatKeys.count))
    keyLengths.append(Int32(words.count))
    flatKeys.append(contentsOf: words)
  }
  return TypedSetShape(
    values: sortedValues,
    elementShapes: uniqueShapes,
    perElementShapeID: perElemShapeID,
    flatKeys: flatKeys,
    keyOffsets: keyOffsets,
    keyLengths: keyLengths,
    recordShapeFields: recordShapeFields)
}

func inferExactValueShape(_ value: Value, atoms: TypedAtoms) -> TypedShape? {
  switch value {
  case .number(let n):
    return isTlcInteger(n) ? .int : nil
  case .boolean:
    return .bool
  case .string(let text):
    atoms.internString(text)
    return .string
  case .object(let obj):
    switch obj.kind {
    case .modelValue:
      atoms.internModel(obj.asModelValue)
      return .model
    case .function:
      let fn = obj.asFunction
      if fn.functionClass == .record {
        guard let fields = makeRecordFields(from: fn, atoms: atoms) else { return nil }
        return .record(fields)
      }
      if fn.functionClass == .tuple {
        var elems: [TypedShape] = []
        for idx in 0..<fn.range.length {
          guard let shape = inferExactValueShape(fn.range[idx], atoms: atoms) else { return nil }
          elems.append(shape)
        }
        return .tuple(elems)
      }
      return nil
    default:
      return nil
    }
  }
}

func makeRecordFields(from fn: FunctionValue, atoms: TypedAtoms) -> [TypedField]? {
  var pairs: [(TlaString, Value)] = []
  pairs.reserveCapacity(fn.domain.length)
  for index in 0..<fn.domain.length {
    guard case .string(let key) = fn.domain[index] else { return nil }
    pairs.append((key, fn.range[index]))
  }
  pairs.sort { compareStrings($0.0, $1.0) < 0 }
  var fields: [TypedField] = []
  var offset = 0
  for (key, value) in pairs {
    guard let shape = inferExactValueShape(value, atoms: atoms) else { return nil }
    fields.append(TypedField(name: key.text, shape: shape, wordOffset: offset))
    offset += shape.wordCount
  }
  return fields
}

func makeCanonicalRecordFields(_ fields: [(String, TypedShape)]) -> [TypedField] {
  let sorted = fields.sorted {
    compareStrings(TlaString.get($0.0), TlaString.get($1.0)) < 0
  }
  var result: [TypedField] = []
  result.reserveCapacity(sorted.count)
  var offset = 0
  for (name, shape) in sorted {
    result.append(TypedField(name: name, shape: shape, wordOffset: offset))
    offset += shape.wordCount
  }
  return result
}
