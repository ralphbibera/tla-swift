import Foundation

struct TypedFPFragment {
  let tableIndex: Int32
  let length: Int32
  let value: UInt64
}

final class TypedFingerprintTables {
  private static let tagBool: UInt8 = 0
  private static let tagInt: UInt8 = 1
  private static let tagString: UInt8 = 3
  private static let tagSet: UInt8 = 5
  private static let tagFunction: UInt8 = 9
  private static let tagModel: UInt8 = 21
  private static let polynomialByte = 0x80

  let seed: UInt64
  private let slices: ContiguousArray<UInt64>
  private var shiftTables: [ContiguousArray<UInt64>] = []
  private var lengthToTableIndex: [Int: Int32] = [:]

  init(polynomialIndex: Int) throws {
    guard polynomialIndex >= 0 && polynomialIndex < fingerprintPolynomialCount else {
      throw TlaEvaluationError("Fingerprint polynomial index \(polynomialIndex) is out of range.")
    }
    let polynomial = getFingerprintPolynomialValue(at: polynomialIndex)
    var powers = [UInt64](repeating: 0, count: 72)
    var power: UInt64 = 1 << 63
    for index in 0..<72 {
      powers[index] = power
      power = (power >> 1) ^ ((power & 1) != 0 ? polynomial : 0)
    }
    var table = ContiguousArray<UInt64>(repeating: 0, count: 8 * 256)
    for byte in 0..<256 {
      var remainder: UInt64 = 0
      for bit in 0..<8 where (byte & (1 << bit)) != 0 {
        remainder ^= powers[71 - bit]
      }
      table[byte] = remainder
    }
    for level in 1..<8 {
      let prevBase = (level - 1) * 256
      let curBase = level * 256
      for byte in 0..<256 {
        let entry = table[prevBase + byte]
        table[curBase + byte] = (entry >> 8) ^ table[Int(entry & 0xff)]
      }
    }
    slices = table
    seed = table[Self.polynomialByte]
  }

  @inline(__always)
  func extendByte(_ fp: UInt64, _ byte: UInt8) -> UInt64 {
    (fp >> 8) ^ slices[Int(byte ^ UInt8(truncatingIfNeeded: fp))]
  }

  @inline(__always)
  func extendInt32(_ fp: UInt64, _ word: Int32) -> UInt64 {
    let mixed = UInt32(truncatingIfNeeded: fp) ^ UInt32(bitPattern: word)
    return (fp >> 32)
      ^ slices[3 * 256 + Int(mixed & 0xff)]
      ^ slices[2 * 256 + Int((mixed >> 8) & 0xff)]
      ^ slices[1 * 256 + Int((mixed >> 16) & 0xff)]
      ^ slices[Int(mixed >> 24)]
  }

  @inline(__always)
  func extendZeros(_ fp: UInt64, _ count: Int) -> UInt64 {
    var result = fp
    var remaining = count
    while remaining >= 8 {
      let low: UInt64 =
        slices[7 * 256 + Int(result & 0xff)]
        ^ slices[6 * 256 + Int((result >> 8) & 0xff)]
        ^ slices[5 * 256 + Int((result >> 16) & 0xff)]
        ^ slices[4 * 256 + Int((result >> 24) & 0xff)]
      let high: UInt64 =
        slices[3 * 256 + Int((result >> 32) & 0xff)]
        ^ slices[2 * 256 + Int((result >> 40) & 0xff)]
        ^ slices[1 * 256 + Int((result >> 48) & 0xff)]
        ^ slices[Int(result >> 56)]
      result = low ^ high
      remaining -= 8
    }
    if remaining > 0 {
      let base = (remaining - 1) * 256
      var shifted: UInt64 = remaining == 8 ? 0 : result >> (remaining * 8)
      for byteIndex in 0..<remaining {
        shifted ^= slices[base - byteIndex * 256 + Int((result >> (byteIndex * 8)) & 0xff)]
      }
      result = shifted
    }
    return result
  }

