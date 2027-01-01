// audit: refused
struct Point { var x = 1; var y = 2; mutating func set(_ f: () -> Int) { x = f() }; func sum(_ f: () -> Void) -> Int { f(); return x + y } }
final class Shelf {
  var point = Point()
  var n = 1
  init() {}
  func go() { point.set { self.point.y } }
}
/// @always
func ok(_ shelf: Shelf) -> Bool { shelf.n < 1000 }
