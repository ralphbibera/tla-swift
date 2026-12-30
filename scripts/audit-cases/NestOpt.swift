var d: [String: Int] = ["a": 1]
var n: Int = 0
func step() { if let v = d["b"] { n = v } else { n = 9 } }
/// @always
func ok() -> Bool { return n != 9 }
