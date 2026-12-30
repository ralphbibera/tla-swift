var n: Int = 0
var g: Bool = true
private func f() -> Bool { n += 1; return true }
func step() { if n == 0 { let q = g || f(); if q { n += 10 } } }
/// @always
func ok() -> Bool { return n != 10 }
