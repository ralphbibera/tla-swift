import Foundation

/// TLC's 64-bit value fingerprint (`FP64`) over typed words.
struct TypedFingerprint {
  private struct Parameters {
    let polynomial: UInt64
    let table: [UInt64]
  }

  private static let parameterTable: [Parameters] = FP64.polynomials.map { polynomial in
    var power = [UInt64](repeating: 0, count: 72)
    var term: UInt64 = 0x8000_0000_0000_0000
    for index in 0..<72 {
      power[index] = term
      let mask = term & 1 != 0 ? polynomial : 0
      term = (term >> 1) ^ mask
    }
    var table = [UInt64](repeating: 0, count: 256)
    for byte in 0..<256 {
      var remainder: UInt64 = 0
      for bit in 0..<8 where byte & (1 << bit) != 0 {
        remainder ^= power[71 - bit]
      }
      table[byte] = remainder
    }
    return Parameters(polynomial: polynomial, table: table)
  }

  private let polynomial: UInt64
  private let table: [UInt64]
  private var value: UInt64

  init(polynomialIndex: Int = 0) throws {
    guard Self.parameterTable.indices.contains(polynomialIndex) else {
      throw EvaluationError("Fingerprint polynomial index \(polynomialIndex) is out of range.")
    }
    let parameters = Self.parameterTable[polynomialIndex]
    polynomial = parameters.polynomial
    table = parameters.table
    value = parameters.polynomial
  }

  var fingerprint: UInt64 { value }

  mutating func reset() {
    value = polynomial
  }

  mutating func extend(byte: UInt8) {
    let index = (Int(byte) ^ Int(value & 0xFF)) & 0xFF
    value = (value >> 8) ^ table[index]
  }

  mutating func extend(int number: Int32) {
    var rest = UInt32(bitPattern: number)
    for _ in 0..<4 {
      extend(byte: UInt8(truncatingIfNeeded: rest))
      rest >>= 8
    }
  }

  mutating func extend(string: String) {
    for unit in string.utf16 {
      extend(byte: UInt8(truncatingIfNeeded: unit))
    }
  }

  mutating func extendName(_ text: String) {
    extend(byte: 3)
    extend(int: Int32(text.utf16.count))
    extend(string: text)
  }

  mutating func extendBool(_ isTrue: Bool) {
    extend(byte: 0)
    extend(byte: isTrue ? 0x74 : 0x66)
  }

  mutating func extendModel(token: Int) {
    extend(byte: 21)
    extend(int: Int32(token + 1))
  }
}
