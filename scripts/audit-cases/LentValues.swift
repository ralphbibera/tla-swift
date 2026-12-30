struct Grid {
  var cells = [1, 2, 3]
  var spare = 9
  var reads = 0
  subscript(i: Int) -> Int {
    _read { yield cells[i] }
    _modify {
      var held = cells[i]
      defer { cells[i] = held + 1; reads += 1 }
      yield &held
    }
  }
  var either: Int {
    get { spare }
    _modify { if reads > 0 { yield &spare } else { yield &cells[2] } }
  }
}
var grid = Grid()
var n: Int = 0
private func twice(_ x: inout Int) { x *= 2 }
func step() {
  if n != 0 { return }
  grid.either += 10
  twice(&grid[1])
  grid[0] += grid[1]
  grid.either -= 4
  n = grid.cells == [7, 5, 13] && grid.spare == 5 && grid.reads == 2 && grid[2] == 13 ? 1 : 2
}
/// @always
func ok() -> Bool { return n != 1 }
