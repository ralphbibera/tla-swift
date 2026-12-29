/// tla-ts src/fingerprints.ts, lines 202 to 262.

final class SeenFingerprints {
  var slots: [Int32]
  var size: Int

  init(slots: [Int32], size: Int) {
    self.slots = slots
    self.size = size
  }
}

private let seenEmpty: Int32 = 0
private let seenInitialCapacity = 1 << 12
private let seenWords = 3

private func createSeenSlots(_ capacity: Int) -> [Int32] {
  [Int32](repeating: 0, count: capacity * seenWords)
}

func createSeenFingerprints() -> SeenFingerprints {
  SeenFingerprints(slots: createSeenSlots(seenInitialCapacity), size: 0)
}

private func findSeenSlot(_ slots: [Int32], _ hash: Int32, _ first: Int32, _ second: Int32) -> Int {
  let mask = slots.count / seenWords - 1
  var slot = Int(first) & mask
  while true {
    let stored = slots[slot * seenWords]
    if stored == seenEmpty { return -1 - slot }
    if stored == first && slots[slot * seenWords + 1] == second
      && slots[slot * seenWords + 2] == hash
    {
      return slot
    }
    slot = (slot + 1) & mask
  }
}

private func writeSeenSlot(
  _ slots: inout [Int32], _ hash: Int32, _ first: Int32, _ second: Int32
) -> Bool {
  let found = findSeenSlot(slots, hash, first, second)
  if found >= 0 { return false }
  let index = (-1 - found) * seenWords
  slots[index + 1] = second
  slots[index + 2] = hash
  slots[index] = first
  return true
}

func addSeenFingerprint(
  _ seen: SeenFingerprints, _ hash: Int32, _ first: Int32, _ second: Int32
) {
  if seen.size * 2 >= seen.slots.count / seenWords {
    let previous = seen.slots
    seen.slots = createSeenSlots((2 * previous.count) / seenWords)
    var index = 0
    while index < previous.count {
      if previous[index] != seenEmpty {
        _ = writeSeenSlot(
          &seen.slots, previous[index + 2], previous[index], previous[index + 1])
      }
      index += seenWords
    }
  }
  if writeSeenSlot(&seen.slots, hash, first, second) { seen.size += 1 }
}

func hasSeenFingerprint(_ slots: [Int32], _ hash: Int32, _ first: Int32, _ second: Int32) -> Bool {
  findSeenSlot(slots, hash, first, second) >= 0
}
