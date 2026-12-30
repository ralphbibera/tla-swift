var n: Int = 0
private func f() -> Bool { return true }
func step() { if n == 0 { let q = true || f(); if q { n += 10 } } }
/// @always
func ok() -> Bool { return n != 10 }
