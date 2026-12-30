var n: Int = 0
private func f() -> Bool { n += 1; return true }
private func id(_ b: Bool) -> Int { return b ? 1 : 0 }
func step() { if n == 0 { n = n * 10 + id(false && f()) + 7 } }
/// @always
func ok() -> Bool { return n != 7 }
