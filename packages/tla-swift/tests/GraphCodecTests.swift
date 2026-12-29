import Foundation
import XCTest

@testable import TLA

final class GraphCodecTests: XCTestCase {
  private static let seeds: [UInt64] = [
    68_413_358_564_893_180,
    21_465_249_823_241_281,
    49_581_193_107_388_091,
    7_403_307_045_039_314,
    63_885_276_948_194_626,
  ]

  private static let iterationsPerSeed = 100

  func testDecodesWhatItEncodes() throws {
    for seed in Self.seeds {
      var rng = SplitMix64(seed: seed)
      for iteration in 0..<Self.iterationsPerSeed {
        let value = nextGraphValue(&rng, depth: 3)
        let decoded = try decodeGraph(encodeGraph(value))
        XCTAssertTrue(
          graphValuesEqual(decoded, value),
          "seed \(seed) iteration \(iteration): decoded value differed from input"
        )
      }
    }
  }

  func testSurvivesJsonRoundTrip() throws {
    for seed in Self.seeds {
      var rng = SplitMix64(seed: seed)
      for iteration in 0..<Self.iterationsPerSeed {
        let value = nextGraphValue(&rng, depth: 3)
        let encoded = try encodeGraph(value)
        let json = try encodeGraphToJson(encoded)
        let parsed = try decodeGraphFromJson(json)
        let decoded = try decodeGraph(parsed)
        XCTAssertTrue(
          graphValuesEqual(decoded, value),
          "seed \(seed) iteration \(iteration): JSON round-trip value differed from input"
        )
      }
    }
  }

  func testStoresNumberExactlyOrRefusesIt() throws {
    let edgeCases: [Double] = [
      0.0,
      -0.0,
      1.0,
      -1.0,
      0.5,
      -0.5,
      Double(graphSmallEnd - graphSmallStart - 1),
      Double(graphSmallEnd - graphSmallStart),
      Double.leastNonzeroMagnitude,
      -Double.leastNonzeroMagnitude,
      Double.leastNormalMagnitude,
      -Double.leastNormalMagnitude,
      Double.greatestFiniteMagnitude,
      -Double.greatestFiniteMagnitude,
      Double.pi,
      -Double.pi,
      Double.infinity,
      -Double.infinity,
      Double.nan,
      Double.signalingNaN,
      Double(bitPattern: 0x7ff8_0000_0000_0001),
      Double(bitPattern: 0xfff8_0000_0000_0000),
    ]

    for value in edgeCases {
      try verifyNumberProperty(value, context: "edge \(value.bitPattern)")
    }

    for seed in Self.seeds {
      var rng = SplitMix64(seed: seed)
      for iteration in 0..<Self.iterationsPerSeed {
        let value = nextFloat64(&rng)
        try verifyNumberProperty(value, context: "seed \(seed) iteration \(iteration)")
      }
    }
  }

  func testKeepsOneObjectForValueHeldTwice() throws {
    for seed in Self.seeds {
      var rng = SplitMix64(seed: seed)
      for iteration in 0..<Self.iterationsPerSeed {
        let value = nextGraphValue(&rng, depth: 3)
        let first = GraphArray([value])
        let second = GraphArray([value])
        let expected = GraphObject([
          ("left", .array(first)),
          ("right", .array(second)),
        ])
        let input = GraphObject([
          ("left", .array(first)),
          ("right", .array(first)),
        ])
        let decoded = try decodeGraph(encodeGraph(.object(input)))
        XCTAssertTrue(
          graphValuesEqual(decoded, .object(expected)),
          "seed \(seed) iteration \(iteration): decoded object differed from expected"
        )
        guard case .object(let decodedObject) = decoded else {
          XCTFail("seed \(seed) iteration \(iteration): decoded value is not an object")
          continue
        }
        let left = try decodedObject.get("left")
        let right = try decodedObject.get("right")
        guard case .array(let leftArray) = left, case .array(let rightArray) = right else {
          XCTFail("seed \(seed) iteration \(iteration): left/right are not arrays")
          continue
        }
        XCTAssertTrue(
          leftArray === rightArray,
          "seed \(seed) iteration \(iteration): shared array was duplicated"
        )
      }
    }
  }

