var n: UInt8 = 200
var done: Bool = false
func step() { if !done { n = n << 1; done = true } }
/// @always
func ok() -> Bool { return n != 144 }
