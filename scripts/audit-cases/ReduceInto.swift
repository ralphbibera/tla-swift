var counts: [String: Int] = [:]
func step() {
  counts = ["a", "b", "a"].reduce(into: [:]) { $0[$1, default: 0] += 1 }
}
/// @always
func ok() -> Bool { counts != ["a": 2, "b": 1] }
