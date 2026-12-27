enum RM {
  case r1, r2, r3
}

enum RMState {
  case working, prepared, committed, aborted
}

enum TMState {
  case initial, committed, aborted
}

struct Message: Equatable {
  let kind: String
  let rm: RM?
}

var rmState: [RM: RMState] = [.r1: .working, .r2: .working, .r3: .working]
var tmState: TMState = .initial
var tmPrepared: Set<RM> = []
var msgs: Set<Message> = []

private func key(_ message: Message) -> String {
  if message.kind == "Prepared" {
    switch message.rm! {
    case .r1: return "Prepared r1"
    case .r2: return "Prepared r2"
    case .r3: return "Prepared r3"
    }
  }
  return message.kind
}

private func send(_ message: Message) {
  msgs.insert(message)
}

func tmRcvPrepared(_ rm: RM) {
  if tmState != TMState.initial || !msgs.contains(Message(kind: "Prepared", rm: rm)) { return }
  tmPrepared.insert(rm)
}

func tmCommit() {
  if tmState != TMState.initial || tmPrepared.count != 3 { return }
  tmState = TMState.committed
  send(Message(kind: "Commit", rm: nil))
}

func tmAbort() {
  if tmState != TMState.initial { return }
  tmState = TMState.aborted
  send(Message(kind: "Abort", rm: nil))
}

func rmPrepare(_ rm: RM) {
  if rmState[rm] != RMState.working { return }
  rmState[rm] = RMState.prepared
  send(Message(kind: "Prepared", rm: rm))
}

func rmChooseToAbort(_ rm: RM) {
  if rmState[rm] != RMState.working { return }
  rmState[rm] = RMState.aborted
}

func rmRcvCommitMsg(_ rm: RM) {
  if !msgs.contains(Message(kind: "Commit", rm: nil)) { return }
  rmState[rm] = RMState.committed
}

func rmRcvAbortMsg(_ rm: RM) {
  if !msgs.contains(Message(kind: "Abort", rm: nil)) { return }
  rmState[rm] = RMState.aborted
}

/// @always
func typeOK() -> Bool {
  return rmState.values.allSatisfy {
    $0 == RMState.working || $0 == RMState.prepared || $0 == RMState.committed || $0 == RMState.aborted
  } && msgs.allSatisfy { message in
    message.kind != "Prepared"
      || message.rm == .r1 || message.rm == .r2 || message.rm == .r3
  }
}
