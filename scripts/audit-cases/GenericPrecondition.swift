struct Stack<T> {
  private(set) var items: [T] = []
  init() {}
  mutating func push(_ x: T) { if items.count < 2 { items.append(x) } }
  mutating func pop() -> T { precondition(!items.isEmpty); return items.removeLast() }
}
/// @always
func ok(_ stack: Stack<Int>) -> Bool { stack.items.count <= 2 }
