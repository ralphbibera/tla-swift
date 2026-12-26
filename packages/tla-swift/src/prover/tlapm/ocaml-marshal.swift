import Foundation

final class OcamlBlock {
  let tag: Int
  var fields: [OcamlValue]

  init(tag: Int, fields: [OcamlValue] = []) {
    self.tag = tag
    self.fields = fields
  }
}

indirect enum OcamlValue {
  case integer(Int)
  case string(String)
  case block(OcamlBlock)
  case float(Double)
}

func createBlock(_ tag: Int, _ fields: OcamlValue...) -> OcamlBlock {
  OcamlBlock(tag: tag, fields: fields)
}

func isBlock(_ value: OcamlValue) -> Bool {
  if case .block = value { return true }
  return false
}

private let ocamlMagicNumberSmall: UInt32 = 0x8495_a6be
private let ocamlHeaderSize = 20

private func ocamlUInt32(_ bytes: [UInt8], _ index: Int) -> UInt32 {
  (UInt32(bytes[index]) << 24) | (UInt32(bytes[index + 1]) << 16)
    | (UInt32(bytes[index + 2]) << 8) | UInt32(bytes[index + 3])
}

private func ocamlInt16(_ bytes: [UInt8], _ index: Int) -> Int {
  let raw = (UInt16(bytes[index]) << 8) | UInt16(bytes[index + 1])
  return Int(Int16(bitPattern: raw))
}

private func ocamlInt32(_ bytes: [UInt8], _ index: Int) -> Int {
  Int(Int32(bitPattern: ocamlUInt32(bytes, index)))
}

private func ocamlFloat64(_ bytes: [UInt8], _ index: Int) -> Double {
  var bits: UInt64 = 0
  for offset in 0..<8 {
    bits |= UInt64(bytes[index + offset]) << UInt64(8 * offset)
  }
  return Double(bitPattern: bits)
}

func readMarshaled(
  _ bytes: [UInt8], _ offset: Int
) throws -> (value: OcamlValue, next: Int) {
  guard bytes.count >= offset + ocamlHeaderSize,
    ocamlUInt32(bytes, offset) == ocamlMagicNumberSmall
  else { throw TlaProofError("corrupted fingerprint file") }
  let end = offset + ocamlHeaderSize + Int(ocamlUInt32(bytes, offset + 4))
  guard end <= bytes.count else { throw TlaProofError("corrupted fingerprint file") }
  var objects: [OcamlValue?] = []
  var position = offset + ocamlHeaderSize

  func take(_ length: Int) throws -> Int {
    let start = position
    position += length
    guard position <= end else { throw TlaProofError("corrupted fingerprint file") }
    return start
  }

  func readString(_ length: Int) throws -> OcamlValue {
    let start = try take(length)
    let value = String(decoding: bytes[start..<start + length], as: UTF8.self)
    objects.append(.string(value))
    return .string(value)
  }

  func readShared(_ distance: Int) throws -> OcamlValue {
    let index = objects.count - distance
    guard index >= 0, index < objects.count, let object = objects[index] else {
      throw TlaProofError("corrupted fingerprint file")
    }
    return object
  }

  func read() throws -> OcamlValue {
    let code = bytes[try take(1)]
    if code >= 0x80 {
      return .block(try readBlock(tag: Int(code & 0xf), size: Int((code >> 4) & 0x7)))
    }
    if code >= 0x40 { return .integer(Int(code & 0x3f)) }
    if code >= 0x20 { return try readString(Int(code & 0x1f)) }
    switch code {
    case 0x0:
      let start = try take(1)
      return .integer(Int(Int8(bitPattern: bytes[start])))
    case 0x1:
      return .integer(ocamlInt16(bytes, try take(2)))
    case 0x2:
      return .integer(ocamlInt32(bytes, try take(4)))
    case 0x4:
      return try readShared(Int(bytes[try take(1)]))
    case 0x5:
      let start = try take(2)
      return try readShared(Int((UInt16(bytes[start]) << 8) | UInt16(bytes[start + 1])))
    case 0x6:
      return try readShared(Int(ocamlUInt32(bytes, try take(4))))
    case 0x8:
      let header = ocamlUInt32(bytes, try take(4))
      return .block(try readBlock(tag: Int(header & 0xff), size: Int(header >> 10)))
    case 0x9:
      return try readString(Int(bytes[try take(1)]))
    case 0xa:
      return try readString(Int(ocamlUInt32(bytes, try take(4))))
    case 0xc:
      let start = try take(8)
      let value = ocamlFloat64(bytes, start)
      objects.append(.float(value))
      return .float(value)
    default:
      throw TlaProofError("corrupted fingerprint file")
    }
  }

  func readBlock(tag: Int, size: Int) throws -> OcamlBlock {
    let value = OcamlBlock(tag: tag)
    if size == 0 { return value }
    let slot = objects.count
    objects.append(nil)
    for _ in 0..<size {
      value.fields.append(try read())
    }
    objects[slot] = .block(value)
    return value
  }

  return (value: try read(), next: end)
}

func writeMarshaled(_ value: OcamlValue) -> [UInt8] {
  var bytes: [UInt8] = []
  var objectCount = 0
  var words32 = 0
  var words64 = 0

  func pushInteger(_ integer: Int, _ length: Int) {
    let unsigned = UInt32(truncatingIfNeeded: integer)
    for shift in stride(from: (length - 1) * 8, through: 0, by: -8) {
      bytes.append(UInt8((unsigned >> UInt32(shift)) & 0xff))
    }
  }

  func write(_ inner: OcamlValue) {
    switch inner {
    case .integer(let number):
      if number >= 0 && number < 0x40 {
        bytes.append(UInt8(0x40 + number))
        return
      }
      if number >= -0x80 && number < 0x80 {
        bytes.append(0x0)
        bytes.append(UInt8(truncatingIfNeeded: number))
        return
      }
      if number >= -0x8000 && number < 0x8000 {
        bytes.append(0x1)
        pushInteger(number, 2)
        return
      }
      bytes.append(0x2)
      pushInteger(number, 4)
    case .string(let string):
      objectCount += 1
      let encoded = Array(string.utf8)
      if encoded.count < 0x20 {
        bytes.append(UInt8(0x20 + encoded.count))
      } else if encoded.count < 0x100 {
        bytes.append(0x9)
        bytes.append(UInt8(encoded.count))
      } else {
        bytes.append(0xa)
        pushInteger(encoded.count, 4)
      }
      bytes.append(contentsOf: encoded)
      words32 += 1 + (encoded.count + 4) / 4
      words64 += 1 + (encoded.count + 8) / 8
    case .float(let float):
      objectCount += 1
      bytes.append(0xc)
      let bits = float.bitPattern
      for shift in stride(from: 0, through: 56, by: 8) {
        bytes.append(UInt8((bits >> UInt64(shift)) & 0xff))
      }
      words32 += 3
      words64 += 2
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
        bytes.append(UInt8(0x80 + block.tag + (size << 4)))
      } else {
        bytes.append(0x8)
        pushInteger(size * 1024 + block.tag, 4)
      }
      for field in block.fields { write(field) }
    }
  }

  write(value)
  var header: [UInt8] = []
  let fields: [Int] = [Int(ocamlMagicNumberSmall), bytes.count, objectCount, words32, words64]
  for field in fields {
    let unsigned = UInt32(truncatingIfNeeded: field)
    for shift in stride(from: 24, through: 0, by: -8) {
      header.append(UInt8((unsigned >> UInt32(shift)) & 0xff))
    }
  }
  return header + bytes
}
