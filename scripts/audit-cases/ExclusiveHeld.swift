// audit: refused
final class Shelf {
  private(set) var items = [3, 1, 2]
  private(set) var other = [9]
  private(set) var n = 1
  private var rule: (() -> Bool)?
  init() {}
  private func sorting(_ f: () -> Bool) { items.sort { f() && $0 < $1 } }
  func go() { sorting { self.items.count > 0 } }
}
/// @always
func ok(_ shelf: Shelf) -> Bool { shelf.n < 1000 }
