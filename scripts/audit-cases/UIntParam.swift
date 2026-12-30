var n: Bool = false
private func f(_ x: UInt) -> Bool { return x == 0 }
var a: UInt = 0
func step() { n = f(a - 1) }
/// @always
func ok() -> Bool { return true }
