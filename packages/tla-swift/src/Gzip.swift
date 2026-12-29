/// The zlib calls of Node that value-stream.ts and jar.ts use.

// Zlib's closures share only immutable tables.
nonisolated(unsafe) let nodeZlib = Zlib(
  gzipSync: compress, crc32: crc32, inflateRawPrefix: inflateRawPrefix, inflateRaw: inflateRaw)

private func compress(_ input: [UInt8]) throws -> [UInt8] {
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
  appendUInt(&output, crc32(input, 0))
  appendUInt(&output, UInt32(truncatingIfNeeded: input.count))
  return output
}

private func appendUInt(_ bytes: inout [UInt8], _ value: UInt32) {
  bytes.append(UInt8(value & 0xff))
  bytes.append(UInt8((value >> 8) & 0xff))
  bytes.append(UInt8((value >> 16) & 0xff))
  bytes.append(UInt8((value >> 24) & 0xff))
}

private let crcTable: [UInt32] = {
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

private func crc32(_ bytes: [UInt8], _ previous: UInt32) -> UInt32 {
  var value = previous ^ 0xffff_ffff
  for byte in bytes {
    value = crcTable[Int((value ^ UInt32(byte)) & 0xff)] ^ (value >> 8)
  }
  return value ^ 0xffff_ffff
}

private enum InflateEnd: Error {
  case input
}

private func dataError(_ message: String) -> ZlibError {
  ZlibError(code: "Z_DATA_ERROR", message: message)
}

private struct BitReader {
  let bytes: [UInt8]
  var offset = 0
  var buffer = 0
  var available = 0

  var consumedBytes: Int { offset - (available >> 3) }

  mutating func fill(_ width: Int) {
    while available < width, offset < bytes.count {
      buffer |= Int(bytes[offset]) << available
      offset += 1
      available += 8
    }
  }

  mutating func drop(_ width: Int) {
    buffer >>= width
    available -= width
  }

  mutating func readBits(_ width: Int) throws -> Int {
    fill(width)
    guard available >= width else { throw InflateEnd.input }
    let value = buffer & ((1 << width) - 1)
    drop(width)
    return value
  }

  mutating func alignToByte() {
    offset = consumedBytes
    buffer = 0
    available = 0
  }
}

private struct Huffman {
  private struct Entry {
    let value: Int
    let width: Int
    var suffixWidth = 0
  }

  private let entries: [Entry]
  private let rootWidth: Int
  private let rootMask: Int

  private static func countLengths(_ lengths: ArraySlice<Int>) -> [Int] {
    var counts = [Int](repeating: 0, count: 16)
    for length in lengths where length != 0 { counts[length] += 1 }
    return counts
  }

  static func checked(
    _ lengths: ArraySlice<Int>, rootBits: Int, allowsSingle: Bool = true, error: String
  ) throws -> Huffman {
    let counts = countLengths(lengths)
    let longest = counts.lastIndex(where: { $0 != 0 }) ?? 0
    if longest != 0 {
      var left = 1
      for length in 1...longest {
        left = (left << 1) - counts[length]
        guard left >= 0 else { throw dataError(error) }
      }
      guard left == 0 || (allowsSingle && longest == 1) else { throw dataError(error) }
    }
    // zlib's code-length reader uses the zero value of an empty table's invalid marker.
    return Huffman(
      lengths, counts: counts, rootBits: rootBits, emptyValue: allowsSingle ? -1 : 0)
  }

  private init(
    _ lengths: ArraySlice<Int>, counts: [Int], rootBits: Int, emptyValue: Int = -1
  ) {
    let longest = counts.lastIndex(where: { $0 != 0 }) ?? 0
    let rootWidth = max(1, min(rootBits, longest))
    let rootSize = 1 << rootWidth
    let rootMask = rootSize - 1
    let invalid = Entry(value: longest == 0 ? emptyValue : -1, width: 1)
    var entries = [Entry](repeating: invalid, count: rootSize)
    var nextCodes = [Int](repeating: 0, count: counts.count)
    for width in 1..<counts.count {
      nextCodes[width] = (nextCodes[width - 1] + counts[width - 1]) << 1
    }

    var longCodes: [(symbol: Int, width: Int, code: Int)] = []
    for (symbol, width) in lengths.enumerated() where width != 0 {
      var code = nextCodes[width]
      nextCodes[width] += 1
      var reversed = 0
      for _ in 0..<width {
        reversed = (reversed << 1) | (code & 1)
        code >>= 1
      }
      if width <= rootWidth {
        let entry = Entry(value: symbol, width: width)
        for index in stride(from: reversed, to: rootSize, by: 1 << width) {
          entries[index] = entry
        }
      } else {
        let index = reversed & rootMask
        let suffixWidth = width - rootWidth
        entries[index].suffixWidth = max(entries[index].suffixWidth, suffixWidth)
        longCodes.append((symbol, suffixWidth, reversed))
      }
    }
    if !longCodes.isEmpty {
      for index in 0..<rootSize {
        let suffixWidth = entries[index].suffixWidth
        if suffixWidth != 0 {
          entries[index] = Entry(value: entries.count, width: rootWidth, suffixWidth: suffixWidth)
          entries.append(contentsOf: repeatElement(invalid, count: 1 << suffixWidth))
        }
      }
      for (symbol, width, code) in longCodes {
        let root = entries[code & rootMask]
        let entry = Entry(value: symbol, width: width)
        for index in stride(from: code >> rootWidth, to: 1 << root.suffixWidth, by: 1 << width) {
          entries[root.value + index] = entry
        }
      }
    }
    self.entries = entries
    self.rootWidth = rootWidth
    self.rootMask = rootMask
  }

  func decode(_ reader: inout BitReader) throws -> Int {
    reader.fill(rootWidth)
    let root = entries[reader.buffer & rootMask]
    if root.suffixWidth == 0 {
      guard reader.available >= root.width else { throw InflateEnd.input }
      reader.drop(root.width)
      return root.value
    }
    reader.fill(rootWidth + root.suffixWidth)
    let suffix = (reader.buffer >> rootWidth) & ((1 << root.suffixWidth) - 1)
    let entry = entries[root.value + suffix]
    let width = rootWidth + entry.width
    guard reader.available >= width else { throw InflateEnd.input }
    reader.drop(width)
    return entry.value
  }

  static let fixedLiteral: Huffman = {
    let lengths =
      (Array(repeating: 8, count: 144) + Array(repeating: 9, count: 112)
      + Array(repeating: 7, count: 24) + Array(repeating: 8, count: 8))[...]
    return Huffman(lengths, counts: countLengths(lengths), rootBits: 9)
  }()

  static let fixedDistance: Huffman = {
    let lengths = Array(repeating: 5, count: 32)[...]
    return Huffman(lengths, counts: countLengths(lengths), rootBits: 5)
  }()
}

private let lengthBases = [
  3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115,
  131, 163, 195, 227, 258,
]
private let lengthExtra = [
  0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0,
]
private let distanceBases = [
  1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537,
  2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577,
]
private let distanceExtra = [
  0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13,
  13,
]
private let codeLengthOrder = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]

