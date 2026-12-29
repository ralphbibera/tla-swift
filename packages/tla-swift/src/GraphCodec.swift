/// tla-ts src/graph-codec.ts
import Foundation

let graphTagUndefined = 0
let graphTagNull = 1
let graphTagFalse = 2
let graphTagTrue = 3
let graphTagNumber = 4
let graphTagString = 5
let graphTagReference = 6
let graphTagObject = 7
let graphTagArray = 8
let graphTagMap = 9
let graphTagSet = 10
let graphTagBigInt = 11
let graphTagShared = 12
let graphTagInt32Array = 13
let graphTagUInt32Array = 14
let graphTagUInt8Array = 15
let graphTagDeferred = 16
let graphTagLocal = 17
let graphTagLocation = 18
let graphTagBytes = 19
let graphTagRange = 20
let graphTagLazyRef = 21
let graphTagStringArray = 22
let graphTagStringIntMap = 23
let graphSmallStart = 24
let graphBytesLength = 32
let graphSmallEnd = 1 << 28

let graphDigits: [UInt8] = {
  var result: [UInt8] = []
  result.reserveCapacity(64)
  for index in 0..<65 {
    let code = UInt8(35 + index)
    if code != 92 { result.append(code) }
  }
  return result
}()

let graphDigitValues: [Int8] = {
  var table = [Int8](repeating: -1, count: 128)
  for digit in 0..<64 {
    table[Int(graphDigits[digit])] = Int8(digit)
  }
  return table
}()

let graphOperatorDefShapeKey =
  "kind\0name\0params\0head\0body\0bodyRange\0isLocal\0isRecursive\0location"
let graphParamShapeKey = "name\0arity\0location"
let graphDefUnitShapeKey = "kind\0definition"
let graphRecUnitShapeKey = "kind\0declarations\0location"

func convertStreamToBinary(
  _ stream: String,
  _ segmentStarts: [Int32]? = nil,
  _ lazyPoolStarts: [Int32]? = nil
) -> BinaryStreamConversion {
  let streamBytes = Array(stream.utf8)
  let length = streamBytes.count
  var out = [UInt8](repeating: 0, count: length)
  var starts = segmentStarts
  var lazyStarts = lazyPoolStarts
  var startIndex = 0
  var nextStart: Int =
    (segmentStarts != nil && !segmentStarts!.isEmpty) ? Int(segmentStarts![0]) : -1
  var lazyIndex = 0
  var nextLazy: Int =
    (lazyPoolStarts != nil && !lazyPoolStarts!.isEmpty) ? Int(lazyPoolStarts![0]) : -1
  var pos = 0
  var outPos = 0

  while pos < length {
    if pos == nextStart, let originalStarts = segmentStarts, starts != nil {
      while startIndex < originalStarts.count && Int(originalStarts[startIndex]) == pos {
        starts![startIndex] = Int32(outPos)
        startIndex += 1
      }
      nextStart = startIndex < originalStarts.count ? Int(originalStarts[startIndex]) : -1
    }
    if pos == nextLazy, let originalLazy = lazyPoolStarts, lazyStarts != nil {
      while lazyIndex < originalLazy.count && Int(originalLazy[lazyIndex]) == pos {
        lazyStarts![lazyIndex] = Int32(outPos)
        lazyIndex += 1
      }
      nextLazy = lazyIndex < originalLazy.count ? Int(originalLazy[lazyIndex]) : -1
    }
    var digit = Int(graphDigitValues[Int(streamBytes[pos])])
    pos += 1
    var value: UInt64
    if digit < 32 {
      value = UInt64(digit)
    } else {
      value = UInt64(digit & 31)
      digit = Int(graphDigitValues[Int(streamBytes[pos])])
      pos += 1
      value |= UInt64(digit & 31) << 5
      if digit >= 32 {
        var scale: UInt64 = 1024
        while true {
          digit = Int(graphDigitValues[Int(streamBytes[pos])])
          pos += 1
          value += UInt64(digit & 31) * scale
          if digit < 32 { break }
          scale *= 32
        }
      }
    }
    if value < 128 {
      out[outPos] = UInt8(value)
      outPos += 1
    } else {
      var rest = value
      while rest >= 128 {
        out[outPos] = UInt8((rest & 127) | 128)
        outPos += 1
        rest /= 128
      }
      out[outPos] = UInt8(rest)
      outPos += 1
    }
  }
  if let originalStarts = segmentStarts, starts != nil {
    while startIndex < originalStarts.count {
      starts![startIndex] = Int32(outPos)
      startIndex += 1
    }
  }
  if let originalLazy = lazyPoolStarts, lazyStarts != nil {
    while lazyIndex < originalLazy.count {
      lazyStarts![lazyIndex] = Int32(outPos)
      lazyIndex += 1
    }
  }
  return BinaryStreamConversion(
    bytes: Array(out[0..<outPos]),
    starts: starts,
    lazyStarts: lazyStarts
  )
}