  func registerShiftTable(forLength length: Int) -> Int32 {
    if let existing = lengthToTableIndex[length] { return existing }
    var table = ContiguousArray<UInt64>(repeating: 0, count: 8 * 256)
    for byteIndex in 0..<8 {
      let shift = byteIndex * 8
      let base = byteIndex * 256
      for byte in 0..<256 {
        table[base + byte] = extendZeros(UInt64(byte) << shift, length)
      }
    }
    let index = Int32(shiftTables.count)
    shiftTables.append(table)
    lengthToTableIndex[length] = index
    return index
  }

  @inline(__always)
  func extendBytes(_ fp: UInt64, _ bytes: UnsafePointer<UInt8>, _ count: Int) -> UInt64 {
    var result = fp
    var offset = 0
    while offset + 8 <= count {
      let word =
        UInt64(bytes[offset])
        | (UInt64(bytes[offset + 1]) << 8)
        | (UInt64(bytes[offset + 2]) << 16)
        | (UInt64(bytes[offset + 3]) << 24)
        | (UInt64(bytes[offset + 4]) << 32)
        | (UInt64(bytes[offset + 5]) << 40)
        | (UInt64(bytes[offset + 6]) << 48)
        | (UInt64(bytes[offset + 7]) << 56)
      let mixed = result ^ word
      let low: UInt64 =
        slices[7 * 256 + Int(mixed & 0xff)]
        ^ slices[6 * 256 + Int((mixed >> 8) & 0xff)]
        ^ slices[5 * 256 + Int((mixed >> 16) & 0xff)]
        ^ slices[4 * 256 + Int((mixed >> 24) & 0xff)]
      let high: UInt64 =
        slices[3 * 256 + Int((mixed >> 32) & 0xff)]
        ^ slices[2 * 256 + Int((mixed >> 40) & 0xff)]
        ^ slices[1 * 256 + Int((mixed >> 48) & 0xff)]
        ^ slices[Int(mixed >> 56)]
      result = low ^ high
      offset += 8
    }
    while offset < count {
      result = extendByte(result, bytes[offset])
      offset += 1
    }
    return result
  }

  @inline(__always)
  func extendIntScalar(_ fp: UInt64, _ value: Int32) -> UInt64 {
    extendInt32(extendByte(fp, Self.tagInt), value)
  }

  @inline(__always)
  func extendSetHeader(_ fp: UInt64, _ count: Int32) -> UInt64 {
    extendInt32(extendByte(fp, Self.tagSet), count)
  }

  @inline(__always)
  func extendFunctionHeader(_ fp: UInt64, _ count: Int32) -> UInt64 {
    extendInt32(extendByte(fp, Self.tagFunction), count)
  }

  func makeFragment(for bytes: [UInt8]) -> TypedFPFragment {
    let tableIndex = registerShiftTable(forLength: bytes.count)
    var zeroFP: UInt64 = 0
    if !bytes.isEmpty {
      bytes.withUnsafeBufferPointer { buffer in
        if let base = buffer.baseAddress {
          zeroFP = extendBytes(0, base, buffer.count)
        }
      }
    }
    return TypedFPFragment(tableIndex: tableIndex, length: Int32(bytes.count), value: zeroFP)
  }

  func makeFragment(for value: Value) throws -> TypedFPFragment {
    var bytes: [UInt8] = []
    func appendInt32(_ word: Int32) {
      let bits = UInt32(bitPattern: word)
      bytes.append(UInt8(bits & 0xff))
      bytes.append(UInt8((bits >> 8) & 0xff))
      bytes.append(UInt8((bits >> 16) & 0xff))
      bytes.append(UInt8(bits >> 24))
    }
    func appendValue(_ current: Value) throws {
      switch current {
      case .boolean(let flag):
        bytes.append(Self.tagBool)
        bytes.append(flag ? 116 : 102)
      case .number(let number):
        bytes.append(Self.tagInt)
        appendInt32(Int32(truncatingIfNeeded: number))
      case .string(let text):
        bytes.append(Self.tagString)
        appendInt32(Int32(text.units.count))
        for unit in text.units { bytes.append(UInt8(truncatingIfNeeded: unit)) }
      case .object(let object):
        if object.kind == .modelValue {
          bytes.append(Self.tagModel)
          appendInt32(Int32(getStringRank(object.asModelValue.name) + 1))
        } else if object.kind == .function || object.kind == .lazyFunction {
          let fn = object.kind == .function ? object.asFunction : try toFiniteFunction(current)
          bytes.append(Self.tagFunction)
          appendInt32(Int32(fn.domain.length))
          for index in 0..<fn.domain.length {
            try appendValue(fn.domain[index])
            try appendValue(fn.range[index])
          }
        } else if object.kind == .interval {
          let interval = object.asInterval
          let size = try getIntervalSize(interval.low, interval.high)
          bytes.append(Self.tagSet)
          appendInt32(Int32(size))
          for offset in 0..<size {
            bytes.append(Self.tagInt)
            appendInt32(Int32(truncatingIfNeeded: interval.low + offset))
          }
        } else {
          let set = try convertAndCacheSet(current)
          bytes.append(Self.tagSet)
          appendInt32(Int32(set.elements.length))
          for element in set.elements { try appendValue(element) }
        }
      }
    }
    try appendValue(value)
    return makeFragment(for: bytes)
  }

