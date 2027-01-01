// audit: refused
import Observation
@Observable final class Watch { private(set) var n = 0; private(set) var seen = 0; init() { watch() }
  func watch() { withObservationTracking { _ = n } onChange: { [self] in seen += 1 } }
  func up() { if n < 3 { n += 1 } } }
/// @always
func ok(_ w: Watch) -> Bool { w.seen == 0 }