func convertBinaryToAsciiStream(
  _ bytes: [UInt8],
  _ segmentStarts: [Int32]? = nil,
  _ lazyPoolStarts: [Int32]? = nil
) -> AsciiStreamConversion {
  var digits: [UInt8] = []
  digits.reserveCapacity(bytes.count)
  var starts = segmentStarts
  var lazyStarts = lazyPoolStarts
  var startIndex = 0
  var nextStart: Int =
    (segmentStarts != nil && !segmentStarts!.isEmpty) ? Int(segmentStarts![0]) : -1
  var lazyIndex = 0
  var nextLazy: Int =
    (lazyPoolStarts != nil && !lazyPoolStarts!.isEmpty) ? Int(lazyPoolStarts![0]) : -1
  var pos = 0
  let length = bytes.count

  while pos < length {
    if pos == nextStart, let originalStarts = segmentStarts, starts != nil {
      while startIndex < originalStarts.count && Int(originalStarts[startIndex]) == pos {
        starts![startIndex] = Int32(digits.count)
        startIndex += 1
      }
      nextStart = startIndex < originalStarts.count ? Int(originalStarts[startIndex]) : -1
    }
    if pos == nextLazy, let originalLazy = lazyPoolStarts, lazyStarts != nil {
      while lazyIndex < originalLazy.count && Int(originalLazy[lazyIndex]) == pos {
        lazyStarts![lazyIndex] = Int32(digits.count)
        lazyIndex += 1
      }
      nextLazy = lazyIndex < originalLazy.count ? Int(originalLazy[lazyIndex]) : -1
    }
    let firstByte = bytes[pos]
    pos += 1
    var value: UInt64
    if firstByte < 128 {
      value = UInt64(firstByte)
    } else {
      value = UInt64(firstByte & 127)
      var mult: UInt64 = 128
      while true {
        let nextByte = bytes[pos]
        pos += 1
        if nextByte < 128 {
          value += UInt64(nextByte) * mult
          break
        }
        value += UInt64(nextByte & 127) * mult
        mult *= 128
      }
    }
    var rest = value
    while true {
      let isLast = rest < 32
      digits.append(graphDigits[Int(rest % 32) + (isLast ? 0 : 32)])
      if isLast { break }
      rest /= 32
    }
  }
  if let originalStarts = segmentStarts, starts != nil {
    while startIndex < originalStarts.count {
      starts![startIndex] = Int32(digits.count)
      startIndex += 1
    }
  }
  if let originalLazy = lazyPoolStarts, lazyStarts != nil {
    while lazyIndex < originalLazy.count {
      lazyStarts![lazyIndex] = Int32(digits.count)
      lazyIndex += 1
    }
  }
  return AsciiStreamConversion(
    stream: String(decoding: digits, as: UTF8.self),
    starts: starts,
    lazyStarts: lazyStarts
  )
}

func lazyValue<Value>(_ value: Value) -> LazyBox<Value> {
  LazyBox(value)
}

func graphEncodeBase64(_ bytes: [UInt8]) -> String {
  Data(bytes).base64EncodedString()
}

func graphDecodeBase64(_ text: String) throws -> [UInt8] {
  guard let data = Data(base64Encoded: text) else {
    throw TlaGraphError("A graph has invalid base64 bytes")
  }
  return Array(data)
}

private let hexLowerDigits: [Character] = Array("0123456789abcdef")

