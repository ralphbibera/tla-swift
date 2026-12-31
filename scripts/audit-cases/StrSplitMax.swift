var parts: [String] = []
func step() {
  parts = "==a=b==c=".split(separator: "=", maxSplits: 1).map { String($0) }
}
/// @always
func ok() -> Bool { parts != ["a", "b==c="] }
