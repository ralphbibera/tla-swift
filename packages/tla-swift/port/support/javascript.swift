import Foundation

/// A string value. Equal texts share one object, so `===` compares them as JavaScript does.
final class TlaString {
  let units: [UInt16]
  @exclusivity(unchecked) var rank = -1
  @exclusivity(unchecked) var rankEpoch = -1
  @exclusivity(unchecked) var hash: Int32 = 0
  @exclusivity(unchecked) var fingerprint: Int32 = 0
  @exclusivity(unchecked) var hasHash = false
  @exclusivity(unchecked) var hasFingerprint = false
  private(set) lazy var text = String(decoding: units, as: UTF16.self)

  private init(_ units: [UInt16]) { self.units = units }

  var length: Int { units.count }

  nonisolated(unsafe) private static var known: [[UInt16]: TlaString] = [:]

  static func get(_ units: [UInt16]) -> TlaString {
    if let string = known[units] { return string }
    let string = TlaString(units)
    known[units] = string
    return string
  }

  static func get(_ text: String) -> TlaString { get(Array(text.utf16)) }
}

extension TlaString: Hashable {
  static func == (left: TlaString, right: TlaString) -> Bool { left === right }
  func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
}

/// A JavaScript array of values: shared by reference and compared by identity.
final class ValueArray {
  @exclusivity(unchecked) var items: ContiguousArray<Value>
  /// Set for the elements of an interval, as in the class IntervalElements.
  let interval: IntervalValue?

  init() {
    items = []
    interval = nil
  }

  init(_ items: ContiguousArray<Value>, interval: IntervalValue? = nil) {
    self.items = items
    self.interval = interval
  }

  init<Values: Sequence>(_ values: Values) where Values.Element == Value {
    items = ContiguousArray(values)
    interval = nil
  }

  init(repeating value: Value, count: Int) {
    items = ContiguousArray(repeating: value, count: count)
    interval = nil
  }

  @inline(__always) var length: Int { items.count }

  @inline(__always) subscript(index: Int) -> Value {
    get { items[index] }
    set { items[index] = newValue }
  }

  func push(_ value: Value) { items.append(value) }
  @discardableResult func pop() -> Value? { items.popLast() }
  func slice() -> ValueArray { ValueArray(items) }
  func slice(_ start: Int) -> ValueArray { ValueArray(items[Swift.min(start, length)...]) }
  func slice(_ start: Int, _ end: Int) -> ValueArray {
    let last = Swift.min(end, length)
    return ValueArray(items[Swift.min(start, last)..<last])
  }
  func concat(_ other: ValueArray) -> ValueArray { ValueArray(items + other.items) }
  func insert(_ value: Value, at index: Int) { items.insert(value, at: index) }
  func remove(at index: Int) { items.remove(at: index) }
  func map(_ transform: (Value) throws -> Value) rethrows -> ValueArray {
    ValueArray(ContiguousArray(try items.map(transform)))
  }
  func every(_ test: (Value) throws -> Bool) rethrows -> Bool { try items.allSatisfy(test) }
  func some(_ test: (Value) throws -> Bool) rethrows -> Bool { try items.contains(where: test) }
}

extension ValueArray: Sequence, ExpressibleByArrayLiteral {
  convenience init(arrayLiteral elements: Value...) { self.init(ContiguousArray(elements)) }
  func makeIterator() -> ContiguousArray<Value>.Iterator { items.makeIterator() }
}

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

  func set(_ key: Key, _ item: Item) {
    entries[ObjectIdentifier(key)] = Entry(key: key, item: item)
    guard entries.count > limit else { return }
    entries = entries.filter { $0.value.key != nil }
    limit = Swift.max(1024, entries.count * 2)
  }
}

/// JavaScript's `x | 0`.
@inline(__always) func toInt32(_ value: Int) -> Int32 { Int32(truncatingIfNeeded: value) }
@inline(__always) func imul(_ left: Int32, _ right: Int32) -> Int32 { left &* right }
/// JavaScript's `value >>> count`.
@inline(__always) func shiftUnsigned(_ value: Int32, _ count: Int32) -> Int32 {
  Int32(bitPattern: UInt32(bitPattern: value) >> UInt32(count))
}
@inline(__always) func hex(_ value: UInt32) -> Int32 { Int32(bitPattern: value) }
