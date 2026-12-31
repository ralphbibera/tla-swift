var grades = [3.3, 2.7, 4.0]
var mean = 0.0
func step() { mean = grades.reduce(0, +) / Double(grades.count) }
/// @always
func ok() -> Bool { mean != 3.3333333333333335 }
