/// tla-ts src/graph-codec.ts
import Foundation

final class TlaGraphError: TlaError, @unchecked Sendable {}

struct GraphText: Hashable, CustomStringConvertible {
  let units: [UInt16]

  init(_ string: String) {
    units = Array(string.utf16)
  }

  init(utf16 units: [UInt16]) {
    self.units = units
  }

  var isWellFormed: Bool {
    var index = 0
    let count = units.count
    while index < count {
      let unit = units[index]
      if unit >= 0xd800 && unit <= 0xdbff {
        guard index + 1 < count else { return false }
        let trail = units[index + 1]
        guard trail >= 0xdc00 && trail <= 0xdfff else { return false }
        index += 2
      } else if unit >= 0xdc00 && unit <= 0xdfff {
        return false
      } else {
        index += 1
      }
    }
    return true
  }

  var string: String {
    String(decoding: units, as: UTF16.self)
  }

  var description: String { string }
}

final class GraphArray {
  var elements: [GraphValue]

  init(_ elements: [GraphValue] = []) {
    self.elements = elements
  }

  var count: Int { elements.count }

  subscript(_ index: Int) -> GraphValue {
    get { elements[index] }
    set { elements[index] = newValue }
  }
}

final class GraphObject {
  struct DeferredSlot {
    let segment: Int
    let decode: (Int) throws -> GraphValue
    let onDeferred: ((GraphValue, String, GraphValue) -> Void)?
    var isDecoded: Bool = false
    var value: GraphValue = .undefined
  }

  private var entries: OrderedMap<GraphText, GraphValue>
  private var deferredSlots: [GraphText: DeferredSlot]?

  init(_ entries: [(GraphText, GraphValue)] = []) {
    self.entries = OrderedMap()
    for (key, value) in entries {
      self.entries.set(key, value)
    }
  }

  init(_ entries: [(String, GraphValue)]) {
    self.entries = OrderedMap()
    for (key, value) in entries {
      self.entries.set(GraphText(key), value)
    }
  }

  convenience init(keys: [GraphText], values: [GraphValue]) {
    var pairs: [(GraphText, GraphValue)] = []
    pairs.reserveCapacity(keys.count)
    for index in 0..<keys.count {
      pairs.append((keys[index], values[index]))
    }
    self.init(pairs)
  }

  var rawKeys: [GraphText] {
    entries.entries.map(\.key)
  }

  var keys: [String] {
    entries.entries.map(\.key.string)
  }

  var count: Int { entries.size }

  func has(_ key: GraphText) -> Bool {
    entries.has(key)
  }

  func has(_ key: String) -> Bool {
    entries.has(GraphText(key))
  }

  func get(_ key: GraphText) throws -> GraphValue {
    if var slot = deferredSlots?[key] {
      if slot.isDecoded { return slot.value }
      let decoded = try slot.decode(slot.segment)
      slot.isDecoded = true
      slot.value = decoded
      if let callback = slot.onDeferred {
        deferredSlots?[key] = nil
        entries.set(key, decoded)
        callback(.object(self), key.string, decoded)
      } else {
        deferredSlots?[key] = slot
        entries.set(key, decoded)
      }
      return decoded
    }
    return entries.get(key) ?? .undefined
  }

  func get(_ key: String) throws -> GraphValue {
    try get(GraphText(key))
  }

  func getExisting(_ key: GraphText) -> GraphValue {
    entries.get(key) ?? .undefined
  }

  func isDeferred(_ key: GraphText) -> Bool {
    guard let slot = deferredSlots?[key] else { return false }
    return !slot.isDecoded
  }

  func isDeferred(_ key: String) -> Bool {
    isDeferred(GraphText(key))
  }

  func set(_ key: GraphText, _ value: GraphValue) {
    deferredSlots?[key] = nil
    entries.set(key, value)
  }

  func set(_ key: String, _ value: GraphValue) {
    set(GraphText(key), value)
  }

