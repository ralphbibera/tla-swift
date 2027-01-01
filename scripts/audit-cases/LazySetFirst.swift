nonisolated(unsafe) private(set) var n = 0
private func next() -> Int {
  n += 1
  return n
}
nonisolated(unsafe) private var size: Int = next()
func set() { size = 5 }
/// @always
func ok() -> Bool { n == 0 }
