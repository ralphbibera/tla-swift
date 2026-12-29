/// tla-ts src/fingerprints.ts, up to markSeenState, plus SharedFingerprints.
import Foundation

private let empty: Int32 = 0
private let initialCapacity = 1 << 12

final class FingerprintTable {
  private var tableSlots = [Int32](repeating: 0, count: initialCapacity * 2)
  private var used = 0

  private func findSlot(_ slots: [Int32], _ first: Int32, _ second: Int32) -> Int {
    let mask = slots.count / 2 - 1
    var index = Int(first) & mask
    while true {
      let stored = slots[index * 2]
      if stored == empty { return index }
      if stored == first && slots[index * 2 + 1] == second { return index }
      index = (index + 1) & mask
    }
  }

  private func grow() {
    let previous = tableSlots
    var slots = [Int32](repeating: 0, count: previous.count * 2)
    var index = 0
    while index < previous.count {
      if previous[index] == empty {
        index += 2
        continue
      }
      let slot = findSlot(slots, previous[index], previous[index + 1])
      slots[slot * 2] = previous[index]
      slots[slot * 2 + 1] = previous[index + 1]
      index += 2
    }
    tableSlots = slots
  }

  func insert(_ first: Int32, _ second: Int32) -> Bool {
    if used * 4 >= tableSlots.count { grow() }
    let slot = findSlot(tableSlots, first, second)
    if tableSlots[slot * 2] == first { return false }
    tableSlots[slot * 2] = first
    tableSlots[slot * 2 + 1] = second
    used += 1
    return true
  }
}

final class StateTable {
  var slots = [Int32](repeating: 0, count: 1 << 17)
  var size = 0
  var shift: Int32 = 16
  let states: StateList

  init(_ states: StateList) { self.states = states }
}

/// `Value[][]`, shared by reference.
final class StateList {
  var items: [ValueArray] = []
}

/// `Int32Array`, shared by reference.
final class FingerprintArray {
  var items: [Int32]

  init(_ count: Int) { items = [Int32](repeating: 0, count: count) }
}

func mixHash(_ hash: Int32) -> Int32 {
  let first = imul(hash ^ shiftUnsigned(hash, 16), hex(0x7feb_352d))
  let second = imul(first ^ shiftUnsigned(first, 15), hex(0x846c_a68b))
  return second ^ shiftUnsigned(second, 16)
}

func writeStateFingerprint(_ state: ValueArray, _ fingerprint: FingerprintArray) throws {
  var first = hex(0x811c_9dc5)
  var second = hex(0x6a09_e667)
  for index in 0..<state.length {
    first = imul(first ^ (try getValueHash(state[index])), hex(0x0100_0193))
    second = imul(second ^ (try getValueFingerprint(state[index])), hex(0x5bd1_e995))
  }
  let mixed = mixHash(first)
  fingerprint.items[0] = mixed == 0 || mixed == 1 ? 2 : mixed
  fingerprint.items[1] = mixHash(second)
}

func createFingerprintTable() -> FingerprintTable {
  FingerprintTable()
}

func createStateTable(_ states: StateList) -> StateTable {
  StateTable(states)
}

func getVariableHash(_ index: Int, _ valueHash: Int32) -> Int32 {
  imul(valueHash, imul(toInt32(2 * index + 1), hex(0x5bd1_e995)))
}

func getStateHash(_ state: ValueArray) throws -> Int32 {
  var hash: Int32 = 0
  for index in 0..<state.length {
    hash = hash &+ getVariableHash(index, try getValueHash(state[index]))
  }
  return hash & 0x3fff_ffff
}

func getModelStateHash(_ state: ValueArray, _ order: [Int]) throws -> Int32 {
  var hash: Int32 = 0
  for position in 0..<order.count {
    let index = order[position]
    let valueHash = try getValueHash(state[index])
    if isUnfingerprintableHash(valueHash) { return -1 }
    hash = hash &+ getVariableHash(index, valueHash)
  }
  return hash & 0x3fff_ffff
}

func fingerprintModelState(_ state: ValueArray, _ order: [Int]) throws {
  for index in order {
    if let error = try getFingerprintError(state[index]) { throw error }
  }
}

