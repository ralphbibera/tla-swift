var xs = [0, 1, 2]
var rank = [2: 0, 0: 1, 1: 2]
func step() {
  xs.sort { rank[$0, default: 9] < rank[$1, default: 9] }
}
/// @always
func ok() -> Bool { xs != [2, 0, 1] }
