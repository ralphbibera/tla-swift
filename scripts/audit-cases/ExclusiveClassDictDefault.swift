// audit: refused
final class Shelf {
  var counts = ["a": 1]
  var n = 1
  init() {}
  func go() { counts["b", default: counts.count] += 1 }
}
/// @always
func ok(_ shelf: Shelf) -> Bool { shelf.n < 1000 }
