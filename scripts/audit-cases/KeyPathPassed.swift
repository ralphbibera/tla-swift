var scale: Int = 3
var reads: Int = 0
struct P { var id: Int = 0
 var scaled: Int { reads += 1; return id * scale }
 var isLarge: Bool { id * scale > 6 }
}
var ps: [P] = [P(id: 1), P(id: 5)]
var n: Int = 0
func total(_ path: KeyPath<P, Int>) -> Int {
  var sum = 0
  for p in ps { sum += p[keyPath: path] }
  return sum
}
func any(_ path: KeyPath<P, Bool>) -> Bool { return ps[1][keyPath: path] && !ps[0][keyPath: path] }
func step() {
  if any(\.isLarge) { n = total(\.scaled) + ps.map(\.scaled)[1] + total(\.id) }
  scale += 1
}
/// @always
func ok() -> Bool { return n != 39 || reads != 4 }
