import Foundation

enum TypedOpcode: UInt8 {
  case loadConst
  case loadVar
  case loadNextVar
  case loadReg
  case copyWords
  case addI32
  case subI32
  case mulI32
  case divI32
  case modI32
  case powI32
  case negI32
  case ltI32
  case leI32
  case gtI32
  case geI32
  case eqWord
  case neWord
  case eqWords
  case neWords
  case notBool
  case iffBool
  case impliesBool
  case jump
  case jumpIfFalse
  case jumpIfTrue
  case packedFnGet
  case packedFnSet
  case fnGetScalar
  case fnGetWords
  case fnSetScalar
  case fnSetWords
  case fnConstructInit
  case fnConstructWritePacked
  case fnConstructWriteUnpacked
  case bitSetContainsScalar
  case bitSetContainsElement
  case bitSetLookupScalar
  case bitSetLookupElement
  case bitSetAddBit
  case bitSetRemoveBit
  case bitSetUnion
  case bitSetIntersect
  case bitSetDiff
  case bitSetSubset
  case bitSetCard
  case bitSetIsEmpty
  case bitSetEqual
  case bitSetFieldAt
  case bitSet128ContainsScalar
  case bitSet128ContainsElement
  case bitSet128AddBit
  case bitSet128RemoveBit
  case bitSet128Union
  case bitSet128Intersect
  case bitSet128Diff
  case bitSet128Subset
  case bitSet128Card
  case bitSet128IsEmpty
  case bitSet128Equal
  case bitSet128FieldAt
  case bitSetFromInterval
  case bitSet128FromInterval
  case dynSetBuildScalar
  case dynSetContainsScalar
  case seqLen
  case seqHead
  case seqTail
  case seqAppend
  case seqSubSeq
  case seqConcat
  case seqIndex
  case seqInSet
  case seqEmpty
  case pooledSeqLen
  case pooledSeqHead
  case pooledSeqTail
  case pooledSeqAppend
  case pooledSeqSubSeq
  case pooledSeqConcat
  case pooledSeqIndex
  case pooledSeqInSet
  case loopBitInit
  case loopBitNext
  case loopBit128Init
  case loopBit128Next
  case loopRangeInit
  case loopRangeNext
  case loopConstArrayInit
  case loopConstArrayNext
  case loopDynSetInit
  case loopDynSetNext
  case loopFnDomainInit
  case loopFnDomainNext
  case deopt
}

struct TypedInst {
  let op: TypedOpcode
  let dst: Int32
  let a: Int32
  let b: Int32
  let c: Int32
  let imm: Int64

  @inline(__always)
  init(
    _ op: TypedOpcode, dst: Int32 = 0, a: Int32 = 0, b: Int32 = 0, c: Int32 = 0, imm: Int64 = 0
  ) {
    self.op = op
    self.dst = dst
    self.a = a
    self.b = b
    self.c = c
    self.imm = imm
  }
}

enum TypedStmtKind: UInt8 {
  case nop
  case evalGuard
  case assignVar
  case assignNextVar
  case checkVarEqual
  case checkNextVarEqual
  case unchangedVar
  case copyStateToNext
  case branch
  case ifElse
  case loopBitSet
  case loopBitSet128
  case loopRange
  case loopConstSet
  case loopDynSet
  case emit
}

struct TypedStmt {
  let kind: TypedStmtKind
  let codeStart: Int32
  let codeEnd: Int32
  let reg: Int32
  let auxReg: Int32
  let target: Int32
  let secondary: Int32
  let childAStart: Int32
  let childAEnd: Int32
  let childBStart: Int32
  let childBEnd: Int32
  let imm: Int64

  init(
    _ kind: TypedStmtKind,
    codeStart: Int32 = 0,
    codeEnd: Int32 = 0,
    reg: Int32 = 0,
    auxReg: Int32 = 0,
    target: Int32 = 0,
    secondary: Int32 = 0,
    childAStart: Int32 = 0,
    childAEnd: Int32 = 0,
    childBStart: Int32 = 0,
    childBEnd: Int32 = 0,
    imm: Int64 = 0
  ) {
    self.kind = kind
    self.codeStart = codeStart
    self.codeEnd = codeEnd
    self.reg = reg
    self.auxReg = auxReg
    self.target = target
    self.secondary = secondary
    self.childAStart = childAStart
    self.childAEnd = childAEnd
    self.childBStart = childBStart
    self.childBEnd = childBEnd
    self.imm = imm
  }
}

struct TypedPredicate {
  let codeStart: Int32
  let codeEnd: Int32
  let resultReg: Int32
  let readsVars: UInt64
}

struct TypedFieldColumn {
  let values: ContiguousArray<Int64>
  let presentLo: UInt64
  let presentHi: UInt64
}

struct TypedPackedFnDesc {
  let minScalarKey: Int64
  let keyCount: Int64
  let keyMapMin: Int64
  let keyMapCount: Int64
  let keyMapPtr: UnsafePointer<Int32>?
  let isKeyContiguous: Bool
  let bitsPerEntry: Int
  let entryMask: UInt64
  let rangeMin: Int64
  let rangeCount: Int64
  let isRangeContiguous: Bool
  let valueToPackedMin: Int64
  let valueToPackedCount: Int64
  let valueToPackedPtr: UnsafePointer<Int32>?
  let rangeIDsPtr: UnsafePointer<Int64>?
  let keyWordCount: Int
  let rangeWordCount: Int
  let totalWordCount: Int
  let flatDomainKeysPtr: UnsafePointer<Int64>?
  let fnShapeIndex: Int32
}

struct TypedSetDesc {
  let isScalarDirect: Bool
  let scalarDirectMin: Int64
  let scalarDirectCount: Int64
  let scalarDirectMapPtr: UnsafePointer<Int32>?
  let lookupSlotsPtr: UnsafePointer<Int32>?
  let lookupMask: Int
  let elementHashesPtr: UnsafePointer<UInt64>?
  let perElemShapeIDPtr: UnsafePointer<Int32>?
  let keyOffsetsPtr: UnsafePointer<Int32>?
  let keyLengthsPtr: UnsafePointer<Int32>?
  let flatKeysPtr: UnsafePointer<Int64>?
}

struct TypedSeqDesc {
  let bitsPerElement: Int
  let maxPackedLength: Int
  let elementMask: UInt64
  let alphabetMin: Int64
  let alphabetCount: Int64
  let isContiguous: Bool
  let lookupCount: Int64
  let lookupPtr: UnsafePointer<Int32>?
  let idsPtr: UnsafePointer<Int64>?
}

struct TypedConstArrayDesc {
  let ptr: UnsafePointer<Int64>?
  let count: Int
}

struct TypedFieldColDesc {
  let ptr: UnsafePointer<Int64>?
  let count: Int
  let presentLo: UInt64
  let presentHi: UInt64
}

final class TypedRuntimeTables: @unchecked Sendable {
  // Immutable raw flat buffers freed in deinit; zero ARC traffic in the hot VM loop.
  let codePtr: UnsafePointer<TypedInst>
  let codeCount: Int
  let stmtsPtr: UnsafePointer<TypedStmt>
  let stmtsCount: Int
  let varOffsetsPtr: UnsafePointer<Int>
  let varOffsetsCount: Int
  let fnDescsPtr: UnsafePointer<TypedPackedFnDesc>?
  let fnDescsCount: Int
  let setDescsPtr: UnsafePointer<TypedSetDesc>?
  let setDescsCount: Int
  let seqDescsPtr: UnsafePointer<TypedSeqDesc>?
  let seqDescsCount: Int
  let constArraysPtr: UnsafePointer<TypedConstArrayDesc>?
  let constArraysCount: Int
  let fieldColsPtr: UnsafePointer<TypedFieldColDesc>?
  let fieldColsCount: Int
  let totalWords: Int
  private var ownedI32: [(UnsafeMutablePointer<Int32>, Int)] = []
  private var ownedI64: [(UnsafeMutablePointer<Int64>, Int)] = []
  private var ownedU64: [(UnsafeMutablePointer<UInt64>, Int)] = []

