var n: Int = 0
func step() { if n == 0 { let n = 5; if n == 5 { helper(n) } } }
private func helper(_ m: Int) { n = m }
/// @always
func ok() -> Bool { return n != 5 }
