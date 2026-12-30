var n: Int = 0
private func f() -> Int { defer { n = 7 }; return n }
func step() { if n == 0 { let r = f(); n = n * 10 + r } }
/// @always
func ok() -> Bool { return n != 70 }
