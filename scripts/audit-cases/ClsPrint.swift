final class Box { var v: Int = 0 }
var a = Box()
var b = Box()
func step() { b = a; b.v = 5 }
/// @always
func ok() -> Bool { return a.v != 5 }
