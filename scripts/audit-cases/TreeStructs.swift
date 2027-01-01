struct Folder { let name: String; let folders: [Folder]; var count: Int { folders.reduce(1) { $0 + $1.count } } }
indirect enum Step { case done, next(Move) }
struct Move { var by: Int; var then: Step }
func total(_ s: Step) -> Int { guard case .next(let m) = s else { return 0 }; return m.by + 2 * total(m.then) }
var r = 0
func step() { let f = Folder(name: "a", folders: [Folder(name: "b", folders: []), Folder(name: "c", folders: [Folder(name: "d", folders: [])])]); r = f.count * 100 + total(.next(Move(by: 1, then: .next(Move(by: 3, then: .done))))) }
/// @always
func ok() -> Bool { r != 407 }
