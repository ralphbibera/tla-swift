var items = [1, 2]
var isSorted = true
func add(_ item: Int) { if items.count < 4 { items.append(item) } }
func look() { isSorted = true; for (one, two) in zip(items, items.dropFirst()) where one > two { isSorted = false } }
/// @always
func ok() -> Bool { isSorted }
