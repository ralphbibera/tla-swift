struct Row {
  let a: Bool
  let b: Bool
  let c: Bool
}

struct Board {
  let row0: Row
  let row1: Row
  let row2: Row
}

var grid: Board

private func row(_ board: Board, _ x: Int) -> Row {
  return x == 0 ? board.row0 : (x == 1 ? board.row1 : board.row2)
}

private func cell(_ board: Board, _ x: Int, _ y: Int) -> Bool {
  let line = row(board, x)
  return y == 0 ? line.a : (y == 1 ? line.b : line.c)
}

private func isAlive(_ board: Board, _ x: Int, _ y: Int) -> Bool {
  return (x >= 0 && x <= 2 && y >= 0 && y <= 2) ? cell(board, x, y) : false
}

private func score(_ board: Board, _ x: Int, _ y: Int) -> Int {
  return (isAlive(board, x - 1, y - 1) ? 1 : 0)
    + (isAlive(board, x - 1, y) ? 1 : 0)
    + (isAlive(board, x - 1, y + 1) ? 1 : 0)
    + (isAlive(board, x, y - 1) ? 1 : 0)
    + (isAlive(board, x, y + 1) ? 1 : 0)
    + (isAlive(board, x + 1, y - 1) ? 1 : 0)
    + (isAlive(board, x + 1, y) ? 1 : 0)
    + (isAlive(board, x + 1, y + 1) ? 1 : 0)
}

private func nextCell(_ board: Board, _ x: Int, _ y: Int) -> Bool {
  let neighbours = score(board, x, y)
  return isAlive(board, x, y)
    ? (neighbours == 2 || neighbours == 3)
    : neighbours == 3
}

func next() {
  let r0 = Row(
    a: nextCell(grid, 0, 0), b: nextCell(grid, 0, 1), c: nextCell(grid, 0, 2))
  let r1 = Row(
    a: nextCell(grid, 1, 0), b: nextCell(grid, 1, 1), c: nextCell(grid, 1, 2))
  let r2 = Row(
    a: nextCell(grid, 2, 0), b: nextCell(grid, 2, 1), c: nextCell(grid, 2, 2))
  grid = Board(row0: r0, row1: r1, row2: r2)
}

/// @always
func typeOK() -> Bool {
  return true
}
