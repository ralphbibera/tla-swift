import Foundation

/// The largest number of bits that indexes a table.
private let maximumTableBits = 16

/// How the compiler builds, converts and compares values.
extension TypedCompiler {
  // MARK: Words

  /// The register as a shape keeps it inside a word.
  func emitStore(_ register: Int32, _ shape: TypedShape) throws -> Int32 {
    guard case .int(let bound) = shape, let universe = bound else { return register }
    if universe.isContiguous && universe.integers[0] == 0 { return register }
    let target = createRegisters(1)
    if universe.isContiguous {
      emit(TypedInst(.addImm, dst: target, a: register, imm: -universe.integers[0]))
      return target
    }
    try emitIndexTable(target, register, universe) { Int64($0) }
    return target
  }

  /// Reads a shape's stored bits. The result may be a constant.
  func emitLoad(_ stored: Int32, _ shape: TypedShape) -> TypedOperand {
    if shape.bits == 0, let value = decodeTypedWord(shape, 0) { return .constant(value) }
    guard case .int(let bound) = shape, let universe = bound,
      !(universe.isContiguous && universe.integers[0] == 0)
    else { return .register(stored, shape) }
    let target = createRegisters(1)
    if universe.isContiguous {
      emit(TypedInst(.addImm, dst: target, a: stored, imm: universe.integers[0]))
    } else {
      emit(TypedInst(.table, dst: target, a: stored, c: createTable(universe.integers)))
    }
    return .register(target, shape)
  }

  /// The element of a universe at a position.
  func getElement(_ index: Int32, _ universe: TypedUniverse) -> TypedOperand {
    if universe.count == 1 { return .constant(universe.values[0]) }
    return emitLoad(index, universe.isInteger ? .int(universe) : .element(universe))
  }

  private func emitIndexTable(
    _ target: Int32, _ register: Int32, _ universe: TypedUniverse, isMissingAllowed: Bool = false,
    _ getEntry: (Int) -> Int64
  ) throws {
    if !universe.hasNarrowSpan {
      let entries = ContiguousArray(universe.integers.indices.map { getEntry($0) })
      let isMoved = entries.enumerated().contains { $0.offset != Int($0.element) }
      if isMoved && isMissingAllowed { throw TypedDecline("sparse integers") }
      let index = isMoved ? createRegisters(1) : target
      emit(
        TypedInst(
          .indexSparse, dst: index, a: register, b: isMissingAllowed ? 1 : 0,
          c: createTable(universe.integers)))
      if isMoved { emit(TypedInst(.table, dst: target, a: index, c: createTable(entries))) }
      return
    }
    let low = universe.integers[0]
    let span = Int(universe.integers[universe.count - 1] - low) + 1
    var table = ContiguousArray<Int64>(repeating: -1, count: span)
    for (index, integer) in universe.integers.enumerated() {
      table[Int(integer - low)] = getEntry(index)
    }
    emit(
      TypedInst(
        .indexTable, dst: target, a: register, b: isMissingAllowed ? 1 : 0, c: createTable(table),
        imm: low))
  }

  // MARK: Positions

  enum Position {
    case constant(Int)
    case register(Int32)
    case missing
  }

