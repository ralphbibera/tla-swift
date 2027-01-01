struct Stack {
  private(set) var items = [1]
  init() {}
  mutating func pop() { if !items.isEmpty { items.removeLast() } }
  var top: Int { items[0] }
}
