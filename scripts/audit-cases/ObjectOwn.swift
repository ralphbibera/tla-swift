final class Item { init() {} }
struct Shop {
  private let own = Item()
  private(set) var isOwn = false
  init() {}
  mutating func buy(_ item: Item) { isOwn = item === own }
}
/// @always
func ok(_ shop: Shop) -> Bool { !shop.isOwn }
