enum Failure: Error { case stop }

var xs = [1, 2, 3]
func step() {
  do {
    try xs.removeAll { value in
      if value == 3 { throw Failure.stop }
      return value == 1
    }
  } catch {}
}
/// @always
func ok() -> Bool { return xs[0] == 1 }
