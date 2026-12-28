/// A non-negative JavaScript BigInt, for the subset counts of values.ts.
struct BigInteger: Comparable {
  /// Base 2^32, the lowest limb first, without leading zero limbs.
  private var limbs: [UInt32]

  init(_ value: Int) {
    precondition(value >= 0)
    limbs = []
    var rest = UInt64(value)
    while rest > 0 {
      limbs.append(UInt32(truncatingIfNeeded: rest))
      rest >>= 32
    }
  }

  static func powerOfTwo(_ exponent: Int) -> BigInteger {
    var power = BigInteger(0)
    power.limbs = [UInt32](repeating: 0, count: exponent / 32) + [1 << UInt32(exponent % 32)]
    return power
  }

  /// `factor` and `divisor` are below 2^32.
  func multiplied(by factor: Int) -> BigInteger {
    var product = BigInteger(0)
    if factor == 0 { return product }
    var carry: UInt64 = 0
    for limb in limbs {
      let part = UInt64(limb) * UInt64(factor) + carry
      product.limbs.append(UInt32(truncatingIfNeeded: part))
      carry = part >> 32
    }
    if carry > 0 { product.limbs.append(UInt32(carry)) }
    return product
  }

  func divided(by divisor: Int) -> BigInteger {
    var quotient = self
    var rest: UInt64 = 0
    for index in limbs.indices.reversed() {
      let part = rest << 32 | UInt64(limbs[index])
      quotient.limbs[index] = UInt32(part / UInt64(divisor))
      rest = part % UInt64(divisor)
    }
    while quotient.limbs.last == 0 { quotient.limbs.removeLast() }
    return quotient
  }

  static func < (left: BigInteger, right: BigInteger) -> Bool {
    if left.limbs.count != right.limbs.count { return left.limbs.count < right.limbs.count }
    for index in left.limbs.indices.reversed() where left.limbs[index] != right.limbs[index] {
      return left.limbs[index] < right.limbs[index]
    }
    return false
  }

  /// The value, or Int.max when it is larger.
  var clamped: Int {
    if limbs.count > 2 { return Int.max }
    let value = limbs.reversed().reduce(UInt64(0)) { $0 << 32 | UInt64($1) }
    return value > UInt64(Int.max) ? Int.max : Int(value)
  }
}
