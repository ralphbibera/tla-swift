enum Tower {
  case t0, t1, t2
}

var towers: [Int] = [7, 0, 0]

private func bitwiseAnd(_ x: Int, _ y: Int) -> Int {
  return x & y
}

private func isPowerOfTwo(_ value: Int) -> Bool {
  return bitwiseAnd(value, value - 1) == 0
}

private func powerOfTwoTower(_ count: Int) -> Set<Int> {
  return Set((1...(1 << count) - 1).filter { isPowerOfTwo($0) })
}

private func isEmptyTower(_ tower: Int) -> Bool {
  return tower == 0
}

private func isOnTower(_ tower: Int, _ disk: Int) -> Bool {
  return bitwiseAnd(tower, disk) == disk
}

private func isSmallestDisk(_ tower: Int, _ disk: Int) -> Bool {
  return isOnTower(tower, disk) && bitwiseAnd(tower, disk - 1) == 0
}

private func canMoveOff(_ tower: Int, _ disk: Int) -> Bool {
  return isOnTower(tower, disk) && isSmallestDisk(tower, disk)
}

private func canMoveTo(_ tower: Int, _ disk: Int) -> Bool {
  return bitwiseAnd(tower, disk - 1) == 0 || isEmptyTower(tower)
}

private func index(_ tower: Tower) -> Int {
  switch tower {
  case .t0: return 0
  case .t1: return 1
  case .t2: return 2
  }
}

func move(_ from: Tower, _ to: Tower, _ disk: Int) {
  if !powerOfTwoTower(3).contains(disk) || from == to { return }
  let fromIndex = index(from)
  let toIndex = index(to)
  if canMoveOff(towers[fromIndex], disk) && canMoveTo(towers[toIndex], disk) {
    towers[fromIndex] -= disk
    towers[toIndex] += disk
  }
}

/// @always
func notSolved() -> Bool {
  return towers[2] != 7
}
