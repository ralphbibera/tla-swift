/// @always @public @skipsCrashes
func holds(_ j: JSON) -> Bool { j.type != .null || j.isEmpty }
