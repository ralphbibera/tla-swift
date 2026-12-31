var names: [String] = []
func step() {
  names = ["a": 1, "b": 3, "c": 2].sorted { $0.value > $1.value }.map { $0.key }
}
/// @always
func ok() -> Bool { names != ["b", "c", "a"] }
