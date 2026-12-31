var x: Float = 0.1
var d = 0.0
func step() { x += 0.2; d = Double(x) }
/// @always
func ok() -> Bool { d != 0.30000001192092896 }
