/// @always @public @skipsCrashes
func partsAreNotNegative(_ v: Version) -> Bool { v.major >= 0 && v.minor >= 0 && v.patch >= 0 }