  /// Finds the position of an operand in a universe. A value outside is -1 when `isMissingAllowed`, and hands the search to the interpreter otherwise.
  func findPosition(
    _ operand: TypedOperand, _ universe: TypedUniverse, isMissingAllowed: Bool = false
  ) throws -> Position {
    func getMissing() -> Position {
      if !isMissingAllowed { _ = deopt() }
      return .missing
    }
    guard case .register(let register, let shape) = operand else {
      guard case .constant(let value) = operand else { return .missing }
      return universe.findIndex(value).map { .constant($0) } ?? getMissing()
    }
    if case .element(let own) = shape, own.isSame(universe) { return .register(register) }
    if case .int(let bound) = shape {
      let integers = try shapes.getUniverse(
        universe.values.filter { if case .number = $0 { return true } else { return false } })
      guard integers.count > 0 else { return getMissing() }
      let isWithin =
        bound.map { $0.integers.allSatisfy { integers.findIndex(.number(Int($0))) != nil } }
        ?? false
      let target = createRegisters(1)
      if universe.isContiguous {
        if isWithin && universe.integers[0] == 0 { return .register(register) }
        emit(
          isWithin
            ? TypedInst(.addImm, dst: target, a: register, imm: -universe.integers[0])
            : TypedInst(
              .indexRange, dst: target, a: register, b: isMissingAllowed ? 1 : 0,
              c: Int32(universe.count), imm: universe.integers[0]))
        return .register(target)
      }
      let positions = integers.values.map { Int64(universe.findIndex($0) ?? -1) }
      try emitIndexTable(target, register, integers, isMissingAllowed: isMissingAllowed) {
        positions[$0]
      }
      return .register(target)
    }
    guard let bits = shape.bits, bits <= maximumTableBits else {
      let narrow = try narrow(operand, universe)
      guard case .register(_, let narrowed) = narrow, let bits = narrowed.bits,
        bits <= maximumTableBits
      else {
        if case .unreachable = narrow { return .missing }
        if case .constant = narrow {
          return try findPosition(narrow, universe, isMissingAllowed: isMissingAllowed)
        }
        throw TypedDecline("large value as an element")
      }
      guard !isMissingAllowed else { throw TypedDecline("membership of a wide value") }
      return try findPosition(narrow, universe)
    }
    var isMissing = false
    var table = ContiguousArray<Int64>(repeating: -1, count: 1 << bits)
    for stored in 0..<(1 << bits) {
      guard let value = decodeTypedWord(shape, Int64(stored)) else { continue }
      if let index = universe.findIndex(value) {
        table[stored] = Int64(index)
      } else {
        isMissing = true
      }
    }
    if table.allSatisfy({ $0 == -1 }) { return getMissing() }
    let target = createRegisters(1)
    let stored = try emitStore(register, shape)
    emit(
      isMissing
        ? TypedInst(
          .indexTable, dst: target, a: stored, b: isMissingAllowed ? 1 : 0, c: createTable(table))
        : TypedInst(.table, dst: target, a: stored, c: createTable(table)))
    return .register(target)
  }

  /// Bounds the components of a value by those that the elements of the universe have.
  private func narrow(_ operand: TypedOperand, _ universe: TypedUniverse) throws -> TypedOperand {
    guard case .register(_, .product(let product)) = operand else { return operand }
    var columns = [[Value]](repeating: [], count: product.components.count)
    for value in universe.values {
      let shape = try shapes.getShape(value)
      guard case .product(let other) = shape, other.names == product.names,
        other.components.count == product.components.count
      else { continue }
      for index in columns.indices {
        columns[index].append(try getPart(value, index, names: product.names))
      }
    }
    guard !columns.contains(where: \.isEmpty) else { return deopt() }
    let parts = try columns.enumerated().map { index, values in
      try convert(getComponent(operand, index), to: shapes.joinValues(values))
    }
    return try buildProduct(product.names, parts)
  }

  func getPart(_ value: Value, _ index: Int, names: [String]?) throws -> Value {
    let key: Value = names.map { .string(TlaString.get($0[index])) } ?? .number(index + 1)
    return try applyFunctionValue(value, key)
  }

  // MARK: Products and slots

  func buildProduct(_ names: [String]?, _ parts: [TypedOperand]) throws -> TypedOperand {
    var components: [TypedShape] = []
    for part in parts {
      guard let shape = try getShape(part) else { return .unreachable }
      components.append(shape)
    }
    return try assemble(TypedProduct(names: names, components: components), parts)
  }

  /// Every part converts to its component of the product.
  private func assemble(_ product: TypedProduct, _ parts: [TypedOperand]) throws -> TypedOperand {
    var initial = [Int64](repeating: 0, count: product.wordCount)
    var moves: [(register: Int32, index: Int)] = []
    for (index, part) in parts.enumerated() {
      let shape = product.components[index]
      switch try convert(part, to: shape) {
      case .unreachable: return .unreachable
      case .register(let register, _): moves.append((register, index))
      case .constant(let value):
        guard let words = try shape.encode(value) else { return deopt() }
        if product.bits == nil {
          for (offset, word) in words.enumerated() {
            initial[product.offsets[index] + offset] = word
          }
        } else if shape.bits != 0 {
          initial[0] |= shape.store(words[0]) << Int64(product.offsets[index])
        }
      }
    }
    let target = loadWords(initial)
    for (register, index) in moves {
      let shape = product.components[index]
      if product.bits == nil {
        copy(register, to: target + Int32(product.offsets[index]), shape.wordCount)
      } else if let bits = shape.bits, bits > 0 {
        emit(
          TypedInst(
            .insert, dst: target, a: try emitStore(register, shape),
            b: Int32(product.offsets[index]),
            imm: Int64(bitPattern: getTypedMask(bits))))
      }
    }
    return .register(target, .product(product))
  }

