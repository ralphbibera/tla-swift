import Foundation

/// TLC's 64-bit value fingerprint (`FP64`) over typed words.
struct TypedFingerprint {
  private struct Parameters {
    let polynomial: UInt64
    let tables: [UInt64]
  }

  private static let parameterTable: [Parameters] = FP64.polynomials.map { polynomial in
    var power = [UInt64](repeating: 0, count: 72)
    var term: UInt64 = 0x8000_0000_0000_0000
    for index in 0..<72 {
      power[index] = term
      let mask = term & 1 != 0 ? polynomial : 0
      term = (term >> 1) ^ mask
    }
    var base = [UInt64](repeating: 0, count: 256)
    for byte in 0..<256 {
      var remainder: UInt64 = 0
      for bit in 0..<8 where byte & (1 << bit) != 0 {
        remainder ^= power[71 - bit]
      }
      base[byte] = remainder
    }
    var tables = [UInt64](repeating: 0, count: 8 * 256)
    for index in 0..<256 { tables[index] = base[index] }
    for level in 1..<8 {
      for index in 0..<256 {
        let entry = tables[(level - 1) * 256 + index]
        tables[level * 256 + index] = (entry >> 8) ^ base[Int(entry & 0xFF)]
      }
    }
    return Parameters(polynomial: polynomial, tables: tables)
  }

  private let polynomial: UInt64
  private let tables: [UInt64]
  private var value: UInt64

  init(polynomialIndex: Int = 0) throws {
    guard Self.parameterTable.indices.contains(polynomialIndex) else {
      throw EvaluationError("Fingerprint polynomial index \(polynomialIndex) is out of range.")
    }
    let parameters = Self.parameterTable[polynomialIndex]
    polynomial = parameters.polynomial
    tables = parameters.tables
    value = parameters.polynomial
  }

  var fingerprint: UInt64 { value }

  mutating func reset() {
    value = polynomial
  }

  mutating func resetToZero() {
    value = 0
  }

  mutating func extend(byte: UInt8) {
    value = (value >> 8) ^ tables[Int(byte) ^ Int(value & 0xFF)]
  }

  @inline(__always)
  mutating func extend(int number: Int32) {
    let mixed = value ^ UInt64(UInt32(bitPattern: number))
    var result = value >> 32
    result ^= tables[3 * 256 + Int(mixed & 0xFF)]
    result ^= tables[2 * 256 + Int((mixed >> 8) & 0xFF)]
    result ^= tables[1 * 256 + Int((mixed >> 16) & 0xFF)]
    result ^= tables[Int((mixed >> 24) & 0xFF)]
    value = result
  }

  @inline(__always)
  mutating func extendBool(_ isTrue: Bool) {
    let mixed = value ^ (UInt64(isTrue ? 0x74 : 0x66) << 8)
    var result = value >> 16
    result ^= tables[256 + Int(mixed & 0xFF)]
    result ^= tables[Int((mixed >> 8) & 0xFF)]
    value = result
  }

  @inline(__always)
  private mutating func extendTagged(_ tag: UInt8, length: UInt32) {
    let mixed = value ^ (UInt64(tag) | (UInt64(length) << 8))
    var result = value >> 40
    result ^= tables[1024 + Int(mixed & 0xFF)]
    result ^= tables[768 + Int((mixed >> 8) & 0xFF)]
    result ^= tables[512 + Int((mixed >> 16) & 0xFF)]
    result ^= tables[256 + Int((mixed >> 24) & 0xFF)]
    result ^= tables[Int((mixed >> 32) & 0xFF)]
    value = result
  }

  mutating func extendWord(_ word: UInt64, length: Int) {
    extendChunk(word, length: length)
  }

  @inline(__always)
  mutating func extendTaggedInt(_ tag: UInt8, _ number: Int32) {
    extendChunk(UInt64(tag) | (UInt64(UInt32(bitPattern: number)) << 8), length: 5)
  }

  @inline(__always)
  private mutating func extendChunk(_ word: UInt64, length: Int) {
    let mixed = value ^ word
    var result = length == 8 ? 0 : value >> UInt64(length * 8)
    for position in 0..<length {
      result ^= tables[(length - 1 - position) * 256 + Int((mixed >> UInt64(position * 8)) & 0xFF)]
    }
    value = result
  }

  mutating func extend(string: String) {
    var word: UInt64 = 0
    var count = 0
    for unit in string.utf16 {
      word |= UInt64(unit & 0xFF) << UInt64(count * 8)
      count += 1
      if count == 8 {
        extendChunk(word, length: 8)
        word = 0
        count = 0
      }
    }
    if count > 0 { extendChunk(word, length: count) }
  }

  mutating func extendName(_ text: String) {
    extendTagged(3, length: UInt32(text.utf16.count))
    extend(string: text)
  }

  mutating func extendAtomName(units: [UInt8]) {
    extendTagged(3, length: UInt32(units.count))
    var offset = 0
    while offset + 8 <= units.count {
      var word: UInt64 = 0
      for position in 0..<8 { word |= UInt64(units[offset + position]) << UInt64(position * 8) }
      let mixed = value ^ word
      var result: UInt64 = 0
      result ^= tables[7 * 256 + Int(mixed & 0xFF)]
      result ^= tables[6 * 256 + Int((mixed >> 8) & 0xFF)]
      result ^= tables[5 * 256 + Int((mixed >> 16) & 0xFF)]
      result ^= tables[4 * 256 + Int((mixed >> 24) & 0xFF)]
      result ^= tables[3 * 256 + Int((mixed >> 32) & 0xFF)]
      result ^= tables[2 * 256 + Int((mixed >> 40) & 0xFF)]
      result ^= tables[1 * 256 + Int((mixed >> 48) & 0xFF)]
      result ^= tables[Int((mixed >> 56) & 0xFF)]
      value = result
      offset += 8
    }
    let remaining = units.count - offset
    if remaining > 0 {
      var word: UInt64 = 0
      for position in 0..<remaining { word |= UInt64(units[offset + position]) << UInt64(position * 8) }
      extendChunk(word, length: remaining)
    }
  }

  mutating func extendModel(token: Int) {
    extendTagged(21, length: UInt32(UInt32(bitPattern: Int32(token + 1))))
  }
}
