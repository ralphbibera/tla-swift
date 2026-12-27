enum Value {
  case v0, v1, v2, v3, v4
}

enum Node {
  case n0, n1, n2, n3, n4
}

var c: (Value, Value, Value, Value, Value)

private func nextValue(_ value: Value) -> Value {
  switch value {
  case .v0: return .v1
  case .v1: return .v2
  case .v2: return .v3
  case .v3: return .v4
  case .v4: return .v0
  }
}

private func previousValue(_ value: Value) -> Value {
  switch value {
  case .v0: return .v4
  case .v1: return .v0
  case .v2: return .v1
  case .v3: return .v2
  case .v4: return .v3
  }
}

private func previousNode(_ node: Node) -> Node {
  switch node {
  case .n0: return .n4
  case .n1: return .n0
  case .n2: return .n1
  case .n3: return .n2
  case .n4: return .n3
  }
}

private func valueAt(_ node: Node) -> Value {
  switch node {
  case .n0: return c.0
  case .n1: return c.1
  case .n2: return c.2
  case .n3: return c.3
  case .n4: return c.4
  }
}

private func setValueAt(_ node: Node, _ value: Value) {
  switch node {
  case .n0: c.0 = value
  case .n1: c.1 = value
  case .n2: c.2 = value
  case .n3: c.3 = value
  case .n4: c.4 = value
  }
}

/// @fair
func createToken() {
  if c.0 != c.4 { return }
  c.0 = nextValue(c.4)
}

/// @fair
func passToken(_ node: Node) {
  if node == .n0 || valueAt(node) == valueAt(previousNode(node)) { return }
  setValueAt(node, valueAt(previousNode(node)))
}

/// @always
func typeOK() -> Bool {
  return true
}

private func prefixEquals(_ count: Int, _ value: Value) -> Bool {
  return (count <= 0 || c.0 == value)
    && (count <= 1 || c.1 == value)
    && (count <= 2 || c.2 == value)
    && (count <= 3 || c.3 == value)
    && (count <= 4 || c.4 == value)
}

private func suffixEquals(_ start: Int, _ value: Value) -> Bool {
  return (start > 0 || c.0 == value)
    && (start > 1 || c.1 == value)
    && (start > 2 || c.2 == value)
    && (start > 3 || c.3 == value)
    && (start > 4 || c.4 == value)
}

private func stableAt(_ split: Int) -> Bool {
  return prefixEquals(split, c.0) && suffixEquals(split, previousValue(c.0))
}

/// @eventuallyAlways
func stab() -> Bool {
  return stableAt(0) || stableAt(1) || stableAt(2)
    || stableAt(3) || stableAt(4) || stableAt(5)
}
