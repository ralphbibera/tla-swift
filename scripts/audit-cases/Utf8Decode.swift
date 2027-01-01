// audit: refused
var n = 0
func step() {
  n = String(decoding: [0xC3, 0xA9] as [UInt8], as: UTF8.self).count
}
/// @always
func ok() -> Bool { n != 1 }
