enum E1: Error { case bad }
var n: Int = 0
private func g() throws { n += 1; throw E1.bad }
private func f() throws { defer { n *= 10 }; try g(); n += 100 }
func step() { if n == 0 { do { try f() } catch { n += 3 } } }
/// @always
func ok() -> Bool { return n != 13 }
