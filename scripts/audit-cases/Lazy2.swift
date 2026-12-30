var n: Int = 0
private func f() -> Bool { n += 1; return true }
func step() { if n == 0 { let r = false && f(); let q = true || f(); if r || q { n += 10 } } }
/// @always
func ok() -> Bool { return n != 10 }
