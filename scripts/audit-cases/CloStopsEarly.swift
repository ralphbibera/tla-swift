var n: Int = 0
var xs: [Int] = [1, 2, 3]
func step() { if n == 0 { if xs.contains(where: { n += 1; return $0 == 2 }) { n += 10 } } }
/// @always
func ok() -> Bool { return n != 12 }
