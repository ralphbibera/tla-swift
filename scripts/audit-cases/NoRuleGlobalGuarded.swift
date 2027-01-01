var items = [1, 2]
func drop() { if !items.isEmpty { items.removeLast() } }
func newest() -> Int { items.isEmpty ? 0 : items[items.count - 1] }