  func setDeferred(
    _ key: GraphText,
    segment: Int,
    decode: @escaping (Int) throws -> GraphValue,
    onDeferred: ((GraphValue, String, GraphValue) -> Void)?
  ) {
    if deferredSlots == nil { deferredSlots = [:] }
    deferredSlots?[key] = DeferredSlot(segment: segment, decode: decode, onDeferred: onDeferred)
    entries.set(key, .undefined)
  }

  func setPlaceholder(_ key: GraphText) {
    entries.set(key, .undefined)
  }

  func orderedRawKeys() -> [GraphText] {
    jsObjectKeys(entries.entries.map(\.key))
  }

  func orderedEntries() throws -> [(GraphText, GraphValue)] {
    let orderedKeys = orderedRawKeys()
    var result: [(GraphText, GraphValue)] = []
    result.reserveCapacity(orderedKeys.count)
    for key in orderedKeys {
      result.append((key, try get(key)))
    }
    return result
  }

  func rawEntries() -> [(key: GraphText, value: GraphValue)] {
    entries.entries
  }
}

struct GraphMapKey: Hashable {
  let value: GraphValue

  static func == (lhs: GraphMapKey, rhs: GraphMapKey) -> Bool {
    lhs.value.isSameValueZero(rhs.value)
  }

  func hash(into hasher: inout Hasher) {
    value.hashSameValueZero(into: &hasher)
  }
}

final class GraphMap {
  private var storage: OrderedMap<GraphMapKey, (key: GraphValue, value: GraphValue)>

  init(_ entries: [(GraphValue, GraphValue)] = []) {
    storage = OrderedMap()
    for (key, value) in entries {
      set(key, value)
    }
  }

  var size: Int { storage.size }

  var entries: [(key: GraphValue, value: GraphValue)] {
    storage.entries.map(\.value)
  }

  func has(_ key: GraphValue) -> Bool {
    storage.has(GraphMapKey(value: key))
  }

  func get(_ key: GraphValue) -> GraphValue? {
    storage.get(GraphMapKey(value: key))?.value
  }

  func set(_ key: GraphValue, _ value: GraphValue) {
    let mapKey = GraphMapKey(value: key)
    if let existing = storage.get(mapKey) {
      storage.set(mapKey, (key: existing.key, value: value))
    } else {
      storage.set(mapKey, (key: key, value: value))
    }
  }

  func delete(_ key: GraphValue) {
    storage.delete(GraphMapKey(value: key))
  }
}

final class GraphSet {
  private var storage: OrderedSet<GraphMapKey>

  init(_ items: [GraphValue] = []) {
    storage = OrderedSet()
    for item in items {
      add(item)
    }
  }

  var size: Int { storage.size }

  var items: [GraphValue] {
    storage.items.map(\.value)
  }

  func has(_ value: GraphValue) -> Bool {
    storage.has(GraphMapKey(value: value))
  }

  func add(_ value: GraphValue) {
    storage.add(GraphMapKey(value: value))
  }

  func delete(_ value: GraphValue) {
    storage.delete(GraphMapKey(value: value))
  }
}

final class GraphInt32Array {
  var values: [Int32]

  init(_ values: [Int32] = []) {
    self.values = values
  }

  init(count: Int) {
    values = [Int32](repeating: 0, count: count)
  }

  var count: Int { values.count }
}

final class GraphUInt32Array {
  var values: [UInt32]

  init(_ values: [UInt32] = []) {
    self.values = values
  }

  init(count: Int) {
    values = [UInt32](repeating: 0, count: count)
  }

  var count: Int { values.count }
}

final class GraphUInt8Array {
  var values: [UInt8]

  init(_ values: [UInt8] = []) {
    self.values = values
  }

  init(count: Int) {
    values = [UInt8](repeating: 0, count: count)
  }

  var count: Int { values.count }
}

final class GraphFloat64Array {
  var values: [Double]

  init(_ values: [Double] = []) {
    self.values = values
  }

  var count: Int { values.count }
}

final class GraphBytes {
  var values: [UInt8]

  init(_ values: [UInt8] = []) {
    self.values = values
  }

  var count: Int { values.count }
}

final class GraphRegExp {
  let pattern: String
  let flags: String

