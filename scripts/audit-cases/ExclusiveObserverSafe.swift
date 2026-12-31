final class Shelf {
  private(set) var a = 1 { didSet { if b < 5 { b += a } } }
  private(set) var b = 1 { didSet { if a > 9 { a = 0 } } }
  init() {}
  func go() { a += 1; b += 1 }
}
/// @always
func ok(_ s: Shelf) -> Bool { s.a < 99 }
