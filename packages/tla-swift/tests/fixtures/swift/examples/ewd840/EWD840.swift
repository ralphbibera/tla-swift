enum Node {
  case n0, n1, n2
}

enum Color {
  case white, black
}

var active: [Bool]
var color: [Color]
var tpos: Node
var tcolor: Color = .black

private func nodeIndex(_ node: Node) -> Int {
  switch node {
  case .n0: return 0
  case .n1: return 1
  case .n2: return 2
  }
}

private func nodeAt(_ index: Int) -> Node {
  return index == 0 ? .n0 : (index == 1 ? .n1 : .n2)
}

/// @fair
func initiateProbe() {
  if tpos != .n0 { return }
  if tcolor == .black || color[0] == .black {
    tpos = .n2
    tcolor = .white
    color[0] = .white
  }
}

/// @fair
func passToken(_ node: Node) {
  if node == .n0 || tpos != node { return }
  let index = nodeIndex(node)
  if !active[index] || color[index] == .black || tcolor == .black {
    tpos = nodeAt(index - 1)
    if color[index] == .black { tcolor = .black }
    color[index] = .white
  }
}

func sendMsg(_ sender: Node, _ receiver: Node) {
  let senderIndex = nodeIndex(sender)
  let receiverIndex = nodeIndex(receiver)
  if !active[senderIndex] || receiver == sender { return }
  active[receiverIndex] = true
  if receiverIndex > senderIndex { color[senderIndex] = .black }
}

func deactivate(_ node: Node) {
  let index = nodeIndex(node)
  if !active[index] { return }
  active[index] = false
}

private func isTerminated(_ nodes: [Bool]) -> Bool {
  return nodes.allSatisfy { !$0 }
}

private func isTerminationDetected() -> Bool {
  return tpos == .n0 && tcolor == .white && color[0] == .white && !active[0]
}

/// @always
func typeOK() -> Bool {
  return active.count == 3 && color.count == 3
}

/// @always
func terminationDetection() -> Bool {
  return !isTerminationDetected() || isTerminated(active)
}

/// @always
func inv() -> Bool {
  return active.allSatisfy { isActive in tpos != .n0 || !isActive }
    || color[0] == .black || tcolor == .black
}

/// @leadsTo terminationDetected
func liveness() -> Bool {
  return isTerminated(active)
}

func terminationDetected() -> Bool {
  return isTerminationDetected()
}

/// @always
func tdNext(before: (active: [Bool], color: [Color], tpos: Node, tcolor: Color)) -> Bool {
  let wasDetected = before.tpos == .n0 && before.tcolor == .white
    && before.color[0] == .white && !before.active[0]
  let detected = isTerminationDetected()
  return (active == before.active && detected == wasDetected)
    || (before.active.contains(true) && active == before.active && detected == wasDetected)
}

/// @alwaysEventually
func tdFairness() -> Bool {
  return !isTerminated(active) || isTerminationDetected()
}