  private func verifyNumberProperty(_ value: Double, context: String) throws {
    let wrapped = GraphValue.array(GraphArray([.double(value)]))
    let isStorable = value.isFinite && value.bitPattern != (-0.0).bitPattern
    if isStorable {
      let decoded = try decodeGraph(encodeGraph(wrapped))
      guard case .array(let array) = decoded, array.count == 1 else {
        XCTFail("\(context): expected single-element array")
        return
      }
      switch array[0] {
      case .double(let actual):
        XCTAssertEqual(
          actual.bitPattern, value.bitPattern, "\(context): double bit pattern mismatch")
      case .int(let actual):
        let widened = Double(actual)
        XCTAssertEqual(widened.bitPattern, value.bitPattern, "\(context): int bit pattern mismatch")
      default:
        XCTFail("\(context): expected numeric element")
      }
    } else {
      do {
        _ = try encodeGraph(wrapped)
        XCTFail("\(context): expected TlaGraphError for non-storable number \(value)")
      } catch is TlaGraphError {
      }
    }
  }
}

private struct SplitMix64 {
  private var state: UInt64

  init(seed: UInt64) {
    state = seed
  }

  mutating func nextUInt64() -> UInt64 {
    state &+= 0x9e37_79b9_7f4a_7c15
    var z = state
    z = (z ^ (z >> 30)) &* 0xbf58_476d_1ce4_e5b9
    z = (z ^ (z >> 27)) &* 0x94d0_49bb_1331_11eb
    return z ^ (z >> 31)
  }

  mutating func nextInt(in range: ClosedRange<Int>) -> Int {
    let span = UInt64(bitPattern: Int64(range.upperBound) &- Int64(range.lowerBound)) &+ 1
    let value = span == 0 ? nextUInt64() : nextUInt64() % span
    return Int(truncatingIfNeeded: Int64(bitPattern: value) &+ Int64(range.lowerBound))
  }

  mutating func nextBool() -> Bool {
    (nextUInt64() & 1) == 1
  }

  mutating func nextInt32() -> Int32 {
    Int32(bitPattern: UInt32(truncatingIfNeeded: nextUInt64()))
  }

  mutating func nextInt64() -> Int64 {
    Int64(bitPattern: nextUInt64())
  }
}

private func nextFloat64(_ rng: inout SplitMix64) -> Double {
  switch rng.nextInt(in: 0...9) {
  case 0:
    return 0.0
  case 1:
    return -0.0
  case 2:
    return Double.infinity
  case 3:
    return -Double.infinity
  case 4:
    return Double.nan
  case 5:
    return Double(rng.nextInt(in: -1000...1000))
  case 6:
    let exponent = rng.nextInt(in: -20...20)
    let mantissa = Double(rng.nextInt(in: -10_000...10_000))
    return scalbn(mantissa, exponent)
  default:
    return Double(bitPattern: rng.nextUInt64())
  }
}

private func nextStoredNumber(_ rng: inout SplitMix64) -> Double {
  while true {
    let value = nextFloat64(&rng)
    if value.isFinite && value.bitPattern != (-0.0).bitPattern {
      return value
    }
  }
}

private func nextText(_ rng: inout SplitMix64) -> String {
  let length = rng.nextInt(in: 0...12)
  var scalars: [UnicodeScalar] = []
  scalars.reserveCapacity(length)
  let special: [UnicodeScalar] = [
    "\0", "\u{0008}", "\t", "\n", "\u{000c}", "\r", "\u{001f}",
    " ", "\"", "\\", "/", "a", "Z", "0", "9", "_", "-",
    "\u{00e9}", "\u{03c0}", "\u{03bb}", "\u{4e2d}", "\u{1f600}",
  ]
  for _ in 0..<length {
    if rng.nextInt(in: 0...3) == 0 {
      scalars.append(special[rng.nextInt(in: 0...(special.count - 1))])
    } else {
      let code = UInt32(rng.nextInt(in: 0x20...0x7e))
      if let scalar = UnicodeScalar(code) {
        scalars.append(scalar)
      }
    }
  }
  var result = String.UnicodeScalarView()
  result.append(contentsOf: scalars)
  return String(result)
}

