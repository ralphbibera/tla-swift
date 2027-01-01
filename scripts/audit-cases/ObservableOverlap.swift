// audit: refused
import Observation
@Observable final class M { private(set) var n = 0
  private func hold(_ x: inout Int, _ body: () -> Void) { x += 1; body() }
  func go() { hold(&n) { n = 5 } } }
/// @always
func ok(_ m: M) -> Bool { m.n < 9 }