private func readStoredBlock(_ reader: inout BitReader, output: inout [UInt8]) throws {
  reader.alignToByte()
  let header = try reader.readBits(32)
  let length = header & 0xffff
  guard header >> 16 == length ^ 0xffff else { throw dataError("invalid stored block lengths") }
  let count = min(length, reader.bytes.count - reader.offset)
  let end = reader.offset + count
  output.append(contentsOf: reader.bytes[reader.offset..<end])
  reader.offset = end
  guard count == length else { throw InflateEnd.input }
}

private func readDynamicTrees(_ reader: inout BitReader) throws
  -> (literal: Huffman, distance: Huffman)
{
  let header = try reader.readBits(14)
  let literalCount = (header & 31) + 257
  let distanceCount = ((header >> 5) & 31) + 1
  let codeCount = (header >> 10) + 4
  guard literalCount <= 286, distanceCount <= 30 else {
    throw dataError("too many length or distance symbols")
  }
  var codeLengths = [Int](repeating: 0, count: 19)
  for index in 0..<codeCount { codeLengths[codeLengthOrder[index]] = try reader.readBits(3) }
  let codeTree = try Huffman.checked(
    codeLengths[...], rootBits: 7, allowsSingle: false, error: "invalid code lengths set")

  let total = literalCount + distanceCount
  var lengths: [Int] = []
  lengths.reserveCapacity(total)
  while lengths.count < total {
    let symbol = try codeTree.decode(&reader)
    if symbol < 16 {
      lengths.append(symbol)
      continue
    }
    let repeatCount: Int
    let length: Int
    if symbol == 16 {
      repeatCount = try reader.readBits(2) + 3
      guard let previous = lengths.last else { throw dataError("invalid bit length repeat") }
      length = previous
    } else {
      repeatCount = symbol == 17 ? try reader.readBits(3) + 3 : try reader.readBits(7) + 11
      length = 0
    }
    guard repeatCount <= total - lengths.count else { throw dataError("invalid bit length repeat") }
    lengths.append(contentsOf: repeatElement(length, count: repeatCount))
  }
  guard lengths[256] != 0 else { throw dataError("invalid code -- missing end-of-block") }
  let literal = try Huffman.checked(
    lengths[..<literalCount], rootBits: 10, error: "invalid literal/lengths set")
  let distance = try Huffman.checked(
    lengths[literalCount...], rootBits: 9, error: "invalid distances set")
  return (literal, distance)
}

