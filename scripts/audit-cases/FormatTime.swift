import Foundation
struct Clock { var seconds: Int; var text: String { String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60) } }
var s = ""
func step() { s = Clock(seconds: 3725).text + " " + String(format: "%03d-%03d", arguments: [7, 1234]) }
/// @always
func ok() -> Bool { s != "1:02:05 007-1234" }
