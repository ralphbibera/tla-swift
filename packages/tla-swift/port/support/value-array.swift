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
