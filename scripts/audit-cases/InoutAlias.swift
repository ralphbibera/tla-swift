// audit: refused
var a: Int = 0
var b: Int = 0
private func f(_ x: inout Int) { x += 1; b = a; x += 1 }
func step() { if a == 0 { f(&a) } }
/// @always
func ok() -> Bool { return !(a == 2) }
