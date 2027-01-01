import Foundation

enum TypedOpcode: UInt8 {
  case loadConst, loadCounter, loadVar, loadNextVar, loadReg, copyWords, addImm
  case addIntegers, subIntegers, mulIntegers, divIntegers, modIntegers, powIntegers, negIntegers
  case ltIntegers, leIntegers, gtIntegers, geIntegers
  case eqWord, neWord, eqImm, neImm, eqWords, neWords, notBool
  case jump, jumpIfFalse, jumpIfTrue, force, deopt
  case extract, insert, extractSlot, insertSlot, copySlot, storeSlot
  case table, tableWords, indexRange, indexTable, indexSparse
  case setAddBit, setRemoveBit, setTestBit, setUnion, setIntersect, setDiff, setSubset, setCard
  case setIsEmpty, setAndConst, setMeetsConst, setLowest, setNext, setRemap, setFromRange
  case orderedInsert, orderedNext, rangeNext
  case seqHead, seqTail, seqAppend, seqSubSeq, seqConcat, seqIndex, seqSet, seqAllInSet, seqMap
  case pooledSeqLen, pooledSeqHead, pooledSeqTail, pooledSeqAppend, pooledSeqSubSeq
  case pooledSeqConcat, pooledSeqIndex, pooledSeqSet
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

enum TypedCounter: Int64 {
  case level
  case distinct

  init?(_ name: String) {
    switch name {
    case "level": self = .level
    case "distinct": self = .distinct
    default: return nil
    }
  }
}

enum TypedStmtKind: UInt8 {
  case run, evalGuard
  case assignVar, assignNextVar, checkVarEqual, checkNextVarEqual, unchangedVar
  case branch, ifElse
  case loopSet, loopRange, loopTable, loopOrdered
  case emit
  case testReader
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

/// Where a function keeps its entries.
struct TypedSlots: Hashable {
  let bits: Int
  let entriesPerWord: Int
}

/// Where each element of one universe is in another one, as a table for each byte of a set.
struct TypedRemap {
  let sourceWords: Int
  let targetWords: Int
  let table: ContiguousArray<Int64>
  let missing: ContiguousArray<Int64>
}

struct TypedSequenceLayout: Hashable {
  let elementBits: Int
  let maximumLength: Int
}

let typedMissing = Int64.min

struct TypedTableDesc {
  let ptr: UnsafePointer<Int64>
  let count: Int
}

struct TypedRemapDesc {
  let sourceWords: Int
  let targetWords: Int
  let table: UnsafePointer<Int64>
  let missing: UnsafePointer<Int64>
}

final class TypedRuntimeTables: @unchecked Sendable {
  // Immutable raw buffers freed in deinit; no reference counting in the hot loop.
  let codePtr: UnsafeMutableBufferPointer<TypedInst>
  let stmtsPtr: UnsafeMutableBufferPointer<TypedStmt>
  let varOffsets: UnsafeMutableBufferPointer<Int>
  let slots: UnsafeMutableBufferPointer<TypedSlots>
  let sequences: UnsafeMutableBufferPointer<TypedSequenceLayout>
  let tables: UnsafeMutableBufferPointer<TypedTableDesc>
  let remaps: UnsafeMutableBufferPointer<TypedRemapDesc>
  let totalWords: Int
  let lowestInteger: Int64
  let highestInteger: Int64
  private let owned: [UnsafeMutableBufferPointer<Int64>]

