var n: Int = 0
var g: Int? = 3
private func f() -> Int { n += 1; return 5 }
func step() { if n == 0 { let q = g ?? f(); n += q } }
/// @always
func ok() -> Bool { return n != 3 }