  init(pattern: String, flags: String = "") {
    self.pattern = pattern
    self.flags = flags
  }
}

final class GraphDate {
  let timestamp: Double

  init(timestamp: Double) {
    self.timestamp = timestamp
  }
}

final class GraphCustom {
  let name: String
  let payload: GraphValue

  init(name: String, payload: GraphValue = .undefined) {
    self.name = name
    self.payload = payload
  }
}

final class LazyBox<Value> {
  let value: Value

  init(_ value: Value) {
    self.value = value
  }
}

final class LazyCell<Value> {
  private let decode: (Int) throws -> GraphValue
  let segment: Int

  init(_ decode: @escaping (Int) throws -> GraphValue, _ segment: Int) {
    self.decode = decode
    self.segment = segment
  }

  func get() throws -> Value {
    let decoded = try decode(segment)
    if let value = decoded as? Value {
      return value
    }
    throw TlaGraphError("A lazy cell produced an unexpected value type")
  }
}

extension LazyCell where Value == GraphValue {
  func get() throws -> GraphValue {
    try decode(segment)
  }
}

final class DeferredOperatorDefinition {
  var kind: GraphValue
  var name: GraphValue
  var params: GraphValue
  var head: GraphValue
  var bodyRange: GraphValue
  var isLocal: GraphValue
  var isRecursive: GraphValue
  var location: GraphValue
  private var decode: ((Int) throws -> GraphValue)?
  private let segment: Int
  private var isBodyUndecided: Bool = true
  private var bodyValue: GraphValue = .undefined
  private var onDeferred: ((GraphValue, String, GraphValue) -> Void)?
  private var group: GraphValue = .undefined

  init(
    kind: GraphValue,
    name: GraphValue,
    params: GraphValue,
    head: GraphValue,
    segment: Int,
    bodyRange: GraphValue,
    isLocal: GraphValue,
    isRecursive: GraphValue,
    location: GraphValue,
    decode: @escaping (Int) throws -> GraphValue,
    onDeferred: ((GraphValue, String, GraphValue) -> Void)?
  ) {
    self.kind = kind
    self.name = name
    self.params = params
    self.head = head
    self.bodyRange = bodyRange
    self.isLocal = isLocal
    self.isRecursive = isRecursive
    self.location = location
    self.decode = decode
    self.segment = segment
    self.onDeferred = onDeferred
  }

  func getBody() throws -> GraphValue {
    if !isBodyUndecided { return bodyValue }
    guard let decoder = decode else { return bodyValue }
    let value = try decoder(segment)
    bodyValue = value
    isBodyUndecided = false
    decode = nil
    let callback = onDeferred
    onDeferred = nil
    callback?(.deferredOperator(self), "body", value)
    return value
  }

  func setBody(_ value: GraphValue) {
    bodyValue = value
    isBodyUndecided = false
    decode = nil
    onDeferred = nil
  }

  var isBodyDeferred: Bool { isBodyUndecided }

  func getGroup() -> GraphValue { group }

  func setGroup(_ group: GraphValue) { self.group = group }

  func takeGroup() -> GraphValue {
    let current = group
    group = .undefined
    return current
  }

  func toGraphObject() throws -> GraphObject {
    GraphObject([
      ("kind", kind),
      ("name", name),
      ("params", params),
      ("head", head),
      ("body", try getBody()),
      ("bodyRange", bodyRange),
      ("isLocal", isLocal),
      ("isRecursive", isRecursive),
      ("location", location),
    ])
  }
}

final class GraphPositionTable: PositionTable {
  let object: GraphObject

  init(_ object: GraphObject) {
    self.object = object
  }

  var module: String {
    jsToString(object.getExisting(GraphText("module")))
  }

  var lines: [Int32] {
    guard case .int32Array(let array) = object.getExisting(GraphText("lines")) else { return [] }
    return array.values
  }

  var columns: [Int32] {
    guard case .int32Array(let array) = object.getExisting(GraphText("columns")) else { return [] }
    return array.values
  }

