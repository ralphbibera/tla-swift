// audit: refused
final class Shelf {
  private(set) var items = [3, 1] { didSet { changes += 1 } }
  private(set) var changes = 0
  init() {}
  func go() { items.sort { self.items.count > 0 && $0 < $1 } }
}
/// @always
func ok(_ s: Shelf) -> Bool { s.changes < 99 }
