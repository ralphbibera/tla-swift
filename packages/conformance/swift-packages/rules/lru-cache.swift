/// @always @public @skipsCrashes
func staysInLimit(_ c: LRUCache<Bool, Bool>) -> Bool { c.count <= max(0, c.countLimit) }
