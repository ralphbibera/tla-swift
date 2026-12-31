struct Grid {
  private(set) var cells = [0, 0]
  init() {}
  subscript(_ i: Int) -> Int { get { cells[i] } set { cells[i] = newValue } }
}
/// @always
func ok(_ grid: Grid) -> Bool { grid.cells.count == 2 }
