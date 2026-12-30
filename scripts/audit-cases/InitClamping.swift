var n: Int = 0
func step() { if n == 0 { n = Int(Int8(clamping: 200)) + Int(UInt8(clamping: -5)) + Int(Int16(clamping: -40000)) + Int(UInt16(clamping: 70000)) } }
/// @always
func ok() -> Bool { return n != 32894 }
