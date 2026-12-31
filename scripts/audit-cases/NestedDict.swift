
var d: [String: [String: Int]] = [:]
func step() {
  d["a", default: [:]]["b", default: 1] += 1; d["a"]!["b"]! *= 5; d["a"]?["c"] = 3
}
/// @always
func ok() -> Bool { d != ["a": ["b": 10, "c": 3]] }
