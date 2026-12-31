var n = 0
func f(_ g: (Int) -> Int) { n = g(2) - g(2) }
/// @always
func ok() -> Bool { n == 0 }
