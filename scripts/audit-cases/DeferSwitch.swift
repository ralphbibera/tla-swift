enum M { case a, b }
var m: M = .a
var n: Int = 0
private func f() -> Int { defer { n += 1 }; switch m { case .a: return n + 5
 case .b: break }; return 0 }
func step() { if n == 0 { let r = f(); n = n * 10 + r } }
/// @always
func ok() -> Bool { return n != 15 }
