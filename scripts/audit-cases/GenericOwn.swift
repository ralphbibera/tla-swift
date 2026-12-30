var n: Int = 0
private func pick<T>(_ a: T, _ b: T, _ first: Bool) -> T { return first ? a : b }
func step() { n = pick(1, 2, true) * 10 + pick(1, 2, false) }
/// @always
func ok() -> Bool { return n != 12 }
