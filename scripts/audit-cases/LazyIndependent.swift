enum Limits {
  static let all: [Int] = [1, 2, 3].map { $0 * 10 }
  static let top: Int = all.max() ?? 0
}
final class Box {
  static let shared = Box()
  private(set) var n = 0
  private init() {}
  func up() { if n < 3 { n += 1 } }
}
func up() { Box.shared.up() }
/// @always
func ok() -> Bool { Box.shared.n * 10 <= Limits.top }
