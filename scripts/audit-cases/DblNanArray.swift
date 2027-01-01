// audit: refused
var n = 0
var z = 0.0
func step() { let a = [z / z]; let b = [z / z]; n = a == b ? 1 : 2 }
/// @always
func ok() -> Bool { n != 2 }
