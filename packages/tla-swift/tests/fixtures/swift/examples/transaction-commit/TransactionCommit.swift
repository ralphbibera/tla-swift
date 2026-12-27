enum RM {
  case r1, r2, r3
}

enum RMState {
  case working, prepared, committed, aborted
}

var rmState: [RM: RMState] = [.r1: .working, .r2: .working, .r3: .working]

private func allPreparedOrCommitted() -> Bool {
  return rmState.values.allSatisfy { $0 == .prepared || $0 == .committed }
}

private func noneCommitted() -> Bool {
  return rmState.values.allSatisfy { $0 != .committed }
}

func prepare(_ rm: RM) {
  if rmState[rm] != .working { return }
  rmState[rm] = .prepared
}

func decideCommit(_ rm: RM) {
  if rmState[rm] != .prepared || !allPreparedOrCommitted() { return }
  rmState[rm] = .committed
}

func decideAbort(_ rm: RM) {
  if rmState[rm] != .working && rmState[rm] != .prepared { return }
  if !noneCommitted() { return }
  rmState[rm] = .aborted
}

/// @always
func typeOK() -> Bool {
  return rmState.values.allSatisfy {
    $0 == .working || $0 == .prepared || $0 == .committed || $0 == .aborted
  }
}

/// @always
func isConsistent() -> Bool {
  return !(rmState.values.contains { $0 == .aborted }
    && rmState.values.contains { $0 == .committed })
}
