/// @always @public
func staysInLimit(_ c: LRUCache<Int, Int>) -> Bool { c.count <= max(0, c.countLimit) }