  init(
    layout: TypedLayout, code: ContiguousArray<TypedInst>, stmts: ContiguousArray<TypedStmt>,
    slots: [TypedSlots], sequences: [TypedSequenceLayout], tables: [ContiguousArray<Int64>],
    remaps: [TypedRemap]
  ) {
    totalWords = layout.totalWords
    lowestInteger = allowsWideIntegers ? .min : Int64(minimumInteger)
    highestInteger = allowsWideIntegers ? .max : Int64(maximumInteger)
    var owned: [UnsafeMutableBufferPointer<Int64>] = []
    func own(_ words: ContiguousArray<Int64>) -> UnsafePointer<Int64> {
      let buffer = copyToBuffer(words.isEmpty ? [0] : words)
      owned.append(buffer)
      return UnsafePointer(buffer.baseAddress!)
    }
    codePtr = copyToBuffer(code)
    stmtsPtr = copyToBuffer(stmts)
    varOffsets = copyToBuffer(layout.wordOffsets)
    self.slots = copyToBuffer(slots)
    self.sequences = copyToBuffer(sequences)
    self.tables = copyToBuffer(tables.map { TypedTableDesc(ptr: own($0), count: $0.count) })
    self.remaps = copyToBuffer(
      remaps.map {
        TypedRemapDesc(
          sourceWords: $0.sourceWords, targetWords: $0.targetWords, table: own($0.table),
          missing: own($0.missing))
      })
    self.owned = owned
  }

  deinit {
    codePtr.deallocate()
    stmtsPtr.deallocate()
    varOffsets.deallocate()
    slots.deallocate()
    sequences.deallocate()
    tables.deallocate()
    remaps.deallocate()
    for buffer in owned { buffer.deallocate() }
  }
}

private func copyToBuffer<Items: Collection>(_ items: Items) -> UnsafeMutableBufferPointer<
  Items.Element
> {
  let buffer = UnsafeMutableBufferPointer<Items.Element>.allocate(capacity: items.count)
  _ = buffer.initialize(from: items)
  return buffer
}

struct TypedProgram {
  let layout: TypedLayout
  let tables: TypedRuntimeTables
  let initStart: Int32
  let initEnd: Int32
  let nextRanges: [(start: Int32, end: Int32)]
  let invariants: [TypedPredicate]
  let invariantNames: [String]
  let constraints: [TypedPredicate]
  let initialPredicates: [TypedPredicate]
  let actionProperties: [TypedPredicate]
  let liveAtoms: [TypedLiveAtom]
  let permutations: [TypedPermutation]?
  let registerCount: Int
  /// The parts of the next-state relation that only read a state.
  let readers: [Expression]
  /// Whether one of them has no typed code.
  let needsInterpreter: Bool
  let isDeadlockChecked: Bool
  let usesSeqPool: Bool
  let usesCounters: Bool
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
  let tmpCapacity = 256
  /// What TLCGet reads while a constraint looks at a state.
  var level: Int64 = 1
  var distinct: Int64 = 0
  /// Asks the interpreter whether an expression is false in a state.
  var isFalse: (Expression, UnsafePointer<Int64>) -> Bool = { _, _ in false }

  init(registerCount: Int, seqPool: TypedSeqPool?) {
    self.registerCount = max(registerCount, 1)
    regs = .allocate(capacity: self.registerCount)
    regs.initialize(repeating: 0, count: self.registerCount)
    self.seqPool = seqPool
    tmpBuffer = .allocate(capacity: tmpCapacity)
    tmpBuffer.initialize(repeating: 0, count: tmpCapacity)
  }

