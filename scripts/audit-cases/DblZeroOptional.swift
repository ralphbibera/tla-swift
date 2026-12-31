var n = 0
var z = 0.0
func step() { let a: Double? = z; let b: Double? = -z; n = a == b ? 1 : 2 }
/// @always
func ok() -> Bool { n != 1 }