  func combineFragments(_ first: TypedFPFragment, _ second: TypedFPFragment) -> TypedFPFragment {
    let totalLength = Int(first.length) + Int(second.length)
    let tableIndex = registerShiftTable(forLength: totalLength)
    let combined = extendFragment(first.value, second)
    return TypedFPFragment(tableIndex: tableIndex, length: Int32(totalLength), value: combined)
  }

  @inline(__always)
  func extendFragment(_ fp: UInt64, _ fragment: TypedFPFragment) -> UInt64 {
    let table = shiftTables[Int(fragment.tableIndex)]
    let low: UInt64 =
      table[Int(fp & 0xff)]
      ^ table[256 + Int((fp >> 8) & 0xff)]
      ^ table[2 * 256 + Int((fp >> 16) & 0xff)]
      ^ table[3 * 256 + Int((fp >> 24) & 0xff)]
    let high: UInt64 =
      table[4 * 256 + Int((fp >> 32) & 0xff)]
      ^ table[5 * 256 + Int((fp >> 40) & 0xff)]
      ^ table[6 * 256 + Int((fp >> 48) & 0xff)]
      ^ table[7 * 256 + Int(fp >> 56)]
    return (low ^ high) ^ fragment.value
  }
}

/// The largest number of bits whose fingerprints are kept in a table.
private let maximumFragmentBits = 10

final class TypedStateFingerprinter {
  let tables: TypedFingerprintTables
  private let variables: [(offset: Int, node: TypedFPNode)]

  init(tables: TypedFingerprintTables, layout: TypedLayout) throws {
    self.tables = tables
    variables = try layout.tlcOrder.map {
      (layout.wordOffsets[$0], try TypedFPNode.create(layout.shapes[$0], tables))
    }
  }

  func fingerprintState(_ state: UnsafePointer<Int64>, _ seqPool: TypedSeqPool?) -> UInt64 {
    var fp = tables.seed
    for (offset, node) in variables { fp = node.extend(fp, state + offset, tables, seqPool) }
    return fp
  }
}

struct TypedFPEntry {
  /// The bytes of the key before the value.
  let key: TypedFPFragment
  let node: TypedFPNode
  let word: Int
  /// The bits of the value inside the word, or -1 when it has words of its own.
  let shift: Int
  let bits: Int
  let shape: TypedShape
}

