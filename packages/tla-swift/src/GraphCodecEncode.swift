/// tla-ts src/graph-codec.ts

private struct ByteSliceEntry {
  let offset: Int
  let bytes: [UInt8]
}

private let positionTableKeys: [GraphText] = [
  GraphText("module"),
  GraphText("lines"),
  GraphText("columns"),
  GraphText("endColumns"),
]

private final class EncodeTableSnapshot {
  let moduleValue: GraphValue
  let linesValue: GraphValue
  let columnsValue: GraphValue
  let endColumnsValue: GraphValue
  let linesArray: GraphInt32Array
  let columnsArray: GraphInt32Array
  let endColumnsArray: GraphInt32Array

  init(_ table: PositionTable) {
    moduleValue = .string(table.module)
    linesArray = GraphInt32Array(table.lines)
    columnsArray = GraphInt32Array(table.columns)
    endColumnsArray = GraphInt32Array(table.endColumns)
    linesValue = .int32Array(linesArray)
    columnsValue = .int32Array(columnsArray)
    endColumnsValue = .int32Array(endColumnsArray)
  }

  var children: [GraphValue] {
    [moduleValue, linesValue, columnsValue, endColumnsValue]
  }
}

private func normalizeGraphNode(
  _ value: GraphValue,
  _ tableSnapshots: inout [ObjectIdentifier: EncodeTableSnapshot]
) -> GraphValue {
  if case .positionTable(let table) = value, let graphTable = table as? GraphPositionTable {
    return .object(graphTable.object)
  }
  return value
}

private func getTableSnapshot(
  _ table: PositionTable,
  _ tableSnapshots: inout [ObjectIdentifier: EncodeTableSnapshot]
) -> EncodeTableSnapshot {
  let identifier = ObjectIdentifier(table as AnyObject)
  if let existing = tableSnapshots[identifier] { return existing }
  let snapshot = EncodeTableSnapshot(table)
  tableSnapshots[identifier] = snapshot
  return snapshot
}

private func getGraphChildren(
  _ value: GraphValue,
  _ tableSnapshots: inout [ObjectIdentifier: EncodeTableSnapshot]
) throws -> [GraphValue] {
  switch value {
  case .lazy(let box):
    return [box.value]
  case .tokenLocation(let location):
    if let graphTable = location.table as? GraphPositionTable {
      return [.object(graphTable.object)]
    }
    return [.positionTable(location.table)]
  case .tokenRange(let range):
    if let graphTable = range.table as? GraphPositionTable {
      return [.object(graphTable.object)]
    }
    return [.positionTable(range.table)]
  case .array(let array):
    return array.elements
  case .map(let map):
    var flat: [GraphValue] = []
    flat.reserveCapacity(map.size * 2)
    for entry in map.entries {
      flat.append(entry.key)
      flat.append(entry.value)
    }
    return flat
  case .set(let set):
    return set.items
  case .object(let object):
    let entries = try object.orderedEntries()
    return entries.map(\.1)
  case .positionTable(let table):
    if let graphTable = table as? GraphPositionTable {
      let entries = try graphTable.object.orderedEntries()
      return entries.map(\.1)
    }
    return getTableSnapshot(table, &tableSnapshots).children
  case .deferredOperator(let def):
    return [
      def.kind, def.name, def.params, def.head, try def.getBody(),
      def.bodyRange, def.isLocal, def.isRecursive, def.location,
    ]
  case .bytes, .int32Array, .uint32Array, .uint8Array, .float64Array, .regExp, .date, .custom,
    .lazyCell:
    return []
  case .null, .undefined, .bool, .int, .double, .bigInt, .string, .utf16:
    return []
  }
}

func encodeGraph(
  _ root: GraphValue,
  _ isDeferred: (GraphValue) -> Bool = { _ in false }
) throws -> EncodedGraph {
  try encodeGraphCore(root) { holder, key in
    let child = try holder.get(key)
    return isDeferred(child)
  }
}

func encodeGraph(
  _ root: GraphValue,
  isDeferredProperty: (GraphObject, String) -> Bool
) throws -> EncodedGraph {
  try encodeGraphCore(root, isDeferredProperty: isDeferredProperty)
}

