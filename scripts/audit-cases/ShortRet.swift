var n: Int = 0
private func f() -> Bool { n += 1; return true }
private func h() -> Bool { return n == 0 || f() }
func step() { if n == 0 { if h() { n += 10 } } }
/// @always
func ok() -> Bool { return n != 10 }
