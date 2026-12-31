var limit = 0
func step() {
  _ = "a,b".split(separator: ",", maxSplits: limit - 1)
}
/// @always
func ok() -> Bool { true }
