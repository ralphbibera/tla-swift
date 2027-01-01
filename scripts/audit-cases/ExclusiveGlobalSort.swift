// audit: refused
var items = [3, 1, 2]
var counts = ["a": 1]
private func less(_ a: Int, _ b: Int) -> Bool { items.count > 0 && a < b }
func go() { items.sort { less($0, $1) } }
/// @always
func ok() -> Bool { items.count < 9 }
