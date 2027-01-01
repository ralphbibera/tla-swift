// audit: refused
var n = 0
var z = 0.0
func step() { let s: Set<Double> = [z, -z, 1.5]; n = s.count }
/// @always
func ok() -> Bool { n != 2 }
