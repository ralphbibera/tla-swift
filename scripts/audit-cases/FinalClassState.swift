public final class Counter<T> {
  public private(set) var value = 0
  public init() {}
}

public extension Counter {
  func advance() { value += 1 }
}

/// @always @public
func ok(_ counter: Counter<Int>) -> Bool { counter.value < 2 }