  func getComponent(_ operand: TypedOperand, _ index: Int) throws -> TypedOperand {
    guard case .register(let register, .product(let product)) = operand else {
      if case .constant(let value) = operand {
        guard let elements = try getSequenceElements(value), index < elements.length else {
          return deopt()
        }
        return .constant(elements[index])
      }
      return .unreachable
    }
    let shape = product.components[index]
    let offset = Int32(product.offsets[index])
    guard product.bits != nil, let bits = shape.bits else {
      return .register(register + offset, shape)
    }
    if bits == 0 { return emitLoad(register, shape) }
    let target = createRegisters(1)
    emit(
      TypedInst(
        .extract, dst: target, a: register, b: offset, imm: Int64(bitPattern: getTypedMask(bits))))
    return emitLoad(target, shape)
  }

  func getSlot(_ register: Int32, _ function: TypedFunctionShape, _ slot: Position) -> TypedOperand
  {
    let range = function.range
    if range.bits == 0 { return emitLoad(register, range) }
    let target = createRegisters(range.wordCount)
    switch (slot, function.rangeBits) {
    case (.missing, _): return .unreachable
    case (.constant(let index), .some(let bits)):
      emit(
        TypedInst(
          .extract, dst: target, a: register + Int32(index / function.entriesPerWord),
          b: Int32(index % function.entriesPerWord * bits),
          imm: Int64(bitPattern: getTypedMask(bits))))
    case (.register(let index), .some(let bits)):
      emit(
        TypedInst(
          .extractSlot, dst: target, a: register, b: index, c: getSlots(function),
          imm: Int64(bitPattern: getTypedMask(bits))))
    case (.constant(let index), nil):
      return .register(register + Int32(index * range.wordCount), range)
    case (.register(let index), nil):
      emit(
        TypedInst(.copySlot, dst: target, a: register, b: index, c: Int32(range.wordCount)))
      return .register(target, range)
    }
    return emitLoad(target, range)
  }

  /// `value` has the function's range as its shape.
  func setSlot(
    _ register: Int32, _ function: TypedFunctionShape, _ slot: Position, _ value: Int32
  ) throws {
    guard let bits = function.rangeBits else {
      let words = function.range.wordCount
      switch slot {
      case .constant(let index): copy(value, to: register + Int32(index * words), words)
      case .register(let index):
        emit(TypedInst(.storeSlot, dst: register, a: value, b: index, c: Int32(words)))
      case .missing: break
      }
      return
    }
    if bits == 0 { return }
    let stored = try emitStore(value, function.range)
    let mask = Int64(bitPattern: getTypedMask(bits))
    switch slot {
    case .constant(let index):
      emit(
        TypedInst(
          .insert, dst: register + Int32(index / function.entriesPerWord), a: stored,
          b: Int32(index % function.entriesPerWord * bits), imm: mask))
    case .register(let index):
      emit(
        TypedInst(
          .insertSlot, dst: register, a: stored, b: index, c: getSlots(function), imm: mask))
    case .missing: break
    }
  }

  func buildFunction(_ function: TypedFunctionShape, _ parts: [TypedOperand]) throws -> TypedOperand
  {
    var initial = [Int64](repeating: 0, count: function.wordCount)
    var moves: [(register: Int32, slot: Int)] = []
    for (slot, part) in parts.enumerated() {
      switch try convert(part, to: function.range) {
      case .unreachable: return .unreachable
      case .register(let register, _): moves.append((register, slot))
      case .constant(let value):
        guard let words = try function.range.encode(value) else { return deopt() }
        if let bits = function.rangeBits {
          if bits == 0 { continue }
          initial[slot / function.entriesPerWord] |=
            function.range.store(words[0]) << Int64(slot % function.entriesPerWord * bits)
        } else {
          for (offset, word) in words.enumerated() { initial[slot * words.count + offset] = word }
        }
      }
    }
    let target = loadWords(initial)
    for (register, slot) in moves { try setSlot(target, function, .constant(slot), register) }
    return .register(target, .function(function))
  }