func graphStringifyJsonString(_ units: [UInt16]) -> String {
  var result = "\""
  func appendHexEscape(_ unit: UInt16) {
    result += "\\u"
    result.append(hexLowerDigits[Int(unit >> 12) & 0xf])
    result.append(hexLowerDigits[Int(unit >> 8) & 0xf])
    result.append(hexLowerDigits[Int(unit >> 4) & 0xf])
    result.append(hexLowerDigits[Int(unit) & 0xf])
  }
  var index = 0
  let count = units.count
  while index < count {
    let unit = units[index]
    index += 1
    switch unit {
    case 0x22: result += "\\\""
    case 0x5c: result += "\\\\"
    case 0x08: result += "\\b"
    case 0x09: result += "\\t"
    case 0x0a: result += "\\n"
    case 0x0c: result += "\\f"
    case 0x0d: result += "\\r"
    case 0..<0x20: appendHexEscape(unit)
    case 0xd800..<0xdc00 where index < count && units[index] >= 0xdc00 && units[index] <= 0xdfff:
      result += String(decoding: [unit, units[index]], as: UTF16.self)
      index += 1
    case 0xd800..<0xe000:
      appendHexEscape(unit)
    default:
      result += String(decoding: [unit], as: UTF16.self)
    }
  }
  result += "\""
  return result
}

func graphStringifyShapeKey(_ keys: [GraphText]) -> String {
  var result = "["
  for index in 0..<keys.count {
    if index > 0 { result += "," }
    result += graphStringifyJsonString(keys[index].units)
  }
  result += "]"
  return result
}

func graphStringifyShapeKey(_ keys: [String]) -> String {
  var result = "["
  for index in 0..<keys.count {
    if index > 0 { result += "," }
    result += graphStringifyJsonString(Array(keys[index].utf16))
  }
  result += "]"
  return result
}

private func parseArrayIndexKey(_ units: [UInt16]) -> UInt32? {
  let count = units.count
  if count == 0 || count > 10 { return nil }
  let first = units[0]
  if first < 0x30 || first > 0x39 { return nil }
  if first == 0x30 { return count == 1 ? 0 : nil }
  var value: UInt64 = 0
  for unit in units {
    if unit < 0x30 || unit > 0x39 { return nil }
    value = value * 10 + UInt64(unit - 0x30)
  }
  if value >= 0xffff_ffff { return nil }
  return UInt32(value)
}

func jsObjectKeys(_ keys: [GraphText]) -> [GraphText] {
  var hasArrayIndex = false
  for key in keys {
    if parseArrayIndexKey(key.units) != nil {
      hasArrayIndex = true
      break
    }
  }
  if !hasArrayIndex { return keys }
  var numericKeys: [(UInt32, GraphText)] = []
  var stringKeys: [GraphText] = []
  stringKeys.reserveCapacity(keys.count)
  for key in keys {
    if let index = parseArrayIndexKey(key.units) {
      numericKeys.append((index, key))
    } else {
      stringKeys.append(key)
    }
  }
  numericKeys.sort { $0.0 < $1.0 }
  var ordered: [GraphText] = []
  ordered.reserveCapacity(keys.count)
  for entry in numericKeys { ordered.append(entry.1) }
  ordered.append(contentsOf: stringKeys)
  return ordered
}

func jsNumberToString(_ value: Double) -> String {
  if value.isNaN { return "NaN" }
  if value == 0 { return "0" }
  if !value.isFinite { return value < 0 ? "-Infinity" : "Infinity" }
  if value.rounded(.towardZero) == value && abs(value) < 9_007_199_254_740_992.0 {
    return String(Int64(value))
  }
  return String(value)
}

func jsToString(_ value: GraphValue) -> String {
  switch value {
  case .undefined: return "undefined"
  case .null: return "null"
  case .bool(let flag): return flag ? "true" : "false"
  case .int(let num): return String(num)
  case .double(let num): return jsNumberToString(num)
  case .bigInt(let text): return text
  case .string(let text): return text
  case .utf16(let units): return String(decoding: units, as: UTF16.self)
  case .array(let array):
    return array.elements.map { element in
      switch element {
      case .undefined, .null: return ""
      default: return jsToString(element)
      }
    }.joined(separator: ",")
  default: return "[object Object]"
  }
}

func graphJoinShapeKeys(_ keys: [GraphText]) -> String {
  keys.map(\.string).joined(separator: "\0")
}
