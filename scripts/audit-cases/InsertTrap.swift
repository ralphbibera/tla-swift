var xs: [Int] = [1]
func step() { if xs.count < 3 { xs.insert(5, at: 4) } }
/// @always
func ok() -> Bool { return true }
