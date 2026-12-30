enum E1: Error { case bad }
var n: Int = 0
private func f() throws { n = 1; throw E1.bad }
func step() { if n == 0 { do { try f(); n = 5 } catch { n += 10 } } }
/// @always
func ok() -> Bool { return n != 11 }
