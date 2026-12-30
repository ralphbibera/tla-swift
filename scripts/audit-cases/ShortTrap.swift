var n: Int = 0
var z: Int = 0
private func f() -> Bool { n = 10 / z; return true }
func step() { if z != 0 && f() { n = 1 } else { n = 2 } }
/// @always
func ok() -> Bool { return n != 2 }
