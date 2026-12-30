var n: Int = 0
private func f() -> Bool { n += 1; return true }
func step() { if n == 0 { var i = 0; while i < 2 && f() { i += 1 } } }
/// @always
func ok() -> Bool { return n != 2 }
