actor Store {
  private(set) var items = [3, 1, 2]
  private var other = [1]
  init() {}
  func go() { items.sort { other.count > 0 && $0 < $1 } }
}
/// @always
func ok(_ s: Store) -> Bool { true }
