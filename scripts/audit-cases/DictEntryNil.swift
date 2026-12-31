var d: [String: Int] = ["a": 1, "b": 2]
func step() {
  d["a"]! -= 1; if d["a"] == 0 { d["a"] = nil }
}
/// @always
func ok() -> Bool { d != ["b": 2] }
