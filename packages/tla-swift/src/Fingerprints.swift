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

/// TLC's 64-bit value and state fingerprint (`FP64`), using its irreducible polynomials.
struct FP64 {
  static let polynomials: [UInt64] = [
    0x911498AE0E66BAD6, 0xda8a0ba66dae0181, 0xc02f176b8f268d9f, 0xd617bb1220fc7812,
    0xc6fd951ad34f9f74, 0xdd1897bd991704d4, 0xf5394c541cbfd343, 0xb1dded37b5c7b8f7,
    0xb713ff61039dc632, 0xdfb340cb2fb03d43, 0xbc3e7e4c5ecb76a3, 0xdbb4b1349cd7058a,
    0xf53e9dcb9e915cdf, 0xca5f58e90dd01848, 0x80e7ff4406891aa1, 0xab541bf881fa8571,
    0xbf274e07ac5499d5, 0x939b1ea933040a4e, 0xb791a595448d75b1, 0x8bf88d6ef85563a2,
    0xecb33ec339513a53, 0xfa2d3e722db5208a, 0xb4e2058aac479d24, 0xafbd6474e7213b82,
    0x98c1694d14ffaeef, 0xe188fb5c0a125e24, 0xfa71cc3865487d80, 0x891135f7c1c94569,
    0xcf77cdd16d22e3e6, 0xeb5e3a1d2e2bb4b5, 0x92f7f5b69cd00c55, 0xa9fbbe40ca3b9ae9,
    0x84a7b33d85295bde, 0xebd4680dbb6fdee2, 0xa31fc46a0583b4d0, 0xa792c94f15de3e49,
    0xd9d60a9feff4521a, 0x9227ba31dfdda04b, 0xfb4c89c607ce162d, 0xa89b3b2e01479cc0,
    0xb35a0c2a28b89f7d, 0x91d0b700b99d9ec2, 0xf0646bbda05020b0, 0xcb5d5f63ce043056,
    0xd276b6a04f42a1b8, 0xbc1a7a7dbfeb47a3, 0xe138acff7a963036, 0xed860223c1557ee7,
    0x9b2491e980150ab6, 0xe7e03dd8a5b4e59e, 0xaaa3f5eac516783c, 0xfe78cc267a724180,
    0xc22519a21edfac64, 0xcdb2941933fec60f, 0xc5f485551ef38aa1, 0xa19293d250bd3335,
    0xa4d4c215a50b7afe, 0xc1155176406a5070, 0xecadaa8200e123ec, 0xbacfe629d58b2f08,
    0xded991082148cb42, 0x9a0ccbe5deaa88db, 0x9a83246f342061bb, 0xb71482842297ab05,
    0xf2407eeb997592bd, 0xb7b43d4b5c4c4bcc, 0xb339a2568221ffe7, 0xdb4b6b379446ef9e,
    0xe43c205bb5c0b2b6, 0xe8e1d141f19d6db0, 0xd19e8710a4ea1c86, 0x9704cecfa8d6d07b,
    0xb0a35716162c3f26, 0xa2a68c0cf56390ac, 0xe4a74bc601c95b46, 0xe668fff675595e56,
    0xe0ea77ebe06fabbb, 0xa8bb94f585279523, 0xbeb667b42b684f21, 0xd7b65410189e28af,
    0x85722037beffc5b9, 0xe7e7c5f773426204, 0xa5fd0cc8e060c6f4, 0xb8f91ee9065dcf95,
    0xb4047008040f8b50, 0xecb9ab6291c8cfcc, 0xe08bb9b70caad6df, 0xd6e086a301d95d56,
    0xf6a808f5f3fb9da3, 0xfa74b8a8ef86fbc5, 0xa0b6b33ba9e6381c, 0x8c78703427873dbb,
    0xc5516ea423011021, 0xb075cce8528ae7e2, 0x92e4a37979e2b13b, 0xafc9ab000ed81026,
    0xf1873f2a861a518a, 0xf885d6b35770192c, 0xd2a82f27f71f5f7e, 0xd5e7a4dd8beb2d9f,
    0xbab9e7e65dc23e0f, 0xd5fc877c0bdf5b85, 0xab428169b9f31c02, 0xb7b1351f9266d3ea,
    0xfad564914328f635, 0x9623ecb1000db9bd, 0x88d371ec6644c892, 0xd0a71270573e271c,
    0xbd200d763f9d81b4, 0x8484fd96374bf2ea, 0xe0d0810749432294, 0x8ebe9dadc88658ba,
    0xf6268c58993ae542, 0xd6cc88fed0d359c9, 0xbcaddb8d40a16690, 0x92817c6db421cbf6,
    0xac63721120a371b5, 0xd6cc137fdced0820, 0xf1c5fbaebb617bd7, 0xac35d78c765237a5,
    0xbd0a471fa9a23116, 0x943a7031b946a5ae, 0xe4e83520cb1aaebb, 0xe92a4b73246dd124,
    0xafc1e070787c4c86, 0xdfe84d42cf06286b, 0x8b29ec962e4b964b, 0x807eb5de812ede0f,
    0xa3cd71299c8b3bfd, 0x845b8031ef886f35, 0x91f5a5fa9c5515a5,
  ]