  init(
    layout: TypedLayout,
    code: ContiguousArray<TypedInst>,
    stmts: ContiguousArray<TypedStmt>,
    constArrays: [[Int64]],
    fieldColumns: [TypedFieldColumn]
  ) {
    totalWords = layout.totalWords
    codeCount = code.count
    let codeBuf = UnsafeMutablePointer<TypedInst>.allocate(capacity: max(code.count, 1))
    for i in 0..<code.count { codeBuf.advanced(by: i).initialize(to: code[i]) }
    if code.isEmpty { codeBuf.initialize(to: TypedInst(.deopt)) }
    codePtr = UnsafePointer(codeBuf)

    stmtsCount = stmts.count
    let stmtsBuf = UnsafeMutablePointer<TypedStmt>.allocate(capacity: max(stmts.count, 1))
    for i in 0..<stmts.count { stmtsBuf.advanced(by: i).initialize(to: stmts[i]) }
    if stmts.isEmpty { stmtsBuf.initialize(to: TypedStmt(.nop)) }
    stmtsPtr = UnsafePointer(stmtsBuf)

    varOffsetsCount = layout.wordOffsets.count
    let offBuf = UnsafeMutablePointer<Int>.allocate(capacity: max(layout.wordOffsets.count, 1))
    for i in 0..<layout.wordOffsets.count {
      offBuf.advanced(by: i).initialize(to: layout.wordOffsets[i])
    }
    if layout.wordOffsets.isEmpty { offBuf.initialize(to: 0) }
    varOffsetsPtr = UnsafePointer(offBuf)

    var ownedI32Local: [(UnsafeMutablePointer<Int32>, Int)] = []
    var ownedI64Local: [(UnsafeMutablePointer<Int64>, Int)] = []
    var ownedU64Local: [(UnsafeMutablePointer<UInt64>, Int)] = []

    func copyI32(_ arr: ContiguousArray<Int32>) -> UnsafePointer<Int32>? {
      if arr.isEmpty { return nil }
      let p = UnsafeMutablePointer<Int32>.allocate(capacity: arr.count)
      for i in 0..<arr.count { p[i] = arr[i] }
      ownedI32Local.append((p, arr.count))
      return UnsafePointer(p)
    }
    func copyI64(_ arr: ContiguousArray<Int64>) -> UnsafePointer<Int64>? {
      if arr.isEmpty { return nil }
      let p = UnsafeMutablePointer<Int64>.allocate(capacity: arr.count)
      for i in 0..<arr.count { p[i] = arr[i] }
      ownedI64Local.append((p, arr.count))
      return UnsafePointer(p)
    }
    func copyI64Arr(_ arr: [Int64]) -> UnsafePointer<Int64>? {
      if arr.isEmpty { return nil }
      let p = UnsafeMutablePointer<Int64>.allocate(capacity: arr.count)
      for i in 0..<arr.count { p[i] = arr[i] }
      ownedI64Local.append((p, arr.count))
      return UnsafePointer(p)
    }
    func copyU64(_ arr: ContiguousArray<UInt64>) -> UnsafePointer<UInt64>? {
      if arr.isEmpty { return nil }
      let p = UnsafeMutablePointer<UInt64>.allocate(capacity: arr.count)
      for i in 0..<arr.count { p[i] = arr[i] }
      ownedU64Local.append((p, arr.count))
      return UnsafePointer(p)
    }

    fnDescsCount = layout.fnShapes.count
    if layout.fnShapes.isEmpty {
      fnDescsPtr = nil
    } else {
      let buf = UnsafeMutablePointer<TypedPackedFnDesc>.allocate(capacity: layout.fnShapes.count)
      for (i, fn) in layout.fnShapes.enumerated() {
        buf.advanced(by: i).initialize(
          to: TypedPackedFnDesc(
            minScalarKey: fn.minScalarKey,
            keyCount: Int64(fn.domainKeys.count),
            keyMapMin: fn.keyMapMin,
            keyMapCount: Int64(fn.keyMap.count),
            keyMapPtr: copyI32(fn.keyMap),
            isKeyContiguous: fn.isScalarDomainContiguous,
            bitsPerEntry: fn.bitsPerEntry,
            entryMask: fn.bitsPerEntry > 0 ? (UInt64(1) << fn.bitsPerEntry) - 1 : 0,
            rangeMin: fn.packedMinInt,
            rangeCount: Int64(fn.packedRangeIDs.count),
            isRangeContiguous: fn.packedIsContiguousInt,
            valueToPackedMin: fn.valueToPackedMin,
            valueToPackedCount: Int64(fn.valueToPacked.count),
            valueToPackedPtr: copyI32(fn.valueToPacked),
            rangeIDsPtr: copyI64Arr(fn.packedRangeIDs),
            keyWordCount: fn.keyWordCount,
            rangeWordCount: fn.range.wordCount,
            totalWordCount: fn.wordCount,
            flatDomainKeysPtr: copyI64(fn.flatDomainKeys),
            fnShapeIndex: Int32(i)))
      }
      fnDescsPtr = UnsafePointer(buf)
    }

    setDescsCount = layout.setShapes.count
    if layout.setShapes.isEmpty {
      setDescsPtr = nil
    } else {
      let buf = UnsafeMutablePointer<TypedSetDesc>.allocate(capacity: layout.setShapes.count)
      for (i, s) in layout.setShapes.enumerated() {
        buf.advanced(by: i).initialize(
          to: TypedSetDesc(
            isScalarDirect: s.isScalarDirect,
            scalarDirectMin: s.scalarDirectMin,
            scalarDirectCount: Int64(s.scalarDirectMap.count),
            scalarDirectMapPtr: copyI32(s.scalarDirectMap),
            lookupSlotsPtr: copyI32(s.lookupSlots),
            lookupMask: s.lookupMask,
            elementHashesPtr: copyU64(s.elementHashes),
            perElemShapeIDPtr: copyI32(s.perElementShapeID),
            keyOffsetsPtr: copyI32(s.keyOffsets),
            keyLengthsPtr: copyI32(s.keyLengths),
            flatKeysPtr: copyI64(s.flatKeys)))
      }
      setDescsPtr = UnsafePointer(buf)
    }

    seqDescsCount = layout.seqShapes.count
    if layout.seqShapes.isEmpty {
      seqDescsPtr = nil
    } else {
      let buf = UnsafeMutablePointer<TypedSeqDesc>.allocate(capacity: layout.seqShapes.count)
      for (i, s) in layout.seqShapes.enumerated() {
        buf.advanced(by: i).initialize(
          to: TypedSeqDesc(
            bitsPerElement: s.bitsPerElement,
            maxPackedLength: s.maxPackedLength,
            elementMask: s.bitsPerElement > 0 ? (UInt64(1) << s.bitsPerElement) - 1 : 0,
            alphabetMin: s.alphabetMin,
            alphabetCount: Int64(s.alphabetIDs.count),
            isContiguous: s.alphabetIsContiguous,
            lookupCount: Int64(s.alphabetLookup.count),
            lookupPtr: copyI32(s.alphabetLookup),
            idsPtr: copyI64Arr(s.alphabetIDs)))
      }
      seqDescsPtr = UnsafePointer(buf)
    }

    constArraysCount = constArrays.count
    if constArrays.isEmpty {
      constArraysPtr = nil
    } else {
      let buf = UnsafeMutablePointer<TypedConstArrayDesc>.allocate(capacity: constArrays.count)
      for (i, arr) in constArrays.enumerated() {
        buf.advanced(by: i).initialize(
          to: TypedConstArrayDesc(ptr: copyI64Arr(arr), count: arr.count))
      }
      constArraysPtr = UnsafePointer(buf)
    }

    fieldColsCount = fieldColumns.count
    if fieldColumns.isEmpty {
      fieldColsPtr = nil
    } else {
      let buf = UnsafeMutablePointer<TypedFieldColDesc>.allocate(capacity: fieldColumns.count)
      for (i, col) in fieldColumns.enumerated() {
        buf.advanced(by: i).initialize(
          to: TypedFieldColDesc(
            ptr: copyI64(col.values), count: col.values.count,
            presentLo: col.presentLo, presentHi: col.presentHi))
      }
      fieldColsPtr = UnsafePointer(buf)
    }

    ownedI32 = ownedI32Local
    ownedI64 = ownedI64Local
    ownedU64 = ownedU64Local
  }

