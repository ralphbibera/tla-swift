var n: Int = 0
var f: Float = 1.5
func step() { let d = Double(f) * 4; n = Int(Float(d)) }
/// @always
func ok() -> Bool { return n != 6 }
