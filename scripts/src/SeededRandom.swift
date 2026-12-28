/// The Mersenne Twister, so that a seed always gives the same generated programs.
struct SeededRandom {
  private static let size = 624
  private static let shift = 397
  private var state = [UInt32](repeating: 0, count: size)
  private var position = size

  init(seed: Int) {
    precondition(seed >= 0)
    var key = [UInt32(truncatingIfNeeded: seed)]
    if seed >> 32 > 0 { key.append(UInt32(truncatingIfNeeded: seed >> 32)) }
    fill(19_650_218)
    var index = 1
    var keyIndex = 0
    for _ in 0..<Self.size {
      state[index] =
        (state[index] ^ (mixed(before: index) &* 1_664_525)) &+ key[keyIndex] &+ UInt32(keyIndex)
      advance(&index)
      keyIndex = (keyIndex + 1) % key.count
    }
    for _ in 1..<Self.size {
      state[index] = (state[index] ^ (mixed(before: index) &* 1_566_083_941)) &- UInt32(index)
      advance(&index)
    }
    state[0] = 0x8000_0000
  }

  private mutating func fill(_ seed: UInt32) {
    state[0] = seed
    for index in 1..<Self.size {
      state[index] = mixed(before: index) &* 1_812_433_253 &+ UInt32(index)
    }
  }

  private func mixed(before index: Int) -> UInt32 {
    state[index - 1] ^ (state[index - 1] >> 30)
  }

  private mutating func advance(_ index: inout Int) {
    index += 1
    if index == Self.size {
      state[0] = state[Self.size - 1]
      index = 1
    }
  }

  private mutating func next() -> UInt32 {
    if position == Self.size { twist() }
    var word = state[position]
    position += 1
    word ^= word >> 11
    word ^= (word << 7) & 0x9d2c_5680
    word ^= (word << 15) & 0xefc6_0000
    return word ^ (word >> 18)
  }

  private mutating func twist() {
    for index in 0..<Self.size {
      let joined =
        (state[index] & 0x8000_0000) | (state[(index + 1) % Self.size] & 0x7fff_ffff)
      let word = state[(index + Self.shift) % Self.size] ^ (joined >> 1)
      state[index] = joined & 1 == 0 ? word : word ^ 0x9908_b0df
    }
    position = 0
  }

  /// A number from 0 up to but not including 1.
  mutating func fraction() -> Double {
    let high = next() >> 5
    let low = next() >> 6
    return (Double(high) * 67_108_864 + Double(low)) / 9_007_199_254_740_992
  }

  private mutating func index(below count: Int) -> Int {
    precondition(count > 0)
    let width = Int.bitWidth - count.leadingZeroBitCount
    while true {
      let candidate = Int(next() >> UInt32(32 - width))
      if candidate < count { return candidate }
    }
  }

  mutating func integer(in range: ClosedRange<Int>) -> Int {
    range.lowerBound + index(below: range.count)
  }

  mutating func choice<Item>(_ items: [Item]) -> Item { items[index(below: items.count)] }

  mutating func choice<Item>(_ items: [Item], weights: [Double]) -> Item {
    var sums: [Double] = []
    for weight in weights { sums.append((sums.last ?? 0) + weight) }
    let target = fraction() * (sums.last ?? 0)
    return items[sums.dropLast().firstIndex { target < $0 } ?? items.count - 1]
  }
}
