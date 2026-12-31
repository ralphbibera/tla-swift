var d: [Int: Int] = [:]
func step() {
  d = Dictionary(uniqueKeysWithValues: [1, 1].map { ($0, $0) })
}
/// @always
func ok() -> Bool { true }
