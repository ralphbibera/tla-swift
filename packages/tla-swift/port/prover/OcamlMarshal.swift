/// tla-ts src/prover/tlapm/ocaml-marshal.ts

struct OcamlBlock {
  let tag: Int
  var fields: [OcamlValue]
}

enum OcamlValue {
  case number(Int)
  case string(String)
  case block(OcamlBlock)
  case float(Double)
}

private let magicNumberSmall = 0x8495_a6be

private enum Code {
  static let int8 = 0x0, int16 = 0x1, int32 = 0x2, shared8 = 0x4, shared16 = 0x5, shared32 = 0x6,
    block32 = 0x8, string8 = 0x9, string32 = 0xa, doubleLittle = 0xc
}

private enum Prefix {
  static let smallInt = 0x40, smallString = 0x20, smallBlock = 0x80
}

private let headerSize = 20

private func getUnsigned(_ bytes: [UInt8], _ start: Int, _ length: Int) -> Int {
  var result = 0
  for index in start..<(start + length) {
    result = result << 8 | Int(bytes[index])
  }
  return result
}

func createBlock(_ tag: Int, _ fields: [OcamlValue]) -> OcamlBlock {
  return OcamlBlock(tag: tag, fields: fields)
}

func isBlock(_ value: OcamlValue) -> Bool {
  if case .block = value { return true }
  return false
}

private struct MarshalReader {
  let bytes: [UInt8]
  let end: Int
  var position: Int
  var objects: [OcamlValue?] = []

  mutating func take(_ length: Int) throws -> Int {
    let start = position
    position += length
    if position > end { throw TlaProofError("corrupted fingerprint file") }
    return start
  }

  mutating func readString(_ length: Int) throws -> OcamlValue {
    let start = try take(length)
    var slice = bytes[start..<(start + length)]
    if slice.starts(with: [0xef, 0xbb, 0xbf]) { slice = slice.dropFirst(3) }
    let value = OcamlValue.string(String(decoding: slice, as: UTF8.self))
    objects.append(value)
    return value
  }

  mutating func readBlock(_ tag: Int, _ size: Int) throws -> OcamlValue {
    var value = createBlock(tag, [])
    if size == 0 { return .block(value) }
    let slot = objects.count
    objects.append(nil)
    for _ in 0..<size {
      value.fields.append(try read())
    }
    objects[slot] = .block(value)
    return .block(value)
  }

  mutating func readShared(_ distance: Int) throws -> OcamlValue {
    let index = objects.count - distance
    guard index >= 0, index < objects.count, let object = objects[index] else {
      throw TlaProofError("corrupted fingerprint file")
    }
    return object
  }

  mutating func read() throws -> OcamlValue {
    let start = try take(1)
    let code = Int(bytes[start])
    if code >= Prefix.smallBlock {
      return try readBlock(code & 0xf, (code >> 4) & 0x7)
    }
    if code >= Prefix.smallInt {
      return .number(code & 0x3f)
    }
    if code >= Prefix.smallString {
      return try readString(code & 0x1f)
    }
    switch code {
    case Code.int8:
      let p = try take(1)
      return .number(Int(Int8(bitPattern: bytes[p])))
    case Code.int16:
      let p = try take(2)
      return .number(Int(Int16(truncatingIfNeeded: getUnsigned(bytes, p, 2))))
    case Code.int32:
      let p = try take(4)
      return .number(Int(Int32(truncatingIfNeeded: getUnsigned(bytes, p, 4))))
    case Code.shared8:
      let p = try take(1)
      return try readShared(Int(bytes[p]))
    case Code.shared16:
      let p = try take(2)
      return try readShared(getUnsigned(bytes, p, 2))
    case Code.shared32:
      let p = try take(4)
      return try readShared(getUnsigned(bytes, p, 4))
    case Code.block32:
      let p = try take(4)
      let header = getUnsigned(bytes, p, 4)
      return try readBlock(header & 0xff, header >> 10)
    case Code.string8:
      let p = try take(1)
      return try readString(Int(bytes[p]))
    case Code.string32:
      let p = try take(4)
      return try readString(getUnsigned(bytes, p, 4))
    case Code.doubleLittle:
      let start = try take(8)
      var bits: UInt64 = 0
      for index in 0..<8 {
        bits |= UInt64(bytes[start + index]) << UInt64(8 * index)
      }
      let value = OcamlValue.float(Double(bitPattern: bits))
      objects.append(value)
      return value
    default:
      throw TlaProofError("corrupted fingerprint file")
    }
  }
}

