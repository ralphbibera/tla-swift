final class Box { var v: Int = 0 }
var a = Box()
var b = Box()
/// @always
func ok() -> Bool { return a !== b }
func step() { b = a }
