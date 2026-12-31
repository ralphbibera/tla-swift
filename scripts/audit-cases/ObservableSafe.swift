import Observation
@Observable final class Cart {
  private(set) var items: [Int] = [] { didSet { count = items.count } }
  private(set) var count = 0
  func add(_ x: Int) { if count < 3 { items.append(x) } }
  func clear() { items = [] }
}
/// @always
func ok(_ cart: Cart) -> Bool { cart.count == cart.items.count && cart.count < 4 }
