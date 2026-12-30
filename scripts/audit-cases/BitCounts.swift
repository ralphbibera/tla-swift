var n: Int = 0
func step() {
  if n != 0 { return }
  let a: UInt8 = 200, b: Int = -4, c: UInt32 = 40, d: Int8 = -128, z: UInt16 = 0
  if a.leadingZeroBitCount == 0 && a.trailingZeroBitCount == 3 && a.nonzeroBitCount == 3 { n += 1 }
  if b.leadingZeroBitCount == 0 && b.trailingZeroBitCount == 2 && b.nonzeroBitCount == 62 { n += 2 }
  if c.leadingZeroBitCount == 26 && c.trailingZeroBitCount == 3 && c.nonzeroBitCount == 2 { n += 4 }
  if d.leadingZeroBitCount == 0 && d.trailingZeroBitCount == 7 && d.nonzeroBitCount == 1 { n += 8 }
  if z.leadingZeroBitCount == 16 && z.trailingZeroBitCount == 16 && z.nonzeroBitCount == 0 { n += 16 }
}
/// @always
func ok() -> Bool { return n != 31 }
