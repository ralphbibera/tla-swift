final class Counter { private(set) var n = 0; init() {}; func up() { n += 1 } }
var most = 0
func add(_ c: Counter) { if c.n < 2 { c.up() }; most = max(most, c.n) }
/// @always
func ok() -> Bool { most < 2 }
