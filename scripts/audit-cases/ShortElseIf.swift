var n: Int = 0
private func f() -> Bool { n += 1; return true }
func step() { if n > 0 { n = 30 } else if n == 0 || f() { n += 5 } }
/// @always
func ok() -> Bool { return n != 5 }