private func formatInt64Product(_ lhs: Int64, _ rhs: Int64) -> String {
  let isNegative = (lhs < 0) != (rhs < 0)
  let absLhs = lhs < 0 ? UInt64(0) &- UInt64(bitPattern: lhs) : UInt64(bitPattern: lhs)
  let absRhs = rhs < 0 ? UInt64(0) &- UInt64(bitPattern: rhs) : UInt64(bitPattern: rhs)
  let product = absLhs.multipliedFullWidth(by: absRhs)
  var high = product.high
  var low = product.low
  if high == 0 && low == 0 { return "0" }
  var digits: [UInt8] = []
  let base: UInt64 = 10
  while high != 0 || low != 0 {
    let remHigh = high % base
    high /= base
    let combined = (high: remHigh, low: low)
    let (quotient, remainder) = base.dividingFullWidth(combined)
    low = quotient
    digits.append(UInt8(ascii: "0") + UInt8(remainder))
  }
  if isNegative { digits.append(UInt8(ascii: "-")) }
  digits.reverse()
  return String(decoding: digits, as: UTF8.self)
}

private func nextGraphValue(_ rng: inout SplitMix64, depth: Int) -> GraphValue {
  let upper = depth > 0 ? 12 : 8
  switch rng.nextInt(in: 0...upper) {
  case 0:
    return .undefined
  case 1:
    return .null
  case 2:
    return .bool(rng.nextBool())
  case 3:
    return .int(rng.nextInt(in: -5...5))
  case 4:
    return .double(nextStoredNumber(&rng))
  case 5:
    return .bigInt(formatInt64Product(rng.nextInt64(), rng.nextInt64()))
  case 6:
    return .string(nextText(&rng))
  case 7:
    let count = rng.nextInt(in: 0...4)
    var values: [Int32] = []
    values.reserveCapacity(count)
    for _ in 0..<count { values.append(rng.nextInt32()) }
    return .int32Array(GraphInt32Array(values))
  case 8:
    let count = rng.nextInt(in: 0...4)
    var values: [UInt8] = []
    values.reserveCapacity(count)
    for _ in 0..<count { values.append(UInt8(rng.nextInt(in: 0...255))) }
    return .uint8Array(GraphUInt8Array(values))
  case 9:
    let count = rng.nextInt(in: 0...4)
    var items: [GraphValue] = []
    items.reserveCapacity(count)
    for _ in 0..<count { items.append(nextGraphValue(&rng, depth: depth - 1)) }
    return .array(GraphArray(items))
  case 10:
    let count = rng.nextInt(in: 0...4)
    let object = GraphObject()
    for _ in 0..<count {
      object.set(nextText(&rng), nextGraphValue(&rng, depth: depth - 1))
    }
    return .object(object)
  case 11:
    let count = rng.nextInt(in: 0...3)
    let map = GraphMap()
    for _ in 0..<count {
      let key = nextGraphValue(&rng, depth: depth - 1)
      let val = nextGraphValue(&rng, depth: depth - 1)
      map.set(key, val)
    }
    return .map(map)
  default:
    let count = rng.nextInt(in: 0...3)
    let set = GraphSet()
    for _ in 0..<count {
      set.add(nextGraphValue(&rng, depth: depth - 1))
    }
    return .set(set)
  }
}

