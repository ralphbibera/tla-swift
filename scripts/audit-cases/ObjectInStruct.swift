final class Item { private(set) var sold = 0; init() {}; func sell(_ n: Int) { sold += n } }
struct Order { let item: Item; let count: Int; init(item: Item, count: Int) { self.item = item; self.count = count } }
var most = 0
func buy(_ order: Order) { if order.item.sold == 0 { order.item.sell(order.count) }; most = max(most, order.item.sold) }
/// @always
func ok() -> Bool { most < 3 }
