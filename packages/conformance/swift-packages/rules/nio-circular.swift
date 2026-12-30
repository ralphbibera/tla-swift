/// @always @public @skipsCrashes
func countMatches(_ b: CircularBuffer<Int>) -> Bool { b.count >= 0 && b.isEmpty == (b.count == 0) }
