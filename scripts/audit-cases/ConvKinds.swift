var n = 0
func step() {
  let wide = Int32(truncatingIfNeeded: Int64(4_294_967_297)) == 1
  let bytes = Int8(truncatingIfNeeded: 200) == -56 && UInt8(truncatingIfNeeded: -1) == 255
  let grown = Int(truncatingIfNeeded: UInt8(200)) == 200 && Int(truncatingIfNeeded: Int8(-3)) == -3
  if wide && bytes && grown && UInt64(truncatingIfNeeded: -1) == UInt64.max { n = 1 }
}
/// @always
func ok() -> Bool { n != 1 }
