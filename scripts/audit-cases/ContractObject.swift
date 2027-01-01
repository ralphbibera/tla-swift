// audit: refused
final class Item { var n = 0; init() {} }
var last = 0
func read(_ item: Item) -> Int { last = item.n; return last }
/// @contract read
func isRead(_ item: Item, _ result: Int) -> Bool { result == 0 }
