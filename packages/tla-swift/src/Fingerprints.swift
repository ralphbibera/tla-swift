/// A 64-bit hash that is equal for equal values whatever their representation.
struct Fingerprint {
  private(set) var value: UInt64 = 0xcbf2_9ce4_8422_2325

  mutating func add(_ number: UInt64) {
    value ^= number &+ 0x9e37_79b9_7f4a_7c15 &+ (value << 6) &+ (value >> 2)
    value ^= value >> 33
    value &*= 0xff51_afd7_ed55_8ccd
    value ^= value >> 29
  }

  mutating func add(_ text: String) {
    add(UInt64(text.utf8.count))
    var chunk: UInt64 = 0
    var count = 0
    for byte in text.utf8 {
      chunk = chunk << 8 | UInt64(byte)
      count += 1
      if count % 8 == 0 { add(chunk) }
    }
    add(chunk)
  }

  mutating func add(_ value: Value) throws {
    switch value {
    case .bool(let isTrue): add(isTrue ? 1 : 2)
    case .integer(let number):
      add(3)
      add(UInt64(bitPattern: Int64(number)))
    case .string(let string):
      add(4)
      add(string.text)
    case .model(let model):
      add(5)
      add(model.name.text)
    case .tuple, .record, .function, .lambda:
      let function = try value.toFunction()!
      try function.normalize()
      add(6)
      add(UInt64(function.values.count))
      for (key, item) in zip(function.domainElements, function.values) {
        try add(key)
        try add(item)
      }
    case .infinite(let set): add(set.name)
    case .operation:
      throw EvaluationError("TLC has found a state in which the value of a variable contains \(value)")
    default:
      let set = try value.convertToCachedSet()
      add(7)
      add(UInt64(set.elements.count))
      for element in set.elements { try add(element) }
    }
  }
}

extension State {
  func getFingerprint() throws -> UInt64 {
    var fingerprint = Fingerprint()
    for case let value? in values { try fingerprint.add(value) }
    return fingerprint.value
  }
}
