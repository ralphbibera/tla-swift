var n: Int = 0
private func f() -> Bool { n += 1; return n > 1 }
func step() { if n == 0 { let q = f() ? 5 : (f() ? 6 : 7); n = n * 10 + q } }
/// @always
func ok() -> Bool { return n != 26 }
