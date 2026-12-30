/// @always @public
func noRepeats(_ s: OrderedSet<Int>) -> Bool { Set(s.elements).count == s.count }