private func encodeGraphCore(
  _ rawRoot: GraphValue,
  isDeferredProperty: (GraphObject, String) throws -> Bool
) throws -> EncodedGraph {
  var tableSnapshots: [ObjectIdentifier: EncodeTableSnapshot] = [:]
  let root = normalizeGraphNode(rawRoot, &tableSnapshots)

  var strings: [String] = []
  var rawStrings: [[UInt16]] = []
  var hasNonWellFormedString = false
  var stringIds: [GraphText: Int] = [:]
  var shapes: [[String]] = []
  var rawShapes: [[GraphText]] = []
  var hasNonWellFormedShape = false
  var shapeIds: [String: Int] = [:]
  var numbers: [Double] = []
  var numberIds: [UInt64: Int] = [:]
  var stream: [Int] = []
  var byteArrays: [ByteSliceEntry] = []
  var byteLength = 0

  let counts = OrderedMap<ObjectIdentifier, Int>()
  var pending: [GraphValue] = root.isObject ? [root] : []
  while !pending.isEmpty {
    let rawValue = pending.removeLast()
    let value = normalizeGraphNode(rawValue, &tableSnapshots)
    guard let identifier = value.objectIdentifier else { continue }
    let seen = counts.get(identifier) ?? 0
    counts.set(identifier, seen + 1)
    if seen > 0 { continue }
    for rawChild in try getGraphChildren(value, &tableSnapshots) {
      let child = normalizeGraphNode(rawChild, &tableSnapshots)
      if child.isObject { pending.append(child) }
    }
  }

  func isDeferredValue(_ holder: GraphValue, _ key: GraphText, _ value: GraphValue) throws -> Bool {
    guard case .object(let holderObject) = holder else { return false }
    guard let identifier = value.objectIdentifier else { return false }
    guard (counts.get(identifier) ?? 0) == 1 else { return false }
    return try isDeferredProperty(holderObject, key.string)
  }

  var owners: [ObjectIdentifier: ObjectIdentifier?] = [:]
  let pool = OrderedSet<ObjectIdentifier>()
  let rootOwner = root.objectIdentifier
  var owned: [(GraphValue, ObjectIdentifier?)] = []
  func addOwned(_ rawValue: GraphValue, _ owner: ObjectIdentifier?) {
    let value = normalizeGraphNode(rawValue, &tableSnapshots)
    if value.isObject { owned.append((value, owner)) }
  }
  addOwned(root, rootOwner)
  while !owned.isEmpty {
    let (value, owner) = owned.removeLast()
    guard let identifier = value.objectIdentifier else { continue }
    if let known = owners[identifier] {
      if known != owner { pool.add(identifier) }
      continue
    }
    owners[identifier] = owner
    if case .lazy(let box) = value {
      let inner = normalizeGraphNode(box.value, &tableSnapshots)
      addOwned(inner, inner.objectIdentifier)
    } else if case .object(let holderObject) = value {
      for key in holderObject.orderedRawKeys() {
        let child = normalizeGraphNode(try holderObject.get(key), &tableSnapshots)
        addOwned(child, (try isDeferredValue(value, key, child)) ? child.objectIdentifier : owner)
      }
    } else {
      for child in try getGraphChildren(value, &tableSnapshots) {
        addOwned(child, owner)
      }
    }
  }

  var inRoot = Set<ObjectIdentifier>()
  var rootPending: [GraphValue] = [root]
  while !rootPending.isEmpty {
    let value = normalizeGraphNode(rootPending.removeLast(), &tableSnapshots)
    guard let identifier = value.objectIdentifier else { continue }
    if case .lazy = value { continue }
    if inRoot.contains(identifier) { continue }
    inRoot.insert(identifier)
    if case .object(let holderObject) = value {
      for key in holderObject.orderedRawKeys() {
        let child = normalizeGraphNode(try holderObject.get(key), &tableSnapshots)
        if !(try isDeferredValue(value, key, child)) { rootPending.append(child) }
      }
    } else {
      for child in try getGraphChildren(value, &tableSnapshots) {
        rootPending.append(child)
      }
    }
  }

  var objectById: [ObjectIdentifier: GraphValue] = [:]
  var indexPending: [GraphValue] = root.isObject ? [root] : []
  while !indexPending.isEmpty {
    let value = normalizeGraphNode(indexPending.removeLast(), &tableSnapshots)
    guard let identifier = value.objectIdentifier else { continue }
    if objectById[identifier] != nil { continue }
    objectById[identifier] = value
    for rawChild in try getGraphChildren(value, &tableSnapshots) {
      let child = normalizeGraphNode(rawChild, &tableSnapshots)
      if child.isObject { indexPending.append(child) }
    }
  }

  var eagerPool: [ObjectIdentifier] = []
  var eagerPooled = Set<ObjectIdentifier>()
  var lazyPool: [ObjectIdentifier] = []
  var lazyPooled = Set<ObjectIdentifier>()
  for item in pool {
    if inRoot.contains(item) {
      eagerPooled.insert(item)
      eagerPool.append(item)
    } else {
      lazyPooled.insert(item)
      lazyPool.append(item)
    }
  }

  var poolIndex = 0
  while poolIndex < lazyPool.count {
    let itemId = lazyPool[poolIndex]
    poolIndex += 1
    guard let item = objectById[itemId] else { continue }
    let localCounts = OrderedMap<ObjectIdentifier, Int>()
    var walk: [GraphValue] = []
    func enqueueChildren(_ node: GraphValue) throws {
      if case .object(let holderObject) = node {
        for key in holderObject.orderedRawKeys() {
          let child = normalizeGraphNode(try holderObject.get(key), &tableSnapshots)
          if !(try isDeferredValue(node, key, child)) { walk.append(child) }
        }
      } else {
        for child in try getGraphChildren(node, &tableSnapshots) {
          walk.append(child)
        }
      }
    }
    try enqueueChildren(item)
    while !walk.isEmpty {
      let value = normalizeGraphNode(walk.removeLast(), &tableSnapshots)
      guard let identifier = value.objectIdentifier else { continue }
      if case .lazy = value { continue }
      if eagerPooled.contains(identifier) || lazyPooled.contains(identifier) { continue }
      let seen = localCounts.get(identifier) ?? 0
      localCounts.set(identifier, seen + 1)
      if seen == 0 { try enqueueChildren(value) }
    }
    for (descendant, localCount) in localCounts.entries {
      if localCount < (counts.get(descendant) ?? 0) {
        if inRoot.contains(descendant) {
          if !eagerPooled.contains(descendant) {
            eagerPooled.insert(descendant)
            eagerPool.append(descendant)
            pool.add(descendant)
          }
        } else if !lazyPooled.contains(descendant) {
          lazyPooled.insert(descendant)
          lazyPool.append(descendant)
          pool.add(descendant)
        }
      }
    }
  }

  if !lazyPool.isEmpty {
    var visitState: [ObjectIdentifier: Int] = [:]
    var cyclic = Set<ObjectIdentifier>()
    func visit(_ nodeId: ObjectIdentifier) throws -> Bool {
      if let state = visitState[nodeId] {
        if state == 1 { return true }
        if state == 2 { return false }
      }
      visitState[nodeId] = 1
      var stack: [GraphValue] = []
      func pushChildren(_ target: GraphValue) throws {
        if case .object(let holderObject) = target {
          for key in holderObject.orderedRawKeys() {
            let child = normalizeGraphNode(try holderObject.get(key), &tableSnapshots)
            if !(try isDeferredValue(target, key, child)) { stack.append(child) }
          }
        } else {
          for child in try getGraphChildren(target, &tableSnapshots) {
            stack.append(child)
          }
        }
      }
      if let node = objectById[nodeId] {
        try pushChildren(node)
      }
      var visitedLocal = Set<ObjectIdentifier>()
      var hasCycle = false
      while !stack.isEmpty {
        let child = normalizeGraphNode(stack.removeLast(), &tableSnapshots)
        guard let childId = child.objectIdentifier else { continue }
        if case .lazy = child { continue }
        if eagerPooled.contains(childId) { continue }
        if lazyPooled.contains(childId) {
          if try visit(childId) {
            hasCycle = true
            cyclic.insert(childId)
          }
          continue
        }
        if !visitedLocal.contains(childId) {
          visitedLocal.insert(childId)
          try pushChildren(child)
        }
      }
      visitState[nodeId] = 2
      if hasCycle { cyclic.insert(nodeId) }
      return hasCycle
    }
    for itemId in lazyPool {
      _ = try visit(itemId)
    }
    if !cyclic.isEmpty {
      var writeIndex = 0
      for readIndex in 0..<lazyPool.count {
        let itemId = lazyPool[readIndex]
        if cyclic.contains(itemId) {
          lazyPooled.remove(itemId)
          if !eagerPooled.contains(itemId) {
            eagerPooled.insert(itemId)
            eagerPool.append(itemId)
          }
        } else {
          lazyPool[writeIndex] = itemId
          writeIndex += 1
        }
      }
      lazyPool.removeSubrange(writeIndex..<lazyPool.count)
    }
  }

  var segments: [GraphValue] = []
  var segmentStarts: [Int] = []
  var lazyPoolStarts: [Int] = []
  let deferredShapes = OrderedSet<Int>()
  var sharedIds: [ObjectIdentifier: Int] = [:]
  var lazyPoolIds: [ObjectIdentifier: Int] = [:]
  for idx in 0..<lazyPool.count {
    lazyPoolIds[lazyPool[idx]] = idx
  }
  var localIds: [ObjectIdentifier: Int]?
  var currentLazyPoolId: ObjectIdentifier?

  func getNumberId(_ value: Double) -> Int {
    let key = value.bitPattern
    if let known = numberIds[key] { return known }
    let id = numbers.count
    numberIds[key] = id
    numbers.append(value)
    return id
  }

  func getStringId(_ text: GraphText) -> Int {
    if let known = stringIds[text] { return known }
    let id = strings.count
    stringIds[text] = id
    if !text.isWellFormed { hasNonWellFormedString = true }
    strings.append(text.string)
    rawStrings.append(text.units)
    return id
  }

  func getShapeId(_ keys: [GraphText]) -> Int {
    let key = graphStringifyShapeKey(keys)
    if let known = shapeIds[key] { return known }
    let id = shapes.count
    shapeIds[key] = id
    for item in keys where !item.isWellFormed {
      hasNonWellFormedShape = true
      break
    }
    shapes.append(keys.map(\.string))
    rawShapes.append(keys)
    return id
  }

  func writeNumber(_ value: Double) throws {
    if !value.isFinite || value.bitPattern == (-0.0).bitPattern {
      let label = value.bitPattern == (-0.0).bitPattern ? "-0" : jsNumberToString(value)
      throw TlaGraphError("A graph can't hold the number \(label)")
    }
    if value.rounded(.towardZero) == value && value >= 0
      && value < Double(graphSmallEnd - graphSmallStart)
    {
      stream.append(Int(value) + graphSmallStart)
      return
    }
    stream.append(graphTagNumber)
    stream.append(getNumberId(value))
  }

  func writeInt(_ value: Int) throws {
    if value >= 0 && value < graphSmallEnd - graphSmallStart {
      stream.append(value + graphSmallStart)
      return
    }
    try writeNumber(Double(value))
  }

  func writeBytesArray(_ tag: Int, _ count: Int, _ bytes: [UInt8]) {
    let offset = (byteLength + 3) / 4 * 4
    byteArrays.append(ByteSliceEntry(offset: offset, bytes: bytes))
    byteLength = offset + bytes.count
    stream.append(graphTagBytes)
    stream.append(tag)
    stream.append(offset)
    stream.append(count)
  }

  func write(_ rawValue: GraphValue) throws {
    let value = normalizeGraphNode(rawValue, &tableSnapshots)
    switch value {
    case .undefined:
      stream.append(graphTagUndefined)
      return
    case .null:
      stream.append(graphTagNull)
      return
    case .bool(let flag):
      stream.append(flag ? graphTagTrue : graphTagFalse)
      return
    case .int(let num):
      try writeInt(num)
      return
    case .double(let num):
      try writeNumber(num)
      return
    case .string(let text):
      stream.append(graphTagString)
      stream.append(getStringId(GraphText(text)))
      return
    case .utf16(let units):
      stream.append(graphTagString)
      stream.append(getStringId(GraphText(utf16: units)))
      return
    case .bigInt(let text):
      stream.append(graphTagBigInt)
      stream.append(getStringId(GraphText(text)))
      return
    case .lazy(let box):
      let segmentIndex = segments.count
      segments.append(box.value)
      stream.append(graphTagDeferred)
      stream.append(segmentIndex)
      return
    case .lazyCell:
      throw TlaGraphError("A graph holds only plain objects")
    case .regExp, .date, .custom, .float64Array, .bytes:
      throw TlaGraphError("A graph holds only plain objects")
    case .array, .object, .map, .set, .int32Array, .uint32Array, .uint8Array, .tokenLocation,
      .tokenRange, .positionTable, .deferredOperator:
      break
    }

    guard let identifier = value.objectIdentifier else {
      throw TlaGraphError("A graph holds only plain objects")
    }

    if identifier != currentLazyPoolId, let lazyId = lazyPoolIds[identifier] {
      stream.append(graphTagLazyRef)
      stream.append(lazyId)
      return
    }
    if let known = sharedIds[identifier] {
      stream.append(graphTagReference)
      stream.append(known)
      return
    }
    if let local = localIds?[identifier] {
      stream.append(graphTagLocal)
      stream.append(local)
      return
    }
    if identifier != currentLazyPoolId && (counts.get(identifier) ?? 0) > 1 {
      if localIds != nil && !pool.has(identifier) {
        let id = localIds!.count
        localIds![identifier] = id
      } else {
        sharedIds[identifier] = sharedIds.count
      }
      stream.append(graphTagShared)
    }

    switch value {
    case .array(let array):
      let elements = array.elements
      if elements.count >= 4 {
        var isAllStrings = true
        for element in elements {
          if element.asGraphText == nil {
            isAllStrings = false
            break
          }
        }
        if isAllStrings {
          stream.append(graphTagStringArray)
          stream.append(elements.count)
          for element in elements {
            stream.append(getStringId(element.asGraphText!))
          }
          return
        }
      }
      stream.append(graphTagArray)
      stream.append(elements.count)
      for element in elements {
        try write(element)
      }
    case .map(let map):
      let entries = map.entries
      if entries.count >= 4 {
        var isStringIntMap = true
        for entry in entries {
          guard entry.key.asGraphText != nil else {
            isStringIntMap = false
            break
          }
          guard let num = entry.value.asDouble, num.isFinite, num.bitPattern != (-0.0).bitPattern,
            num.rounded(.towardZero) == num, num >= 0, num < Double(graphSmallEnd - graphSmallStart)
          else {
            isStringIntMap = false
            break
          }
        }
        if isStringIntMap {
          stream.append(graphTagStringIntMap)
          stream.append(entries.count)
          for entry in entries {
            stream.append(getStringId(entry.key.asGraphText!))
            stream.append(Int(entry.value.asDouble!))
          }
          return
        }
      }
      stream.append(graphTagMap)
      stream.append(entries.count)
      for entry in entries {
        try write(entry.key)
        try write(entry.value)
      }
    case .set(let set):
      let items = set.items
      stream.append(graphTagSet)
      stream.append(items.count)
      for item in items {
        try write(item)
      }
    case .int32Array(let array):
      let values = array.values
      if values.count >= graphBytesLength {
        var raw: [UInt8] = []
        raw.reserveCapacity(values.count * 4)
        for item in values {
          let bits = UInt32(bitPattern: item).littleEndian
          raw.append(UInt8(truncatingIfNeeded: bits))
          raw.append(UInt8(truncatingIfNeeded: bits >> 8))
          raw.append(UInt8(truncatingIfNeeded: bits >> 16))
          raw.append(UInt8(truncatingIfNeeded: bits >> 24))
        }
        writeBytesArray(graphTagInt32Array, values.count, raw)
        return
      }
      stream.append(graphTagInt32Array)
      stream.append(values.count)
      for item in values {
        try writeInt(Int(item))
      }
    case .uint32Array(let array):
      let values = array.values
      if values.count >= graphBytesLength {
        var raw: [UInt8] = []
        raw.reserveCapacity(values.count * 4)
        for item in values {
          let bits = item.littleEndian
          raw.append(UInt8(truncatingIfNeeded: bits))
          raw.append(UInt8(truncatingIfNeeded: bits >> 8))
          raw.append(UInt8(truncatingIfNeeded: bits >> 16))
          raw.append(UInt8(truncatingIfNeeded: bits >> 24))
        }
        writeBytesArray(graphTagUInt32Array, values.count, raw)
        return
      }
      stream.append(graphTagUInt32Array)
      stream.append(values.count)
      for item in values {
        try writeNumber(Double(item))
      }
    case .uint8Array(let array):
      let values = array.values
      if values.count >= graphBytesLength {
        writeBytesArray(graphTagUInt8Array, values.count, values)
        return
      }
      stream.append(graphTagUInt8Array)
      stream.append(values.count)
      for item in values {
        stream.append(Int(item) + graphSmallStart)
      }
    case .tokenLocation(let location):
      stream.append(graphTagLocation)
      try writeInt(location.line)
      try writeInt(location.column)
      try write(.positionTable(location.table))
      try writeInt(location.startToken + 1)
      try writeInt(location.endToken + 1)
    case .tokenRange(let range):
      stream.append(graphTagRange)
      try write(.string(range.module))
      try write(.positionTable(range.table))
      try writeInt(range.startToken)
      try writeInt(range.endToken)
    case .positionTable(let table):
      let snapshot = getTableSnapshot(table, &tableSnapshots)
      let shape = getShapeId(positionTableKeys)
      stream.append(graphTagObject)
      stream.append(shape)
      for child in snapshot.children {
        try write(child)
      }
    case .object(let object):
      let keys = object.orderedRawKeys()
      let shape = getShapeId(keys)
      stream.append(graphTagObject)
      stream.append(shape)
      for key in keys {
        let child = normalizeGraphNode(try object.get(key), &tableSnapshots)
        if try isDeferredValue(value, key, child) {
          deferredShapes.add(shape)
          let segmentIndex = segments.count
          segments.append(child)
          stream.append(graphTagDeferred)
          stream.append(segmentIndex)
        } else {
          try write(child)
        }
      }
    case .deferredOperator(let def):
      let keys: [GraphText] = [
        GraphText("kind"), GraphText("name"), GraphText("params"), GraphText("head"),
        GraphText("body"), GraphText("bodyRange"), GraphText("isLocal"),
        GraphText("isRecursive"), GraphText("location"),
      ]
      let shape = getShapeId(keys)
      stream.append(graphTagObject)
      stream.append(shape)
      try write(def.kind)
      try write(def.name)
      try write(def.params)
      try write(def.head)
      try write(try def.getBody())
      try write(def.bodyRange)
      try write(def.isLocal)
      try write(def.isRecursive)
      try write(def.location)
    default:
      throw TlaGraphError("A graph holds only plain objects")
    }
  }

  stream.append(eagerPool.count)
  for itemId in eagerPool {
    if let item = objectById[itemId] {
      try write(item)
    }
  }
  try write(root)
  for segmentIndex in 0..<segments.count {
    localIds = [:]
    segmentStarts.append(stream.count)
    try write(segments[segmentIndex])
  }
  for poolIdx in 0..<lazyPool.count {
    localIds = [:]
    lazyPoolStarts.append(stream.count)
    let itemId = lazyPool[poolIdx]
    currentLazyPoolId = itemId
    if let item = objectById[itemId] {
      try write(item)
    }
  }
  currentLazyPoolId = nil

  var bytes = [UInt8](repeating: 0, count: byteLength)
  for entry in byteArrays {
    bytes.replaceSubrange(entry.offset..<(entry.offset + entry.bytes.count), with: entry.bytes)
  }

  var digits: [UInt8] = []
  digits.reserveCapacity(stream.count)
  var starts: [Int32] = []
  var lazyStarts: [Int32] = []
  for index in 0..<stream.count {
    let value = stream[index]
    while starts.count < segmentStarts.count && index == segmentStarts[starts.count] {
      starts.append(Int32(digits.count))
    }
    while lazyStarts.count < lazyPoolStarts.count && index == lazyPoolStarts[lazyStarts.count] {
      lazyStarts.append(Int32(digits.count))
    }
    var rest = value
    while true {
      let isLast = rest < 32
      digits.append(graphDigits[(rest % 32) + (isLast ? 0 : 32)])
      if isLast { break }
      rest /= 32
    }
  }
  while starts.count < segmentStarts.count { starts.append(Int32(digits.count)) }
  while lazyStarts.count < lazyPoolStarts.count { lazyStarts.append(Int32(digits.count)) }

  let tables: EncodedGraph.Tables
  if segments.isEmpty && lazyStarts.isEmpty {
    tables = EncodedGraph.Tables(
      strings: strings,
      shapes: shapes,
      numbers: numbers,
      rawStrings: hasNonWellFormedString ? rawStrings : nil,
      rawShapes: hasNonWellFormedShape ? rawShapes : nil
    )
  } else if lazyStarts.isEmpty {
    tables = EncodedGraph.Tables(
      strings: strings,
      shapes: shapes,
      numbers: numbers,
      segments: starts,
      deferredShapes: deferredShapes.items,
      rawStrings: hasNonWellFormedString ? rawStrings : nil,
      rawShapes: hasNonWellFormedShape ? rawShapes : nil
    )
  } else {
    tables = EncodedGraph.Tables(
      strings: strings,
      shapes: shapes,
      numbers: numbers,
      segments: starts,
      deferredShapes: deferredShapes.items,
      lazyPool: lazyStarts,
      rawStrings: hasNonWellFormedString ? rawStrings : nil,
      rawShapes: hasNonWellFormedShape ? rawShapes : nil
    )
  }

  return EncodedGraph(
    tables: tables,
    stream: String(decoding: digits, as: UTF8.self),
    bytes: byteLength == 0 ? nil : graphEncodeBase64(bytes)
  )
}
