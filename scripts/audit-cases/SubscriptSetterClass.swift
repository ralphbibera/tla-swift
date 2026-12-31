final class Cache {
  private var items: [String: Int] = [:]
  init() {}
  subscript(key: String) -> Int? { get { items[key] } set { items[key] = newValue } }
}
/// @always
func ok(_ cache: Cache) -> Bool { cache["a"] != 3 }
