var d: [Int: Int] = [:]
func step() {
  d = Dictionary(uniqueKeysWithValues: [1, 2].map { ($0, $0 * 2) })
}
/// @always
func ok() -> Bool { d != [1: 2, 2: 4] }
