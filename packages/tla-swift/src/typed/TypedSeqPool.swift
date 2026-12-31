import Foundation

final class TypedSeqPool {
  private var data: ContiguousArray<Int64> = []
  private var offsets: ContiguousArray<Int32> = [0]
  private var lengths: ContiguousArray<Int32> = [0]
  private var hashSlots: ContiguousArray<Int32>
  private var entryHashes: ContiguousArray<UInt64> = [0]
  private var size = 1

  init(initialCapacity: Int = 1024) {
    var slotCount = 16
    while slotCount < initialCapacity * 2 { slotCount <<= 1 }
    hashSlots = ContiguousArray<Int32>(repeating: -1, count: slotCount)
    hashSlots[Int(Self.hashSlice(nil, 0) & UInt64(slotCount - 1))] = 0
  }

  @inline(__always)
  func length(of handle: Int) -> Int {
    Int(lengths[handle])
  }

  @inline(__always)
  func withElementPointer<R>(
    handle: Int, index: Int, elementWordCount: Int, _ body: (UnsafePointer<Int64>) -> R
  ) -> R {
    let start = Int(offsets[handle]) + index * elementWordCount
    return data.withUnsafeBufferPointer { buffer in
      guard let base = buffer.baseAddress else {
        var dummy: Int64 = 0
        return withUnsafePointer(to: &dummy, body)
      }
      return body(base.advanced(by: start))
    }
  }

  @inline(__always)
  func readWord(handle: Int, wordIndex: Int) -> Int64 {
    data[Int(offsets[handle]) + wordIndex]
  }

  @inline(__always)
  func copyWords(handle: Int, into destination: UnsafeMutablePointer<Int64>, count: Int) {
    let start = Int(offsets[handle])
    data.withUnsafeBufferPointer { buffer in
      guard let base = buffer.baseAddress, count > 0 else { return }
      destination.update(from: base.advanced(by: start), count: count)
    }
  }

  func intern(words: UnsafePointer<Int64>?, length: Int, elementWordCount: Int) -> Int64 {
    if length == 0 { return 0 }
    guard let words else { return 0 }
    let totalWords = length * elementWordCount
    let hash = Self.hashSlice(words, totalWords)
    let mask = hashSlots.count - 1
    var slot = Int(truncatingIfNeeded: hash) & mask
    while true {
      let existing = hashSlots[slot]
      if existing == -1 { break }
      let idx = Int(existing)
      if Int(lengths[idx]) == length && entryHashes[idx] == hash {
        let start = Int(offsets[idx])
        var equal = true
        for offset in 0..<totalWords {
          if data[start + offset] != words[offset] {
            equal = false
            break
          }
        }
        if equal { return Int64(idx) }
      }
      slot = (slot + 1) & mask
    }
    if size * 2 >= hashSlots.count {
      grow()
      return intern(words: words, length: length, elementWordCount: elementWordCount)
    }
    let handle = size
    size += 1
    let start = Int32(data.count)
    offsets.append(start)
    lengths.append(Int32(length))
    entryHashes.append(hash)
    for offset in 0..<totalWords { data.append(words[offset]) }
    hashSlots[slot] = Int32(handle)
    return Int64(handle)
  }

  private func grow() {
    let nextCount = hashSlots.count * 2
    var nextSlots = ContiguousArray<Int32>(repeating: -1, count: nextCount)
    let mask = nextCount - 1
    for handle in 0..<size {
      var slot = Int(entryHashes[handle]) & mask
      while nextSlots[slot] != -1 { slot = (slot + 1) & mask }
      nextSlots[slot] = Int32(handle)
    }
    hashSlots = nextSlots
  }

  @inline(__always)
  private static func hashSlice(_ words: UnsafePointer<Int64>?, _ count: Int) -> UInt64 {
    var h: UInt64 = 0xcbf2_9ce4_8422_2325 ^ UInt64(count)
    if let words {
      for index in 0..<count {
        h ^= UInt64(bitPattern: words[index])
        h &*= 0x100_0000_01b3
      }
    }
    h ^= h >> 30
    h &*= 0xbf58_476d_1ce4_e5b9
    h ^= h >> 27
    h &*= 0x94d0_49bb_1331_11eb
    h ^= h >> 31
    return h
  }
}