  var endColumns: [Int32] {
    guard case .int32Array(let array) = object.getExisting(GraphText("endColumns")) else {
      return []
    }
    return array.values
  }
}

enum GraphValue {
  case null
  case undefined
  case bool(Bool)
  case int(Int)
  case double(Double)
  case bigInt(String)
  case string(String)
  case utf16([UInt16])
  case bytes(GraphBytes)
  case int32Array(GraphInt32Array)
  case uint32Array(GraphUInt32Array)
  case uint8Array(GraphUInt8Array)
  case float64Array(GraphFloat64Array)
  case array(GraphArray)
  case object(GraphObject)
  case map(GraphMap)
  case set(GraphSet)
  case regExp(GraphRegExp)
  case date(GraphDate)
  case lazy(LazyBox<GraphValue>)
  case lazyCell(LazyCell<GraphValue>)
  case tokenLocation(TokenLocation)
  case tokenRange(TokenRange)
  case positionTable(PositionTable)
  case deferredOperator(DeferredOperatorDefinition)
  case custom(GraphCustom)

  var isObject: Bool {
    objectIdentifier != nil
  }

  var objectIdentifier: ObjectIdentifier? {
    switch self {
    case .bytes(let ref): return ObjectIdentifier(ref)
    case .int32Array(let ref): return ObjectIdentifier(ref)
    case .uint32Array(let ref): return ObjectIdentifier(ref)
    case .uint8Array(let ref): return ObjectIdentifier(ref)
    case .float64Array(let ref): return ObjectIdentifier(ref)
    case .array(let ref): return ObjectIdentifier(ref)
    case .object(let ref): return ObjectIdentifier(ref)
    case .map(let ref): return ObjectIdentifier(ref)
    case .set(let ref): return ObjectIdentifier(ref)
    case .regExp(let ref): return ObjectIdentifier(ref)
    case .date(let ref): return ObjectIdentifier(ref)
    case .lazy(let ref): return ObjectIdentifier(ref)
    case .lazyCell(let ref): return ObjectIdentifier(ref)
    case .tokenLocation(let ref): return ObjectIdentifier(ref)
    case .tokenRange(let ref): return ObjectIdentifier(ref)
    case .positionTable(let ref):
      if let tableObject = ref as? GraphPositionTable {
        return ObjectIdentifier(tableObject.object)
      }
      return ObjectIdentifier(ref as AnyObject)
    case .deferredOperator(let ref): return ObjectIdentifier(ref)
    case .custom(let ref): return ObjectIdentifier(ref)
    case .null, .undefined, .bool, .int, .double, .bigInt, .string, .utf16:
      return nil
    }
  }

  var asGraphText: GraphText? {
    switch self {
    case .string(let text): return GraphText(text)
    case .utf16(let units): return GraphText(utf16: units)
    default: return nil
    }
  }

  var asDouble: Double? {
    switch self {
    case .int(let value): return Double(value)
    case .double(let value): return value
    default: return nil
    }
  }

  var isPlainObject: Bool {
    if case .object = self { return true }
    if case .positionTable = self { return true }
    return false
  }

  func isSameValueZero(_ other: GraphValue) -> Bool {
    switch (self, other) {
    case (.undefined, .undefined), (.null, .null):
      return true
    case (.bool(let lhs), .bool(let rhs)):
      return lhs == rhs
    case (.int(let lhs), .int(let rhs)):
      return lhs == rhs
    case (.double(let lhs), .double(let rhs)):
      if lhs.isNaN && rhs.isNaN { return true }
      return lhs == rhs
    case (.int(let lhs), .double(let rhs)):
      return !rhs.isNaN && Double(lhs) == rhs
    case (.double(let lhs), .int(let rhs)):
      return !lhs.isNaN && lhs == Double(rhs)
    case (.bigInt(let lhs), .bigInt(let rhs)):
      return lhs == rhs
    case (.string(let lhs), .string(let rhs)):
      return lhs == rhs
    case (.utf16(let lhs), .utf16(let rhs)):
      return lhs == rhs
    case (.string(let lhs), .utf16(let rhs)):
      return Array(lhs.utf16) == rhs
    case (.utf16(let lhs), .string(let rhs)):
      return lhs == Array(rhs.utf16)
    default:
      if let lhs = self.objectIdentifier, let rhs = other.objectIdentifier {
        return lhs == rhs
      }
      return false
    }
  }