func isSameState(_ stored: ValueArray, _ state: ValueArray) throws -> Bool {
  for position in 0..<state.length {
    if !(try isSameValue(stored[position], state[position])) { return false }
  }
  return true
}

func getSlot(_ table: StateTable, _ hash: Int32) -> Int {
  Int(UInt32(bitPattern: imul(hash, hex(0x9e37_79b1))) >> UInt32(table.shift)) << 1
}

func findStateIndex(_ table: StateTable, _ hash: Int32, _ state: ValueArray) throws -> Int {
  let mask = table.slots.count - 1
  var slot = getSlot(table, hash)
  while true {
    let entry = Int(table.slots[slot + 1])
    if entry == 0 { return -1 }
    if table.slots[slot] == hash {
      if try isSameState(table.states.items[entry - 1], state) {
        return entry - 1
      }
    }
    slot = (slot + 2) & mask
  }
}

func findFingerprintIndex(
  _ table: StateTable, _ hash: Int32, _ fingerprints: FingerprintArray,
  _ first: Int32, _ second: Int32
) -> Int {
  let mask = table.slots.count - 1
  var slot = getSlot(table, hash)
  while true {
    let entry = Int(table.slots[slot + 1])
    if entry == 0 { return -1 }
    if table.slots[slot] == hash && fingerprints.items[2 * entry - 2] == first
      && fingerprints.items[2 * entry - 1] == second
    {
      return entry - 1
    }
    slot = (slot + 2) & mask
  }
}

func findLazyFingerprintIndex(
  _ table: StateTable, _ hash: Int32, _ state: ValueArray,
  _ ensureFingerprint: (Int) throws -> FingerprintArray, _ scratch: FingerprintArray
) throws -> Int {
  let mask = table.slots.count - 1
  var hasCandidate = false
  var slot = getSlot(table, hash)
  while true {
    let entry = Int(table.slots[slot + 1])
    if entry == 0 { return -1 }
    if table.slots[slot] == hash {
      if !hasCandidate {
        try writeStateFingerprint(state, scratch)
        hasCandidate = true
      }
      let pos = entry - 1
      let fps = try ensureFingerprint(pos)
      if fps.items[2 * pos] == scratch.items[0] && fps.items[2 * pos + 1] == scratch.items[1] {
        return pos
      }
    }
    slot = (slot + 2) & mask
  }
}

func insertSeenState(_ table: StateTable, _ hash: Int32, _ entry: Int32) {
  let mask = table.slots.count - 1
  var slot = getSlot(table, hash)
  while table.slots[slot + 1] != 0 {
    slot = (slot + 2) & mask
  }
  table.slots[slot] = hash
  table.slots[slot + 1] = entry
}

func markSeenState(_ table: StateTable, _ hash: Int32, _ index: Int) {
  table.size += 1
  if table.size * 4 > table.slots.count {
    let slots = table.slots
    table.slots = [Int32](repeating: 0, count: slots.count * 2)
    table.shift -= 1
    var slot = 0
    while slot < slots.count {
      if slots[slot + 1] != 0 {
        insertSeenState(table, slots[slot], slots[slot + 1])
      }
      slot += 2
    }
  }
  insertSeenState(table, hash, toInt32(index + 1))
}

private let initialSharedCapacity = 1 << 16
private let sharedShardCount = 64
private let sharedShardMask = sharedShardCount - 1
private let sharedWriting: Int32 = 1
private let sharedUsedBatch = 64

final class SharedUsedBatch {
  var count = 0

  init() {}
}

final class SharedUsedCounter: @unchecked Sendable {
  // Guarded by lock so multiple worker threads accumulate distinct-state counts safely.
  private let lock = NSLock()
  private var value = 0

  func add(_ delta: Int) {
    lock.lock()
    value += delta
    lock.unlock()
  }

  func load() -> Int {
    lock.lock()
    let current = value
    lock.unlock()
    return current
  }
}

final class SharedFingerprintShard: @unchecked Sendable {
  // Each shard owns its own lock and open-addressed slot array to minimize contention.
  private let lock = NSLock()
  private var slots: [Int32]

