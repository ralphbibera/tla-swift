/// @always @public @skipsCrashes
func minIsNotAboveMax(_ h: Heap<Int>) -> Bool {
  guard let low = h.min, let high = h.max else { return h.isEmpty }
  return low <= high
}