  func hashSameValueZero(into hasher: inout Hasher) {
    switch self {
    case .undefined:
      hasher.combine(0 as UInt8)
    case .null:
      hasher.combine(1 as UInt8)
    case .bool(let flag):
      hasher.combine(2 as UInt8)
      hasher.combine(flag)
    case .int(let value):
      hasher.combine(3 as UInt8)
      let asFloat = Double(value)
      hasher.combine(asFloat == 0 ? 0.0.bitPattern : asFloat.bitPattern)
    case .double(let value):
      hasher.combine(3 as UInt8)
      if value.isNaN {
        hasher.combine(Double.nan.bitPattern)
      } else if value == 0 {
        hasher.combine(0.0.bitPattern)
      } else {
        hasher.combine(value.bitPattern)
      }
    case .bigInt(let text):
      hasher.combine(4 as UInt8)
      hasher.combine(text)
    case .string(let text):
      hasher.combine(5 as UInt8)
      hasher.combine(Array(text.utf16))
    case .utf16(let units):
      hasher.combine(5 as UInt8)
      hasher.combine(units)
    default:
      hasher.combine(6 as UInt8)
      if let identifier = objectIdentifier {
        hasher.combine(identifier)
      }
    }
  }
}

struct EncodedGraph {
  struct Tables {
    var strings: [String]
    var shapes: [[String]]
    var numbers: [Double]
    var segments: [Int32]?
    var deferredShapes: [Int]?
    var lazyPool: [Int32]?
    var rawStrings: [[UInt16]]?
    var rawShapes: [[GraphText]]?

    init(
      strings: [String],
      shapes: [[String]],
      numbers: [Double],
      segments: [Int32]? = nil,
      deferredShapes: [Int]? = nil,
      lazyPool: [Int32]? = nil,
      rawStrings: [[UInt16]]? = nil,
      rawShapes: [[GraphText]]? = nil
    ) {
      self.strings = strings
      self.shapes = shapes
      self.numbers = numbers
      self.segments = segments
      self.deferredShapes = deferredShapes
      self.lazyPool = lazyPool
      self.rawStrings = rawStrings
      self.rawShapes = rawShapes
    }
  }

  var tables: Tables
  var stream: String
  var bytes: String?
  var streamBytes: [UInt8]?
  var isBinaryStream: Bool?
  var rawBytes: [UInt8]?

  init(
    tables: Tables,
    stream: String,
    bytes: String? = nil,
    streamBytes: [UInt8]? = nil,
    isBinaryStream: Bool? = nil,
    rawBytes: [UInt8]? = nil
  ) {
    self.tables = tables
    self.stream = stream
    self.bytes = bytes
    self.streamBytes = streamBytes
    self.isBinaryStream = isBinaryStream
    self.rawBytes = rawBytes
  }
}

struct BinaryStreamConversion {
  let bytes: [UInt8]
  let starts: [Int32]?
  let lazyStarts: [Int32]?
}

struct AsciiStreamConversion {
  let stream: String
  let starts: [Int32]?
  let lazyStarts: [Int32]?
}

struct GraphReviver {
  let keys: [String]
  let revive: (GraphObject) throws -> GraphValue

  init(keys: [String], revive: @escaping (GraphObject) throws -> GraphValue) {
    self.keys = keys
    self.revive = revive
  }
}

struct DecodeGraphOptions {
  var onDeferred: ((GraphValue, String, GraphValue) -> Void)?
  var deferredObjects: OrderedSet<ObjectIdentifier>?

  init(
    onDeferred: ((GraphValue, String, GraphValue) -> Void)? = nil,
    deferredObjects: OrderedSet<ObjectIdentifier>? = nil
  ) {
    self.onDeferred = onDeferred
    self.deferredObjects = deferredObjects
  }
}
