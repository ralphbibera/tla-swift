import Observation
@Observable final class Own { @ObservationIgnored private var raw = 0
  var n: Int { get { access(keyPath: \.n); return raw } set { withMutation(keyPath: \.n) { raw = newValue } } }
  func up() { if n < 3 { n += 1 } } }
/// @always
func ok(_ o: Own) -> Bool { o.n != 2 && o.n != 1 }
