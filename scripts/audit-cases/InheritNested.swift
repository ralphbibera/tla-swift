enum Shop { class Item { func f() -> Int { 1 }; var price: Int { f() } }
  final class Gift: Item { override func f() -> Int { super.f() + 4 } } }
var r = 0
func step() { let all: [Shop.Item] = [Shop.Item(), Shop.Gift()]; for i in all { r = r * 10 + i.price } }
/// @always
func ok() -> Bool { r != 15 }
