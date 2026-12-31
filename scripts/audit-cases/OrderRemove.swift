var d = ["a": 1, "b": 2, "c": 3]
func step() {
  for (key, value) in d where value > 1 { d.removeValue(forKey: key) }; for key in d.keys { d[key]! += 5 }
}
/// @always
func ok() -> Bool { d != ["a": 6] }
