import Foundation
var d = Date(timeIntervalSince1970: 0.1)
var t = 0.0
func step() { t = d.addingTimeInterval(0.2).timeIntervalSince1970 }
/// @always
func ok() -> Bool { t != 0.30000007152557373 }
