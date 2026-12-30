var n: Int = 0
var g: Bool = false
private func f() -> Bool { n += 1; return false }
func step() { if n == 0 { let q = (g || f()) && f(); n = n * 10 + (q ? 1 : 2) } }
/// @always
func ok() -> Bool { return n != 12 }
