var xs = [2, 2, 1]
func step() {
  xs = xs.sorted { $0 >= $1 }
}
/// @always
func ok() -> Bool { xs != [2, 2, 1] }
