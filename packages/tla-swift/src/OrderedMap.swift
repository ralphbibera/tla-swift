/// A JavaScript Map: shared by reference, and its entries keep the order in which their keys came.
final class OrderedMap<Key: Hashable, Item> {
  private(set) var entries: [(key: Key, value: Item)] = []
  fileprivate var positions: [Key: Int] = [:]

  init() {}

  init<Entries: Sequence>(_ entries: Entries) where Entries.Element == (key: Key, value: Item) {
    for entry in entries { set(entry.key, entry.value) }
  }

  var size: Int { entries.count }

  func has(_ key: Key) -> Bool { positions[key] != nil }

  func get(_ key: Key) -> Item? { positions[key].map { entries[$0].value } }

  func set(_ key: Key, _ value: Item) {
    if let position = positions[key] {
      entries[position].value = value
      return
    }
    positions[key] = entries.count
    entries.append((key, value))
  }

  func delete(_ key: Key) {
    guard let position = positions.removeValue(forKey: key) else { return }
    entries.remove(at: position)
    for index in position..<entries.count { positions[entries[index].key] = index }
  }

  /// `new Map(map)`
  func copy() -> OrderedMap { OrderedMap(entries) }
}

struct FrozenMap<Key: Hashable & Sendable, Item: Sendable>: Sendable {
  let entries: [(key: Key, value: Item)]
  private let positions: [Key: Int]

  init(_ entries: [(key: Key, value: Item)]) {
    let map = OrderedMap(entries)
    self.entries = map.entries
    positions = map.positions
  }

  func has(_ key: Key) -> Bool { positions[key] != nil }

  func get(_ key: Key) -> Item? { positions[key].map { entries[$0].value } }
}