  deinit {
    UnsafeMutablePointer(mutating: codePtr).deinitialize(count: max(codeCount, 1))
    UnsafeMutablePointer(mutating: codePtr).deallocate()
    UnsafeMutablePointer(mutating: stmtsPtr).deinitialize(count: max(stmtsCount, 1))
    UnsafeMutablePointer(mutating: stmtsPtr).deallocate()
    UnsafeMutablePointer(mutating: varOffsetsPtr).deinitialize(count: max(varOffsetsCount, 1))
    UnsafeMutablePointer(mutating: varOffsetsPtr).deallocate()
    if let p = fnDescsPtr {
      UnsafeMutablePointer(mutating: p).deinitialize(count: fnDescsCount)
      UnsafeMutablePointer(mutating: p).deallocate()
    }
    if let p = setDescsPtr {
      UnsafeMutablePointer(mutating: p).deinitialize(count: setDescsCount)
      UnsafeMutablePointer(mutating: p).deallocate()
    }
    if let p = seqDescsPtr {
      UnsafeMutablePointer(mutating: p).deinitialize(count: seqDescsCount)
      UnsafeMutablePointer(mutating: p).deallocate()
    }
    if let p = constArraysPtr {
      UnsafeMutablePointer(mutating: p).deinitialize(count: constArraysCount)
      UnsafeMutablePointer(mutating: p).deallocate()
    }
    if let p = fieldColsPtr {
      UnsafeMutablePointer(mutating: p).deinitialize(count: fieldColsCount)
      UnsafeMutablePointer(mutating: p).deallocate()
    }
    for (p, n) in ownedI32 {
      p.deinitialize(count: n)
      p.deallocate()
    }
    for (p, n) in ownedI64 {
      p.deinitialize(count: n)
      p.deallocate()
    }
    for (p, n) in ownedU64 {
      p.deinitialize(count: n)
      p.deallocate()
    }
  }
}

struct TypedProgram {
  let layout: TypedLayout
  let tables: TypedRuntimeTables
  let code: ContiguousArray<TypedInst>
  let stmts: ContiguousArray<TypedStmt>
  let initStart: Int32
  let initEnd: Int32
  let nextStart: Int32
  let nextEnd: Int32
  let invariants: [TypedPredicate]
  let invariantNames: [String]
  let constraints: [TypedPredicate]
  let constArrays: [[Int64]]
  let constWordTables: [ContiguousArray<Int64>]
  let fieldColumns: [TypedFieldColumn]
  let registerCount: Int
  let isDeadlockChecked: Bool
  let usesSeqPool: Bool
  let constElemShapeIDs: [Int32]
}

enum TypedEmitStatus {
  case ok
  case stop
  case deopt
}

protocol TypedSuccessorSink {
  mutating func emit(
    state: UnsafePointer<Int64>,
    next: UnsafePointer<Int64>,
    modifiedVars: UInt64
  ) -> TypedEmitStatus
}

final class TypedVMState {
  let regs: UnsafeMutablePointer<Int64>
  let registerCount: Int
  let seqPool: TypedSeqPool?
  let tmpBuffer: UnsafeMutablePointer<Int64>
  let tmpCapacity: Int

  init(registerCount: Int, seqPool: TypedSeqPool?, tmpCapacity: Int = 256) {
    self.registerCount = max(registerCount, 1)
    regs = .allocate(capacity: self.registerCount)
    regs.initialize(repeating: 0, count: self.registerCount)
    self.seqPool = seqPool
    self.tmpCapacity = max(tmpCapacity, 16)
    tmpBuffer = .allocate(capacity: self.tmpCapacity)
    tmpBuffer.initialize(repeating: 0, count: self.tmpCapacity)
  }

  deinit {
    regs.deinitialize(count: registerCount)
    regs.deallocate()
    tmpBuffer.deinitialize(count: tmpCapacity)
    tmpBuffer.deallocate()
  }
}

private let tlcIntMin: Int64 = -2_147_483_648
private let tlcIntMax: Int64 = 2_147_483_647

@inline(__always)
private func fastKeyIndex(_ fn: TypedPackedFnDesc, _ scalarKey: Int64, _ layout: TypedLayout)
  -> Int32
{
  if fn.isKeyContiguous {
    let delta = scalarKey - fn.minScalarKey
    return delta >= 0 && delta < fn.keyCount ? Int32(delta) : -1
  }
  if let mapPtr = fn.keyMapPtr {
    let delta = scalarKey - fn.keyMapMin
    return delta >= 0 && delta < fn.keyMapCount ? mapPtr[Int(delta)] : -1
  }
  return layout.fnShapes[Int(fn.fnShapeIndex)].keyIndex(scalarKey: scalarKey)
}

@inline(__always)
private func fastPackScalar(_ fn: TypedPackedFnDesc, _ raw: Int64) -> Int64 {
  if fn.isRangeContiguous {
    let delta = raw - fn.rangeMin
    return delta >= 0 && delta < fn.rangeCount ? delta : -1
  }
  if let mapPtr = fn.valueToPackedPtr {
    let delta = raw - fn.valueToPackedMin
    return delta >= 0 && delta < fn.valueToPackedCount ? Int64(mapPtr[Int(delta)]) : -1
  }
  guard let ids = fn.rangeIDsPtr else { return -1 }
  let count = Int(fn.rangeCount)
  var i = 0
  while i < count {
    if ids[i] == raw { return Int64(i) }
    i += 1
  }
  return -1
}

@inline(__always)
private func fastUnpackScalar(_ fn: TypedPackedFnDesc, _ slot: Int64) -> Int64 {
  if fn.isRangeContiguous { return fn.rangeMin + slot }
  return fn.rangeIDsPtr?[Int(slot)] ?? 0
}

@inline(__always)
private func fastLookupScalar(_ s: TypedSetDesc, _ word: Int64) -> Int32 {
  if s.isScalarDirect, let mapPtr = s.scalarDirectMapPtr {
    let delta = word - s.scalarDirectMin
    return delta >= 0 && delta < s.scalarDirectCount ? mapPtr[Int(delta)] : -1
  }
  var single = word
  return withUnsafePointer(to: &single) { ptr in
    fastLookupElement(s, shapeID: 0, words: ptr, count: 1)
  }
}

@inline(__always)
private func fastLookupElement(
  _ s: TypedSetDesc, shapeID: Int32, words: UnsafePointer<Int64>, count: Int
) -> Int32 {
  guard let slots = s.lookupSlotsPtr, let hashes = s.elementHashesPtr,
    let shapeIDs = s.perElemShapeIDPtr, let offsets = s.keyOffsetsPtr,
    let lengths = s.keyLengthsPtr, let flatKeys = s.flatKeysPtr
  else { return -1 }
  var h: UInt64 =
    0x9e37_79b9_7f4a_7c15 ^ UInt64(bitPattern: Int64(shapeID)) &* 0xbf58_476d_1ce4_e5b9
  var i = 0
  while i < count {
    h ^= UInt64(bitPattern: words[i]) &+ 0x9e37_79b9_7f4a_7c15 &+ (h << 6) &+ (h >> 2)
    i += 1
  }
  h ^= h >> 30
  h &*= 0xbf58_476d_1ce4_e5b9
  h ^= h >> 27
  var slot = Int(truncatingIfNeeded: h) & s.lookupMask
  while true {
    let stored = slots[slot]
    if stored == 0 { return -1 }
    let idx = Int(stored - 1)
    if hashes[idx] == h && shapeIDs[idx] == shapeID && Int(lengths[idx]) == count {
      let start = Int(offsets[idx])
      var matched = true
      var k = 0
      while k < count {
        if flatKeys[start + k] != words[k] {
          matched = false
          break
        }
        k += 1
      }
      if matched { return Int32(idx) }
    }
    slot = (slot + 1) & s.lookupMask
  }
}

