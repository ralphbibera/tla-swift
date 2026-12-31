var n = 0
func keep(_ xs: [Int], _ isKept: (Int) -> Bool) { n = xs.filter { isKept($0) }.count }
/// @always
func ok() -> Bool { n < 2 }
