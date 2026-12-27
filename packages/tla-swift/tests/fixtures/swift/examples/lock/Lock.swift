enum Proc {
  case p1, p2
}

enum Label {
  case l0, l1, cs, l2
}

var lock: Int = 1
var pc: [Proc: Label] = [.p1: .l0, .p2: .l0]

func l0(_ proc: Proc) {
  if pc[proc] != .l0 { return }
  pc[proc] = .l1
}

func l1(_ proc: Proc) {
  if pc[proc] != .l1 || lock != 1 { return }
  lock = 0
  pc[proc] = .cs
}

func cs(_ proc: Proc) {
  if pc[proc] != .cs { return }
  pc[proc] = .l2
}

func l2(_ proc: Proc) {
  if pc[proc] != .l2 { return }
  lock = 1
  pc[proc] = .l0
}

private func isLocked(_ proc: Proc) -> Bool {
  return pc[proc] == .cs || pc[proc] == .l2
}

/// @always
func typeOK() -> Bool {
  return (lock == 0 || lock == 1) && pc.count == 2
}

/// @always
func lockInv() -> Bool {
  return !(isLocked(.p1) && isLocked(.p2))
    && (!isLocked(.p1) && !isLocked(.p2) || lock == 0)
}
