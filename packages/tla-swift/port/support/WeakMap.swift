/// A JavaScript WeakMap: an entry ends with its key.
final class WeakMap<Key: AnyObject, Item> {
  private struct Entry {
    weak var key: Key?
    var item: Item
  }
  private var entries: [ObjectIdentifier: Entry] = [:]
  private var limit = 1024

  func get(_ key: Key) -> Item? {
    guard let entry = entries[ObjectIdentifier(key)], entry.key === key else { return nil }
    return entry.item
  }

  func has(_ key: Key) -> Bool { get(key) != nil }

  func delete(_ key: Key) {
    if has(key) { entries[ObjectIdentifier(key)] = nil }
  }

  func set(_ key: Key, _ item: Item) {
    entries[ObjectIdentifier(key)] = Entry(key: key, item: item)
    guard entries.count > limit else { return }
    entries = entries.filter { $0.value.key != nil }
    limit = Swift.max(1024, entries.count * 2)
  }
}

/// JavaScript's WeakSet.
final class WeakSet<Item: AnyObject> {
  private let items = WeakMap<Item, Bool>()

  func has(_ item: Item) -> Bool { items.has(item) }

  func add(_ item: Item) { items.set(item, true) }

  func delete(_ item: Item) { items.delete(item) }
}
