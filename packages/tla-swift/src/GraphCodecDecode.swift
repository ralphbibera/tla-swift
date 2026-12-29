/// tla-ts src/graph-codec.ts

private final class SlotList {
  var items: [GraphValue] = []
}

private func makeGraphStringValue(_ text: GraphText) -> GraphValue {
  text.isWellFormed ? .string(text.string) : .utf16(text.units)
}

private func readLittleEndianInt32(_ bytes: [UInt8], _ offset: Int) -> Int32 {
  let raw =
    UInt32(bytes[offset])
    | (UInt32(bytes[offset + 1]) << 8)
    | (UInt32(bytes[offset + 2]) << 16)
    | (UInt32(bytes[offset + 3]) << 24)
  return Int32(bitPattern: raw)
}

private func readLittleEndianUInt32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
  UInt32(bytes[offset])
    | (UInt32(bytes[offset + 1]) << 8)
    | (UInt32(bytes[offset + 2]) << 16)
    | (UInt32(bytes[offset + 3]) << 24)
}

private func graphNumberToInt(_ value: GraphValue) throws -> Int {
  switch value {
  case .int(let num): return num
  case .double(let num):
    guard num.isFinite else { throw TlaGraphError("Expected finite integer, got \(num)") }
    return Int(num)
  default:
    throw TlaGraphError("Expected number value, got \(jsToString(value))")
  }
}

private func isValidPositionTableObject(_ value: GraphValue) throws -> GraphObject? {
  guard case .object(let object) = value else { return nil }
  guard object.has("lines") else { return nil }
  let linesValue = try object.get("lines")
  if case .int32Array = linesValue { return object }
  return nil
}

