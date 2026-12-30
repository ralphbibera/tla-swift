var xs: [UInt8] = [255]
var d: Bool = false
func step() { if !d { xs[0] = xs[0] &+ 2; d = true } }
/// @always
func ok() -> Bool { return xs[0] != 1 }