  // MARK: Conversion

  /// Gives an operand the registers of `shape`. A value the shape does not hold hands the search to the interpreter.
  func convert(_ operand: TypedOperand, to shape: TypedShape) throws -> TypedOperand {
    guard case .register(let register, let own) = operand else {
      guard case .constant(let value) = operand else { return operand }
      if case .sequence(let sequence) = shape, sequence.alphabet == nil {
        return try convertToPool(shapes.getShape(value), operand, sequence)
      }
      let words = try catchTlaError { try shape.encode(value) } ?? nil
      return words.map { .register(loadWords($0), shape) } ?? deopt()
    }
    if isSameShape(own, shape) { return operand }
    // The inference only needs the shape, and a variable can still change its own.
    if isInferring { return .register(createRegisters(shape.wordCount), shape) }
    if own.bits == 0, let value = decodeTypedWord(own, 0) {
      return try convert(.constant(value), to: shape)
    }
    switch (own, shape) {
    case (.int, .int(nil)): return .register(register, shape)
    case (.int(let bound), .int(let wanted)):
      guard let wanted else { break }
      if let bound, bound.integers.allSatisfy({ wanted.findIndex(.number(Int($0))) != nil }) {
        return .register(register, shape)
      }
      if case .missing = try findPosition(operand, wanted) { return .unreachable }
      return .register(register, shape)
    case (_, .element(let universe)):
      switch try findPosition(operand, universe) {
      case .missing: return .unreachable
      case .constant(let index): return .register(loadWords([Int64(index)]), shape)
      case .register(let index): return .register(index, shape)
      }
    case (.element(let universe), _):
      return try tabulate(
        register,
        universe.values.map { value in try catchTlaError { try shape.encode(value) } ?? nil },
        shape)
    case (.set(let from), .set(let to)):
      let target = createRegisters(to.setWords)
      emitRemap(register, target, try getRemap(from, to, from.values.map(to.findIndex)))
      return .register(target, shape)
    case (.product(let from), .product(let to)):
      guard from.names == to.names, from.components.count == to.components.count else {
        return deopt()
      }
      return try assemble(to, from.components.indices.map { try getComponent(operand, $0) })
    case (.product(let from), .function(let to)):
      let keys: [Value] =
        from.names?.map { .string(TlaString.get($0)) }
        ?? from.components.indices.map { .number($0 + 1) }
      guard keys.count == to.domain.count else { return deopt() }
      var parts = [TypedOperand](repeating: .unreachable, count: keys.count)
      for (index, key) in keys.enumerated() {
        guard let slot = to.domain.findIndex(key) else { return deopt() }
        parts[slot] = try getComponent(operand, index)
      }
      return try buildFunction(to, parts)
    case (.function(let from), .function(let to)):
      guard from.domain.isSame(to.domain) else { return deopt() }
      return try buildFunction(
        to, (0..<from.domain.count).map { getSlot(register, from, .constant($0)) })
    case (.sequence(let from), .sequence(let to)):
      guard let letters = from.alphabet, let alphabet = to.alphabet else {
        throw TypedDecline("conversion of a sequence")
      }
      let target = createRegisters(1)
      emit(
        TypedInst(
          .seqMap, dst: target, a: register, b: getSequenceLayout(from), c: getSequenceLayout(to),
          imm: Int64(
            createTable(
              ContiguousArray(letters.values.map { Int64(alphabet.findIndex($0) ?? -1) })))))
      return .register(target, shape)
    case (.product(let from), .sequence(let to)):
      guard from.names == nil else { return deopt() }
      if to.alphabet == nil { return try convertToPool(own, operand, to) }
      guard let alphabet = to.alphabet, from.components.count <= to.maximumLength else {
        return deopt()
      }
      let target = loadWords([Int64(from.components.count)])
      for index in from.components.indices {
        let letter: Int32
        switch try findPosition(getComponent(operand, index), alphabet) {
        case .missing: return .unreachable
        case .constant(let position): letter = loadWords([Int64(position)])
        case .register(let position): letter = position
        }
        emit(
          TypedInst(
            .insert, dst: target, a: letter, b: Int32(4 + index * to.elementBits),
            imm: Int64(bitPattern: getTypedMask(to.elementBits))))
      }
      return .register(target, shape)
    default: break
    }
    if let bits = own.bits, bits <= maximumTableBits {
      return try tabulate(
        try emitStore(register, own),
        (0..<(1 << bits)).map { stored in
          try decodeTypedWord(own, Int64(stored)).flatMap { value in
            try catchTlaError { try shape.encode(value) } ?? nil
          }
        }, shape)
    }
    throw TypedDecline("conversion")
  }

