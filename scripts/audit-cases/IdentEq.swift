final class Box { var v: Int = 0 }
var a = Box()
var b = Box()
func step() { a.v = 0 }
/// @always
func ok() -> Bool { return a === b }
