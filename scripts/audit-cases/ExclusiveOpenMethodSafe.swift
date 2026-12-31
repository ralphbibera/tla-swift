class Shelf {
  private(set) var items = [3, 1, 2]
  private(set) var n = 1
  init() {}
  func size() -> Int { n }
  func go() { items.sort { self.size() > 0 && $0 < $1 } }
}
/// @always
func ok(_ s: Shelf) -> Bool { s.n < 1000 }
