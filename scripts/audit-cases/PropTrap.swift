var xs: [Int] = [1]
func step() { xs.remove(at: 3) }
/// @always
func ok() -> Bool { return true }