private func graphValuesEqual(_ lhs: GraphValue, _ rhs: GraphValue) -> Bool {
  switch (lhs, rhs) {
  case (.undefined, .undefined), (.null, .null):
    return true
  case (.bool(let a), .bool(let b)):
    return a == b
  case (.int(let a), .int(let b)):
    return a == b
  case (.double(let a), .double(let b)):
    return a.bitPattern == b.bitPattern
  case (.int(let a), .double(let b)):
    return b.isFinite && b.bitPattern != (-0.0).bitPattern && Double(a) == b
  case (.double(let a), .int(let b)):
    return a.isFinite && a.bitPattern != (-0.0).bitPattern && a == Double(b)
  case (.bigInt(let a), .bigInt(let b)):
    return a == b
  case (.string(let a), .string(let b)):
    return a == b
  case (.utf16(let a), .utf16(let b)):
    return a == b
  case (.string(let a), .utf16(let b)):
    return Array(a.utf16) == b
  case (.utf16(let a), .string(let b)):
    return a == Array(b.utf16)
  case (.int32Array(let a), .int32Array(let b)):
    return a.values == b.values
  case (.uint32Array(let a), .uint32Array(let b)):
    return a.values == b.values
  case (.uint8Array(let a), .uint8Array(let b)):
    return a.values == b.values
  case (.array(let a), .array(let b)):
    guard a.count == b.count else { return false }
    for index in 0..<a.count {
      if !graphValuesEqual(a[index], b[index]) { return false }
    }
    return true
  case (.object(let a), .object(let b)):
    let aEntries = a.rawEntries()
    let bEntries = b.rawEntries()
    guard aEntries.count == bEntries.count else { return false }
    for entry in aEntries {
      guard b.has(entry.key) else { return false }
      if !graphValuesEqual(entry.value, b.getExisting(entry.key)) { return false }
    }
    return true
  case (.map(let a), .map(let b)):
    let aEntries = a.entries
    let bEntries = b.entries
    guard aEntries.count == bEntries.count else { return false }
    var matched = [Bool](repeating: false, count: bEntries.count)
    for entry in aEntries {
      var found = false
      for index in 0..<bEntries.count where !matched[index] {
        if graphValuesEqual(entry.key, bEntries[index].key)
          && graphValuesEqual(entry.value, bEntries[index].value)
        {
          matched[index] = true
          found = true
          break
        }
      }
      if !found { return false }
    }
    return true
  case (.set(let a), .set(let b)):
    let aItems = a.items
    let bItems = b.items
    guard aItems.count == bItems.count else { return false }
    var matched = [Bool](repeating: false, count: bItems.count)
    for item in aItems {
      var found = false
      for index in 0..<bItems.count where !matched[index] {
        if graphValuesEqual(item, bItems[index]) {
          matched[index] = true
          found = true
          break
        }
      }
      if !found { return false }
    }
    return true
  default:
    return false
  }
}

private let jsonHexDigits: [UInt8] = Array("0123456789abcdef".utf8)

private func jsonEscapeString(_ value: String) -> String {
  var out = "\""
  for scalar in value.unicodeScalars {
    switch scalar.value {
    case 0x22: out += "\\\""
    case 0x5c: out += "\\\\"
    case 0x08: out += "\\b"
    case 0x09: out += "\\t"
    case 0x0a: out += "\\n"
    case 0x0c: out += "\\f"
    case 0x0d: out += "\\r"
    case 0..<0x20:
      let unit = UInt16(scalar.value)
      var escape: [UInt8] = [UInt8(ascii: "\\"), UInt8(ascii: "u")]
      escape.append(jsonHexDigits[Int(unit >> 12) & 0xf])
      escape.append(jsonHexDigits[Int(unit >> 8) & 0xf])
      escape.append(jsonHexDigits[Int(unit >> 4) & 0xf])
      escape.append(jsonHexDigits[Int(unit) & 0xf])
      out += String(decoding: escape, as: UTF8.self)
    default:
      out.unicodeScalars.append(scalar)
    }
  }
  out += "\""
  return out
}

private func jsonEncodeArray<T>(_ items: [T], _ encode: (T) -> String) -> String {
  "[\(items.map(encode).joined(separator: ","))]"
}

private func encodeGraphToJson(_ encoded: EncodedGraph) throws -> String {
  var tableFields: [String] = []
  tableFields.append("\"strings\":\(jsonEncodeArray(encoded.tables.strings, jsonEscapeString))")
  tableFields.append(
    "\"shapes\":\(jsonEncodeArray(encoded.tables.shapes) { jsonEncodeArray($0, jsonEscapeString) })"
  )
  var numberTexts: [String] = []
  numberTexts.reserveCapacity(encoded.tables.numbers.count)
  for number in encoded.tables.numbers {
    guard number.isFinite else {
      throw TlaGraphError("JSON cannot encode non-finite number")
    }
    numberTexts.append(number.bitPattern == (-0.0).bitPattern ? "0" : String(number))
  }
  tableFields.append("\"numbers\":[\(numberTexts.joined(separator: ","))]")
  if let segments = encoded.tables.segments {
    tableFields.append("\"segments\":\(jsonEncodeArray(segments) { String($0) })")
  }
  if let deferredShapes = encoded.tables.deferredShapes {
    tableFields.append("\"deferredShapes\":\(jsonEncodeArray(deferredShapes) { String($0) })")
  }
  if let lazyPool = encoded.tables.lazyPool {
    tableFields.append("\"lazyPool\":\(jsonEncodeArray(lazyPool) { String($0) })")
  }
  if let rawStrings = encoded.tables.rawStrings {
    tableFields.append(
      "\"rawStrings\":\(jsonEncodeArray(rawStrings) { jsonEncodeArray($0) { String($0) } })"
    )
  }
  if let rawShapes = encoded.tables.rawShapes {
    tableFields.append(
      "\"rawShapes\":\(jsonEncodeArray(rawShapes) { shape in jsonEncodeArray(shape) { jsonEncodeArray($0.units) { String($0) } } })"
    )
  }
  var rootFields: [String] = []
  rootFields.append("\"tables\":{\(tableFields.joined(separator: ","))}")
  rootFields.append("\"stream\":\(jsonEscapeString(encoded.stream))")
  if let bytes = encoded.bytes {
    rootFields.append("\"bytes\":\(jsonEscapeString(bytes))")
  }
  return "{\(rootFields.joined(separator: ","))}"
}