func decodeGraph(
  _ encoded: EncodedGraph,
  _ reviver: GraphReviver? = nil,
  _ options: DecodeGraphOptions? = nil
) throws -> GraphValue {
  let tableStrings: [GraphText]
  if let rawStrings = encoded.tables.rawStrings {
    tableStrings = rawStrings.map { GraphText(utf16: $0) }
  } else {
    tableStrings = encoded.tables.strings.map { GraphText($0) }
  }
  let tableShapes: [[GraphText]]
  if let rawShapes = encoded.tables.rawShapes {
    tableShapes = rawShapes
  } else {
    tableShapes = encoded.tables.shapes.map { keys in keys.map { GraphText($0) } }
  }
  let numbers = encoded.tables.numbers
  let segmentStarts = encoded.tables.segments ?? []
  let deferredShapes = encoded.tables.deferredShapes ?? []
  let lazyPoolStarts = encoded.tables.lazyPool ?? []
  let onDeferred = options?.onDeferred
  let deferredObjects = options?.deferredObjects

  var isDeferredShape = [UInt8](repeating: 0, count: tableShapes.count)
  var isDeferredOpShape = [UInt8](repeating: 0, count: tableShapes.count)
  for shape in deferredShapes {
    guard shape >= 0 && shape < tableShapes.count else {
      throw TlaGraphError("A graph has no shape \(shape)")
    }
    isDeferredShape[shape] = 1
    if onDeferred != nil && graphJoinShapeKeys(tableShapes[shape]) == graphOperatorDefShapeKey {
      isDeferredOpShape[shape] = 1
    }
  }

  let revivedKeys = reviver.map { graphStringifyShapeKey($0.keys) }
  var isRevivedShape = [UInt8](repeating: 0, count: tableShapes.count)
  var hotShape = [UInt8](repeating: 0, count: tableShapes.count)
  for shape in 0..<tableShapes.count {
    if isDeferredShape[shape] != 0 { continue }
    let keys = tableShapes[shape]
    if let revivedKeys, graphStringifyShapeKey(keys) == revivedKeys {
      isRevivedShape[shape] = 1
      continue
    }
    if keys.count == 2 || keys.count == 3 {
      let joined = graphJoinShapeKeys(keys)
      if joined == graphParamShapeKey {
        hotShape[shape] = 1
      } else if joined == graphDefUnitShapeKey {
        hotShape[shape] = 2
      } else if joined == graphRecUnitShapeKey {
        hotShape[shape] = 3
      }
    }
  }

  var segmentValues = [GraphValue](repeating: .undefined, count: segmentStarts.count)
  var isDecoded = [UInt8](repeating: 0, count: segmentStarts.count)
  var lazyPoolValues = [GraphValue](repeating: .undefined, count: lazyPoolStarts.count)
  var isLazyDecoded = [UInt8](repeating: 0, count: lazyPoolStarts.count)

  let isBinaryStream = encoded.isBinaryStream == true && encoded.streamBytes != nil
  let streamBytes: [UInt8] = encoded.streamBytes ?? Array(encoded.stream.utf8)

  var rawBytes: [UInt8]? = encoded.rawBytes
  func getRawBytes() throws -> [UInt8] {
    if let rawBytes { return rawBytes }
    let decoded = try graphDecodeBase64(encoded.bytes ?? "")
    rawBytes = decoded
    return decoded
  }

  let shared = SlotList()
  var local = shared
  var position = 0
  var lastPosTableId: ObjectIdentifier?
  var lastPosTable: GraphPositionTable?
  var tableCache: [ObjectIdentifier: GraphPositionTable] = [:]

  func checkPosTable(_ value: GraphValue) throws -> PositionTable {
    if let identifier = value.objectIdentifier, identifier == lastPosTableId, let lastPosTable {
      return lastPosTable
    }
    if case .positionTable(let existing) = value {
      return existing
    }
    guard let object = try isValidPositionTableObject(value) else {
      throw TlaGraphError("A location has no position table")
    }
    let identifier = ObjectIdentifier(object)
    let table: GraphPositionTable
    if let cached = tableCache[identifier] {
      table = cached
    } else {
      table = GraphPositionTable(object)
      tableCache[identifier] = table
    }
    lastPosTableId = identifier
    lastPosTable = table
    return table
  }

  func checkString(_ index: Int) throws -> GraphText {
    guard index >= 0 && index < tableStrings.count else {
      throw TlaGraphError("A graph has no string \(index)")
    }
    return tableStrings[index]
  }

  func checkNumber(_ index: Int) throws -> Double {
    guard index >= 0 && index < numbers.count else {
      throw TlaGraphError("A graph has no number \(index)")
    }
    return numbers[index]
  }

  func checkShape(_ index: Int) throws -> [GraphText] {
    guard index >= 0 && index < tableShapes.count else {
      throw TlaGraphError("A graph has no shape \(index)")
    }
    return tableShapes[index]
  }

  func checkSlot(_ list: SlotList, _ index: Int, _ label: String) throws -> GraphValue {
    guard index >= 0 && index < list.items.count else {
      throw TlaGraphError("A graph has no \(label) \(index)")
    }
    return list.items[index]
  }

  func readTypedBytes(_ arrayTag: Int, _ offset: Int, _ length: Int) throws -> GraphValue {
    guard offset >= 0 && length >= 0 else {
      throw TlaGraphError("A graph has invalid byte slice bounds")
    }
    let view = try getRawBytes()
    switch arrayTag {
    case graphTagInt32Array:
      guard offset + length * 4 <= view.count else {
        throw TlaGraphError("A graph byte slice overflows buffer")
      }
      var values = [Int32](repeating: 0, count: length)
      for index in 0..<length {
        values[index] = readLittleEndianInt32(view, offset + index * 4)
      }
      return .int32Array(GraphInt32Array(values))
    case graphTagUInt32Array:
      guard offset + length * 4 <= view.count else {
        throw TlaGraphError("A graph byte slice overflows buffer")
      }
      var values = [UInt32](repeating: 0, count: length)
      for index in 0..<length {
        values[index] = readLittleEndianUInt32(view, offset + index * 4)
      }
      return .uint32Array(GraphUInt32Array(values))
    case graphTagUInt8Array:
      guard offset + length <= view.count else {
        throw TlaGraphError("A graph byte slice overflows buffer")
      }
      return .uint8Array(GraphUInt8Array(Array(view[offset..<(offset + length)])))
    default:
      throw TlaGraphError("A graph has no typed array tag \(arrayTag)")
    }
  }

  var readRoot: (() throws -> GraphValue)?

  func decodeSegment(_ segment: Int) throws -> GraphValue {
    guard segment >= 0 && segment < segmentStarts.count else {
      throw TlaGraphError("A graph has no segment \(segment)")
    }
    if isDecoded[segment] == 0 {
      let outerPosition = position
      let outerLocal = local
      position = Int(segmentStarts[segment])
      local = SlotList()
      segmentValues[segment] = try readRoot!()
      isDecoded[segment] = 1
      position = outerPosition
      local = outerLocal
    }
    return segmentValues[segment]
  }

  func decodeLazyPool(_ index: Int) throws -> GraphValue {
    guard index >= 0 && index < lazyPoolStarts.count else {
      throw TlaGraphError("A graph has no lazy pool item \(index)")
    }
    if isLazyDecoded[index] == 0 {
      let outerPosition = position
      let outerLocal = local
      position = Int(lazyPoolStarts[index])
      local = SlotList()
      lazyPoolValues[index] = try readRoot!()
      isLazyDecoded[index] = 1
      position = outerPosition
      local = outerLocal
    }
    return lazyPoolValues[index]
  }

  func deferProperty(_ object: GraphObject, _ key: GraphText, _ segment: Int) {
    deferredObjects?.add(ObjectIdentifier(object))
    object.setDeferred(key, segment: segment, decode: decodeSegment, onDeferred: onDeferred)
  }

  func makeTypedArrayElement(_ elementTag: Int, _ readNext: () throws -> Int) throws -> Double {
    if elementTag >= graphSmallStart {
      return Double(elementTag - graphSmallStart)
    }
    return try checkNumber(readNext())
  }

  func populateTypedArray(
    _ tag: Int,
    _ length: Int,
    _ isShared: Bool,
    _ readNext: () throws -> Int
  ) throws -> GraphValue {
    switch tag {
    case graphTagInt32Array:
      let array = GraphInt32Array(count: length)
      if isShared { local.items.append(.int32Array(array)) }
      for index in 0..<length {
        let num = try makeTypedArrayElement(readNext(), readNext)
        array.values[index] = Int32(truncatingIfNeeded: Int64(num))
      }
      return .int32Array(array)
    case graphTagUInt32Array:
      let array = GraphUInt32Array(count: length)
      if isShared { local.items.append(.uint32Array(array)) }
      for index in 0..<length {
        let num = try makeTypedArrayElement(readNext(), readNext)
        array.values[index] = UInt32(truncatingIfNeeded: Int64(num))
      }
      return .uint32Array(array)
    case graphTagUInt8Array:
      let array = GraphUInt8Array(count: length)
      if isShared { local.items.append(.uint8Array(array)) }
      for index in 0..<length {
        let num = try makeTypedArrayElement(readNext(), readNext)
        array.values[index] = UInt8(truncatingIfNeeded: Int64(num))
      }
      return .uint8Array(array)
    default:
      throw TlaGraphError("A graph has no typed array tag \(tag)")
    }
  }

  if isBinaryStream {
    func readByte() throws -> Int {
      guard position < streamBytes.count else {
        throw TlaGraphError("Unexpected end of graph stream")
      }
      let value = Int(streamBytes[position])
      position += 1
      return value
    }

    func nextBinary() throws -> Int {
      let firstByte = try readByte()
      if firstByte < 128 { return firstByte }
      let secondByte = try readByte()
      if secondByte < 128 { return (firstByte & 127) | (secondByte << 7) }
      var value = (firstByte & 127) | ((secondByte & 127) << 7)
      var mult = 16384
      while true {
        let byte = try readByte()
        if byte < 128 { return value + byte * mult }
        value += (byte & 127) * mult
        mult *= 128
      }
    }

    func readNumberBinary() throws -> Int {
      let tag = try nextBinary()
      if tag >= graphSmallStart { return tag - graphSmallStart }
      if tag == graphTagNumber {
        let num = try checkNumber(nextBinary())
        return Int(num)
      }
      throw TlaGraphError("Expected number tag, got \(tag)")
    }

    func readStringArrayBinary(_ isShared: Bool) throws -> GraphValue {
      let length = try nextBinary()
      let array = GraphArray()
      array.elements.reserveCapacity(length)
      if isShared { local.items.append(.array(array)) }
      for _ in 0..<length {
        array.elements.append(makeGraphStringValue(try checkString(nextBinary())))
      }
      return .array(array)
    }

    func readStringIntMapBinary(_ isShared: Bool) throws -> GraphValue {
      let size = try nextBinary()
      let map = GraphMap()
      if isShared { local.items.append(.map(map)) }
      for _ in 0..<size {
        let key = makeGraphStringValue(try checkString(nextBinary()))
        let intValue = try nextBinary()
        map.set(key, .int(intValue))
      }
      return .map(map)
    }

    func readLocBinary() throws -> TokenLocation {
      let line = try readNumberBinary()
      let column = try readNumberBinary()
      let table: PositionTable
      if position < streamBytes.count && Int(streamBytes[position]) == graphTagReference {
        position += 1
        table = try checkPosTable(checkSlot(shared, try nextBinary(), "reference"))
      } else {
        table = try checkPosTable(try readBinary())
      }
      let startToken = try readNumberBinary() - 1
      let endToken = try readNumberBinary() - 1
      return TokenLocation(
        line: line, column: column, table: table, startToken: startToken, endToken: endToken)
    }

    func readRangeBinary() throws -> TokenRange {
      let module: String
      if position < streamBytes.count && Int(streamBytes[position]) == graphTagString {
        position += 1
        module = try checkString(nextBinary()).string
      } else if position < streamBytes.count && Int(streamBytes[position]) == graphTagReference {
        position += 1
        module = jsToString(try checkSlot(shared, try nextBinary(), "reference"))
      } else {
        module = jsToString(try readBinary())
      }
      let table: PositionTable
      if position < streamBytes.count && Int(streamBytes[position]) == graphTagReference {
        position += 1
        table = try checkPosTable(checkSlot(shared, try nextBinary(), "reference"))
      } else {
        table = try checkPosTable(try readBinary())
      }
      let startToken = try readNumberBinary()
      let endToken = try readNumberBinary()
      return TokenRange(module: module, table: table, startToken: startToken, endToken: endToken)
    }

    func readStrOrValBinary() throws -> GraphValue {
      if position < streamBytes.count && Int(streamBytes[position]) == graphTagString {
        position += 1
        return makeGraphStringValue(try checkString(nextBinary()))
      }
      return try readBinary()
    }

    func readLocOrValBinary() throws -> GraphValue {
      if position < streamBytes.count && Int(streamBytes[position]) == graphTagLocation {
        position += 1
        return .tokenLocation(try readLocBinary())
      }
      return try readBinary()
    }

    func readRangeOrValBinary() throws -> GraphValue {
      if position < streamBytes.count {
        let nextTag = Int(streamBytes[position])
        if nextTag == graphTagRange {
          position += 1
          return .tokenRange(try readRangeBinary())
        }
        if nextTag == graphTagUndefined {
          position += 1
          return .undefined
        }
      }
      return try readBinary()
    }

    func readBoolOrValBinary() throws -> GraphValue {
      if position < streamBytes.count {
        let nextTag = Int(streamBytes[position])
        if nextTag == graphTagFalse {
          position += 1
          return .bool(false)
        }
        if nextTag == graphTagTrue {
          position += 1
          return .bool(true)
        }
      }
      return try readBinary()
    }

    func readSharedBinary() throws -> GraphValue {
      let tag = try nextBinary()
      switch tag {
      case graphTagObject:
        let shape = try nextBinary()
        let keys = try checkShape(shape)
        if reviver != nil && isRevivedShape[shape] == 1 {
          let slots = local
          let slot = slots.items.count
          slots.items.append(.undefined)
          let object = GraphObject()
          for key in keys { object.set(key, try readBinary()) }
          let revived = try reviver!.revive(object)
          slots.items[slot] = revived
          return revived
        }
        if isDeferredShape[shape] == 0 {
          let object = GraphObject()
          local.items.append(.object(object))
          for key in keys { object.setPlaceholder(key) }
          for key in keys { object.set(key, try readBinary()) }
          return .object(object)
        }
        if isDeferredOpShape[shape] == 1 {
          let slots = local
          let slot = slots.items.count
          slots.items.append(.undefined)
          let kind = try readStrOrValBinary()
          let name = try readStrOrValBinary()
          let params = try readBinary()
          let head = try readRangeOrValBinary()
          let result: GraphValue
          if position < streamBytes.count && Int(streamBytes[position]) == graphTagDeferred {
            position += 1
            let segment = try nextBinary()
            let bodyRange = try readRangeOrValBinary()
            let isLocal = try readBoolOrValBinary()
            let isRecursive = try readBoolOrValBinary()
            let location = try readLocOrValBinary()
            let def = DeferredOperatorDefinition(
              kind: kind, name: name, params: params, head: head, segment: segment,
              bodyRange: bodyRange, isLocal: isLocal, isRecursive: isRecursive,
              location: location, decode: decodeSegment, onDeferred: onDeferred)
            deferredObjects?.add(ObjectIdentifier(def))
            result = .deferredOperator(def)
          } else {
            let body = try readBinary()
            let bodyRange = try readRangeOrValBinary()
            let isLocal = try readBoolOrValBinary()
            let isRecursive = try readBoolOrValBinary()
            let location = try readLocOrValBinary()
            result = .object(
              GraphObject([
                ("kind", kind), ("name", name), ("params", params), ("head", head),
                ("body", body), ("bodyRange", bodyRange), ("isLocal", isLocal),
                ("isRecursive", isRecursive), ("location", location),
              ]))
          }
          slots.items[slot] = result
          return result
        }
        let object = GraphObject()
        local.items.append(.object(object))
        for key in keys { object.setPlaceholder(key) }
        for key in keys {
          if position < streamBytes.count && Int(streamBytes[position]) == graphTagDeferred {
            position += 1
            deferProperty(object, key, try nextBinary())
          } else {
            object.set(key, try readBinary())
          }
        }
        return .object(object)
      case graphTagStringArray:
        return try readStringArrayBinary(true)
      case graphTagStringIntMap:
        return try readStringIntMapBinary(true)
      case graphTagArray:
        let length = try nextBinary()
        let array = GraphArray()
        array.elements.reserveCapacity(length)
        local.items.append(.array(array))
        for _ in 0..<length { array.elements.append(try readBinary()) }
        return .array(array)
      case graphTagLocation:
        let slots = local
        let slot = slots.items.count
        slots.items.append(.undefined)
        let location = GraphValue.tokenLocation(try readLocBinary())
        slots.items[slot] = location
        return location
      case graphTagRange:
        let slots = local
        let slot = slots.items.count
        slots.items.append(.undefined)
        let range = GraphValue.tokenRange(try readRangeBinary())
        slots.items[slot] = range
        return range
      case graphTagMap:
        let size = try nextBinary()
        let map = GraphMap()
        local.items.append(.map(map))
        for _ in 0..<size {
          let key = try readBinary()
          map.set(key, try readBinary())
        }
        return .map(map)
      case graphTagSet:
        let size = try nextBinary()
        let set = GraphSet()
        local.items.append(.set(set))
        for _ in 0..<size { set.add(try readBinary()) }
        return .set(set)
      case graphTagInt32Array, graphTagUInt32Array, graphTagUInt8Array:
        return try populateTypedArray(tag, try nextBinary(), true, nextBinary)
      case graphTagBytes:
        let arrayTag = try nextBinary()
        let offset = try nextBinary()
        let length = try nextBinary()
        let array = try readTypedBytes(arrayTag, offset, length)
        local.items.append(array)
        return array
      default:
        throw TlaGraphError("A graph has no shared tag \(tag)")
      }
    }

    func readBinary() throws -> GraphValue {
      let tag = try nextBinary()
      if tag >= graphSmallStart { return .int(tag - graphSmallStart) }
      switch tag {
      case graphTagString:
        return makeGraphStringValue(try checkString(nextBinary()))
      case graphTagReference:
        return try checkSlot(shared, try nextBinary(), "reference")
      case graphTagLocal:
        return try checkSlot(local, try nextBinary(), "local")
      case graphTagLazyRef:
        return try decodeLazyPool(nextBinary())
      case graphTagObject:
        let shape = try nextBinary()
        let keys = try checkShape(shape)
        let hot = hotShape[shape]
        if hot != 0 {
          if hot == 1 {
            let name = try readStrOrValBinary()
            let arity = try readBinary()
            let location = try readLocOrValBinary()
            return .object(GraphObject([("name", name), ("arity", arity), ("location", location)]))
          }
          if hot == 2 {
            let kind = try readStrOrValBinary()
            let definition: GraphValue
            if position < streamBytes.count && Int(streamBytes[position]) == graphTagReference {
              position += 1
              definition = try checkSlot(shared, try nextBinary(), "reference")
            } else {
              definition = try readBinary()
            }
            return .object(GraphObject([("kind", kind), ("definition", definition)]))
          }
          let kind = try readStrOrValBinary()
          let declarations = try readBinary()
          let location = try readLocOrValBinary()
          return .object(
            GraphObject([
              ("kind", kind), ("declarations", declarations), ("location", location),
            ]))
        }
        if isDeferredShape[shape] == 0 {
          let object = GraphObject()
          for key in keys { object.set(key, try readBinary()) }
          if let reviver, isRevivedShape[shape] == 1 {
            return try reviver.revive(object)
          }
          return .object(object)
        }
        if isDeferredOpShape[shape] == 1 {
          let kind = try readBinary()
          let name = try readBinary()
          let params = try readBinary()
          let head = try readBinary()
          if position < streamBytes.count && Int(streamBytes[position]) == graphTagDeferred {
            position += 1
            let segment = try nextBinary()
            let bodyRange = try readBinary()
            let isLocal = try readBinary()
            let isRecursive = try readBinary()
            let location = try readBinary()
            let def = DeferredOperatorDefinition(
              kind: kind, name: name, params: params, head: head, segment: segment,
              bodyRange: bodyRange, isLocal: isLocal, isRecursive: isRecursive,
              location: location, decode: decodeSegment, onDeferred: onDeferred)
            deferredObjects?.add(ObjectIdentifier(def))
            return .deferredOperator(def)
          }
          let body = try readBinary()
          let bodyRange = try readBinary()
          let isLocal = try readBinary()
          let isRecursive = try readBinary()
          let location = try readBinary()
          return .object(
            GraphObject([
              ("kind", kind), ("name", name), ("params", params), ("head", head),
              ("body", body), ("bodyRange", bodyRange), ("isLocal", isLocal),
              ("isRecursive", isRecursive), ("location", location),
            ]))
        }
        let object = GraphObject()
        for key in keys { object.setPlaceholder(key) }
        for key in keys {
          if position < streamBytes.count && Int(streamBytes[position]) == graphTagDeferred {
            position += 1
            deferProperty(object, key, try nextBinary())
          } else {
            object.set(key, try readBinary())
          }
        }
        return .object(object)
      case graphTagStringArray:
        return try readStringArrayBinary(false)
      case graphTagStringIntMap:
        return try readStringIntMapBinary(false)
      case graphTagArray:
        let length = try nextBinary()
        var elements: [GraphValue] = []
        elements.reserveCapacity(length)
        for _ in 0..<length { elements.append(try readBinary()) }
        return .array(GraphArray(elements))
      case graphTagShared:
        return try readSharedBinary()
      case graphTagLocation:
        return .tokenLocation(try readLocBinary())
      case graphTagRange:
        return .tokenRange(try readRangeBinary())
      case graphTagUndefined:
        return .undefined
      case graphTagNull:
        return .null
      case graphTagFalse:
        return .bool(false)
      case graphTagTrue:
        return .bool(true)
      case graphTagNumber:
        return .double(try checkNumber(nextBinary()))
      case graphTagBigInt:
        return .bigInt(try checkString(nextBinary()).string)
      case graphTagDeferred:
        return .lazyCell(LazyCell(decodeSegment, try nextBinary()))
      case graphTagMap:
        let size = try nextBinary()
        let map = GraphMap()
        for _ in 0..<size {
          let key = try readBinary()
          map.set(key, try readBinary())
        }
        return .map(map)
      case graphTagSet:
        let size = try nextBinary()
        let set = GraphSet()
        for _ in 0..<size { set.add(try readBinary()) }
        return .set(set)
      case graphTagInt32Array, graphTagUInt32Array, graphTagUInt8Array:
        return try populateTypedArray(tag, try nextBinary(), false, nextBinary)
      case graphTagBytes:
        let arrayTag = try nextBinary()
        let offset = try nextBinary()
        let length = try nextBinary()
        return try readTypedBytes(arrayTag, offset, length)
      default:
        throw TlaGraphError("A graph has no tag \(tag)")
      }
    }

    readRoot = readBinary
    let poolSize = try nextBinary()
    for _ in 0..<poolSize {
      _ = try readBinary()
    }
    return try readBinary()
  }

  func nextDigit() throws -> Int {
    guard position < streamBytes.count else {
      throw TlaGraphError("Unexpected end of graph stream")
    }
    let code = Int(streamBytes[position])
    position += 1
    guard code < graphDigitValues.count else {
      throw TlaGraphError("Invalid digit in graph stream")
    }
    let digit = Int(graphDigitValues[code])
    guard digit >= 0 else {
      throw TlaGraphError("Invalid digit in graph stream")
    }
    return digit
  }

  func next() throws -> Int {
    var digit = try nextDigit()
    if digit < 32 { return digit }
    var value = digit & 31
    digit = try nextDigit()
    value |= (digit & 31) << 5
    if digit < 32 { return value }
    var scale = 1024
    while true {
      digit = try nextDigit()
      value += (digit & 31) * scale
      if digit < 32 { return value }
      scale *= 32
    }
  }

  func readNumber() throws -> Int {
    let saved = position
    let tag = try next()
    if tag >= graphSmallStart { return tag - graphSmallStart }
    if tag == graphTagNumber {
      let num = try checkNumber(next())
      return Int(num)
    }
    position = saved
    return try graphNumberToInt(try readValue(false))
  }

  func readValue(_ isShared: Bool) throws -> GraphValue {
    let tag = try next()
    if tag >= graphSmallStart { return .int(tag - graphSmallStart) }
    switch tag {
    case graphTagUndefined: return .undefined
    case graphTagNull: return .null
    case graphTagFalse: return .bool(false)
    case graphTagTrue: return .bool(true)
    case graphTagNumber:
      return .double(try checkNumber(next()))
    case graphTagString:
      return makeGraphStringValue(try checkString(next()))
    case graphTagBigInt:
      return .bigInt(try checkString(next()).string)
    case graphTagReference:
      return try checkSlot(shared, try next(), "reference")
    case graphTagLocal:
      return try checkSlot(local, try next(), "local")
    case graphTagLazyRef:
      return try decodeLazyPool(next())
    case graphTagDeferred:
      return .lazyCell(LazyCell(decodeSegment, try next()))
    case graphTagShared:
      return try readValue(true)
    case graphTagStringArray:
      let length = try next()
      let array = GraphArray()
      array.elements.reserveCapacity(length)
      if isShared { local.items.append(.array(array)) }
      for _ in 0..<length { array.elements.append(makeGraphStringValue(try checkString(next()))) }
      return .array(array)
    case graphTagStringIntMap:
      let size = try next()
      let map = GraphMap()
      if isShared { local.items.append(.map(map)) }
      for _ in 0..<size {
        let key = makeGraphStringValue(try checkString(next()))
        let intValue = try next()
        map.set(key, .int(intValue))
      }
      return .map(map)
    case graphTagArray:
      let length = try next()
      let array = GraphArray()
      array.elements.reserveCapacity(length)
      if isShared { local.items.append(.array(array)) }
      for _ in 0..<length { array.elements.append(try readValue(false)) }
      return .array(array)
    case graphTagMap:
      let size = try next()
      let map = GraphMap()
      if isShared { local.items.append(.map(map)) }
      for _ in 0..<size {
        let key = try readValue(false)
        map.set(key, try readValue(false))
      }
      return .map(map)
    case graphTagSet:
      let size = try next()
      let set = GraphSet()
      if isShared { local.items.append(.set(set)) }
      for _ in 0..<size { set.add(try readValue(false)) }
      return .set(set)
    case graphTagInt32Array, graphTagUInt32Array, graphTagUInt8Array:
      return try populateTypedArray(tag, try next(), isShared, next)
    case graphTagBytes:
      let arrayTag = try next()
      let offset = try next()
      let length = try next()
      let array = try readTypedBytes(arrayTag, offset, length)
      if isShared { local.items.append(array) }
      return array
    case graphTagLocation:
      let slots = local
      let slot = slots.items.count
      if isShared { slots.items.append(.undefined) }
      let line = try readNumber()
      let column = try readNumber()
      let table = try checkPosTable(try readValue(false))
      let location = TokenLocation(line: line, column: column, table: table)
      let startToken = try readNumber() - 1
      location.setRange(startToken, try readNumber() - 1)
      let result = GraphValue.tokenLocation(location)
      if isShared { slots.items[slot] = result }
      return result
    case graphTagRange:
      let slots = local
      let slot = slots.items.count
      if isShared { slots.items.append(.undefined) }
      let module = jsToString(try readValue(false))
      let table = try checkPosTable(try readValue(false))
      let startToken = try readNumber()
      let result = GraphValue.tokenRange(
        TokenRange(module: module, table: table, startToken: startToken, endToken: try readNumber())
      )
      if isShared { slots.items[slot] = result }
      return result
    case graphTagObject:
      let shape = try next()
      let keys = try checkShape(shape)
      if let reviver, isRevivedShape[shape] == 1 {
        let slots = local
        let slot = slots.items.count
        if isShared { slots.items.append(.undefined) }
        let object = GraphObject()
        for key in keys { object.set(key, try readValue(false)) }
        let revived = try reviver.revive(object)
        if isShared { slots.items[slot] = revived }
        return revived
      }
      if isDeferredShape[shape] == 0 {
        let object = GraphObject()
        if isShared { local.items.append(.object(object)) }
        for key in keys { object.setPlaceholder(key) }
        for key in keys { object.set(key, try readValue(false)) }
        return .object(object)
      }
      if isDeferredOpShape[shape] == 1 {
        let slots = local
        let slot = slots.items.count
        if isShared { slots.items.append(.undefined) }
        let kind = try readValue(false)
        let name = try readValue(false)
        let params = try readValue(false)
        let head = try readValue(false)
        let bodyVal = try readValue(false)
        let bodyRange = try readValue(false)
        let isLocal = try readValue(false)
        let isRecursive = try readValue(false)
        let location = try readValue(false)
        let result: GraphValue
        if case .lazyCell(let cell) = bodyVal {
          let def = DeferredOperatorDefinition(
            kind: kind, name: name, params: params, head: head, segment: cell.segment,
            bodyRange: bodyRange, isLocal: isLocal, isRecursive: isRecursive,
            location: location, decode: decodeSegment, onDeferred: onDeferred)
          deferredObjects?.add(ObjectIdentifier(def))
          result = .deferredOperator(def)
        } else {
          result = .object(
            GraphObject([
              ("kind", kind), ("name", name), ("params", params), ("head", head),
              ("body", bodyVal), ("bodyRange", bodyRange), ("isLocal", isLocal),
              ("isRecursive", isRecursive), ("location", location),
            ]))
        }
        if isShared { slots.items[slot] = result }
        return result
      }
      let object = GraphObject()
      if isShared { local.items.append(.object(object)) }
      for key in keys { object.setPlaceholder(key) }
      for key in keys {
        let value = try readValue(false)
        if case .lazyCell(let cell) = value {
          deferProperty(object, key, cell.segment)
        } else {
          object.set(key, value)
        }
      }
      return .object(object)
    default:
      throw TlaGraphError("A graph has no tag \(tag)")
    }
  }

  readRoot = { try readValue(false) }
  let poolSize = try next()
  for _ in 0..<poolSize {
    _ = try readValue(false)
  }
  return try readValue(false)
}
