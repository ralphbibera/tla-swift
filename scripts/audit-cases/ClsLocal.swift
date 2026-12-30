final class Box { var v: Int = 0 }
var a = Box()
func step() { let c = a; c.v = 5 }
/// @always
func ok() -> Bool { return a.v != 5 }
