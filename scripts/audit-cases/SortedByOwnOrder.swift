struct Shelf {
  enum Mark: Comparable, Hashable {
    case first
    case at(Int)
    static func < (left: Mark, right: Mark) -> Bool {
      switch (left, right) {
      case (.at(let a), .at(let b)): return a < b
      case (.first, .at): return true
      default: return false
      }
    }
  }
  struct Card: Comparable {
    var size: Int
    var name: Int
    static func < (left: Card, right: Card) -> Bool { left.size < right.size }
    static func == (left: Card, right: Card) -> Bool {
      left.size == right.size && left.name == right.name
    }
  }
  static func marks(_ a: Int, _ b: Int) -> [Mark] {
    let all: Set<Mark> = [.at(a), .first, .at(b)]
    return Array(all).sorted()
  }
  static func cards(_ a: Int, _ b: Int) -> [Int] {
    let all = [Card(size: a, name: 1), Card(size: b, name: 2), Card(size: a, name: 3)]
    return all.sorted().map(\.name)
  }
}
var marks: [Shelf.Mark] = []
var names: [Int] = []
func step() {
  marks = Shelf.marks(1, 2)
  names = Shelf.cards(2, 1)
}
/// @always
func ok() -> Bool { names != [2, 1, 3] || marks != [.first, .at(1), .at(2)] }
