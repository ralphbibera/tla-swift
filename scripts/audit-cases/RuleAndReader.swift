struct Stack {
  private(set) var items = [1]
  init() {}
  mutating func pop() { if !items.isEmpty { items.removeLast() } }
  func top() -> Int { items[0] }
}
/// @always
func ok(_ s: Stack) -> Bool { s.items.count < 2 }
