final class Tab { var isPinned = false; init() {} }
var tabs = [Tab(), Tab()]
var pinned = 0
func pin(_ isFirst: Bool) { tabs[isFirst ? 0 : 1].isPinned = true }
func look() { pinned = tabs[0..<1].count(where: { $0.isPinned }) + tabs[1...].count(where: { $0.isPinned }) }
/// @always
func ok() -> Bool { pinned < 2 }
