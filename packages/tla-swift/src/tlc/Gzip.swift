import Foundation

/// A gzip stream error with the message TLC reports for that kind of damage.
struct GzipError: Error, Equatable, CustomStringConvertible {
  let message: String
  var description: String { message }
}

/// RFC 1952 gzip framing over an RFC 1951 deflate decoder and encoder.
enum Gzip {
  private static let maxBits = 15

  static func gunzip(_ bytes: [UInt8], source: String) throws -> [UInt8] {
    let header = readHeader(bytes, 0)
    var start: Int
    switch header {
    case .cutShort: throw GzipError(message: "The \(source) is cut short.")
    case .malformed(let message): throw GzipError(message: message)
    case .header(let end): start = end
    }
    var output: [UInt8] = []
    while true {
      let member = try inflateMember(bytes, start: start, source: source)
      output.append(contentsOf: member.output)
      let trailer = start + member.consumed
      guard trailer + 4 <= bytes.count else {
        throw GzipError(message: "The \(source) is cut short.")
      }
      guard readUInt(bytes, trailer) == crc32(member.output) else {
        throw GzipError(message: "Corrupt GZIP trailer")
      }
      guard trailer + 8 <= bytes.count else {
        throw GzipError(message: "The \(source) is cut short.")
      }
      guard readUInt(bytes, trailer + 4) == UInt32(truncatingIfNeeded: member.output.count) else {
        throw GzipError(message: "Corrupt GZIP trailer")
      }
      let next = trailer + 8
      if next >= bytes.count { return output }
      switch readHeader(bytes, next) {
      case .header(let end): start = end
      default: return output
      }
    }
  }

  static func compress(_ input: [UInt8]) throws -> [UInt8] {
    var output: [UInt8] = [0x1f, 0x8b, 8, 0, 0, 0, 0, 0, 0, 0xff]
    var offset = 0
    if input.isEmpty {
      output.append(1)
      output.append(contentsOf: [0, 0, 0xff, 0xff])
    } else {
      while offset < input.count {
        let count = min(65535, input.count - offset)
        let isFinal = offset + count == input.count
        output.append(isFinal ? 1 : 0)
        output.append(UInt8(count & 0xff))
        output.append(UInt8((count >> 8) & 0xff))
        let inverse = ~UInt16(count)
        output.append(UInt8(inverse & 0xff))
        output.append(UInt8((inverse >> 8) & 0xff))
        output.append(contentsOf: input[offset..<offset + count])
        offset += count
      }
    }
    appendUInt(&output, crc32(input))
    appendUInt(&output, UInt32(truncatingIfNeeded: input.count))
    return output
  }

  private enum Header {
    case header(Int)
    case malformed(String)
    case cutShort
  }

  private static func readHeader(_ bytes: [UInt8], _ start: Int) -> Header {
    guard start + 2 <= bytes.count else { return .cutShort }
    guard readUShort(bytes, start) == 0x8b1f else {
      return .malformed("Not in GZIP format")
    }
    guard start + 3 <= bytes.count else { return .cutShort }
    guard bytes[start + 2] == 8 else {
      return .malformed("Unsupported compression method")
    }
    guard start + 10 <= bytes.count else { return .cutShort }
    let flags = bytes[start + 3]
    var end = start + 10
    if flags & 4 != 0 {
      guard end + 2 <= bytes.count else { return .cutShort }
      end += 2 + readUShort(bytes, end)
      guard end <= bytes.count else { return .cutShort }
    }
    for flag in [UInt8(8), UInt8(16)] where flags & flag != 0 {
      guard let terminator = bytes[end...].firstIndex(of: 0) else { return .cutShort }
      end = terminator + 1
    }
    if flags & 2 != 0 {
      guard end + 2 <= bytes.count else { return .cutShort }
      let actual = readUShort(bytes, end)
      let expected = Int(crc32(Array(bytes[start..<end])) & 0xffff)
      if actual != expected { return .malformed("Corrupt GZIP header") }
      end += 2
    }
    return .header(end)
  }

  private static func readUShort(_ bytes: [UInt8], _ position: Int) -> Int {
    Int(bytes[position]) | (Int(bytes[position + 1]) << 8)
  }

  private static func readUInt(_ bytes: [UInt8], _ position: Int) -> UInt32 {
    UInt32(readUShort(bytes, position)) | (UInt32(readUShort(bytes, position + 2)) << 16)
  }

  private static func appendUInt(_ bytes: inout [UInt8], _ value: UInt32) {
    bytes.append(UInt8(value & 0xff))
    bytes.append(UInt8((value >> 8) & 0xff))
    bytes.append(UInt8((value >> 16) & 0xff))
    bytes.append(UInt8((value >> 24) & 0xff))
  }