  deinit {
    regs.deallocate()
    tmpBuffer.deallocate()
  }
}

/// Runs the code from start to end. False means that the interpreter has to search instead.
func evalTypedCode(
  _ program: TypedProgram, _ start: Int32, _ end: Int32, _ state: UnsafePointer<Int64>,
  _ next: UnsafePointer<Int64>, _ vm: TypedVMState
) -> Bool {
  if start == end { return true }
  return runTypedCode(
    program.tables, Int(start), Int(end), state, next, vm.regs, vm.seqPool, vm)
}

private func runTypedCode(
  _ tables: TypedRuntimeTables, _ start: Int, _ limit: Int, _ state: UnsafePointer<Int64>,
  _ next: UnsafePointer<Int64>, _ regs: UnsafeMutablePointer<Int64>, _ seqPool: TypedSeqPool?,
  _ vm: TypedVMState
) -> Bool {
  let codePtr = tables.codePtr.baseAddress!
  var pc = start
  while pc < limit {
    let inst = codePtr[pc]
    let dst = Int(inst.dst)
    let a = Int(inst.a)
    let b = Int(inst.b)
    let c = Int(inst.c)
    switch inst.op {
    case .loadConst:
      regs[dst] = inst.imm
    case .loadCounter:
      regs[dst] = inst.imm == TypedCounter.level.rawValue ? vm.level : vm.distinct
    case .loadVar:
      copyTypedWords(regs + dst, state + a, b)
    case .loadNextVar:
      copyTypedWords(regs + dst, next + a, b)
    case .loadReg:
      regs[dst] = regs[a]
    case .copyWords:
      copyTypedWords(regs + dst, regs + a, c)
    case .addImm:
      regs[dst] = regs[a] &+ inst.imm
    case .addIntegers:
      let (sum, isOverflow) = regs[a].addingReportingOverflow(regs[b])
      if isOverflow || sum < tables.lowestInteger || sum > tables.highestInteger { return false }
      regs[dst] = sum
    case .subIntegers:
      let (difference, isOverflow) = regs[a].subtractingReportingOverflow(regs[b])
      if isOverflow || difference < tables.lowestInteger || difference > tables.highestInteger {
        return false
      }
      regs[dst] = difference
    case .mulIntegers:
      let (product, isOverflow) = regs[a].multipliedReportingOverflow(by: regs[b])
      if isOverflow || product < tables.lowestInteger || product > tables.highestInteger {
        return false
      }
      regs[dst] = product
    case .divIntegers:
      let left = regs[a]
      let right = regs[b]
      if right == 0 || (left == tables.lowestInteger && right == -1) { return false }
      let quotient = left / right
      regs[dst] = (left < 0) != (right < 0) && left % right != 0 ? quotient - 1 : quotient
    case .modIntegers:
      let right = regs[b]
      if right <= 0 { return false }
      let rest = regs[a] % right
      regs[dst] = rest < 0 ? rest + right : rest
    case .powIntegers:
      let base = regs[a]
      let exponent = regs[b]
      if exponent < 0 || (base == 0 && exponent == 0) { return false }
      if base == 0 || base == 1 {
        regs[dst] = base
      } else if base == -1 {
        regs[dst] = exponent % 2 == 0 ? 1 : -1
      } else {
        var result: Int64 = 1
        for _ in 0..<exponent {
          let (product, isOverflow) = result.multipliedReportingOverflow(by: base)
          if isOverflow || product < tables.lowestInteger || product > tables.highestInteger {
            return false
          }
          result = product
        }
        regs[dst] = result
      }
    case .negIntegers:
      if regs[a] == tables.lowestInteger { return false }
      regs[dst] = -regs[a]
    case .ltIntegers:
      regs[dst] = regs[a] < regs[b] ? 1 : 0
    case .leIntegers:
      regs[dst] = regs[a] <= regs[b] ? 1 : 0
    case .gtIntegers:
      regs[dst] = regs[a] > regs[b] ? 1 : 0
    case .geIntegers:
      regs[dst] = regs[a] >= regs[b] ? 1 : 0
    case .eqWord:
      regs[dst] = regs[a] == regs[b] ? 1 : 0
    case .neWord:
      regs[dst] = regs[a] != regs[b] ? 1 : 0
    case .eqImm:
      regs[dst] = regs[a] == inst.imm ? 1 : 0
    case .neImm:
      regs[dst] = regs[a] != inst.imm ? 1 : 0
    case .eqWords:
      regs[dst] = typedWordsEqual(regs + a, regs + b, c) ? 1 : 0
    case .neWords:
      regs[dst] = typedWordsEqual(regs + a, regs + b, c) ? 0 : 1
    case .notBool:
      regs[dst] = regs[a] ^ 1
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
    case .force:
      if regs[a] == 0 {
        if !runTypedCode(tables, b, c, state, next, regs, seqPool, vm) { return false }
        regs[a] = inst.imm
      }
    case .deopt:
      return false
    case .extract:
      regs[dst] = Int64(
        bitPattern: (UInt64(bitPattern: regs[a]) >> UInt64(b)) & UInt64(bitPattern: inst.imm))
    case .insert:
      let mask = UInt64(bitPattern: inst.imm)
      regs[dst] = Int64(
        bitPattern: (UInt64(bitPattern: regs[dst]) & ~(mask << UInt64(b)))
          | (UInt64(bitPattern: regs[a]) << UInt64(b)))
    case .extractSlot:
      let slots = tables.slots[c]
      let (word, entry) = splitTypedSlot(Int(regs[b]), slots.entriesPerWord)
      regs[dst] = Int64(
        bitPattern: (UInt64(bitPattern: regs[a + word]) >> UInt64(entry * slots.bits))
          & UInt64(bitPattern: inst.imm))
    case .insertSlot:
      let slots = tables.slots[c]
      let (word, entry) = splitTypedSlot(Int(regs[b]), slots.entriesPerWord)
      let shift = UInt64(entry * slots.bits)
      regs[dst + word] = Int64(
        bitPattern: (UInt64(bitPattern: regs[dst + word])
          & ~(UInt64(bitPattern: inst.imm) << shift))
          | (UInt64(bitPattern: regs[a]) << shift))
    case .copySlot:
      copyTypedWords(regs + dst, regs + (a + Int(regs[b]) * c), c)
    case .storeSlot:
      copyTypedWords(regs + (dst + Int(regs[b]) * c), regs + a, c)
    case .table:
      let entry = tables.tables[c].ptr[Int(regs[a])]
      if entry == typedMissing { return false }
      regs[dst] = entry
    case .tableWords:
      let entry = tables.tables[c].ptr + Int(regs[a]) * b
      if entry[0] == typedMissing { return false }
      copyTypedWords(regs + dst, entry, b)
    case .indexRange:
      let index = regs[a] &- inst.imm
      if index >= 0 && index < Int64(c) {
        regs[dst] = index
      } else if b == 0 {
        return false
      } else {
        regs[dst] = -1
      }
    case .indexTable:
      let table = tables.tables[c]
      let index = regs[a] &- inst.imm
      let entry = index >= 0 && index < Int64(table.count) ? table.ptr[Int(index)] : -1
      if entry < 0 && b == 0 { return false }
      regs[dst] = entry
    case .indexSparse:
      let table = tables.tables[c]
      var low = 0
      var high = table.count
      while low < high {
        let middle = (low + high) >> 1
        if table.ptr[middle] < regs[a] { low = middle + 1 } else { high = middle }
      }
      let isFound = low < table.count && table.ptr[low] == regs[a]
      if !isFound && b == 0 { return false }
      regs[dst] = isFound ? Int64(low) : -1
    case .setAddBit:
      let bit = Int(regs[a])
      if bit < 0 { return false }
      regs[dst + (bit >> 6)] |= Int64(bitPattern: UInt64(1) << UInt64(bit & 63))
    case .setRemoveBit:
      let bit = Int(regs[a])
      if bit >= 0 { regs[dst + (bit >> 6)] &= ~Int64(bitPattern: UInt64(1) << UInt64(bit & 63)) }
    case .setTestBit:
      let bit = Int(regs[a])
      regs[dst] =
        bit < 0
        ? 0
        : Int64((UInt64(bitPattern: regs[b + (bit >> 6)]) >> UInt64(bit & 63)) & 1)
    case .setUnion:
      for word in 0..<c { regs[dst + word] = regs[a + word] | regs[b + word] }
    case .setIntersect:
      for word in 0..<c { regs[dst + word] = regs[a + word] & regs[b + word] }
    case .setDiff:
      for word in 0..<c { regs[dst + word] = regs[a + word] & ~regs[b + word] }
    case .setSubset:
      var extra: Int64 = 0
      for word in 0..<c { extra |= regs[a + word] & ~regs[b + word] }
      regs[dst] = extra == 0 ? 1 : 0
    case .setCard:
      var count = 0
      for word in 0..<c { count += regs[a + word].nonzeroBitCount }
      regs[dst] = Int64(count)
    case .setIsEmpty:
      var union: Int64 = 0
      for word in 0..<c { union |= regs[a + word] }
      regs[dst] = union == 0 ? 1 : 0
    case .setAndConst:
      let mask = tables.tables[b].ptr
      for word in 0..<c { regs[dst + word] = regs[a + word] & mask[word] }
    case .setMeetsConst:
      let mask = tables.tables[b].ptr
      var union: Int64 = 0
      for word in 0..<c { union |= regs[a + word] & mask[word] }
      regs[dst] = union == 0 ? 0 : 1
    case .setLowest:
      var word = 0
      while word < c && regs[a + word] == 0 { word += 1 }
      if word == c { return false }
      regs[dst] = Int64(word << 6 + regs[a + word].trailingZeroBitCount)
    case .setNext:
      var word = 0
      while word < c && regs[a + word] == 0 { word += 1 }
      if word == c {
        pc = Int(inst.imm)
        continue
      }
      let bits = regs[a + word]
      regs[a + word] = bits & (bits &- 1)
      regs[dst] = Int64(word << 6 + bits.trailingZeroBitCount)
    case .setRemap:
      let remap = tables.remaps[c]
      if b == 0 {
        for word in 0..<remap.sourceWords where regs[a + word] & remap.missing[word] != 0 {
          return false
        }
      }
      remapTypedSet(remap, regs + a, regs + dst)
    case .setFromRange:
      let low = regs[a]
      let high = regs[b]
      if low <= high && (low < inst.imm || high - inst.imm >= Int64(c)) { return false }
      for word in 0..<max(1, (c + 63) >> 6) { regs[dst + word] = 0 }
      var bit = low - inst.imm
      while bit <= high - inst.imm {
        regs[dst + Int(bit >> 6)] |= Int64(bitPattern: UInt64(1) << UInt64(bit & 63))
        bit += 1
      }
    case .orderedInsert:
      insertOrdered(regs + dst, regs[a])
    case .orderedNext:
      let index = Int(regs[a])
      if index >= Int(regs[b]) {
        pc = Int(inst.imm)
        continue
      }
      regs[dst] = regs[b + 1 + index]
      regs[a] = Int64(index + 1)
    case .rangeNext:
      let current = regs[a]
      if regs[b] == .max { return false }
      if current > regs[b] {
        pc = Int(inst.imm)
        continue
      }
      regs[dst] = current
      regs[a] = current + 1
    case .seqHead:
      if regs[a] & 15 == 0 { return false }
      regs[dst] = (regs[a] >> 4) & inst.imm
    case .seqTail:
      let packed = UInt64(bitPattern: regs[a])
      let length = packed & 15
      if length == 0 { return false }
      regs[dst] = Int64(bitPattern: ((packed >> UInt64(4 + b)) << 4) | (length - 1))
    case .seqAppend:
      let layout = tables.sequences[c]
      let length = Int(regs[a] & 15)
      if length >= layout.maximumLength { return false }
      regs[dst] = (regs[a] + 1) | (regs[b] << Int64(4 + length * layout.elementBits))
    case .seqSubSeq:
      let layout = tables.sequences[c]
      let packed = UInt64(bitPattern: regs[a])
      let from = regs[b]
      let to = regs[Int(inst.imm)]
      if from > to {
        regs[dst] = 0
      } else {
        if from < 1 || to > Int64(packed & 15) { return false }
        let length = Int(to - from + 1)
        let body = (packed >> 4) >> UInt64(Int(from - 1) * layout.elementBits)
        regs[dst] = Int64(
          bitPattern: ((body & getTypedMask(length * layout.elementBits)) << 4) | UInt64(length))
      }
    case .seqConcat:
      let layout = tables.sequences[c]
      let left = Int(regs[a] & 15)
      let right = Int(regs[b] & 15)
      if left + right > layout.maximumLength { return false }
      let body = (UInt64(bitPattern: regs[b]) >> 4) << UInt64(4 + left * layout.elementBits)
      regs[dst] =
        right == 0 ? regs[a] : (regs[a] + Int64(right)) | Int64(bitPattern: body)
    case .seqIndex:
      let layout = tables.sequences[c]
      let index = regs[b]
      if index < 1 || index > regs[a] & 15 { return false }
      regs[dst] = getTypedShift(
        regs[a], 4 + Int(index - 1) * layout.elementBits, layout.elementBits)
    case .seqSet:
      let layout = tables.sequences[c]
      let index = regs[b]
      if index < 1 || index > regs[dst] & 15 { return false }
      let shift = UInt64(4 + Int(index - 1) * layout.elementBits)
      regs[dst] =
        (regs[dst] & ~Int64(bitPattern: getTypedMask(layout.elementBits) << shift))
        | (regs[a] << Int64(shift))
    case .seqAllInSet:
      let layout = tables.sequences[c]
      let allowed = tables.tables[b].ptr
      var isMember: Int64 = 1
      for index in 0..<Int(regs[a] & 15) {
        let letter = getTypedShift(regs[a], 4 + index * layout.elementBits, layout.elementBits)
        isMember &= allowed[Int(letter)]
      }
      regs[dst] = isMember
    case .seqMap:
      let from = tables.sequences[b]
      let to = tables.sequences[c]
      let letters = tables.tables[Int(inst.imm)].ptr
      let length = Int(regs[a] & 15)
      if length > to.maximumLength { return false }
      var packed = Int64(length)
      for index in 0..<length {
        let letter = letters[
          Int(getTypedShift(regs[a], 4 + index * from.elementBits, from.elementBits))]
        if letter < 0 { return false }
        packed |= letter << Int64(4 + index * to.elementBits)
      }
      regs[dst] = packed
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
      let from = regs[b]
      let to = regs[Int(inst.imm)]
      if from > to {
        regs[dst] = 0
      } else {
        let length = Int(to - from + 1)
        if from < 1 || to > Int64(seqPool.length(of: handle)) || length * c > vm.tmpCapacity {
          return false
        }
        seqPool.withElementPointer(handle: handle, index: Int(from - 1), elementWordCount: c) {
          vm.tmpBuffer.update(from: $0, count: length * c)
        }
        regs[dst] = seqPool.intern(words: vm.tmpBuffer, length: length, elementWordCount: c)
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
    case .pooledSeqSet:
      guard let seqPool else { return false }
      let handle = Int(regs[dst])
      let length = seqPool.length(of: handle)
      let index = regs[b]
      if index < 1 || index > Int64(length) || length * c > vm.tmpCapacity { return false }
      seqPool.copyWords(handle: handle, into: vm.tmpBuffer, count: length * c)
      copyTypedWords(vm.tmpBuffer + Int(index - 1) * c, regs + a, c)
      regs[dst] = seqPool.intern(words: vm.tmpBuffer, length: length, elementWordCount: c)
    }
    pc += 1
  }
  return true
}

@inline(__always)
private func copyTypedWords(
  _ target: UnsafeMutablePointer<Int64>, _ source: UnsafePointer<Int64>, _ count: Int
) {
  if count == 1 {
    target[0] = source[0]
  } else {
    target.update(from: source, count: count)
  }
}

@inline(__always)
private func splitTypedSlot(_ slot: Int, _ entriesPerWord: Int) -> (word: Int, entry: Int) {
  slot < entriesPerWord ? (0, slot) : slot.quotientAndRemainder(dividingBy: entriesPerWord)
}

/// The elements are integers in order after their count.
private func insertOrdered(_ list: UnsafeMutablePointer<Int64>, _ value: Int64) {
  let count = Int(list[0])
  var position = count
  while position > 0 && list[position] >= value {
    if list[position] == value { return }
    position -= 1
  }
  var index = count
  while index > position {
    list[index + 1] = list[index]
    index -= 1
  }
  list[position + 1] = value
  list[0] = Int64(count + 1)
}

func remapTypedSet(
  _ remap: TypedRemapDesc, _ source: UnsafePointer<Int64>, _ target: UnsafeMutablePointer<Int64>
) {
  let words = remap.targetWords
  if words == 1 && remap.sourceWords == 1 {
    var result: Int64 = 0
    var bits = UInt64(bitPattern: source[0])
    var table = remap.table
    while bits != 0 {
      result |= table[Int(bits & 255)]
      bits >>= 8
      table += 256
    }
    target[0] = result
    return
  }
  for word in 0..<words { target[word] = 0 }
  for word in 0..<remap.sourceWords {
    var bits = UInt64(bitPattern: source[word])
    var table = remap.table + word * 2048 * words
    while bits != 0 {
      let entry = table + Int(bits & 255) * words
      for index in 0..<words { target[index] |= entry[index] }
      bits >>= 8
      table += 256 * words
    }
  }
}

func executeTypedStmts<Sink: TypedSuccessorSink>(
  _ program: TypedProgram, _ start: Int32, _ end: Int32, _ state: UnsafeMutablePointer<Int64>,
  _ next: UnsafeMutablePointer<Int64>, _ vm: TypedVMState, _ sink: inout Sink
) -> TypedEmitStatus {
  let tables = program.tables
  let regs = vm.regs
  var pc = Int(start)
  let limit = Int(end)
  while pc < limit {
    let stmt = tables.stmtsPtr[pc]
    let reg = Int(stmt.reg)
    let element = Int(stmt.auxReg)
    let words = Int(stmt.secondary)
    if stmt.kind == .branch {
      let status = executeTypedStmts(
        program, stmt.childAStart, stmt.childAEnd, state, next, vm, &sink)
      if status != .ok { return status }
      return executeTypedStmts(program, stmt.childBStart, stmt.childBEnd, state, next, vm, &sink)
    }
    if stmt.kind == .testReader {
      if stmt.childAStart != stmt.childAEnd,
        executeTypedStmts(program, stmt.childAStart, stmt.childAEnd, state, next, vm, &sink) == .ok
      {
        return .ok
      }
      return vm.isFalse(program.readers[Int(stmt.imm)], state) ? .ok : .deopt
    }
    if !evalTypedCode(program, stmt.codeStart, stmt.codeEnd, state, next, vm) { return .deopt }
    switch stmt.kind {
    case .run, .branch, .testReader:
      break
    case .evalGuard:
      if regs[reg] == 0 { return .ok }
    case .assignVar:
      copyTypedWords(state + tables.varOffsets[Int(stmt.target)], regs + reg, words)
    case .assignNextVar:
      copyTypedWords(next + tables.varOffsets[Int(stmt.target)], regs + reg, words)
    case .checkVarEqual:
      if !typedWordsEqual(state + tables.varOffsets[Int(stmt.target)], regs + reg, words) {
        return .ok
      }
    case .checkNextVarEqual:
      if !typedWordsEqual(next + tables.varOffsets[Int(stmt.target)], regs + reg, words) {
        return .ok
      }
    case .unchangedVar:
      let offset = tables.varOffsets[Int(stmt.target)]
      copyTypedWords(next + offset, state + offset, words)
    case .ifElse:
      return regs[reg] != 0
        ? executeTypedStmts(program, stmt.childAStart, stmt.childAEnd, state, next, vm, &sink)
        : executeTypedStmts(program, stmt.childBStart, stmt.childBEnd, state, next, vm, &sink)
    case .loopSet:
      for word in 0..<words {
        var bits = UInt64(bitPattern: regs[reg + word])
        while bits != 0 {
          regs[element] = Int64(word << 6 + bits.trailingZeroBitCount)
          bits &= bits - 1
          let status = executeTypedStmts(
            program, stmt.childAStart, stmt.childAEnd, state, next, vm, &sink)
          if status != .ok { return status }
        }
      }
      return .ok
    case .loopRange:
      var current = regs[reg]
      let high = regs[Int(stmt.target)]
      if high == .max { return .deopt }
      while current <= high {
        regs[element] = current
        let status = executeTypedStmts(
          program, stmt.childAStart, stmt.childAEnd, state, next, vm, &sink)
        if status != .ok { return status }
        current += 1
      }
      return .ok
    case .loopTable:
      let table = tables.tables[Int(stmt.imm)]
      var offset = 0
      while offset < table.count {
        copyTypedWords(regs + element, table.ptr + offset, words)
        let status = executeTypedStmts(
          program, stmt.childAStart, stmt.childAEnd, state, next, vm, &sink)
        if status != .ok { return status }
        offset += words
      }
      return .ok
    case .loopOrdered:
      for index in 0..<Int(regs[reg]) {
        regs[element] = regs[reg + 1 + index]
        let status = executeTypedStmts(
          program, stmt.childAStart, stmt.childAEnd, state, next, vm, &sink)
        if status != .ok { return status }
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
