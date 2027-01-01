var items = [1, 2]
func drop() { if !items.isEmpty { items.removeLast() } }
func newest() -> Int { items[items.count - 1] }
