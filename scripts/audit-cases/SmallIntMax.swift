var n = 0
func store(_ bytes: [UInt8]) { n = bytes.first == 255 ? 1 : 0 }
/// @always
func ok() -> Bool { n == 0 }
