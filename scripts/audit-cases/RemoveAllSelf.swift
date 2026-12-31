struct List {
  var items = [1, 2, 3]
  var selected: Set<Int> = [1, 3]
  init() {}
  mutating func deleteSelected() { items.removeAll { selected.contains($0) } }
}
/// @always
func ok(_ list: List) -> Bool { list.items != [2] }
