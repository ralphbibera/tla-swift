var parts: [String] = []
func step() {
  parts = ",a,,".split(separator: ",", omittingEmptySubsequences: false).map(String.init)
}
/// @always
func ok() -> Bool { parts != ["", "a", "", ""] }
