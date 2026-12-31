var s = ""
var z: Float = 0
func step() { let x = z / z; s = x.isNaN ? "-" : "\(x)" }
/// @always
func ok() -> Bool { s != "-" }
