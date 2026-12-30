var xs: [Int] = [1, 2]
var n: Int = 0
func step() { if n == 0 { for x in xs { if xs.count < 3 { xs.append(x) }; n += 1 } } }
/// @always
func ok() -> Bool { return n != 2 }
