var n: Int = 0
var g: Bool = true
private func f() -> Int { n += 1; return 5 }
func step() { if n == 0 { let q = g ? 3 : f(); n += q } }
/// @always
func ok() -> Bool { return n != 3 }