private struct JsonCursor {
  private let bytes: [UInt8]
  private var index: Int = 0

  init(_ text: String) {
    bytes = Array(text.utf8)
  }

  private mutating func skipWhitespace() {
    while index < bytes.count {
      switch bytes[index] {
      case 0x20, 0x09, 0x0a, 0x0d: index += 1
      default: return
      }
    }
  }

  mutating func consume(_ expected: UInt8) throws {
    skipWhitespace()
    guard index < bytes.count, bytes[index] == expected else {
      throw TlaGraphError("Expected byte \(expected) in JSON")
    }
    index += 1
  }

  mutating func peek() -> UInt8? {
    skipWhitespace()
    return index < bytes.count ? bytes[index] : nil
  }

  mutating func parseString() throws -> String {
    try consume(UInt8(ascii: "\""))
    var units: [UInt16] = []
    while index < bytes.count {
      let byte = bytes[index]
      index += 1
      if byte == UInt8(ascii: "\"") {
        return String(decoding: units, as: UTF16.self)
      }
      if byte == UInt8(ascii: "\\") {
        guard index < bytes.count else {
          throw TlaGraphError("Unexpected end of JSON escape")
        }
        let escaped = bytes[index]
        index += 1
        switch escaped {
        case UInt8(ascii: "\""): units.append(0x22)
        case UInt8(ascii: "\\"): units.append(0x5c)
        case UInt8(ascii: "/"): units.append(0x2f)
        case UInt8(ascii: "b"): units.append(0x08)
        case UInt8(ascii: "t"): units.append(0x09)
        case UInt8(ascii: "n"): units.append(0x0a)
        case UInt8(ascii: "f"): units.append(0x0c)
        case UInt8(ascii: "r"): units.append(0x0d)
        case UInt8(ascii: "u"):
          guard index + 4 <= bytes.count else {
            throw TlaGraphError("Incomplete unicode escape in JSON")
          }
          let hex = String(decoding: bytes[index..<(index + 4)], as: UTF8.self)
          index += 4
          guard let unit = UInt16(hex, radix: 16) else {
            throw TlaGraphError("Invalid unicode escape in JSON: \\u\(hex)")
          }
          units.append(unit)
        default:
          throw TlaGraphError("Invalid escape in JSON")
        }
      } else if byte < 0x80 {
        units.append(UInt16(byte))
      } else {
        let start = index - 1
        let width: Int
        if (byte & 0xe0) == 0xc0 {
          width = 2
        } else if (byte & 0xf0) == 0xe0 {
          width = 3
        } else if (byte & 0xf8) == 0xf0 {
          width = 4
        } else {
          throw TlaGraphError("Invalid UTF-8 byte in JSON")
        }
        guard start + width <= bytes.count else {
          throw TlaGraphError("Truncated UTF-8 sequence in JSON")
        }
        index = start + width
        let chunk = String(decoding: bytes[start..<index], as: UTF8.self)
        units.append(contentsOf: chunk.utf16)
      }
    }
    throw TlaGraphError("Unterminated JSON string")
  }

  mutating func parseNumberToken() throws -> String {
    skipWhitespace()
    let start = index
    while index < bytes.count {
      let byte = bytes[index]
      let isNumberChar =
        (byte >= UInt8(ascii: "0") && byte <= UInt8(ascii: "9"))
        || byte == UInt8(ascii: "-")
        || byte == UInt8(ascii: "+")
        || byte == UInt8(ascii: ".")
        || byte == UInt8(ascii: "e")
        || byte == UInt8(ascii: "E")
      if !isNumberChar { break }
      index += 1
    }
    guard index > start else {
      throw TlaGraphError("Expected number in JSON")
    }
    return String(decoding: bytes[start..<index], as: UTF8.self)
  }

