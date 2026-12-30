enum Prisoner {
  case p1, p2, p3, p4
}

enum OtherPrisoner {
  case p2, p3, p4
}

var switchAUp: Bool
var switchBUp: Bool
var timesSwitched: [OtherPrisoner: Int] = [.p2: 0, .p3: 0, .p4: 0]
var count: Int = 0

private func isDone() -> Bool {
  return count == 6
}

private func totalSwitched() -> Int {
  return timesSwitched[.p2]! + timesSwitched[.p3]! + timesSwitched[.p4]!
}

private func oneIfUp() -> Int {
  return switchAUp ? 1 : 0
}

/// @fair
func counterStep() {
  if switchAUp {
    switchAUp = false
    count += 1
  } else {
    switchBUp = !switchBUp
  }
}

/// @fair
func nonCounterStep(_ prisoner: OtherPrisoner) {
  if !switchAUp && timesSwitched[prisoner]! < 2 {
    switchAUp = true
    timesSwitched[prisoner] = timesSwitched[prisoner]! + 1
  } else {
    switchBUp = !switchBUp
  }
}

/// @always
func typeOK() -> Bool {
  return timesSwitched.values.allSatisfy { $0 >= 0 && $0 <= 2 }
    && count >= 0 && count <= 7
}

/// @always
func countInvariant() -> Bool {
  return count == totalSwitched() - oneIfUp()
    || count == totalSwitched() - oneIfUp() + 1
}

/// @always
func safety() -> Bool {
  return !isDone() || timesSwitched.values.allSatisfy { $0 > 0 }
}

/// @eventually
func liveness() -> Bool {
  return isDone()
}
