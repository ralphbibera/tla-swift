/// tla-ts src/prover/prep/md5.ts
import Foundation

private let shifts: [Int32] = [7, 12, 17, 22, 5, 9, 14, 20, 4, 11, 16, 23, 6, 10, 15, 21]

private let constants: [Int32] = (0..<64).map { index in
  Int32(truncatingIfNeeded: Int64(abs(sin(Double(index + 1))) * 4_294_967_296))
}

private let byteHex: [String] = (0..<256).map { ($0 < 16 ? "0" : "") + String($0, radix: 16) }

private func rotate(_ value: Int32, _ count: Int32) -> Int32 {
  let bits = UInt32(bitPattern: value)
  return Int32(bitPattern: (bits << UInt32(count)) | (bits >> UInt32(32 - count)))
}

private func toHex(_ word: Int32) -> String {
  let bits = UInt32(bitPattern: word)
  return byteHex[Int(bits & 0xff)]
    + byteHex[Int((bits >> 8) & 0xff)]
    + byteHex[Int((bits >> 16) & 0xff)]
    + byteHex[Int((bits >> 24) & 0xff)]
}

func getMd5(_ text: String) -> String {
  var bytes = Array(text.utf8)
  let msgLen = bytes.count
  let length = ((msgLen + 9 + 63) >> 6) << 6
  bytes.append(0x80)
  bytes.append(contentsOf: [UInt8](repeating: 0, count: length - bytes.count))
  let bitLength = UInt64(msgLen) * 8
  for index in 0..<8 {
    bytes[length - 8 + index] = UInt8(truncatingIfNeeded: bitLength >> UInt64(8 * index))
  }
  var state0 = Int32(bitPattern: 0x6745_2301)
  var state1 = Int32(bitPattern: 0xefcd_ab89)
  var state2 = Int32(bitPattern: 0x98ba_dcfe)
  var state3 = Int32(bitPattern: 0x1032_5476)
  var words = [Int32](repeating: 0, count: 16)
  for offset in stride(from: 0, to: length, by: 64) {
    for index in 0..<16 {
      let base = offset + (index << 2)
      var word = UInt32(bytes[base])
      word |= UInt32(bytes[base + 1]) << 8
      word |= UInt32(bytes[base + 2]) << 16
      word |= UInt32(bytes[base + 3]) << 24
      words[index] = Int32(bitPattern: word)
    }
    var a = state0
    var b = state1
    var c = state2
    var d = state3
    for index in 0..<64 {
      let mixed: Int32
      let word: Int
      if index < 16 {
        mixed = (b & c) | (~b & d)
        word = index
      } else if index < 32 {
        mixed = (d & b) | (~d & c)
        word = (5 * index + 1) & 15
      } else if index < 48 {
        mixed = b ^ c ^ d
        word = (3 * index + 5) & 15
      } else {
        mixed = c ^ (b | ~d)
        word = (7 * index) & 15
      }
      let sum = a &+ mixed &+ constants[index] &+ words[word]
      let next = b &+ rotate(sum, shifts[((index >> 4) << 2) | (index & 3)])
      a = d
      d = c
      c = b
      b = next
    }
    state0 = state0 &+ a
    state1 = state1 &+ b
    state2 = state2 &+ c
    state3 = state3 &+ d
  }
  return toHex(state0) + toHex(state1) + toHex(state2) + toHex(state3)
}
