import Foundation

private let md5Shifts: [Int] = [7, 12, 17, 22, 5, 9, 14, 20, 4, 11, 16, 23, 6, 10, 15, 21]

private let md5Constants: [UInt32] = (1...64).map { (index: Int) -> UInt32 in
  UInt32(floor(abs(sin(Double(index))) * 4_294_967_296.0))
}

private let md5ByteHex: [String] = (0..<256).map { (value: Int) -> String in
  String(format: "%02x", value)
}

private func rotateLeft(_ value: UInt32, _ count: Int) -> UInt32 {
  (value << UInt32(count)) | (value >> UInt32(32 - count))
}

private func md5WordHex(_ word: UInt32) -> String {
  md5ByteHex[Int(word & 0xff)] + md5ByteHex[Int((word >> 8) & 0xff)]
    + md5ByteHex[Int((word >> 16) & 0xff)] + md5ByteHex[Int((word >> 24) & 0xff)]
}

func getMd5(_ text: String) -> String {
  let message: [UInt8] = Array(text.utf8)
  let messageLength: Int = message.count
  let paddedLength: Int = ((messageLength + 9 + 63) >> 6) << 6
  var bytes: [UInt8] = [UInt8](repeating: 0, count: paddedLength)
  bytes.replaceSubrange(0..<messageLength, with: message)
  bytes[messageLength] = 0x80
  let bitLengthLow = UInt32(truncatingIfNeeded: messageLength * 8)
  let bitLengthHigh = UInt32(messageLength / 0x2000_0000)
  let lengthOffset = paddedLength - 8
  bytes[lengthOffset] = UInt8(bitLengthLow & 0xff)
  bytes[lengthOffset + 1] = UInt8((bitLengthLow >> 8) & 0xff)
  bytes[lengthOffset + 2] = UInt8((bitLengthLow >> 16) & 0xff)
  bytes[lengthOffset + 3] = UInt8((bitLengthLow >> 24) & 0xff)
  bytes[lengthOffset + 4] = UInt8(bitLengthHigh & 0xff)
  bytes[lengthOffset + 5] = UInt8((bitLengthHigh >> 8) & 0xff)
  bytes[lengthOffset + 6] = UInt8((bitLengthHigh >> 16) & 0xff)
  bytes[lengthOffset + 7] = UInt8((bitLengthHigh >> 24) & 0xff)

  var state0: UInt32 = 0x6745_2301
  var state1: UInt32 = 0xefcd_ab89
  var state2: UInt32 = 0x98ba_dcfe
  var state3: UInt32 = 0x1032_5476
  var words = [UInt32](repeating: 0, count: 16)
  var offset = 0
  while offset < paddedLength {
    for index in 0..<16 {
      let base = offset + (index << 2)
      words[index] =
        UInt32(bytes[base]) | (UInt32(bytes[base + 1]) << 8)
        | (UInt32(bytes[base + 2]) << 16) | (UInt32(bytes[base + 3]) << 24)
    }
    var a = state0
    var b = state1
    var c = state2
    var d = state3
    for index in 0..<64 {
      let mixed: UInt32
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
      let sum = a &+ mixed &+ md5Constants[index] &+ words[word]
      let shift = md5Shifts[((index >> 4) << 2) | (index & 3)]
      let next = b &+ rotateLeft(sum, shift)
      a = d
      d = c
      c = b
      b = next
    }
    state0 = state0 &+ a
    state1 = state1 &+ b
    state2 = state2 &+ c
    state3 = state3 &+ d
    offset += 64
  }
  return md5WordHex(state0) + md5WordHex(state1) + md5WordHex(state2) + md5WordHex(state3)
}
