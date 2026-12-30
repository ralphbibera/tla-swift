var n: Int = 0
private func run(_ body: () -> Void) { body(); body() }
func step() { if n == 0 { run { n += 3 } } }
/// @always
func ok() -> Bool { return n != 6 }