private func readHuffmanBlock(
  _ reader: inout BitReader, output: inout [UInt8], literal: Huffman, distance: Huffman
) throws {
  while true {
    let symbol = try literal.decode(&reader)
    switch symbol {
    case 0..<256:
      output.append(UInt8(symbol))
    case 256:
      return
    case 257...285:
      let lengthIndex = symbol - 257
      let length = lengthBases[lengthIndex] + (try reader.readBits(lengthExtra[lengthIndex]))
      let distanceSymbol = try distance.decode(&reader)
      guard (0..<30).contains(distanceSymbol) else { throw dataError("invalid distance code") }
      let copyDistance =
        distanceBases[distanceSymbol] + (try reader.readBits(distanceExtra[distanceSymbol]))
      guard copyDistance <= output.count else { throw dataError("invalid distance too far back") }
      for _ in 0..<length { output.append(output[output.count - copyDistance]) }
    default:
      throw dataError("invalid literal/length code")
    }
  }
}

private func inflate(_ bytes: [UInt8], allowsPrefix: Bool) throws
  -> (output: [UInt8], bytesWritten: Int)
{
  var reader = BitReader(bytes: bytes)
  var output: [UInt8] = []
  do {
    var isFinal = false
    while !isFinal {
      let header = try reader.readBits(3)
      isFinal = header & 1 != 0
      switch header >> 1 {
      case 0:
        try readStoredBlock(&reader, output: &output)
      case 1:
        try readHuffmanBlock(
          &reader, output: &output, literal: Huffman.fixedLiteral, distance: Huffman.fixedDistance)
      case 2:
        let trees = try readDynamicTrees(&reader)
        try readHuffmanBlock(
          &reader, output: &output, literal: trees.literal, distance: trees.distance)
      default:
        throw dataError("invalid block type")
      }
    }
  } catch InflateEnd.input {
    if !allowsPrefix { throw ZlibError(code: "Z_BUF_ERROR", message: "unexpected end of file") }
  }
  return (output, reader.consumedBytes)
}

private func inflateRawPrefix(_ bytes: [UInt8]) throws -> [UInt8] {
  try inflate(bytes, allowsPrefix: true).output
}

private func inflateRaw(_ bytes: [UInt8]) throws -> (output: [UInt8], bytesWritten: Int) {
  try inflate(bytes, allowsPrefix: false)
}
