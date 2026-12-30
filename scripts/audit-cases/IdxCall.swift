var xs: [Int] = [0, 0]
var i: Int = 0
private func f() -> Int { i += 1; return i }
func step() { if i == 0 { xs[i] = f() } }
/// @always
func ok() -> Bool { return !(xs[0] == 1) }
