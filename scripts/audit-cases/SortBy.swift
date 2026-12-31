var xs = [3, 1, 2]
func step() {
  xs.sort { $0 > $1 }
}
/// @always
func ok() -> Bool { xs != [3, 2, 1] }
