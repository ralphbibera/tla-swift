import Observation
@Observable final class M { private(set) var n = 0; @ObservationIgnored private(set) var calls = 0
  func withMutation<A, B>(keyPath: KeyPath<M, A>, _ body: () throws -> B) rethrows -> B { if calls < 5 { calls += 1 }; return try body() }
  func up() { if n < 3 { n += 1 } }; func set() { n = 0 } }
/// @always
func ok(_ m: M) -> Bool { m.calls == 0 }
