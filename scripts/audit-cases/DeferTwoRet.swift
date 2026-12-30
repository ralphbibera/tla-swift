var n: Int = 0
private func f(_ k: Int) -> Int { defer { n += 1 }; if k > 0 { defer { n *= 3 }; n += 2; return n }; return 50 }
func step() { if n == 0 { let r = f(1); n = n * 10 + r } }
/// @always
func ok() -> Bool { return n != 72 }
