var n: Int = 0
func step() { var i = 0; repeat { i += 1; if i == 2 { continue }; n += i } while i < 3 }
/// @always
func ok() -> Bool { return n != 4 }
