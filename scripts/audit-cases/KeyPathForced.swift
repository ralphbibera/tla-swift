final class Tab { var title: String?; init() {} }
var tabs = [Tab()]
var size = 0
func measure() { size = tabs.map(\.title!.count)[0] }
/// @always
func ok() -> Bool { size == 0 }
