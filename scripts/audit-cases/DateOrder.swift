import Foundation
var n: Int = 0
func step() {
  if n != 0 { return }
  let a = Date(timeIntervalSince1970: 1), b = Date(timeIntervalSince1970: 2)
  n = a <= b && a <= a && !(b <= a) && b >= a && a >= a && !(a >= b) ? 1 : 9
  if a + 1 == b && b - 1 == a && a.distance(to: b) == 1 { n += 1 }
}
/// @always
func ok() -> Bool { return n != 2 }