  private static let crcTable: [UInt32] = {
    var table = [UInt32](repeating: 0, count: 256)
    for index in 0..<256 {
      var value = UInt32(index)
      for _ in 0..<8 {
        value = value & 1 != 0 ? 0xedb8_8320 ^ (value >> 1) : value >> 1
      }
      table[index] = value
    }
    return table
  }()

  static func crc32(_ bytes: [UInt8]) -> UInt32 {
    var value: UInt32 = 0xffff_ffff
    for byte in bytes {
      value = crcTable[Int((value ^ UInt32(byte)) & 0xff)] ^ (value >> 8)
    }
    return value ^ 0xffff_ffff
  }

  private struct BitReader {
    let bytes: [UInt8]
    var position = 0

    init(_ bytes: [UInt8]) { self.bytes = bytes }

    mutating func readBit() throws -> Int {
      let byteIndex = position >> 3
      guard byteIndex < bytes.count else {
        throw GzipError(message: "Unexpected end of ZLIB input stream")
      }
      let bit = (Int(bytes[byteIndex]) >> (position & 7)) & 1
      position += 1
      return bit
    }

    mutating func readBits(_ count: Int) throws -> Int {
      var value = 0
      for index in 0..<count { value |= try readBit() << index }
      return value
    }

    mutating func alignToByte() { position = (position + 7) & ~7 }

    mutating func readAlignedByte() throws -> UInt8 {
      let index = position >> 3
      guard position & 7 == 0, index < bytes.count else {
        throw GzipError(message: "Unexpected end of ZLIB input stream")
      }
      position += 8
      return bytes[index]
    }

    var consumedBytes: Int { (position + 7) >> 3 }
  }

  private struct Huffman {
    let count: [Int]
    let symbol: [Int]

    init(lengths: [Int]) throws {
      var counts = [Int](repeating: 0, count: maxBits + 1)
      for length in lengths {
        guard length >= 0, length <= maxBits else {
          throw GzipError(message: "invalid code lengths set")
        }
        counts[length] += 1
      }
      var left = 1
      for length in 1...maxBits {
        left <<= 1
        left -= counts[length]
        if left < 0 { throw GzipError(message: "invalid code lengths set") }
      }
      var offsets = [Int](repeating: 0, count: maxBits + 1)
      for length in 1..<maxBits {
        offsets[length + 1] = offsets[length] + counts[length]
      }
      var symbols = [Int](repeating: 0, count: lengths.count)
      for (symbol, length) in lengths.enumerated() where length != 0 {
        symbols[offsets[length]] = symbol
        offsets[length] += 1
      }
      count = counts
      symbol = symbols
    }

    func decode(_ reader: inout BitReader) throws -> Int {
      var code = 0
      var first = 0
      var index = 0
      for length in 1...maxBits {
        code |= try reader.readBit()
        let count = self.count[length]
        if code - count < first {
          return symbol[index + (code - first)]
        }
        index += count
        first += count
        first <<= 1
        code <<= 1
      }
      throw GzipError(message: "invalid Huffman code")
    }
  }

  private struct Member {
    let output: [UInt8]
    let consumed: Int
  }

  private static let fixedLiteral: Huffman = {
    var lengths = [Int](repeating: 0, count: 288)
    for index in 0...143 { lengths[index] = 8 }
    for index in 144...255 { lengths[index] = 9 }
    for index in 256...279 { lengths[index] = 7 }
    for index in 280...287 { lengths[index] = 8 }
    return try! Huffman(lengths: lengths)
  }()

  private static let fixedDistance: Huffman = {
    return try! Huffman(lengths: [Int](repeating: 5, count: 32))
  }()

  private static let lengthBases = [
    3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115,
    131, 163, 195, 227, 258,
  ]
  private static let lengthExtra = [
    0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0,
  ]
  private static let distanceBases = [
    1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537,
    2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577,
  ]
  private static let distanceExtra = [
    0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13,
    13,
  ]

  private static func inflateMember(_ bytes: [UInt8], start: Int, source: String) throws -> Member {
    guard start <= bytes.count else {
      throw GzipError(message: "The \(source) is cut short.")
    }
    var reader = BitReader(Array(bytes[start...]))
    var output: [UInt8] = []
    var isFinal = false
    while !isFinal {
      isFinal = try reader.readBit() == 1
      let type = try reader.readBits(2)
      switch type {
      case 0:
        try readStoredBlock(&reader, output: &output)
      case 1:
        try readHuffmanBlock(
          &reader, output: &output, literal: fixedLiteral, distance: fixedDistance)
      case 2:
        let trees = try readDynamicTrees(&reader)
        try readHuffmanBlock(
          &reader, output: &output, literal: trees.literal, distance: trees.distance)
      default:
        throw GzipError(message: "invalid block type")
      }
    }
    reader.alignToByte()
    return Member(output: output, consumed: reader.consumedBytes)
  }

