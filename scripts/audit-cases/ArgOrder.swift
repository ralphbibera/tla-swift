var n: Int = 1
private func f() -> Int { n += 1; return n }
private func g(_ a: Int, _ b: Int) -> Int { return a * 10 + b }
func step() { if n == 1 { n = g(n, f()) } }
/// @always
func ok() -> Bool { return n != 12 }
