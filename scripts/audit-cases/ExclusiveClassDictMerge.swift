// audit: refused
final class Shelf {
  var counts = ["a": 1]
  var n = 1
  init() {}
  func go() { counts.merge(["a": 2]) { a, b in self.counts.count + a + b } }
}
/// @always
func ok(_ shelf: Shelf) -> Bool { shelf.n < 1000 }
