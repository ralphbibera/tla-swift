struct Safe<T> {
  private(set) var cells: [T] = []
  init() {}
  subscript(i: Int) -> T? {
    get { cells.indices.contains(i) ? cells[i] : nil }
    set { if cells.indices.contains(i), let newValue { cells[i] = newValue; cells.append(newValue) } }
  }
  mutating func add(_ x: T) { if cells.isEmpty { cells = [x] } }
}
/// @always
func ok(_ safe: Safe<Int>) -> Bool { safe.cells.count < 2 }