func readMarshaled(_ bytes: [UInt8], _ offset: Int) throws -> (value: OcamlValue, next: Int) {
  if bytes.count < offset + headerSize || getUnsigned(bytes, offset, 4) != magicNumberSmall {
    throw TlaProofError("corrupted fingerprint file")
  }
  let end = offset + headerSize + getUnsigned(bytes, offset + 4, 4)
  if end > bytes.count { throw TlaProofError("corrupted fingerprint file") }
  var reader = MarshalReader(bytes: bytes, end: end, position: offset + headerSize)
  return (try reader.read(), end)
}

private struct MarshalWriter {
  var bytes: [UInt8] = []
  var objectCount = 0
  var words32 = 0
  var words64 = 0

  mutating func pushInteger(_ integer: Int, _ length: Int) {
    for shift in stride(from: (length - 1) * 8, through: 0, by: -8) {
      bytes.append(
        UInt8(truncatingIfNeeded: UInt32(truncatingIfNeeded: integer) >> UInt32(shift)))
    }
  }

  mutating func write(_ inner: OcamlValue) {
    switch inner {
    case .number(let inner):
      if inner >= 0 && inner < 0x40 {
        bytes.append(UInt8(Prefix.smallInt + inner))
        return
      }
      if inner >= -0x80 && inner < 0x80 {
        bytes.append(UInt8(Code.int8))
        bytes.append(UInt8(truncatingIfNeeded: inner))
        return
      }
      if inner >= -0x8000 && inner < 0x8000 {
        bytes.append(UInt8(Code.int16))
        pushInteger(inner, 2)
        return
      }
      bytes.append(UInt8(Code.int32))
      pushInteger(inner, 4)
      return
    case .string(let string):
      objectCount += 1
      let encoded = Array(string.utf8)
      if encoded.count < 0x20 {
        bytes.append(UInt8(Prefix.smallString + encoded.count))
      } else if encoded.count < 0x100 {
        bytes.append(UInt8(Code.string8))
        bytes.append(UInt8(truncatingIfNeeded: encoded.count))
      } else {
        bytes.append(UInt8(Code.string32))
        pushInteger(encoded.count, 4)
      }
      bytes.append(contentsOf: encoded)
      words32 += 1 + (encoded.count + 4) / 4
      words64 += 1 + (encoded.count + 8) / 8
      return
    case .float(let number):
      objectCount += 1
      bytes.append(UInt8(Code.doubleLittle))
      for index in 0..<8 {
        bytes.append(UInt8(truncatingIfNeeded: number.bitPattern >> UInt64(8 * index)))
      }
      words32 += 3
      words64 += 2
      return
    case .block(let block):
      objectCount += 1
      let size = block.fields.count
      if size == 0 {
        objectCount -= 1
      } else {
        words32 += 1 + size
        words64 += 1 + size
      }
      if block.tag < 16 && size < 8 {
        bytes.append(UInt8(Prefix.smallBlock + block.tag + (size << 4)))
      } else {
        bytes.append(UInt8(Code.block32))
        pushInteger(size * 1024 + block.tag, 4)
      }
      for field in block.fields {
        write(field)
      }
    }
  }
}

func writeMarshaled(_ value: OcamlValue) -> [UInt8] {
  var writer = MarshalWriter()
  writer.write(value)
  var header = MarshalWriter()
  for field in [
    magicNumberSmall, writer.bytes.count, writer.objectCount, writer.words32, writer.words64,
  ] {
    header.pushInteger(field, 4)
  }
  return header.bytes + writer.bytes
}
