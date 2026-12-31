var d: [Bool: [Int]] = [:]
func step() {
  d = Dictionary(grouping: [3, 1, 2, 4]) { $0 > 2 }
}
/// @always
func ok() -> Bool { d != [true: [3, 4], false: [1, 2]] }
