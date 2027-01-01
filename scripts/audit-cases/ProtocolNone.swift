// audit: refused
protocol Shape {}
var n = 0
func use(_ shape: some Shape) { n = 1 }
/// @always
func ok() -> Bool { n == 0 }