@inline(__always)
private func fastSeqPack(_ s: TypedSeqDesc, _ raw: Int64) -> Int64 {
  if s.isContiguous {
    let delta = raw - s.alphabetMin
    return delta >= 0 && delta < s.alphabetCount ? delta : -1
  }
  if let lookup = s.lookupPtr {
    let delta = raw - s.alphabetMin
    return delta >= 0 && delta < s.lookupCount ? Int64(lookup[Int(delta)]) : -1
  }
  guard let ids = s.idsPtr else { return -1 }
  let count = Int(s.alphabetCount)
  var i = 0
  while i < count {
    if ids[i] == raw { return Int64(i) }
    i += 1
  }
  return -1
}

@inline(__always)
private func fastSeqUnpack(_ s: TypedSeqDesc, _ packedID: Int64) -> Int64 {
  if s.isContiguous { return s.alphabetMin + packedID }
  return s.idsPtr?[Int(packedID)] ?? 0
}

@inline(__always)
func evalTypedCode(
  _ program: TypedProgram,
  _ start: Int32,
  _ end: Int32,
  _ state: UnsafePointer<Int64>,
  _ next: UnsafePointer<Int64>,
  _ vm: TypedVMState
) -> Bool {
  let tables = program.tables
  let codePtr = tables.codePtr
  let varOffsets = tables.varOffsetsPtr
  let fnDescs = tables.fnDescsPtr
  let setDescs = tables.setDescsPtr
  let seqDescs = tables.seqDescsPtr
  let constArrays = tables.constArraysPtr
  let fieldCols = tables.fieldColsPtr
  let regs = vm.regs
  let seqPool = vm.seqPool
  var pc = Int(start)
  let limit = Int(end)
  while pc < limit {
    let inst = codePtr[pc]
    let dst = Int(inst.dst)
    let a = Int(inst.a)
    let b = Int(inst.b)
    let c = Int(inst.c)
    switch inst.op {
    case .loadConst:
      regs[dst] = inst.imm
    case .loadVar:
      let offset = varOffsets[a]
      if b == 1 {
        regs[dst] = state[offset]
      } else {
        regs.advanced(by: dst).update(from: state.advanced(by: offset), count: b)
      }
    case .loadNextVar:
      let offset = varOffsets[a]
      if b == 1 {
        regs[dst] = next[offset]
      } else {
        regs.advanced(by: dst).update(from: next.advanced(by: offset), count: b)
      }
    case .loadReg:
      regs[dst] = regs[a]
    case .copyWords:
      regs.advanced(by: dst).update(from: regs.advanced(by: a), count: c)
    case .addI32:
      let sum = regs[a] &+ regs[b]
      if sum < tlcIntMin || sum > tlcIntMax { return false }
      regs[dst] = sum
    case .subI32:
      let diff = regs[a] &- regs[b]
      if diff < tlcIntMin || diff > tlcIntMax { return false }
      regs[dst] = diff
    case .mulI32:
      let (prod, overflow) = regs[a].multipliedReportingOverflow(by: regs[b])
      if overflow || prod < tlcIntMin || prod > tlcIntMax { return false }
      regs[dst] = prod
    case .divI32:
      let left = regs[a]
      let right = regs[b]
      if right == 0 || (left == tlcIntMin && right == -1) { return false }
      var q = left / right
      if (left < 0) != (right < 0) && left % right != 0 { q -= 1 }
      if q < tlcIntMin || q > tlcIntMax { return false }
      regs[dst] = q
    case .modI32:
      let left = regs[a]
      let right = regs[b]
      if right <= 0 { return false }
      regs[dst] = ((left % right) + right) % right
    case .powI32:
      let base = regs[a]
      let exp = regs[b]
      if exp < 0 || (base == 0 && exp == 0) { return false }
      var result: Int64 = 1
      if base == 0 {
        result = 0
      } else if base == 1 {
        result = 1
      } else if base == -1 {
        result = (exp & 1) == 0 ? 1 : -1
      } else {
        for _ in 0..<exp {
          let (prod, overflow) = result.multipliedReportingOverflow(by: base)
          if overflow || prod < tlcIntMin || prod > tlcIntMax { return false }
          result = prod
        }
      }
      regs[dst] = result
    case .negI32:
      let val = regs[a]
      if val == tlcIntMin { return false }
      regs[dst] = -val
    case .ltI32:
      regs[dst] = regs[a] < regs[b] ? 1 : 0
    case .leI32:
      regs[dst] = regs[a] <= regs[b] ? 1 : 0
    case .gtI32:
      regs[dst] = regs[a] > regs[b] ? 1 : 0
    case .geI32:
      regs[dst] = regs[a] >= regs[b] ? 1 : 0
    case .eqWord:
      regs[dst] = regs[a] == regs[b] ? 1 : 0
    case .neWord:
      regs[dst] = regs[a] != regs[b] ? 1 : 0
    case .eqWords:
      var same: Int64 = 1
      var i = 0
      while i < c {
        if regs[a + i] != regs[b + i] {
          same = 0
          break
        }
        i += 1
      }
      regs[dst] = same
    case .neWords:
      var same: Int64 = 1
      var i = 0
      while i < c {
        if regs[a + i] != regs[b + i] {
          same = 0
          break
        }
        i += 1
      }
      regs[dst] = same ^ 1
    case .notBool:
      regs[dst] = regs[a] == 0 ? 1 : 0
    case .iffBool:
      regs[dst] = (regs[a] != 0) == (regs[b] != 0) ? 1 : 0
    case .impliesBool:
      regs[dst] = regs[a] == 0 || regs[b] != 0 ? 1 : 0
    case .jump:
      pc = Int(inst.imm)
      continue
    case .jumpIfFalse:
      if regs[a] == 0 {
        pc = Int(inst.imm)
        continue
      }
    case .jumpIfTrue:
      if regs[a] != 0 {
        pc = Int(inst.imm)
        continue
      }
    case .packedFnGet:
      guard let fnPtr = fnDescs else { return false }
      let fn = fnPtr[c]
      let keyIdx = fastKeyIndex(fn, regs[b], program.layout)
      if keyIdx < 0 { return false }
      let packed = UInt64(bitPattern: regs[a])
      let slot = Int64((packed >> (Int(keyIdx) * fn.bitsPerEntry)) & fn.entryMask)
      regs[dst] = fastUnpackScalar(fn, slot)
    case .packedFnSet:
      guard let fnPtr = fnDescs else { return false }
      let fn = fnPtr[Int(inst.imm)]
      let keyIdx = fastKeyIndex(fn, regs[b], program.layout)
      if keyIdx < 0 { return false }
      let packedVal = fastPackScalar(fn, regs[c])
      if packedVal < 0 { return false }
      let shift = Int(keyIdx) * fn.bitsPerEntry
      let mask = fn.entryMask << shift
      let updated = (UInt64(bitPattern: regs[a]) & ~mask) | (UInt64(packedVal) << shift)
      regs[dst] = Int64(bitPattern: updated)
    case .fnGetScalar:
      guard let fnPtr = fnDescs else { return false }
      let fn = fnPtr[c]
      let keyIdx = fastKeyIndex(fn, regs[b], program.layout)
      if keyIdx < 0 { return false }
      let stride = fn.rangeWordCount
      let src = a + Int(keyIdx) * stride
      if stride == 1 {
        regs[dst] = regs[src]
      } else {
        regs.advanced(by: dst).update(from: regs.advanced(by: src), count: stride)
      }
    case .fnGetWords:
      guard let fnPtr = fnDescs, let keyBase = fnPtr[c].flatDomainKeysPtr else { return false }
      let fn = fnPtr[c]
      let kw = fn.keyWordCount
      let count = Int(fn.keyCount)
      let needle = regs.advanced(by: b)
      var foundIdx: Int32 = -1
      var idx = 0
      while idx < count {
        let start = idx * kw
        var matched = true
        var w = 0
        while w < kw {
          if keyBase[start + w] != needle[w] {
            matched = false
            break
          }
          w += 1
        }
        if matched {
          foundIdx = Int32(idx)
          break
        }
        idx += 1
      }
      if foundIdx < 0 { return false }
      let stride = fn.rangeWordCount
      let src = a + Int(foundIdx) * stride
      regs.advanced(by: dst).update(from: regs.advanced(by: src), count: stride)
    case .fnSetScalar:
      guard let fnPtr = fnDescs else { return false }
      let fn = fnPtr[Int(inst.imm)]
      let keyIdx = fastKeyIndex(fn, regs[b], program.layout)
      if keyIdx < 0 { return false }
      let total = fn.totalWordCount
      let stride = fn.rangeWordCount
      if dst != a {
        regs.advanced(by: dst).update(from: regs.advanced(by: a), count: total)
      }
      let target = dst + Int(keyIdx) * stride
      if stride == 1 {
        regs[target] = regs[c]
      } else {
        regs.advanced(by: target).update(from: regs.advanced(by: c), count: stride)
      }
    case .fnSetWords:
      guard let fnPtr = fnDescs, let keyBase = fnPtr[Int(inst.imm)].flatDomainKeysPtr else {
        return false
      }
      let fn = fnPtr[Int(inst.imm)]
      let kw = fn.keyWordCount
      let count = Int(fn.keyCount)
      let needle = regs.advanced(by: b)
      var foundIdx: Int32 = -1
      var idx = 0
      while idx < count {
        let start = idx * kw
        var matched = true
        var w = 0
        while w < kw {
          if keyBase[start + w] != needle[w] {
            matched = false
            break
          }
          w += 1
        }
        if matched {
          foundIdx = Int32(idx)
          break
        }
        idx += 1
      }
      if foundIdx < 0 { return false }
      let total = fn.totalWordCount
      let stride = fn.rangeWordCount
      if dst != a {
        regs.advanced(by: dst).update(from: regs.advanced(by: a), count: total)
      }
      let target = dst + Int(foundIdx) * stride
      regs.advanced(by: target).update(from: regs.advanced(by: c), count: stride)
    case .fnConstructInit:
      regs[dst] = 0
    case .fnConstructWritePacked:
      guard let fnPtr = fnDescs else { return false }
      let fn = fnPtr[c]
      let packedVal = fastPackScalar(fn, regs[b])
      if packedVal < 0 { return false }
      let slot = Int(regs[a])
      let updated = UInt64(bitPattern: regs[dst]) | (UInt64(packedVal) << (slot * fn.bitsPerEntry))
      regs[dst] = Int64(bitPattern: updated)
    case .fnConstructWriteUnpacked:
      let stride = Int(inst.imm)
      let slot = Int(regs[a])
      regs.advanced(by: dst + slot * stride).update(from: regs.advanced(by: b), count: stride)
    case .bitSetContainsScalar:
      guard let sets = setDescs else { return false }
      let bit = fastLookupScalar(sets[c], regs[a])
      if bit < 0 {
        regs[dst] = 0
      } else {
        regs[dst] = ((UInt64(bitPattern: regs[b]) >> Int(bit)) & 1) != 0 ? 1 : 0
      }
    case .bitSetContainsElement:
      let bit = regs[a]
      if bit < 0 || bit >= 64 {
        regs[dst] = 0
      } else {
        regs[dst] = ((UInt64(bitPattern: regs[b]) >> Int(bit)) & 1) != 0 ? 1 : 0
      }
    case .bitSetLookupScalar:
      guard let sets = setDescs else { return false }
      let bit = fastLookupScalar(sets[c], regs[a])
      if bit < 0 { return false }
      regs[dst] = Int64(bit)
    case .bitSetLookupElement:
      guard let sets = setDescs else { return false }
      let bit = fastLookupElement(
        sets[c], shapeID: Int32(inst.imm), words: regs.advanced(by: a), count: b)
      if bit < 0 { return false }
      regs[dst] = Int64(bit)
    case .bitSetAddBit:
      let bit = regs[b]
      if bit < 0 || bit >= 64 { return false }
      regs[dst] = Int64(bitPattern: UInt64(bitPattern: regs[a]) | (UInt64(1) << Int(bit)))
    case .bitSetRemoveBit:
      let bit = regs[b]
      if bit < 0 {
        regs[dst] = regs[a]
      } else if bit >= 64 {
        return false
      } else {
        regs[dst] = Int64(bitPattern: UInt64(bitPattern: regs[a]) & ~(UInt64(1) << Int(bit)))
      }
    case .bitSetUnion:
      regs[dst] = regs[a] | regs[b]
    case .bitSetIntersect:
      regs[dst] = regs[a] & regs[b]
    case .bitSetDiff:
      regs[dst] = regs[a] & ~regs[b]
    case .bitSetSubset:
      regs[dst] = (regs[a] & ~regs[b]) == 0 ? 1 : 0
    case .bitSetCard:
      regs[dst] = Int64(UInt64(bitPattern: regs[a]).nonzeroBitCount)
    case .bitSetIsEmpty:
      regs[dst] = regs[a] == 0 ? 1 : 0
    case .bitSetEqual:
      regs[dst] = regs[a] == regs[b] ? 1 : 0
    case .bitSetFieldAt:
      guard let cols = fieldCols else { return false }
      let col = cols[c]
      let idx = Int(regs[a])
      if idx < 0 || idx >= col.count { return false }
      let present =
        idx < 64
        ? ((col.presentLo >> idx) & 1) != 0
        : ((col.presentHi >> (idx - 64)) & 1) != 0
      if !present { return false }
      regs[dst] = col.ptr?[idx] ?? 0
    case .bitSet128ContainsScalar:
      guard let sets = setDescs else { return false }
      let bit = fastLookupScalar(sets[c], regs[a])
      if bit < 0 {
        regs[dst] = 0
      } else if bit < 64 {
        regs[dst] = ((UInt64(bitPattern: regs[b]) >> Int(bit)) & 1) != 0 ? 1 : 0
      } else {
        regs[dst] = ((UInt64(bitPattern: regs[b + 1]) >> Int(bit - 64)) & 1) != 0 ? 1 : 0
      }
    case .bitSet128ContainsElement:
      let bit = regs[a]
      if bit < 0 || bit >= 128 {
        regs[dst] = 0
      } else if bit < 64 {
        regs[dst] = ((UInt64(bitPattern: regs[b]) >> Int(bit)) & 1) != 0 ? 1 : 0
      } else {
        regs[dst] = ((UInt64(bitPattern: regs[b + 1]) >> Int(bit - 64)) & 1) != 0 ? 1 : 0
      }
    case .bitSet128AddBit:
      let bit = regs[b]
      if bit < 0 || bit >= 128 { return false }
      if bit < 64 {
        regs[dst] = Int64(bitPattern: UInt64(bitPattern: regs[a]) | (UInt64(1) << Int(bit)))
        regs[dst + 1] = regs[a + 1]
      } else {
        regs[dst] = regs[a]
        regs[dst + 1] = Int64(
          bitPattern: UInt64(bitPattern: regs[a + 1]) | (UInt64(1) << Int(bit - 64)))
      }
    case .bitSet128RemoveBit:
      let bit = regs[b]
      if bit < 0 {
        regs[dst] = regs[a]
        regs[dst + 1] = regs[a + 1]
      } else if bit < 64 {
        regs[dst] = Int64(bitPattern: UInt64(bitPattern: regs[a]) & ~(UInt64(1) << Int(bit)))
        regs[dst + 1] = regs[a + 1]
      } else if bit < 128 {
        regs[dst] = regs[a]
        regs[dst + 1] = Int64(
          bitPattern: UInt64(bitPattern: regs[a + 1]) & ~(UInt64(1) << Int(bit - 64)))
      } else {
        return false
      }
    case .bitSet128Union:
      regs[dst] = regs[a] | regs[b]
      regs[dst + 1] = regs[a + 1] | regs[b + 1]
    case .bitSet128Intersect:
      regs[dst] = regs[a] & regs[b]
      regs[dst + 1] = regs[a + 1] & regs[b + 1]
    case .bitSet128Diff:
      regs[dst] = regs[a] & ~regs[b]
      regs[dst + 1] = regs[a + 1] & ~regs[b + 1]
    case .bitSet128Subset:
      regs[dst] = (regs[a] & ~regs[b]) == 0 && (regs[a + 1] & ~regs[b + 1]) == 0 ? 1 : 0
    case .bitSet128Card:
      regs[dst] = Int64(
        UInt64(bitPattern: regs[a]).nonzeroBitCount
          + UInt64(bitPattern: regs[a + 1]).nonzeroBitCount)
    case .bitSet128IsEmpty:
      regs[dst] = regs[a] == 0 && regs[a + 1] == 0 ? 1 : 0
    case .bitSet128Equal:
      regs[dst] = regs[a] == regs[b] && regs[a + 1] == regs[b + 1] ? 1 : 0
    case .bitSet128FieldAt:
      guard let cols = fieldCols else { return false }
      let col = cols[c]
      let idx = Int(regs[a])
      if idx < 0 || idx >= col.count { return false }
      let present =
        idx < 64
        ? ((col.presentLo >> idx) & 1) != 0
        : ((col.presentHi >> (idx - 64)) & 1) != 0
      if !present { return false }
      regs[dst] = col.ptr?[idx] ?? 0
    case .bitSetFromInterval:
      guard let sets = setDescs else { return false }
      let setDesc = sets[c]
      let low = regs[a]
      let high = regs[b]
      var mask: UInt64 = 0
      if low <= high {
        if high - low > 128 { return false }
        var current = low
        while current <= high {
          let bit = fastLookupScalar(setDesc, current)
          if bit < 0 || bit >= 64 { return false }
          mask |= UInt64(1) << Int(bit)
          current += 1
        }
      }
      regs[dst] = Int64(bitPattern: mask)
    case .bitSet128FromInterval:
      guard let sets = setDescs else { return false }
      let setDesc = sets[c]
      let low = regs[a]
      let high = regs[b]
      var lo: UInt64 = 0
      var hi: UInt64 = 0
      if low <= high {
        if high - low > 128 { return false }
        var current = low
        while current <= high {
          let bit = fastLookupScalar(setDesc, current)
          if bit < 0 || bit >= 128 { return false }
          if bit < 64 {
            lo |= UInt64(1) << Int(bit)
          } else {
            hi |= UInt64(1) << Int(bit - 64)
          }
          current += 1
        }
      }
      regs[dst] = Int64(bitPattern: lo)
      regs[dst + 1] = Int64(bitPattern: hi)
    case .dynSetBuildScalar:
      let count = b
      var writeCount = 0
      for readIdx in 0..<count {
        let value = regs[a + readIdx]
        var inserted = false
        var pos = 0
        while pos < writeCount {
          let existing = regs[dst + 1 + pos]
          if existing == value {
            inserted = true
            break
          }
          if value < existing {
            var shift = writeCount
            while shift > pos {
              regs[dst + 1 + shift] = regs[dst + 1 + shift - 1]
              shift -= 1
            }
            regs[dst + 1 + pos] = value
            writeCount += 1
            inserted = true
            break
          }
          pos += 1
        }
        if !inserted {
          regs[dst + 1 + writeCount] = value
          writeCount += 1
        }
      }
      regs[dst] = Int64(writeCount)
    case .dynSetContainsScalar:
      let count = Int(regs[b])
      let needle = regs[a]
      var found: Int64 = 0
      var index = 0
      while index < count {
        if regs[b + 1 + index] == needle {
          found = 1
          break
        }
        index += 1
      }
      regs[dst] = found
    case .seqLen:
      regs[dst] = regs[a] & 0xf
    case .seqHead:
      guard let seqs = seqDescs else { return false }
      let s = seqs[c]
      let packed = UInt64(bitPattern: regs[a])
      if (packed & 0xf) == 0 { return false }
      regs[dst] = fastSeqUnpack(s, Int64((packed >> 4) & s.elementMask))
    case .seqTail:
      guard let seqs = seqDescs else { return false }
      let s = seqs[c]
      let packed = UInt64(bitPattern: regs[a])
      let length = packed & 0xf
      if length == 0 { return false }
      let elemBits = UInt64(s.bitsPerElement)
      let body = (packed >> (4 + elemBits)) << 4
      regs[dst] = Int64(bitPattern: body | (length - 1))
    case .seqAppend:
      guard let seqs = seqDescs else { return false }
      let s = seqs[c]
      let packed = UInt64(bitPattern: regs[a])
      let length = Int(packed & 0xf)
      if length >= s.maxPackedLength { return false }
      let elemID = fastSeqPack(s, regs[b])
      if elemID < 0 { return false }
      let shift = 4 + length * s.bitsPerElement
      let updated = (packed & ~0xf) | (UInt64(elemID) << shift) | UInt64(length + 1)
      regs[dst] = Int64(bitPattern: updated)
    case .seqSubSeq:
      guard let seqs = seqDescs else { return false }
      let s = seqs[c]
      let packed = UInt64(bitPattern: regs[a])
      let length = Int64(packed & 0xf)
      let m = regs[b]
      let n = regs[Int(inst.imm)]
      if m > n {
        regs[dst] = 0
      } else {
        let from = max(1, m)
        let to = min(length, n)
        if from > to {
          regs[dst] = 0
        } else {
          let newLen = Int(to - from + 1)
          let shift = 4 + Int(from - 1) * s.bitsPerElement
          let totalBits = newLen * s.bitsPerElement
          let mask: UInt64 = totalBits >= 64 ? UInt64.max : (UInt64(1) << totalBits) - 1
          let slice = ((packed >> shift) & mask) << 4
          regs[dst] = Int64(bitPattern: slice | UInt64(newLen))
        }
      }
    case .seqConcat:
      guard let seqs = seqDescs else { return false }
      let s = seqs[c]
      let left = UInt64(bitPattern: regs[a])
      let right = UInt64(bitPattern: regs[b])
      let leftLen = Int(left & 0xf)
      let rightLen = Int(right & 0xf)
      let total = leftLen + rightLen
      if total > s.maxPackedLength { return false }
      let shift = 4 + leftLen * s.bitsPerElement
      let updated = (left & ~0xf) | ((right >> 4) << shift) | UInt64(total)
      regs[dst] = Int64(bitPattern: updated)
    case .seqIndex:
      guard let seqs = seqDescs else { return false }
      let s = seqs[c]
      let packed = UInt64(bitPattern: regs[a])
      let length = Int64(packed & 0xf)
      let idx = regs[b]
      if idx < 1 || idx > length { return false }
      let elemID = Int64((packed >> (4 + Int(idx - 1) * s.bitsPerElement)) & s.elementMask)
      regs[dst] = fastSeqUnpack(s, elemID)
    case .seqInSet:
      guard let seqs = seqDescs, let sets = setDescs else { return false }
      let s = seqs[c]
      let setDesc = sets[Int(inst.imm)]
      let packed = UInt64(bitPattern: regs[a])
      let length = Int(packed & 0xf)
      let allowed = UInt64(bitPattern: regs[b])
      var ok: Int64 = 1
      var index = 0
      while index < length {
        let elemID = Int64((packed >> (4 + index * s.bitsPerElement)) & s.elementMask)
        let raw = fastSeqUnpack(s, elemID)
        let bit = fastLookupScalar(setDesc, raw)
        if bit < 0 || bit >= 64 || ((allowed >> Int(bit)) & 1) == 0 {
          ok = 0
          break
        }
        index += 1
      }
      regs[dst] = ok
    case .seqEmpty:
      regs[dst] = 0
    case .pooledSeqLen:
      guard let seqPool else { return false }
      regs[dst] = Int64(seqPool.length(of: Int(regs[a])))
    case .pooledSeqHead:
      guard let seqPool else { return false }
      let handle = Int(regs[a])
      if seqPool.length(of: handle) == 0 { return false }
      let elemWords = c
      seqPool.withElementPointer(handle: handle, index: 0, elementWordCount: elemWords) { ptr in
        regs.advanced(by: dst).update(from: ptr, count: elemWords)
      }
    case .pooledSeqTail:
      guard let seqPool else { return false }
      let handle = Int(regs[a])
      let length = seqPool.length(of: handle)
      if length == 0 { return false }
      if length == 1 {
        regs[dst] = 0
      } else {
        let elemWords = c
        let newLen = length - 1
        let needed = newLen * elemWords
        if needed > vm.tmpCapacity { return false }
        seqPool.withElementPointer(handle: handle, index: 1, elementWordCount: elemWords) { ptr in
          vm.tmpBuffer.update(from: ptr, count: needed)
        }
        regs[dst] = seqPool.intern(
          words: vm.tmpBuffer, length: newLen, elementWordCount: elemWords)
      }
    case .pooledSeqAppend:
      guard let seqPool else { return false }
      let handle = Int(regs[a])
      let length = seqPool.length(of: handle)
      let elemWords = c
      let needed = (length + 1) * elemWords
      if needed > vm.tmpCapacity { return false }
      if length > 0 {
        seqPool.copyWords(handle: handle, into: vm.tmpBuffer, count: length * elemWords)
      }
      vm.tmpBuffer.advanced(by: length * elemWords).update(
        from: regs.advanced(by: b), count: elemWords)
      regs[dst] = seqPool.intern(
        words: vm.tmpBuffer, length: length + 1, elementWordCount: elemWords)
    case .pooledSeqSubSeq:
      guard let seqPool else { return false }
      let handle = Int(regs[a])
      let length = Int64(seqPool.length(of: handle))
      let m = regs[b]
      let n = regs[Int(inst.imm)]
      if m > n {
        regs[dst] = 0
      } else {
        let from = max(1, m)
        let to = min(length, n)
        if from > to {
          regs[dst] = 0
        } else {
          let elemWords = c
          let newLen = Int(to - from + 1)
          let needed = newLen * elemWords
          if needed > vm.tmpCapacity { return false }
          seqPool.withElementPointer(
            handle: handle, index: Int(from - 1), elementWordCount: elemWords
          ) { ptr in
            vm.tmpBuffer.update(from: ptr, count: needed)
          }
          regs[dst] = seqPool.intern(
            words: vm.tmpBuffer, length: newLen, elementWordCount: elemWords)
        }
      }
    case .pooledSeqConcat:
      guard let seqPool else { return false }
      let leftHandle = Int(regs[a])
      let rightHandle = Int(regs[b])
      let leftLen = seqPool.length(of: leftHandle)
      let rightLen = seqPool.length(of: rightHandle)
      let elemWords = c
      let total = leftLen + rightLen
      if total == 0 {
        regs[dst] = 0
      } else if leftLen == 0 {
        regs[dst] = Int64(rightHandle)
      } else if rightLen == 0 {
        regs[dst] = Int64(leftHandle)
      } else {
        let needed = total * elemWords
        if needed > vm.tmpCapacity { return false }
        seqPool.copyWords(handle: leftHandle, into: vm.tmpBuffer, count: leftLen * elemWords)
        seqPool.copyWords(
          handle: rightHandle,
          into: vm.tmpBuffer.advanced(by: leftLen * elemWords),
          count: rightLen * elemWords)
        regs[dst] = seqPool.intern(
          words: vm.tmpBuffer, length: total, elementWordCount: elemWords)
      }
    case .pooledSeqIndex:
      guard let seqPool else { return false }
      let handle = Int(regs[a])
      let length = Int64(seqPool.length(of: handle))
      let idx = regs[b]
      if idx < 1 || idx > length { return false }
      let elemWords = c
      seqPool.withElementPointer(
        handle: handle, index: Int(idx - 1), elementWordCount: elemWords
      ) { ptr in
        regs.advanced(by: dst).update(from: ptr, count: elemWords)
      }
    case .pooledSeqInSet:
      guard let seqPool, let sets = setDescs else { return false }
      let handle = Int(regs[a])
      let length = seqPool.length(of: handle)
      let allowed = UInt64(bitPattern: regs[b])
      let setDesc = sets[Int(inst.imm)]
      let elemWords = c
      var ok: Int64 = 1
      for index in 0..<length {
        var isMember = false
        seqPool.withElementPointer(
          handle: handle, index: index, elementWordCount: elemWords
        ) { ptr in
          let bit =
            elemWords == 1
            ? fastLookupScalar(setDesc, ptr[0])
            : fastLookupElement(setDesc, shapeID: 0, words: ptr, count: elemWords)
          if bit >= 0 && bit < 64 && ((allowed >> Int(bit)) & 1) != 0 {
            isMember = true
          }
        }
        if !isMember {
          ok = 0
          break
        }
      }
      regs[dst] = ok
    case .loopBitInit:
      regs[dst] = regs[a]
    case .loopBitNext:
      let cur = UInt64(bitPattern: regs[a])
      if cur == 0 {
        pc = Int(inst.imm)
        continue
      }
      let bit = cur.trailingZeroBitCount
      regs[a] = Int64(bitPattern: cur & (cur - 1))
      if c >= 0, let sets = setDescs, let keys = sets[c].flatKeysPtr {
        regs[dst] = keys[bit]
      } else {
        regs[dst] = Int64(bit)
      }
    case .loopBit128Init:
      regs[dst] = regs[a]
      regs[dst + 1] = regs[a + 1]
    case .loopBit128Next:
      let lo = UInt64(bitPattern: regs[a])
      let hi = UInt64(bitPattern: regs[a + 1])
      let bit: Int
      if lo != 0 {
        bit = lo.trailingZeroBitCount
        regs[a] = Int64(bitPattern: lo & (lo - 1))
      } else if hi != 0 {
        bit = 64 + hi.trailingZeroBitCount
        regs[a + 1] = Int64(bitPattern: hi & (hi - 1))
      } else {
        pc = Int(inst.imm)
        continue
      }
      if c >= 0, let sets = setDescs, let keys = sets[c].flatKeysPtr {
        regs[dst] = keys[bit]
      } else {
        regs[dst] = Int64(bit)
      }
    case .loopRangeInit:
      regs[dst] = regs[a]
      regs[dst + 1] = regs[b]
    case .loopRangeNext:
      let cur = regs[a]
      let hi = regs[a + 1]
      if cur > hi {
        pc = Int(inst.imm)
        continue
      }
      regs[dst] = cur
      regs[a] = cur + 1
    case .loopConstArrayInit:
      regs[dst] = 0
    case .loopConstArrayNext:
      guard let arrs = constArrays else { return false }
      let arr = arrs[c]
      let idx = Int(regs[a])
      if idx >= arr.count {
        pc = Int(inst.imm)
        continue
      }
      regs[dst] = arr.ptr?[idx] ?? 0
      regs[a] = Int64(idx + 1)
    case .loopDynSetInit:
      regs[dst] = 0
    case .loopDynSetNext:
      let idx = Int(regs[a])
      let count = Int(regs[b])
      if idx >= count {
        pc = Int(inst.imm)
        continue
      }
      regs[dst] = regs[b + 1 + idx]
      regs[a] = Int64(idx + 1)
    case .loopFnDomainInit:
      regs[dst] = 0
    case .loopFnDomainNext:
      let count = Int(inst.imm)
      let idx = Int(regs[a])
      if idx >= count {
        pc = b
        continue
      }
      regs[dst] = Int64(idx)
      regs[a] = Int64(idx + 1)
    case .deopt:
      return false
    }
    pc += 1
  }
  return true
}