  private func convertToPool(
    _ own: TypedShape, _ operand: TypedOperand, _ sequence: TypedSequence
  ) throws -> TypedOperand {
    let shape = TypedShape.sequence(sequence)
    if case .sequence(let empty) = own, empty.alphabet?.count == 0 {
      return .register(loadWords([0]), shape)
    }
    guard case .product(let tuple) = own, tuple.names == nil else {
      throw TypedDecline("conversion to a sequence")
    }
    var handle = loadWords([0])
    for index in tuple.components.indices {
      guard
        case .register(let element, _) = try convert(
          getComponent(operand, index), to: sequence.element)
      else { return .unreachable }
      let target = createRegisters(1)
      emit(
        TypedInst(
          .pooledSeqAppend, dst: target, a: handle, b: element,
          c: Int32(sequence.element.wordCount)))
      handle = target
    }
    return .register(handle, shape)
  }

  /// Looks the words of a shape up in a table. A row without words hands the search to the interpreter.
  private func tabulate(_ index: Int32, _ rows: [[Int64]?], _ shape: TypedShape) throws
    -> TypedOperand
  {
    let words = shape.wordCount
    if rows.allSatisfy({ $0 == nil }) { return deopt() }
    var table = ContiguousArray<Int64>()
    for row in rows {
      if row?.first == typedMissing { throw TypedDecline("table entry") }
      table.append(contentsOf: row ?? [Int64](repeating: typedMissing, count: words))
    }
    let target = createRegisters(words)
    emit(
      words == 1
        ? TypedInst(.table, dst: target, a: index, c: createTable(table))
        : TypedInst(.tableWords, dst: target, a: index, b: Int32(words), c: createTable(table)))
    return .register(target, shape)
  }

  /// Evaluates a function of bounded operands for all of their values.
  func tabulate(_ operands: [TypedOperand], _ evaluate: ([Value]) throws -> Value) throws
    -> TypedOperand
  {
    guard case .register(let code, .product(let product)) = try buildProduct(nil, operands) else {
      return .unreachable
    }
    guard let bits = product.bits, bits <= 12 else { throw TypedDecline("unbounded operand") }
    let shape = TypedShape.product(product)
    var rows = [Value?](repeating: nil, count: 1 << bits)
    for stored in rows.indices {
      guard let value = decodeTypedWord(shape, Int64(stored)),
        let parts = try getSequenceElements(value)
      else { continue }
      rows[stored] = try catchTlaError { try evaluate(Array(parts.items)) }
    }
    let values = rows.compactMap { $0 }
    if values.isEmpty { return deopt() }
    let universe = values.count <= 4096 ? try catchTlaError { try shapes.getUniverse(values) } : nil
    if let universe, universe.count == 1, values.count == rows.count {
      return .constant(universe.values[0])
    }
    let result = try getJoinedShape(values, universe)
    return try tabulate(code, rows.map { try $0.flatMap { try result.encode($0) } }, result)
  }

  /// A set or a function keeps its parts apart, and any other value is an element.
  private func getJoinedShape(_ values: [Value], _ universe: TypedUniverse?) throws -> TypedShape {
    if let universe, universe.isInteger { return .int(universe) }
    if values.allSatisfy({ if case .boolean = $0 { return true } else { return false } }) {
      return .bool
    }
    if let universe, !values.contains(where: { isSetValue($0) || isFunctionValue($0) }) {
      return .element(universe)
    }
    if let first = values.first, isFunctionValue(first), let universe { return .element(universe) }
    return try shapes.joinValues(universe?.values ?? values)
  }

