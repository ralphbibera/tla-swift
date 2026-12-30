var n: Int = 0
private func twice(_ f: (Int) -> Int) -> Int { return f(1) + f(2) }
func step() { if n == 0 { let k = 3; n = twice { $0 + k } } }
/// @always
func ok() -> Bool { return n != 9 }
