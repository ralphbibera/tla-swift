enum Proc {
  case p1, p2
}

enum Label {
  case a0, a1, a2, a3, cs, a4
}

var c: [Proc: Bool] = [.p1: false, .p2: false]
var turn: Proc = .p1
var pc: [Proc: Label] = [.p1: .a0, .p2: .a0]

private func other(_ proc: Proc) -> Proc {
  return proc == .p1 ? .p2 : .p1
}

func a0(_ self: Proc) {
  if pc[self] != .a0 { return }
  pc[self] = .a1
}

func a1(_ self: Proc) {
  if pc[self] != .a1 { return }
  c[self] = true
  pc[self] = .a2
}

func a2(_ self: Proc) {
  if pc[self] != .a2 { return }
  turn = other(self)
  pc[self] = .a3
}

func a3(_ self: Proc) {
  if pc[self] != .a3 { return }
  if !c[other(self)]! || turn == self {
    pc[self] = .cs
  }
}

func cs(_ self: Proc) {
  if pc[self] != .cs { return }
  pc[self] = .a4
}

func a4(_ self: Proc) {
  if pc[self] != .a4 { return }
  c[self] = false
  pc[self] = .a0
}

private func isLocked(_ proc: Proc) -> Bool {
  return pc[proc] == .cs || pc[proc] == .a4
}

/// @always
func typeOK() -> Bool {
  return c.count == 2 && pc.count == 2
}

/// @always
func inv() -> Bool {
  return !(isLocked(.p1) && isLocked(.p2))
    && (
      !isLocked(.p1) || turn == .p1
        || pc[other(.p1)] == .a0 || pc[other(.p1)] == .a1 || pc[other(.p1)] == .a2
    )
    && (
      !isLocked(.p2) || turn == .p2
        || pc[other(.p2)] == .a0 || pc[other(.p2)] == .a1 || pc[other(.p2)] == .a2
    )
}