  mutating func parseInt() throws -> Int {
    let token = try parseNumberToken()
    guard let value = Int(token) else {
      throw TlaGraphError("Invalid integer in JSON: \(token)")
    }
    return value
  }

  mutating func parseInt32() throws -> Int32 {
    let token = try parseNumberToken()
    guard let value = Int32(token) else {
      throw TlaGraphError("Invalid Int32 in JSON: \(token)")
    }
    return value
  }

  mutating func parseUInt16() throws -> UInt16 {
    let token = try parseNumberToken()
    guard let value = UInt16(token) else {
      throw TlaGraphError("Invalid UInt16 in JSON: \(token)")
    }
    return value
  }

  mutating func parseDouble() throws -> Double {
    let token = try parseNumberToken()
    guard let value = Double(token) else {
      throw TlaGraphError("Invalid Double in JSON: \(token)")
    }
    return value
  }

  mutating func parseArray<T>(_ parseElement: (inout JsonCursor) throws -> T) throws -> [T] {
    try consume(UInt8(ascii: "["))
    var result: [T] = []
    if peek() == UInt8(ascii: "]") {
      try consume(UInt8(ascii: "]"))
      return result
    }
    while true {
      result.append(try parseElement(&self))
      if peek() == UInt8(ascii: ",") {
        try consume(UInt8(ascii: ","))
      } else {
        try consume(UInt8(ascii: "]"))
        return result
      }
    }
  }

  mutating func parseObject(_ handleField: (String, inout JsonCursor) throws -> Void) throws {
    try consume(UInt8(ascii: "{"))
    if peek() == UInt8(ascii: "}") {
      try consume(UInt8(ascii: "}"))
      return
    }
    while true {
      let key = try parseString()
      try consume(UInt8(ascii: ":"))
      try handleField(key, &self)
      if peek() == UInt8(ascii: ",") {
        try consume(UInt8(ascii: ","))
      } else {
        try consume(UInt8(ascii: "}"))
        return
      }
    }
  }
}

private func decodeGraphFromJson(_ json: String) throws -> EncodedGraph {
  var cursor = JsonCursor(json)
  var tables: EncodedGraph.Tables?
  var stream: String?
  var bytes: String?

  try cursor.parseObject { key, reader in
    switch key {
    case "tables":
      var strings: [String] = []
      var shapes: [[String]] = []
      var numbers: [Double] = []
      var segments: [Int32]?
      var deferredShapes: [Int]?
      var lazyPool: [Int32]?
      var rawStrings: [[UInt16]]?
      var rawShapes: [[GraphText]]?
      try reader.parseObject { field, fieldReader in
        switch field {
        case "strings":
          strings = try fieldReader.parseArray { try $0.parseString() }
        case "shapes":
          shapes = try fieldReader.parseArray { try $0.parseArray { try $0.parseString() } }
        case "numbers":
          numbers = try fieldReader.parseArray { try $0.parseDouble() }
        case "segments":
          segments = try fieldReader.parseArray { try $0.parseInt32() }
        case "deferredShapes":
          deferredShapes = try fieldReader.parseArray { try $0.parseInt() }
        case "lazyPool":
          lazyPool = try fieldReader.parseArray { try $0.parseInt32() }
        case "rawStrings":
          rawStrings = try fieldReader.parseArray { try $0.parseArray { try $0.parseUInt16() } }
        case "rawShapes":
          rawShapes = try fieldReader.parseArray {
            try $0.parseArray {
              GraphText(utf16: try $0.parseArray { try $0.parseUInt16() })
            }
          }
        default:
          throw TlaGraphError("Unexpected tables field: \(field)")
        }
      }
      tables = EncodedGraph.Tables(
        strings: strings,
        shapes: shapes,
        numbers: numbers,
        segments: segments,
        deferredShapes: deferredShapes,
        lazyPool: lazyPool,
        rawStrings: rawStrings,
        rawShapes: rawShapes
      )
    case "stream":
      stream = try reader.parseString()
    case "bytes":
      bytes = try reader.parseString()
    default:
      throw TlaGraphError("Unexpected root field: \(key)")
    }
  }

  guard let tables, let stream else {
    throw TlaGraphError("Missing required fields in JSON graph")
  }
  return EncodedGraph(tables: tables, stream: stream, bytes: bytes)
}
