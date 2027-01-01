final class History {
  private var entries: [Int] = []
  private var index = 0
  init() {}
  func push() { entries = [1]; index = 0 }
  func undo() { if index >= 0 { index -= 1 } }
  func current() -> Int { entries.isEmpty ? 0 : entries[index] }
}