  private struct Parameters {
    let polynomial: UInt64
    let table: [UInt64]
  }

  private static let parameterTable: [Parameters] = polynomials.map { polynomial in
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
    guard Self.polynomials.indices.contains(polynomialIndex) else {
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

  private mutating func extend(byte: UInt8) {
    let index = (Int(byte) ^ Int(value & 0xFF)) & 0xFF
    value = (value >> 8) ^ table[index]
  }

  private mutating func extend(int number: Int32) {
    var rest = UInt32(bitPattern: number)
    for _ in 0..<4 {
      extend(byte: UInt8(truncatingIfNeeded: rest))
      rest >>= 8
    }
  }

  private mutating func extend(string: String) {
    for unit in string.utf16 {
      extend(byte: UInt8(truncatingIfNeeded: unit))
    }
  }

  private mutating func extendName(_ text: String) {
    extend(byte: 3)
    extend(int: Int32(text.utf16.count))
    extend(string: text)
  }

  private mutating func extend(_ value: Value) throws {
    switch value {
    case .bool(let isTrue):
      extend(byte: 0)
      extend(byte: isTrue ? 0x74 : 0x66)
    case .integer(let number):
      extend(byte: 1)
      extend(int: number)
    case .string(let string):
      extendName(string.text)
    case .model(let model):
      extend(byte: 21)
      extend(int: Int32(model.name.token + 1))
    case .tuple(let tuple):
      extend(byte: 9)
      extend(int: Int32(tuple.elements.count))
      for (index, element) in tuple.elements.enumerated() {
        extend(byte: 1)
        extend(int: Int32(index + 1))
        try extend(element)
      }
    case .record(let record):
      record.normalize()
      extend(byte: 9)
      extend(int: Int32(record.names.count))
      for (name, item) in zip(record.names, record.values) {
        extendName(name.text)
        try extend(item)
      }
    case .function(let function):
      try function.normalize()
      extend(byte: 9)
      extend(int: Int32(function.values.count))
      if let interval = function.interval {
        for (index, item) in function.values.enumerated() {
          extend(byte: 1)
          extend(int: interval.low + Int32(index))
          try extend(item)
        }
      } else {
        for (key, item) in zip(function.domain, function.values) {
          try extend(key)
          try extend(item)
        }
      }
    case .lambda(let lambda):
      try extend(.function(try lambda.convert()))
    case .interval(let interval):
      extend(byte: 5)
      let size = try interval.size()
      extend(int: Int32(size))
      if size > 1_000_000 {
        extend(int: interval.low)
        extend(int: interval.high)
        break
      }
      for index in 0..<size {
        extend(byte: 1)
        extend(int: interval.low + Int32(index))
      }
    case .set(let set):
      try set.normalize()
      extend(byte: 5)
      extend(int: Int32(set.elements.count))
      for element in set.elements { try extend(element) }
    case .functionSet, .recordSet, .tupleSet, .powerset, .kSubset, .filtered, .union,
      .intersection, .difference, .bigUnion:
      let set = try value.convertToCachedSet()
      extend(byte: 5)
      extend(int: Int32(set.elements.count))
      for element in set.elements { try extend(element) }
    case .infinite, .operation:
      throw EvaluationError("TLC has found a state in which the value of a variable contains \(value)")
    }
  }

  mutating func add(_ value: Value) throws {
    try extend(value)
  }

  mutating func add(_ state: State) throws {
    for case let value? in state.values { try extend(value) }
  }

  mutating func addTypedInt(_ number: Int32) {
    extend(byte: 1)
    extend(int: number)
  }

  static func valueFingerprint(_ value: Value, polynomialIndex: Int = 0) throws -> UInt64 {
    var fingerprint = try FP64(polynomialIndex: polynomialIndex)
    fingerprint.reset()
    try fingerprint.add(value)
    return fingerprint.fingerprint
  }

  static func stateFingerprint(_ state: State, polynomialIndex: Int = 0) throws -> UInt64 {
    var fingerprint = try FP64(polynomialIndex: polynomialIndex)
    fingerprint.reset()
    try fingerprint.add(state)
    return fingerprint.fingerprint
  }
}

extension State {
  func getFingerprint() throws -> UInt64 {
    try FP64.stateFingerprint(self)
  }

  func getFingerprint(polynomialIndex: Int) throws -> UInt64 {
    try FP64.stateFingerprint(self, polynomialIndex: polynomialIndex)
  }
}