  init(slotCount: Int) {
    slots = [Int32](repeating: 0, count: slotCount * 2)
  }

  var slotCount: Int { slots.count / 2 }

  func insert(_ first: Int32, _ second: Int32) -> Bool {
    lock.lock()
    defer { lock.unlock() }
    let mask = (slots.count >> 1) - 1
    var index = Int(UInt32(bitPattern: first)) & mask
    while true {
      let base = index << 1
      let stored = slots[base]
      if stored == first && slots[base + 1] == second { return false }
      if stored == empty {
        slots[base] = first
        slots[base + 1] = second
        return true
      }
      index = (index + 1) & mask
    }
  }

  func grown() -> SharedFingerprintShard {
    lock.lock()
    let old = slots
    lock.unlock()
    let next = SharedFingerprintShard(slotCount: old.count)
    let mask = (next.slots.count >> 1) - 1
    var offset = 0
    while offset < old.count {
      let first = old[offset]
      if first != empty && first != sharedWriting {
        var index = Int(UInt32(bitPattern: first)) & mask
        while next.slots[index << 1] != empty {
          index = (index + 1) & mask
        }
        let base = index << 1
        next.slots[base] = first
        next.slots[base + 1] = old[offset + 1]
      }
      offset += 2
    }
    return next
  }
}

final class SharedFingerprintBuffers: @unchecked Sendable {
  // Immutable after creation; each shard and counter synchronizes its own state.
  let shards: [SharedFingerprintShard]
  let used: SharedUsedCounter
  let capacity: Int

  init(shards: [SharedFingerprintShard], used: SharedUsedCounter, capacity: Int) {
    self.shards = shards
    self.used = used
    self.capacity = capacity
  }
}

final class SharedFingerprints: @unchecked Sendable {
  // Immutable wrapper over sharded thread-safe storage.
  let buffers: SharedFingerprintBuffers

  init(_ buffers: SharedFingerprintBuffers) {
    self.buffers = buffers
  }

  var capacity: Int { buffers.capacity }
}

func createSharedFingerprints() -> SharedFingerprints {
  let perShard = initialSharedCapacity / sharedShardCount
  let shards = (0..<sharedShardCount).map { _ in SharedFingerprintShard(slotCount: perShard) }
  let used = SharedUsedCounter()
  return SharedFingerprints(
    SharedFingerprintBuffers(shards: shards, used: used, capacity: initialSharedCapacity))
}

@discardableResult
func insertSharedFingerprint(
  _ table: SharedFingerprints, _ first: Int32, _ second: Int32, _ batch: SharedUsedBatch? = nil
) -> Bool {
  let keyFirst: Int32 = first == empty || first == sharedWriting ? 2 : first
  let shardIndex = Int(UInt32(bitPattern: keyFirst) >> 26) & sharedShardMask
  if !table.buffers.shards[shardIndex].insert(keyFirst, second) { return false }
  if let batch {
    batch.count += 1
    if batch.count >= sharedUsedBatch {
      table.buffers.used.add(batch.count)
      batch.count = 0
    }
  } else {
    table.buffers.used.add(1)
  }
  return true
}

func flushSharedFingerprints(_ table: SharedFingerprints, _ batch: SharedUsedBatch) {
  if batch.count == 0 { return }
  table.buffers.used.add(batch.count)
  batch.count = 0
}

func isSharedFingerprintsFull(_ table: SharedFingerprints, _ pending: Int = 0) -> Bool {
  (table.buffers.used.load() + pending) * 2 >= table.capacity
}

func getSharedFingerprintBuffers(_ table: SharedFingerprints) -> SharedFingerprintBuffers {
  table.buffers
}

func createSharedFingerprintsFromBuffers(_ buffers: SharedFingerprintBuffers) -> SharedFingerprints
{
  SharedFingerprints(buffers)
}

func growSharedFingerprints(_ table: SharedFingerprints) -> SharedFingerprints {
  let grownShards = table.buffers.shards.map { $0.grown() }
  let grownCapacity = table.capacity * 2
  return SharedFingerprints(
    SharedFingerprintBuffers(shards: grownShards, used: table.buffers.used, capacity: grownCapacity)
  )
}
