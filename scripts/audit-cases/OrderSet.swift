var n = 0
func step() {
  let all: Set = [1, 2, 3]; n = all.map { $0 * 2 }.reduce(0, +) + Array(all).count; all.forEach { n += $0 }
}
/// @always
func ok() -> Bool { n != 21 }
