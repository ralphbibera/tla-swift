final class Shelf {
  var items = [3, 1, 2]
  var other = [9]
  var n = 1
  init() {}
  func go() { other = items.map { self.items = [1]; return $0 } }
}
/// @always
func ok(_ shelf: Shelf) -> Bool { shelf.n < 1000 }