  private static func readStoredBlock(_ reader: inout BitReader, output: inout [UInt8]) throws {
    reader.alignToByte()
    let low = Int(try reader.readAlignedByte())
    let high = Int(try reader.readAlignedByte())
    let length = low | (high << 8)
    let inverseLow = Int(try reader.readAlignedByte())
    let inverseHigh = Int(try reader.readAlignedByte())
    let inverse = inverseLow | (inverseHigh << 8)
    guard inverse == (length ^ 0xffff) else {
      throw GzipError(message: "invalid stored block lengths")
    }
    for _ in 0..<length { output.append(try reader.readAlignedByte()) }
  }

  private static func readDynamicTrees(_ reader: inout BitReader) throws
    -> (literal: Huffman, distance: Huffman)
  {
    let literalCount = try reader.readBits(5) + 257
    let distanceCount = try reader.readBits(5) + 1
    let codeCount = try reader.readBits(4) + 4
    let order = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]
    var codeLengths = [Int](repeating: 0, count: 19)
    for index in 0..<codeCount { codeLengths[order[index]] = try reader.readBits(3) }
    let codeTree = try Huffman(lengths: codeLengths)
    let total = literalCount + distanceCount
    var lengths: [Int] = []
    lengths.reserveCapacity(total)
    while lengths.count < total {
      let symbol = try codeTree.decode(&reader)
      switch symbol {
      case 0...15:
        lengths.append(symbol)
      case 16:
        guard let previous = lengths.last else {
          throw GzipError(message: "invalid bit length repeat")
        }
        let repeatCount = try reader.readBits(2) + 3
        guard lengths.count + repeatCount <= total else {
          throw GzipError(message: "invalid bit length repeat")
        }
        lengths.append(contentsOf: Array(repeating: previous, count: repeatCount))
      case 17:
        let repeatCount = try reader.readBits(3) + 3
        guard lengths.count + repeatCount <= total else {
          throw GzipError(message: "invalid bit length repeat")
        }
        lengths.append(contentsOf: Array(repeating: 0, count: repeatCount))
      case 18:
        let repeatCount = try reader.readBits(7) + 11
        guard lengths.count + repeatCount <= total else {
          throw GzipError(message: "invalid bit length repeat")
        }
        lengths.append(contentsOf: Array(repeating: 0, count: repeatCount))
      default:
        throw GzipError(message: "invalid code length code")
      }
    }
    let literal = try Huffman(lengths: Array(lengths[0..<literalCount]))
    let distance = try Huffman(lengths: Array(lengths[literalCount..<total]))
    return (literal, distance)
  }

  private static func readHuffmanBlock(
    _ reader: inout BitReader, output: inout [UInt8], literal: Huffman, distance: Huffman
  ) throws {
    while true {
      let symbol = try literal.decode(&reader)
      if symbol < 256 {
        output.append(UInt8(symbol))
        continue
      }
      if symbol == 256 { return }
      guard symbol <= 285 else {
        throw GzipError(message: "invalid literal/length code")
      }
      let lengthIndex = symbol - 257
      let length =
        lengthBases[lengthIndex] + (try reader.readBits(lengthExtra[lengthIndex]))
      let distanceSymbol = try distance.decode(&reader)
      guard distanceSymbol < 30 else {
        throw GzipError(message: "invalid distance code")
      }
      let copyDistance =
        distanceBases[distanceSymbol] + (try reader.readBits(distanceExtra[distanceSymbol]))
      guard copyDistance <= output.count else {
        throw GzipError(message: "invalid distance too far back")
      }
      for _ in 0..<length {
        output.append(output[output.count - copyDistance])
      }
    }
  }

  static func inflateRaw(_ bytes: [UInt8]) throws -> [UInt8] {
    var reader = BitReader(bytes)
    var output: [UInt8] = []
    var isFinal = false
    while !isFinal {
      isFinal = try reader.readBit() == 1
      let type = try reader.readBits(2)
      switch type {
      case 0: try readStoredBlock(&reader, output: &output)
      case 1:
        try readHuffmanBlock(
          &reader, output: &output, literal: fixedLiteral, distance: fixedDistance)
      case 2:
        let trees = try readDynamicTrees(&reader)
        try readHuffmanBlock(
          &reader, output: &output, literal: trees.literal, distance: trees.distance)
      default: throw GzipError(message: "invalid block type")
      }
    }
    return output
  }
}
