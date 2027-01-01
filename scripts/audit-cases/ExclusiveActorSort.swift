// audit: refused
actor Store {
  private(set) var items = [3, 1, 2]
  init() {}
  func go() { items.sort { items.count > 0 && $0 < $1 } }
}
/// @always
func ok(_ s: Store) -> Bool { true }
