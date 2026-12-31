struct Grid {
  private(set) var cells = [0, 0]
  init() {}
  subscript(_ i: Int) -> Int {
    get { cells.indices.contains(i) ? cells[i] : 0 }
    set { if cells.indices.contains(i) { cells[i] = newValue } }
  }
}
/// @always
func ok(_ grid: Grid) -> Bool { grid.cells.count == 2 }
