// audit: refused
final class Shelf {
  var items = [3, 1, 2]
  var n = 1
  init() {}
  func go() { items.sort { self.items.count > 0 && $0 < $1 } }
}
/// @always
func ok(_ shelf: Shelf) -> Bool { shelf.n < 1000 }