/// How the registers of a value extend a fingerprint.
indirect enum TypedFPNode {
  case int
  case table([TypedFPFragment], TypedShape)
  case entries([TypedFPEntry])
  case set([TypedFPFragment])
  case sequence(TypedSequence, keys: [TypedFPFragment], letters: [TypedFPFragment])
  case pooledSequence(Int, TypedFPNode)

  static func create(_ shape: TypedShape, _ tables: TypedFingerprintTables) throws -> TypedFPNode {
    if case .element(let universe) = shape {
      return .table(try universe.values.map { try tables.makeFragment(for: $0) }, shape)
    }
    if case .int = shape { return .int }
    if let bits = shape.bits, bits <= maximumFragmentBits {
      return .table(
        try (0..<(1 << bits)).map { stored in
          try decodeTypedWord(shape, Int64(stored)).map { try tables.makeFragment(for: $0) }
            ?? TypedFPFragment(tableIndex: 0, length: 0, value: 0)
        }, shape)
    }
    switch shape {
    case .int, .bool, .element: return .int
    case .set(let universe):
      return .set(try universe.values.map { try tables.makeFragment(for: $0) })
    case .product(let product):
      return .entries(
        try product.components.enumerated().map { index, component in
          let key: Value =
            product.names.map { .string(TlaString.get($0[index])) } ?? .number(index + 1)
          let isPacked = product.bits != nil
          return TypedFPEntry(
            key: try tables.makeFragment(for: key), node: try create(component, tables),
            word: isPacked ? 0 : product.offsets[index],
            shift: isPacked ? product.offsets[index] : -1, bits: component.bits ?? 0,
            shape: component)
        })
    case .function(let function):
      let node = try create(function.range, tables)
      return .entries(
        try function.domain.values.enumerated().map { slot, key in
          let isPacked = function.rangeBits != nil
          return TypedFPEntry(
            key: try tables.makeFragment(for: key), node: node,
            word: isPacked
              ? slot / function.entriesPerWord : slot * function.range.wordCount,
            shift: isPacked ? slot % function.entriesPerWord * (function.rangeBits ?? 0) : -1,
            bits: function.rangeBits ?? 0, shape: function.range)
        })
    case .sequence(let sequence):
      guard let alphabet = sequence.alphabet else {
        return .pooledSequence(
          sequence.element.wordCount, try create(sequence.element, tables))
      }
      return .sequence(
        sequence,
        keys: try (0..<sequence.maximumLength).map {
          try tables.makeFragment(for: .number($0 + 1))
        }, letters: try alphabet.values.map { try tables.makeFragment(for: $0) })
    }
  }

  func extend(
    _ initial: UInt64, _ words: UnsafePointer<Int64>, _ tables: TypedFingerprintTables,
    _ seqPool: TypedSeqPool?
  ) -> UInt64 {
    switch self {
    case .int: return tables.extendIntScalar(initial, Int32(truncatingIfNeeded: words[0]))
    case .table(let fragments, let shape):
      return tables.extendFragment(initial, fragments[Int(shape.store(words[0]))])
    case .entries(let entries):
      var fp = tables.extendFunctionHeader(initial, Int32(entries.count))
      for entry in entries {
        fp = tables.extendFragment(fp, entry.key)
        if entry.shift < 0 {
          fp = entry.node.extend(fp, words + entry.word, tables, seqPool)
        } else {
          let stored = getTypedShift(words[entry.word], entry.shift, entry.bits)
          fp = withUnsafePointer(to: entry.shape.load(stored)) {
            entry.node.extend(fp, $0, tables, seqPool)
          }
        }
      }
      return fp
    case .set(let fragments):
      let count = (fragments.count + 63) >> 6
      var size = 0
      for word in 0..<count { size += words[word].nonzeroBitCount }
      var fp = tables.extendSetHeader(initial, Int32(size))
      for word in 0..<count {
        var bits = UInt64(bitPattern: words[word])
        while bits != 0 {
          fp = tables.extendFragment(fp, fragments[word << 6 + bits.trailingZeroBitCount])
          bits &= bits - 1
        }
      }
      return fp
    case .sequence(let sequence, let keys, let letters):
      let length = Int(words[0] & 15)
      var fp = tables.extendFunctionHeader(initial, Int32(length))
      for index in 0..<length {
        fp = tables.extendFragment(fp, keys[index])
        let letter = getTypedShift(
          words[0], 4 + index * sequence.elementBits, sequence.elementBits)
        fp = tables.extendFragment(fp, letters[Int(letter)])
      }
      return fp
    case .pooledSequence(let elementWords, let node):
      guard let seqPool else { return initial }
      let handle = Int(words[0])
      let length = seqPool.length(of: handle)
      var fp = tables.extendFunctionHeader(initial, Int32(length))
      for index in 0..<length {
        fp = tables.extendIntScalar(fp, Int32(index + 1))
        fp = seqPool.withElementPointer(
          handle: handle, index: index, elementWordCount: elementWords
        ) { node.extend(fp, $0, tables, seqPool) }
      }
      return fp
    }
  }
}
