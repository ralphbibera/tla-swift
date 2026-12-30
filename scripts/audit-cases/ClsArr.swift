final class Box { var v: Int = 0 }
var a = Box()
func step() { let xs = [a]; xs[0].v = 5 }
/// @always
func ok() -> Bool { return a.v != 5 }
