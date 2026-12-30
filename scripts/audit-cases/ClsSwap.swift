final class Box { var v: Int = 0 }
var a = Box()
var b = Box()
func step() { if a.v == 0 && b.v == 0 { let t = a; a = b; b = t; b.v = 1; t.v += 1 } }
/// @always
func ok() -> Bool { return !(a.v == 0 && b.v == 2) }
