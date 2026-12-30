var n: Int = 0
private func top() -> Int { n += 1; return 2 }
func step() { if n == 0 { for _ in 0..<top() { n += 10 } } }
/// @always
func ok() -> Bool { return n != 21 }
