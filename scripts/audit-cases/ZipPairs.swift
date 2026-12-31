var xs: [Int] = []
func step() {
  xs = zip([1, 2, 3], [10, 20]).map { $0 * $1 }
}
/// @always
func ok() -> Bool { xs != [10, 40] }
