var n: Int = 1
private func f() -> Int { n = 5; return 1 }
func step() { if n == 1 { n += f() } }
/// @always
func ok() -> Bool { return true }
