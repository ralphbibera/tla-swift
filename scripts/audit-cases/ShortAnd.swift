var n: Int = 0
private func f() -> Bool { n += 1; return true }
func step() { if n == 0 { let q = false && f(); if !q { n += 10 } } }
/// @always
func ok() -> Bool { return n != 10 }
