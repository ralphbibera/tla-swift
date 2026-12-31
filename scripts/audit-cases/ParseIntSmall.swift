var n = 0
func step() {
  if UInt8("256") == nil, UInt8("255") == 255, Int8("-128") == -128, Int8("128") == nil { n = 1 }
}
/// @always
func ok() -> Bool { n != 1 }
