// audit: refused
var n = 0
func all(_ steps: [(Int) -> Int]) { n = steps.first?(1) ?? 0 }
/// @always
func ok() -> Bool { n != 2 }
