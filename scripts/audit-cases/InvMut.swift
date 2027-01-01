// audit: refused
var n: Int = 0
private func f() -> Bool { n += 1; return true }
func step() { n = 0 }
/// @always
func ok() -> Bool { return f() && n < 1 }
