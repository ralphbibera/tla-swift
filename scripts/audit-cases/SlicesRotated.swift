var items = [1, 2, 3]
func rotate() { items = Array(items[1...] + items[..<1]) }
/// @always
func ok() -> Bool { items != [3, 1, 2] }
