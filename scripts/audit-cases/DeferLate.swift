var n: Int = 0
private func f(_ k: Int) -> Int { if k == 0 { return 1 }; defer { n = 9 }; return 2 }
func step() { if n == 0 { let r = f(0); n = n * 10 + r } }
/// @always
func ok() -> Bool { return n != 1 }
