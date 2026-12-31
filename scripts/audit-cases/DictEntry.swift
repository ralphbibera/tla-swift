var d: [String: Set<Int>] = ["a": [1]]
func step() {
  d["a"]?.insert(2); d["z"]?.insert(3); d["a"]?.remove(1); d["b", default: []].insert(4)
}
/// @always
func ok() -> Bool { d != ["a": [2], "b": [4]] }
