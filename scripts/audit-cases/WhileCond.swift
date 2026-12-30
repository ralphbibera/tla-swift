var n: Int = 0
private func f() -> Bool { n += 1; return n < 3 }
func step() { if n == 0 { while f() { } } }
/// @always
func ok() -> Bool { return n != 3 }