  // MARK: Sets

  /// A table that takes each element of a set to `targets`, where nil has no counterpart.
  func getRemap(_ from: TypedUniverse, _ to: TypedUniverse, _ targets: [Int?]) throws -> Int32 {
    let words = to.setWords
    var table = ContiguousArray<Int64>(repeating: 0, count: from.setWords * 2048 * words)
    var missing = ContiguousArray<Int64>(repeating: 0, count: from.setWords)
    for (index, target) in targets.enumerated() {
      guard let target else {
        missing[index >> 6] |= Int64(bitPattern: 1 << UInt64(index & 63))
        continue
      }
      let bit = Int64(bitPattern: 1 << UInt64(target & 63))
      for byte in 0..<256 where byte >> (index & 7) & 1 != 0 {
        table[((index >> 3) * 256 + byte) * words + target >> 6] |= bit
      }
    }
    remaps.append(
      TypedRemap(sourceWords: from.setWords, targetWords: words, table: table, missing: missing))
    return Int32(remaps.count - 1)
  }

  func emitRemap(_ source: Int32, _ target: Int32, _ remap: Int32, isMissingAllowed: Bool = false) {
    emit(
      TypedInst(.setRemap, dst: target, a: source, b: isMissingAllowed ? 1 : 0, c: remap))
  }

  func buildSet(_ operands: [TypedOperand], _ want: TypedShape? = nil) throws -> TypedOperand {
    var universe: TypedUniverse
    if case .set(let wanted) = want {
      universe = wanted
    } else {
      universe = try shapes.getUniverse(sorted: [])
      for operand in operands {
        guard let shape = try getShape(operand) else { return .unreachable }
        guard let values = try getElementValues(operand, shape) else {
          throw TypedDecline("set of unbounded values")
        }
        universe = try shapes.getUnion(universe, shapes.getUniverse(values))
      }
    }
    guard universe.count <= maximumTypedSetUniverse else { throw TypedDecline("large set") }
    var initial = [Int64](repeating: 0, count: universe.setWords)
    var positions: [Int32] = []
    for operand in operands {
      switch try findPosition(operand, universe) {
      case .missing: return .unreachable
      case .constant(let index): initial[index >> 6] |= Int64(bitPattern: 1 << UInt64(index & 63))
      case .register(let register): positions.append(register)
      }
    }
    let target = loadWords(initial)
    for register in positions { emit(TypedInst(.setAddBit, dst: target, a: register)) }
    return .register(target, .set(universe))
  }

  func getElementValues(_ operand: TypedOperand, _ shape: TypedShape) throws -> [Value]? {
    if case .constant(let value) = operand { return [value] }
    return try shapes.getPossibleValues(shape, maximumTypedSetUniverse)
  }

  func getMask(_ isKept: [Bool]) -> ContiguousArray<Int64> {
    var mask = ContiguousArray<Int64>(repeating: 0, count: max(1, (isKept.count + 63) >> 6))
    for (index, kept) in isKept.enumerated() where kept {
      mask[index >> 6] |= Int64(bitPattern: 1 << UInt64(index & 63))
    }
    return mask
  }

  func emitAnd(_ set: Int32, _ universe: TypedUniverse, _ isKept: [Bool]) -> Int32 {
    if isKept.allSatisfy({ $0 }) { return set }
    let target = createRegisters(universe.setWords)
    emit(
      TypedInst(
        .setAndConst, dst: target, a: set, b: createTable(getMask(isKept)),
        c: Int32(universe.setWords)))
    return target
  }

  func emitMeets(_ set: Int32, _ universe: TypedUniverse, _ isKept: [Bool]) -> TypedOperand {
    if !isKept.contains(true) { return .constant(.boolean(false)) }
    let target = createRegisters(1)
    emit(
      TypedInst(
        .setMeetsConst, dst: target, a: set, b: createTable(getMask(isKept)),
        c: Int32(universe.setWords)))
    return .register(target, .bool)
  }

  // MARK: Equality

