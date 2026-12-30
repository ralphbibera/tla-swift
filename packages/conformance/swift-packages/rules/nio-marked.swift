/// @always @public
func markIsInside(_ b: MarkedCircularBuffer<Int>) -> Bool { !b.hasMark || b.count > 0 }
