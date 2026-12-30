var n: UInt8 = 1
var done: Bool = false
func step() { if !done { n = ~n; done = true } }
/// @always
func ok() -> Bool { return n != 254 }
