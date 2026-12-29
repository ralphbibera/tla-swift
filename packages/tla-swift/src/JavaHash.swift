/// tla-ts src/java-hash.ts.

func getJavaHashCode(_ text: TlaString) -> Int32 {
  var hash: Int32 = 0
  for unit in text.units { hash = imul(hash, 31) &+ Int32(unit) }
  return hash
}

func getLongHash(_ value: Int64) -> Int32 {
  Int32(truncatingIfNeeded: value ^ Int64(bitPattern: UInt64(bitPattern: value) >> 32))
}

func getHashMapCapacity(_ size: Int, _ initialCapacity: Int = 16) -> Int {
  var capacity = 1
  while capacity < initialCapacity { capacity *= 2 }
  while Double(size) > Double(capacity) * 0.75 { capacity *= 2 }
  return capacity
}

func getHashMapBucket(_ hash: Int32, _ capacity: Int) -> Int {
  Int(hash ^ shiftUnsigned(hash, 16)) & (capacity - 1)
}

func getHashMapOrder<Key: Hashable>(
  _ keys: some Sequence<Key>, _ getHashCode: (Key) throws -> Int32, _ initialCapacity: Int = 16
) rethrows -> [Key] {
  var known = Set<Key>()
  let unique = keys.filter { known.insert($0).inserted }
  let capacity = getHashMapCapacity(unique.count, initialCapacity)
  let buckets = try unique.map { getHashMapBucket(try getHashCode($0), capacity) }
  if buckets.count < 2 { return unique }
  var ends = [Int](repeating: 0, count: capacity)
  for bucket in buckets { ends[bucket] += 1 }
  for bucket in 1..<capacity { ends[bucket] += ends[bucket - 1] }
  var ordered = unique
  for index in stride(from: unique.count - 1, through: 0, by: -1) {
    ends[buckets[index]] -= 1
    ordered[ends[buckets[index]]] = unique[index]
  }
  return ordered
}
