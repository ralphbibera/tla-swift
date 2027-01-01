struct Bag {
  private(set) var count: Int
  init(_ items: Dictionary<Int, Int>.Keys) { count = items.count }
  mutating func add() { count += 1 }
}
/// @always
func ok(_ bag: Bag) -> Bool { bag.count >= 0 }