func executeTypedStmts<Sink: TypedSuccessorSink>(
  _ program: TypedProgram,
  _ start: Int32,
  _ end: Int32,
  _ state: UnsafeMutablePointer<Int64>,
  _ next: UnsafeMutablePointer<Int64>,
  _ vm: TypedVMState,
  _ sink: inout Sink
) -> TypedEmitStatus {
  let tables = program.tables
  let stmtsPtr = tables.stmtsPtr
  let varOffsets = tables.varOffsetsPtr
  let setDescs = tables.setDescsPtr
  let constArrays = tables.constArraysPtr
  let regs = vm.regs
  let totalWords = tables.totalWords
  var pc = Int(start)
  let limit = Int(end)
  while pc < limit {
    let stmt = stmtsPtr[pc]
    switch stmt.kind {
    case .nop:
      break
    case .evalGuard:
      if !evalTypedCode(program, stmt.codeStart, stmt.codeEnd, state, next, vm) {
        return .deopt
      }
      if regs[Int(stmt.reg)] == 0 { return .ok }
    case .assignVar:
      if !evalTypedCode(program, stmt.codeStart, stmt.codeEnd, state, next, vm) {
        return .deopt
      }
      let offset = varOffsets[Int(stmt.target)]
      let words = Int(stmt.secondary)
      if words == 1 {
        state[offset] = regs[Int(stmt.reg)]
      } else {
        state.advanced(by: offset).update(from: regs.advanced(by: Int(stmt.reg)), count: words)
      }
    case .assignNextVar:
      if !evalTypedCode(program, stmt.codeStart, stmt.codeEnd, state, next, vm) {
        return .deopt
      }
      let offset = varOffsets[Int(stmt.target)]
      let words = Int(stmt.secondary)
      if words == 1 {
        next[offset] = regs[Int(stmt.reg)]
      } else {
        next.advanced(by: offset).update(from: regs.advanced(by: Int(stmt.reg)), count: words)
      }
    case .checkVarEqual:
      if !evalTypedCode(program, stmt.codeStart, stmt.codeEnd, state, next, vm) {
        return .deopt
      }
      let offset = varOffsets[Int(stmt.target)]
      let words = Int(stmt.secondary)
      let src = Int(stmt.reg)
      var i = 0
      while i < words {
        if state[offset + i] != regs[src + i] { return .ok }
        i += 1
      }
    case .checkNextVarEqual:
      if !evalTypedCode(program, stmt.codeStart, stmt.codeEnd, state, next, vm) {
        return .deopt
      }
      let offset = varOffsets[Int(stmt.target)]
      let words = Int(stmt.secondary)
      let src = Int(stmt.reg)
      var i = 0
      while i < words {
        if next[offset + i] != regs[src + i] { return .ok }
        i += 1
      }
    case .unchangedVar:
      let offset = varOffsets[Int(stmt.target)]
      let words = Int(stmt.secondary)
      if words == 1 {
        next[offset] = state[offset]
      } else {
        next.advanced(by: offset).update(from: state.advanced(by: offset), count: words)
      }
    case .copyStateToNext:
      next.update(from: state, count: totalWords)
    case .branch:
      let statusA = executeTypedStmts(
        program, stmt.childAStart, stmt.childAEnd, state, next, vm, &sink)
      if statusA != .ok { return statusA }
      return executeTypedStmts(
        program, stmt.childBStart, stmt.childBEnd, state, next, vm, &sink)
    case .ifElse:
      if !evalTypedCode(program, stmt.codeStart, stmt.codeEnd, state, next, vm) {
        return .deopt
      }
      if regs[Int(stmt.reg)] != 0 {
        return executeTypedStmts(
          program, stmt.childAStart, stmt.childAEnd, state, next, vm, &sink)
      } else {
        return executeTypedStmts(
          program, stmt.childBStart, stmt.childBEnd, state, next, vm, &sink)
      }
    case .loopBitSet:
      if !evalTypedCode(program, stmt.codeStart, stmt.codeEnd, state, next, vm) {
        return .deopt
      }
      var mask = UInt64(bitPattern: regs[Int(stmt.reg)])
      let elemReg = Int(stmt.auxReg)
      let setShapeID = Int(stmt.imm)
      let keys = setShapeID >= 0 ? setDescs?[setShapeID].flatKeysPtr : nil
      while mask != 0 {
        let bit = mask.trailingZeroBitCount
        mask &= mask - 1
        regs[elemReg] = keys?[bit] ?? Int64(bit)
        let status = executeTypedStmts(
          program, stmt.childAStart, stmt.childAEnd, state, next, vm, &sink)
        if status != .ok { return status }
      }
      return .ok
    case .loopBitSet128:
      if !evalTypedCode(program, stmt.codeStart, stmt.codeEnd, state, next, vm) {
        return .deopt
      }
      var lo = UInt64(bitPattern: regs[Int(stmt.reg)])
      var hi = UInt64(bitPattern: regs[Int(stmt.reg) + 1])
      let elemReg = Int(stmt.auxReg)
      let setShapeID = Int(stmt.imm)
      let keys = setShapeID >= 0 ? setDescs?[setShapeID].flatKeysPtr : nil
      while lo != 0 {
        let bit = lo.trailingZeroBitCount
        lo &= lo - 1
        regs[elemReg] = keys?[bit] ?? Int64(bit)
        let status = executeTypedStmts(
          program, stmt.childAStart, stmt.childAEnd, state, next, vm, &sink)
        if status != .ok { return status }
      }
      while hi != 0 {
        let bit = hi.trailingZeroBitCount
        hi &= hi - 1
        let idx = 64 + bit
        regs[elemReg] = keys?[idx] ?? Int64(idx)
        let status = executeTypedStmts(
          program, stmt.childAStart, stmt.childAEnd, state, next, vm, &sink)
        if status != .ok { return status }
      }
      return .ok
    case .loopRange:
      if !evalTypedCode(program, stmt.codeStart, stmt.codeEnd, state, next, vm) {
        return .deopt
      }
      let lo = regs[Int(stmt.reg)]
      let hi = regs[Int(stmt.target)]
      let elemReg = Int(stmt.auxReg)
      if lo <= hi {
        var cur = lo
        while true {
          regs[elemReg] = cur
          let status = executeTypedStmts(
            program, stmt.childAStart, stmt.childAEnd, state, next, vm, &sink)
          if status != .ok { return status }
          if cur == hi { break }
          cur += 1
        }
      }
      return .ok
    case .loopConstSet:
      guard let arrs = constArrays else { return .deopt }
      let arr = arrs[Int(stmt.imm)]
      let elemReg = Int(stmt.auxReg)
      let count = arr.count
      if let ptr = arr.ptr {
        var i = 0
        while i < count {
          regs[elemReg] = ptr[i]
          let status = executeTypedStmts(
            program, stmt.childAStart, stmt.childAEnd, state, next, vm, &sink)
          if status != .ok { return status }
          i += 1
        }
      }
      return .ok
    case .loopDynSet:
      if !evalTypedCode(program, stmt.codeStart, stmt.codeEnd, state, next, vm) {
        return .deopt
      }
      let baseReg = Int(stmt.reg)
      let count = Int(regs[baseReg])
      let elemReg = Int(stmt.auxReg)
      var index = 0
      while index < count {
        regs[elemReg] = regs[baseReg + 1 + index]
        let status = executeTypedStmts(
          program, stmt.childAStart, stmt.childAEnd, state, next, vm, &sink)
        if status != .ok { return status }
        index += 1
      }
      return .ok
    case .emit:
      let status = sink.emit(state: state, next: next, modifiedVars: UInt64(bitPattern: stmt.imm))
      if status != .ok { return status }
    }
    pc += 1
  }
  return .ok
}
