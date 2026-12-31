var parts: [String] = []
func step() {
  parts = ",a,,b,".split(separator: ",").map(String.init)
}
/// @always
func ok() -> Bool { parts != ["a", "b"] }
