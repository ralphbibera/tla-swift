/// @always @public
func holds(_ j: JSON) -> Bool { j.type != .null || j.isEmpty }
