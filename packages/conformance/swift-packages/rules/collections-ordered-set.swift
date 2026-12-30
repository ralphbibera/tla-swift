/// @always @public @skipsCrashes
func noRepeats(_ s: OrderedSet<Int>) -> Bool { Set(s.elements).count == s.count }
