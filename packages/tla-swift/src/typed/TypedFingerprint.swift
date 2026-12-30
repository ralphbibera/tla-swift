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
  func extendBool(_ fp: UInt64, _ value: Bool) -> UInt64 {
    extendByte(extendByte(fp, Self.tagBool), value ? 116 : 102)
  }

  @inline(__always)
  func extendIntScalar(_ fp: UInt64, _ value: Int32) -> UInt64 {
    extendInt32(extendByte(fp, Self.tagInt), value)
  }

  @inline(__always)
  func extendStringScalar(_ fp: UInt64, _ units: [UInt8]) -> UInt64 {
    var result = extendInt32(extendByte(fp, Self.tagString), Int32(units.count))
    if !units.isEmpty {
      units.withUnsafeBufferPointer { buffer in
        if let base = buffer.baseAddress {
          result = extendBytes(result, base, buffer.count)
        }
      }
    }
    return result
  }

  @inline(__always)
  func extendModelScalar(_ fp: UInt64, _ rankPlusOne: Int32) -> UInt64 {
    extendInt32(extendByte(fp, Self.tagModel), rankPlusOne)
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

final class TypedStateFingerprinter {
  let tables: TypedFingerprintTables
  let stringFragments: [TypedFPFragment]
  let modelFragments: [TypedFPFragment]
  let boolFragments: (TypedFPFragment, TypedFPFragment)
  let variableLayouts: [TypedFPNode]

  init(tables: TypedFingerprintTables, atoms: TypedAtoms, shapes: [TypedShape], order: [Int]) throws
  {
    self.tables = tables
    boolFragments = (
      tables.makeFragment(for: [0, 102]),
      tables.makeFragment(for: [0, 116])
    )
    stringFragments = try atoms.strings.map { try tables.makeFragment(for: .string($0)) }
    modelFragments = try atoms.models.map { try tables.makeFragment(for: .object($0)) }
    var layouts: [TypedFPNode] = []
    layouts.reserveCapacity(order.count)
    var wordOffsets = [Int](repeating: 0, count: shapes.count)
    var cursor = 0
    for index in shapes.indices {
      wordOffsets[index] = cursor
      cursor += shapes[index].wordCount
    }
    for varIndex in order {
      layouts.append(
        try Self.buildNode(
          shape: shapes[varIndex],
          wordOffset: wordOffsets[varIndex],
          tables: tables,
          atoms: atoms,
          stringFragments: stringFragments,
          modelFragments: modelFragments))
    }
    variableLayouts = layouts
  }

  func fingerprintState(
    _ state: UnsafePointer<Int64>, _ seqPool: TypedSeqPool?
  ) -> UInt64 {
    var fp = tables.seed
    for node in variableLayouts {
      fp = node.extend(fp, state, tables, stringFragments, modelFragments, boolFragments, seqPool)
    }
    return fp
  }

  private static func buildNode(
    shape: TypedShape,
    wordOffset: Int,
    tables: TypedFingerprintTables,
    atoms: TypedAtoms,
    stringFragments: [TypedFPFragment],
    modelFragments: [TypedFPFragment]
  ) throws -> TypedFPNode {
    switch shape {
    case .int:
      return .int(wordOffset)
    case .bool:
      return .bool(wordOffset)
    case .string:
      return .string(wordOffset)
    case .model:
      return .model(wordOffset)
    case .tuple(let elements):
      var nodes: [TypedFPNode] = []
      var offset = wordOffset
      for element in elements {
        nodes.append(
          try buildNode(
            shape: element, wordOffset: offset, tables: tables, atoms: atoms,
            stringFragments: stringFragments, modelFragments: modelFragments))
        offset += element.wordCount
      }
      return .tuple(Int32(elements.count), nodes)
    case .record(let fields):
      var entries: [(TypedFPFragment, TypedFPNode)] = []
      var offset = wordOffset
      for field in fields {
        let nameFrag = try tables.makeFragment(for: .string(TlaString.get(field.name)))
        let valueNode = try buildNode(
          shape: field.shape, wordOffset: offset, tables: tables, atoms: atoms,
          stringFragments: stringFragments, modelFragments: modelFragments)
        entries.append((nameFrag, valueNode))
        offset += field.shape.wordCount
      }
      return .record(Int32(fields.count), entries)
    case .function(let fn):
      let keyFrags = try fn.domainValues.map { try tables.makeFragment(for: $0) }
      if fn.isPacked {
        let rangeNodes: [TypedFPFragment] = try fn.packedRangeValues.map {
          try tables.makeFragment(for: $0)
        }
        return .packedFunction(
          wordOffset: wordOffset,
          bitsPerEntry: fn.bitsPerEntry,
          entryMask: (1 << fn.bitsPerEntry) - 1,
          keyFragments: keyFrags,
          rangeFragments: rangeNodes)
      }
      var entries: [(TypedFPFragment, TypedFPNode)] = []
      var offset = wordOffset
      for index in fn.domainValues.indices {
        let valueNode = try buildNode(
          shape: fn.range, wordOffset: offset, tables: tables, atoms: atoms,
          stringFragments: stringFragments, modelFragments: modelFragments)
        entries.append((keyFrags[index], valueNode))
        offset += fn.range.wordCount
      }
      return .function(Int32(fn.domainValues.count), entries)
    case .bitSet(let setShape):
      let elemFrags = try setShape.values.map { try tables.makeFragment(for: $0) }
      let count = elemFrags.count
      var fullTable: ContiguousArray<TypedFPFragment>? = nil
      if count <= 10 {
        let tableSize = 1 << count
        var table = ContiguousArray<TypedFPFragment>(
          repeating: TypedFPFragment(tableIndex: 0, length: 0, value: 0), count: tableSize)
        var headers: [TypedFPFragment] = []
        headers.reserveCapacity(count + 1)
        for bits in 0...count {
          headers.append(
            tables.makeFragment(for: setHeaderBytes(Int32(bits))))
        }
        var elementOnly = ContiguousArray<TypedFPFragment>(
          repeating: TypedFPFragment(tableIndex: 0, length: 0, value: 0), count: tableSize)
        for mask in 1..<tableSize {
          let highBit = 63 - mask.leadingZeroBitCount
          let prev = mask ^ (1 << highBit)
          if prev == 0 {
            elementOnly[mask] = elemFrags[highBit]
          } else {
            elementOnly[mask] = tables.combineFragments(elementOnly[prev], elemFrags[highBit])
          }
        }
        table[0] = headers[0]
        for mask in 1..<tableSize {
          table[mask] = tables.combineFragments(headers[mask.nonzeroBitCount], elementOnly[mask])
        }
        fullTable = table
      }
      return .bitSet(wordOffset: wordOffset, elementFragments: elemFrags, fullTable: fullTable)
    case .bitSet128(let setShape):
      let elemFrags = try setShape.values.map { try tables.makeFragment(for: $0) }
      return .bitSet128(wordOffset: wordOffset, elementFragments: elemFrags)
    case .smallSeq(let seqShape):
      let elemFrags = try seqShape.alphabetValues.map { try tables.makeFragment(for: $0) }
      var keyFrags: [TypedFPFragment] = []
      keyFrags.reserveCapacity(seqShape.maxPackedLength)
      for idx in 1...seqShape.maxPackedLength {
        keyFrags.append(try tables.makeFragment(for: .number(idx)))
      }
      return .smallSeq(
        wordOffset: wordOffset,
        bitsPerElement: seqShape.bitsPerElement,
        elementMask: (1 << seqShape.bitsPerElement) - 1,
        keyFragments: keyFrags,
        elementFragments: elemFrags)
    case .pooledSeq(let seqShape):
      let elemNode = try buildNode(
        shape: seqShape.elementShape, wordOffset: 0, tables: tables, atoms: atoms,
        stringFragments: stringFragments, modelFragments: modelFragments)
      return .pooledSeq(
        wordOffset: wordOffset, elementWordCount: seqShape.elementShape.wordCount,
        elementNode: elemNode)
    }
  }

  private static func setHeaderBytes(_ count: Int32) -> [UInt8] {
    let bits = UInt32(bitPattern: count)
    return [
      5,
      UInt8(bits & 0xff),
      UInt8((bits >> 8) & 0xff),
      UInt8((bits >> 16) & 0xff),
      UInt8(bits >> 24),
    ]
  }
}

indirect enum TypedFPNode {
  case int(Int)
  case bool(Int)
  case string(Int)
  case model(Int)
  case tuple(Int32, [TypedFPNode])
  case record(Int32, [(TypedFPFragment, TypedFPNode)])
  case function(Int32, [(TypedFPFragment, TypedFPNode)])
  case packedFunction(
    wordOffset: Int,
    bitsPerEntry: Int,
    entryMask: UInt64,
    keyFragments: [TypedFPFragment],
    rangeFragments: [TypedFPFragment])
  case bitSet(
    wordOffset: Int,
    elementFragments: [TypedFPFragment],
    fullTable: ContiguousArray<TypedFPFragment>?)
  case bitSet128(wordOffset: Int, elementFragments: [TypedFPFragment])
  case smallSeq(
    wordOffset: Int,
    bitsPerElement: Int,
    elementMask: UInt64,
    keyFragments: [TypedFPFragment],
    elementFragments: [TypedFPFragment])
  case pooledSeq(wordOffset: Int, elementWordCount: Int, elementNode: TypedFPNode)

  func extend(
    _ initialFP: UInt64,
    _ state: UnsafePointer<Int64>,
    _ tables: TypedFingerprintTables,
    _ stringFragments: [TypedFPFragment],
    _ modelFragments: [TypedFPFragment],
    _ boolFragments: (TypedFPFragment, TypedFPFragment),
    _ seqPool: TypedSeqPool?
  ) -> UInt64 {
    switch self {
    case .int(let offset):
      return tables.extendIntScalar(initialFP, Int32(truncatingIfNeeded: state[offset]))
    case .bool(let offset):
      return tables.extendFragment(
        initialFP, state[offset] != 0 ? boolFragments.1 : boolFragments.0)
    case .string(let offset):
      return tables.extendFragment(initialFP, stringFragments[Int(state[offset])])
    case .model(let offset):
      return tables.extendFragment(initialFP, modelFragments[Int(state[offset])])
    case .tuple(let count, let elements):
      var fp = tables.extendFunctionHeader(initialFP, count)
      for index in 0..<elements.count {
        fp = tables.extendIntScalar(fp, Int32(index + 1))
        fp = elements[index].extend(
          fp, state, tables, stringFragments, modelFragments, boolFragments, seqPool)
      }
      return fp
    case .record(let count, let fields):
      var fp = tables.extendFunctionHeader(initialFP, count)
      for (nameFrag, valueNode) in fields {
        fp = tables.extendFragment(fp, nameFrag)
        fp = valueNode.extend(
          fp, state, tables, stringFragments, modelFragments, boolFragments, seqPool)
      }
      return fp
    case .function(let count, let entries):
      var fp = tables.extendFunctionHeader(initialFP, count)
      for (keyFrag, valueNode) in entries {
        fp = tables.extendFragment(fp, keyFrag)
        fp = valueNode.extend(
          fp, state, tables, stringFragments, modelFragments, boolFragments, seqPool)
      }
      return fp
    case .packedFunction(
      let wordOffset, let bitsPerEntry, let entryMask, let keyFrags, let rangeFrags):
      var fp = tables.extendFunctionHeader(initialFP, Int32(keyFrags.count))
      let packed = UInt64(bitPattern: state[wordOffset])
      for index in 0..<keyFrags.count {
        fp = tables.extendFragment(fp, keyFrags[index])
        let valueIndex = Int((packed >> (index * bitsPerEntry)) & entryMask)
        fp = tables.extendFragment(fp, rangeFrags[valueIndex])
      }
      return fp
    case .bitSet(let wordOffset, let elementFragments, let fullTable):
      let mask = UInt64(bitPattern: state[wordOffset])
      if let fullTable {
        return tables.extendFragment(initialFP, fullTable[Int(mask)])
      }
      var fp = tables.extendSetHeader(initialFP, Int32(mask.nonzeroBitCount))
      var remaining = mask
      while remaining != 0 {
        let bit = remaining.trailingZeroBitCount
        remaining &= remaining - 1
        fp = tables.extendFragment(fp, elementFragments[bit])
      }
      return fp
    case .bitSet128(let wordOffset, let elementFragments):
      let low = UInt64(bitPattern: state[wordOffset])
      let high = UInt64(bitPattern: state[wordOffset + 1])
      var fp = tables.extendSetHeader(initialFP, Int32(low.nonzeroBitCount + high.nonzeroBitCount))
      var remaining = low
      while remaining != 0 {
        let bit = remaining.trailingZeroBitCount
        remaining &= remaining - 1
        fp = tables.extendFragment(fp, elementFragments[bit])
      }
      remaining = high
      while remaining != 0 {
        let bit = remaining.trailingZeroBitCount
        remaining &= remaining - 1
        fp = tables.extendFragment(fp, elementFragments[64 + bit])
      }
      return fp
    case .smallSeq(let wordOffset, let bitsPerElement, let elementMask, let keyFrags, let elemFrags):
      let packed = UInt64(bitPattern: state[wordOffset])
      let length = Int(packed & 0xf)
      var fp = tables.extendFunctionHeader(initialFP, Int32(length))
      for index in 0..<length {
        fp = tables.extendFragment(fp, keyFrags[index])
        let elemID = Int((packed >> (4 + index * bitsPerElement)) & elementMask)
        fp = tables.extendFragment(fp, elemFrags[elemID])
      }
      return fp
    case .pooledSeq(let wordOffset, let elementWordCount, let elementNode):
      guard let seqPool else { return initialFP }
      let handle = Int(state[wordOffset])
      let length = seqPool.length(of: handle)
      var fp = tables.extendFunctionHeader(initialFP, Int32(length))
      for index in 0..<length {
        fp = tables.extendIntScalar(fp, Int32(index + 1))
        fp = seqPool.withElementPointer(
          handle: handle, index: index, elementWordCount: elementWordCount
        ) { ptr in
          elementNode.extend(
            fp, ptr, tables, stringFragments, modelFragments, boolFragments, seqPool)
        }
      }
      return fp
    }
  }
}
