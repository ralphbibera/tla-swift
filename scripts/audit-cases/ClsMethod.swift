final class Box { var v: Int = 0
 func inc() { v += 1 } }
var a = Box()
var b = Box()
func step() { if b.v < 2 { b = a; b.inc() } }
/// @always
func ok() -> Bool { return a.v == 0 }
