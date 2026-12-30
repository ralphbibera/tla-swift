var n: Int = 0
private func each(_ count: Int, _ body: (Int) -> Void) { for i in 0..<count { body(i) } }
func step() { if n == 0 { var sum = 20; each(3) { sum += $0 }; n = sum } }
/// @always
func ok() -> Bool { return n != 23 }
