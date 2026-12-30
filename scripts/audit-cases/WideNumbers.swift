var n: Int = 0
func step() {
  if n != 0 { return }
  let big = Int.max, low = Int.min, u = UInt64.max, w = UInt32.max
  if big &+ 1 == low && low &- 1 == big && big &* 2 == -2 { n += 1 }
  if big.addingReportingOverflow(1).overflow && !low.addingReportingOverflow(1).overflow { n += 2 }
  if low.subtractingReportingOverflow(1).overflow && low.multipliedReportingOverflow(by: -1).overflow { n += 4 }
  if u / 3 == 6148914691236517205 && u % 10 == 5 && u >> 60 == 15 && u > 5 { n += 8 }
  if UInt64(w) + 1 == 4294967296 && w &+ 1 == 0 { n += 16 }
  if Int(3_037_000_500) &* 3_037_000_500 < 0 && Int(3_037_000_500).multipliedReportingOverflow(by: 3_037_000_500).overflow { n += 32 }
  if u ^ 0xff == 18446744073709551360 && ~low == big && low >> 63 == -1 && 1 << 63 == low { n += 64 }
  if (UInt64(9_223_372_036_854_775_808) / 7) == 1317624576693539401 && w / 2 == 2147483647 { n += 128 }
  if UInt32(4_000_000_000).multipliedReportingOverflow(by: 2).overflow && UInt64(5).subtractingReportingOverflow(6).partialValue == u { n += 256 }
}
/// @always
func ok() -> Bool { return n != 511 }
