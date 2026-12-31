var xs: [Int] = []
func step() {
  xs = [[1], [], [2, 3]].flatMap { $0 } + [[4], [5]].joined()
}
/// @always
func ok() -> Bool { xs != [1, 2, 3, 4, 5] }
