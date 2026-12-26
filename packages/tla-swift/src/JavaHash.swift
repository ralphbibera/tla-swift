import Foundation

func getJavaHashCode(_ text: String) -> Int32 {
  var hash: Int32 = 0
  for unit in text.utf16 {
    hash = hash &* 31 &+ Int32(unit)
  }
  return hash
}

func getLongHash(_ value: Int64) -> Int32 {
  let high = Int64(bitPattern: UInt64(bitPattern: value) >> 32)
  return Int32(truncatingIfNeeded: value ^ high)
}

func getHashMapCapacity(_ size: Int, initialCapacity: Int = 16) -> Int {
  var capacity = 1
  while capacity < initialCapacity { capacity *= 2 }
  while size > capacity * 3 / 4 { capacity *= 2 }
  return capacity
}

func getHashMapBucket(_ hash: Int32, _ capacity: Int) -> Int {
  Int(UInt32(bitPattern: hash ^ (hash >> 16)) & UInt32(capacity - 1))
}

func getHashMapOrder<Key: Hashable>(
  _ keys: [Key],
  _ getHashCode: (Key) -> Int32,
  initialCapacity: Int = 16
) -> [Key] {
  var unique: [Key] = []
  var seen = Set<Key>()
  for key in keys where !seen.contains(key) {
    seen.insert(key)
    unique.append(key)
  }
  let capacity = getHashMapCapacity(unique.count, initialCapacity: initialCapacity)
  let buckets = unique.map { getHashMapBucket(getHashCode($0), capacity) }
  if buckets.count < 2 { return unique }
  var ends = Array(repeating: 0, count: capacity)
  for bucket in buckets { ends[bucket] += 1 }
  if capacity > 1 {
    for bucket in 1..<capacity { ends[bucket] += ends[bucket - 1] }
  }
  var ordered = [Key?](repeating: nil, count: unique.count)
  for index in stride(from: unique.count - 1, through: 0, by: -1) {
    let bucket = buckets[index]
    ends[bucket] -= 1
    ordered[ends[bucket]] = unique[index]
  }
  return ordered.map { $0! }
}

final class JavaHashtable<Value> {
  struct Entry {
    var hash: Int32
    var key: String
    var value: Value
  }

  var buckets: [[Entry]]
  var count: Int
  var threshold: Int

  init() {
    buckets = Array(repeating: [], count: 11)
    count = 0
    threshold = 8
  }

  private static func getBucketIndex(_ hash: Int32, _ length: Int) -> Int {
    Int(UInt32(bitPattern: hash & 0x7fffffff) % UInt32(length))
  }

  private func rehash() {
    let capacity = buckets.count * 2 + 1
    var next: [[Entry]] = Array(repeating: [], count: capacity)
    for index in stride(from: buckets.count - 1, through: 0, by: -1) {
      for entry in buckets[index] {
        next[Self.getBucketIndex(entry.hash, capacity)].insert(entry, at: 0)
      }
    }
    buckets = next
    threshold = capacity * 3 / 4
  }

  func value(forKey key: String, hashKey: String? = nil) -> Value? {
    let hash = getJavaHashCode(hashKey ?? key)
    let bucket = Self.getBucketIndex(hash, buckets.count)
    return buckets[bucket].first { $0.key == key }?.value
  }

  func put(_ key: String, _ value: Value, hashKey: String? = nil) {
    let hash = getJavaHashCode(hashKey ?? key)
    let bucket = Self.getBucketIndex(hash, buckets.count)
    if let existing = buckets[bucket].firstIndex(where: { $0.key == key }) {
      buckets[bucket][existing].value = value
      return
    }
    if count >= threshold { rehash() }
    buckets[Self.getBucketIndex(hash, buckets.count)].insert(Entry(hash: hash, key: key, value: value), at: 0)
    count += 1
  }

  var values: [Value] {
    buckets.reversed().flatMap { bucket in bucket.map { $0.value } }
  }
}
