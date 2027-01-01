// audit: refused
var xs = [2, 1]
func order(_ isBefore: (Int, Int) -> Bool) { xs.sort(by: isBefore) }
/// @always
func ok() -> Bool { xs.count == 2 }
