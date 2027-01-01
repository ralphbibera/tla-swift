var code = 0
func step() { code = [3, 1, 2].reversed().prefix(2).reduce(0) { $0 * 10 + $1 } }
/// @always
func ok() -> Bool { code != 21 }
