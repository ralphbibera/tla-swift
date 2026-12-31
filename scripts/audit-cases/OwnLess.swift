struct V: Comparable { var a: Int; static func < (x: V, y: V) -> Bool { x.a > y.a } }
var n = 0
func step() {
  let xs = [V(a: 1), V(a: 3), V(a: 2)].sorted(); n = xs[0].a * 10 + ([V(a: 1), V(a: 3)].max()!.a) + [V(a: 5), V(a: 4)].sorted(by: >)[0].a * 100
}
/// @always
func ok() -> Bool { n != 431 }