  func compileEquality(_ left: TypedOperand, _ right: TypedOperand) throws -> TypedOperand {
    switch (left, right) {
    case (.unreachable, _), (_, .unreachable): return .unreachable
    case (.constant(let first), .constant(let second)):
      return try catchTlaError { try isEqualLikeTlc(first, second) }.map { .constant(.boolean($0)) }
        ?? deopt()
    case (.constant(let value), .register(let register, let shape)),
      (.register(let register, let shape), .constant(let value)):
      return try compileEquality(register, shape, value)
    case (.register(let first, let firstShape), .register(let second, let secondShape)):
      if case .int = firstShape, case .int = secondShape {
        return emitEqual(first, second, 1)
      }
      if isSameShape(firstShape, secondShape) {
        return emitEqual(first, second, firstShape.wordCount)
      }
      guard let joined = try catchTlaError({ try shapes.join(firstShape, secondShape) }) else {
        return deopt()
      }
      guard case .register(let left, _) = try convert(left, to: joined),
        case .register(let right, _) = try convert(right, to: joined)
      else { return .unreachable }
      return emitEqual(left, right, joined.wordCount)
    }
  }

  private func emitEqual(_ left: Int32, _ right: Int32, _ words: Int) -> TypedOperand {
    let target = createRegisters(1)
    emit(
      words == 1
        ? TypedInst(.eqWord, dst: target, a: left, b: right)
        : TypedInst(.eqWords, dst: target, a: left, b: right, c: Int32(words)))
    return .register(target, .bool)
  }

  private func compileEquality(_ register: Int32, _ shape: TypedShape, _ value: Value) throws
    -> TypedOperand
  {
    if let words = try catchTlaError({ try shape.encode(value) }) ?? nil {
      if words.count == 1 {
        let target = createRegisters(1)
        emit(TypedInst(.eqImm, dst: target, a: register, imm: words[0]))
        return .register(target, .bool)
      }
      return emitEqual(register, loadWords(words), words.count)
    }
    if case .int = shape {
      guard case .number = value else {
        let isFalse = try catchTlaError { try !isEqualLikeTlc(.number(0), value) } ?? false
        return isFalse ? .constant(.boolean(false)) : deopt()
      }
      return .constant(.boolean(false))
    }
    if let values = try shapes.getPossibleValues(shape, 1024) {
      let isFalse = try catchTlaError { try values.allSatisfy { try !isEqualLikeTlc($0, value) } }
      return isFalse == true ? .constant(.boolean(false)) : deopt()
    }
    return try compileEquality(
      .register(register, shape),
      convert(.constant(value), to: shapes.join(shape, shapes.getShape(value))))
  }

  // MARK: Membership

