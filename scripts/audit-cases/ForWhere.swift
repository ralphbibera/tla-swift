var xs: [Int] = [1, 2, 3]
func step() { if xs.count == 3 { for x in xs where x > 1 { xs.removeLast() } } }
/// @always
func ok() -> Bool { return xs.count != 1 }
