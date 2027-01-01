nonisolated(unsafe) private var n = 0
private func next() -> Int {
  n += 1
  return n
}
private enum ID {
  static let cat = next()
  static let dog = next()
}
nonisolated(unsafe) private(set) var cat = 0
nonisolated(unsafe) private(set) var dog = 0
func pet() { cat = ID.cat }
func walk() { dog = ID.dog }
/// @always
func ok() -> Bool { dog == 0 || dog == 2 }