  func compileMembership(_ element: TypedOperand, _ set: Value) throws -> TypedOperand {
    guard case .register(let register, let shape) = element else {
      guard case .constant(let value) = element else { return .unreachable }
      return try catchTlaError { try isElementOf(value, set) }.map { .constant(.boolean($0)) }
        ?? deopt()
    }
    guard isSetValue(set) else { return deopt() }
    if try catchTlaError({ try shapes.isWithin(shape, set) }) == .some(true) {
      return .constant(.boolean(true))
    }
    if case .int(let bound) = shape {
      if case .object(let object) = set, object.kind == .interval {
        return try compileRangeMembership(
          register, .constant(.number(object.asInterval.low)),
          .constant(.number(object.asInterval.high)))
      }
      if case .object(let object) = set, object.kind == .infiniteSet {
        guard object.asInfiniteSet.name == .nat else { return deopt() }
        return try compileRangeMembership(
          register, .constant(.number(0)),
          .constant(.number(allowsWideIntegers ? Int.max : maximumInteger)))
      }
      if bound == nil {
        let universe = try shapes.getSetUniverse(set)
        guard universe.isInteger else { throw TypedDecline("membership of an integer") }
        return try isFound(findPosition(element, universe, isMissingAllowed: true))
      }
    }
    if let bits = shape.bits, bits <= 12 {
      return try tabulate([element]) { .boolean(try isElementOf($0[0], set)) }
    }
    switch (shape, set.kind) {
    case (.set(let universe), .subset):
      guard case .object(let object) = set else { break }
      let base = object.asSubset.base
      let isOutside = try catchTlaError {
        try universe.values.map { try !isElementOf($0, base) }
      }
      guard let isOutside else { return deopt() }
      return try materialize {
        try self.jump(self.emitMeets(register, universe, isOutside), !$0, &$1).negated
      }
    case (.function(let function), .functionSet):
      guard case .object(let object) = set else { break }
      guard try function.domain.isSame(shapes.getSetUniverse(object.asFunctionSet.domain)) else {
        return .constant(.boolean(false))
      }
      let range = object.asFunctionSet.range
      return try compileAll(
        (0..<function.domain.count).map { slot in
          { try self.compileMembership(self.getSlot(register, function, .constant(slot)), range) }
        })
    case (.product(let product), .productSet):
      guard case .object(let object) = set else { break }
      let factors = object.asProductSet.factors
      guard product.names == nil, factors.length == product.components.count else { break }
      return try compileAll(
        product.components.indices.map { index in
          { try self.compileMembership(self.getComponent(element, index), factors[index]) }
        })
    case (.product(let product), .recordSet):
      guard case .object(let object) = set, let names = product.names else { break }
      let records = object.asRecordSet
      guard Set(records.names.map(\.text)) == Set(names) else {
        return .constant(.boolean(false))
      }
      return try compileAll(
        records.names.enumerated().map { index, name in
          let position = names.firstIndex(of: name.text) ?? 0
          return {
            try self.compileMembership(self.getComponent(element, position), records.sets[index])
          }
        })
    case (.sequence(let sequence), .sequenceSet):
      guard case .object(let object) = set, let alphabet = sequence.alphabet else { break }
      let base = object.asSequenceSet.base
      let isInside = try catchTlaError {
        try alphabet.values.map { try isElementOf($0, base) ? Int64(1) : 0 }
      }
      guard let isInside else { return deopt() }
      let target = createRegisters(1)
      emit(
        TypedInst(
          .seqAllInSet, dst: target, a: register, b: createTable(ContiguousArray(isInside)),
          c: getSequenceLayout(sequence)))
      return .register(target, .bool)
    default: break
    }
    throw TypedDecline("membership")
  }

  private func compileAll(_ checks: [() throws -> TypedOperand]) throws -> TypedOperand {
    try materialize { isTaken, jumps in
      try self.jumpJunction(
        checks.map { check in { try self.jump(check(), $0, &$1) } }, true, isTaken, &jumps)
    }
  }

  func compileRangeMembership(_ register: Int32, _ low: TypedOperand, _ high: TypedOperand) throws
    -> TypedOperand
  {
    try materialize { isTaken, jumps in
      try self.jumpJunction(
        [
          {
            try self.jump(
              self.compileComparison(.leIntegers, low, .register(register, .int(nil))), $0, &$1)
          },
          {
            try self.jump(
              self.compileComparison(.leIntegers, .register(register, .int(nil)), high), $0, &$1)
          },
        ], true, isTaken, &jumps)
    }
  }

  func compileComparison(_ op: TypedOpcode, _ left: TypedOperand, _ right: TypedOperand) throws
    -> TypedOperand
  {
    guard case .register(let first, _) = try convertToInteger(left),
      case .register(let second, _) = try convertToInteger(right)
    else { return .unreachable }
    let target = createRegisters(1)
    emit(TypedInst(op, dst: target, a: first, b: second))
    return .register(target, .bool)
  }

  /// TLC refuses a value that is not an integer.
  func convertToInteger(_ operand: TypedOperand) throws -> TypedOperand {
    guard case .register(_, let shape) = operand else {
      return try convert(operand, to: .int(nil))
    }
    switch shape {
    case .int: return operand
    case .element(let universe):
      let integers = universe.values.filter {
        if case .number = $0 { return true } else { return false }
      }
      if integers.isEmpty { return deopt() }
      return try convert(operand, to: .int(shapes.getUniverse(integers)))
    default: return deopt()
    }
  }

  func isFound(_ position: Position) -> TypedOperand {
    switch position {
    case .constant: return .constant(.boolean(true))
    case .missing: return .constant(.boolean(false))
    case .register(let register):
      let target = createRegisters(1)
      emit(TypedInst(.neImm, dst: target, a: register, imm: -1))
      return .register(target, .bool)
    }
  }
}

extension TypedTruth {
  var negated: TypedTruth {
    if case .constant(let value) = self { return .constant(!value) }
    return self
  }
}
