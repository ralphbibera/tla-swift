// audit: refused
struct Box {
  private(set) var n = 0
  init() {}
  init(from numbers: UnsafePointer<Int>) { n = min(numbers.pointee, 2) }
  mutating func inc() { if n < 2 { n += 1 } }
}
/// @always
func small(_ b: Box) -> Bool { b.n <= 2 }
