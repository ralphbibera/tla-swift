var n: UInt8 = 250
var d: Bool = false
private func f(_ x: UInt8) -> UInt8 { return x &+ 10 }
func step() { if !d { n = f(n); d = true } }
/// @always
func ok() -> Bool { return n != 4 }
