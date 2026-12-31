var d = ["a": 1]
func step() {
  _ = d.mapValues { value -> Int in precondition(value > 5); return value }
}
/// @always
func ok() -> Bool { true }
