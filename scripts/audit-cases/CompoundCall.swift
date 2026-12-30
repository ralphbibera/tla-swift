var n: Int = 1
private func f() -> Int { n = 5; return 1 }
func step() { if n == 1 { let k = n + f() * n; n = k } }
/// @always
func ok() -> Bool { return n != 6 }
