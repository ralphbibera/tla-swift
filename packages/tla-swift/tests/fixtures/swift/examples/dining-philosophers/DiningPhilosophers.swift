enum Philosopher {
  case p1, p2, p3, p4, p5
}

enum Fork {
  case f1, f2, f3, f4, f5
}

var forks: Set<Fork> = [.f1, .f2, .f3, .f4, .f5]
var philosophers: [Philosopher: Set<Fork>] = [
  .p1: [], .p2: [], .p3: [], .p4: [], .p5: []
]

private func allPhilosophers() -> Set<Philosopher> {
  return [.p1, .p2, .p3, .p4, .p5]
}

private func allForks() -> Set<Fork> {
  return [.f1, .f2, .f3, .f4, .f5]
}

private func leftFork(_ philosopher: Philosopher) -> Fork {
  switch philosopher {
  case .p1: return .f1
  case .p2: return .f2
  case .p3: return .f3
  case .p4: return .f4
  case .p5: return .f5
  }
}

private func rightFork(_ philosopher: Philosopher) -> Fork {
  switch philosopher {
  case .p1: return .f2
  case .p2: return .f3
  case .p3: return .f4
  case .p4: return .f5
  case .p5: return .f1
  }
}

private func isOdd(_ philosopher: Philosopher) -> Bool {
  switch philosopher {
  case .p1, .p3, .p5: return true
  case .p2, .p4: return false
  }
}

private func sameSet(_ left: Set<Fork>, _ right: Set<Fork>) -> Bool {
  return left.isSubset(of: right) && right.isSubset(of: left)
}

private func canTakeLeft(_ philosopher: Philosopher) -> Bool {
  let held = philosophers[philosopher]!
  return (!isOdd(philosopher) || sameSet(held, [rightFork(philosopher)]))
    && forks.contains(leftFork(philosopher))
}

private func canTakeRight(_ philosopher: Philosopher) -> Bool {
  let held = philosophers[philosopher]!
  return (isOdd(philosopher) || sameSet(held, [leftFork(philosopher)]))
    && forks.contains(rightFork(philosopher))
}

private func canRelease(_ philosopher: Philosopher) -> Bool {
  return sameSet(philosophers[philosopher]!, [leftFork(philosopher), rightFork(philosopher)])
}

private func takeLeft(_ philosopher: Philosopher) {
  forks.remove(leftFork(philosopher))
  philosophers[philosopher] = philosophers[philosopher]!.union([leftFork(philosopher)])
}

private func takeRight(_ philosopher: Philosopher) {
  forks.remove(rightFork(philosopher))
  philosophers[philosopher] = philosophers[philosopher]!.union([rightFork(philosopher)])
}

private func release(_ philosopher: Philosopher) {
  forks = forks.union([leftFork(philosopher), rightFork(philosopher)])
  philosophers[philosopher] = []
}

/// @strongFair
func dine(_ philosopher: Philosopher) {
  if canTakeLeft(philosopher) {
    takeLeft(philosopher)
  } else if canTakeRight(philosopher) {
    takeRight(philosopher)
  } else if canRelease(philosopher) {
    release(philosopher)
  }
}

private func isEating(_ philosopher: Philosopher) -> Bool {
  return philosophers[philosopher]!.count == 2
}

/// @always
func typeOK() -> Bool {
  return forks.isSubset(of: allForks())
    && philosophers.values.allSatisfy { held in held.isSubset(of: allForks()) }
}

/// @always
func noDeadlock() -> Bool {
  return allPhilosophers().contains { philosopher in
    canTakeLeft(philosopher) || canTakeRight(philosopher) || canRelease(philosopher)
  }
}

/// @alwaysEventually
func noLivelock() -> Bool {
  return allPhilosophers().contains { philosopher in isEating(philosopher) }
}

/// @alwaysEventually
func noStarvation(_ philosopher: Philosopher) -> Bool {
  return isEating(philosopher)
}
