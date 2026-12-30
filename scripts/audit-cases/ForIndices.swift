var xs: [Int] = [1, 2]
var n: Int = 0
func step() { if n == 0 { for i in xs.indices { xs.append(i); n += 1 } } }
/// @always
func ok() -> Bool { return !(n == 2 && xs.count == 4) }
