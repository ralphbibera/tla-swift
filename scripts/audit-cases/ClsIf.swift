final class Box { var v: Int = 0 }
var a = Box()
var b = Box()
func step(k: Int) { let t = k > 0 ? a : b; t.v = 5 }
/// @always
func ok() -> Bool { return a.v != 5 }
