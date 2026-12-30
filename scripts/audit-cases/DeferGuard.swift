var n: Int = 0
var a: Int = 0
func step() { if n == 0 { work() } }
private func work() { defer { n += 5 }; guard a > 0 else { return }; n = 100 }
/// @always
func ok() -> Bool { return n != 5 }
