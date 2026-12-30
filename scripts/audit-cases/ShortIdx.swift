var xs: [Int] = [0, 0]
var n: Int = 0
private func f() -> Bool { n += 1; return true }
func step() { if n == 0 && xs[1] == 0 { xs[(true || f()) ? 1 : 0] = 4 } }
/// @always
func ok() -> Bool { return !(xs[1] == 4 && n == 0) }
