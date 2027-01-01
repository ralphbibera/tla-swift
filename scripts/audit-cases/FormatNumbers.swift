import Foundation
var s = ""
func step() { let (n, b, c): (Int, UInt8, Int32) = (-42, 200, 7); s = String(format: "%d|%5i|%-5d|%05d|%+d|%02x|%X|%o|%u", n, n, n, n, c, b, b, b, c) + String(format: " %ld %lu %d %x", Int.min, UInt.max, 3_000_000_000, -1) }
/// @always
func ok() -> Bool { s != "-42|  -42|-42  |-0042|+7|c8|C8|310|7 -9223372036854775808 18446744073709551615 -1294967296 ffffffff" }
