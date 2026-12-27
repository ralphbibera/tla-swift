enum Car {
  case r1, r2, l1
}

var Location: [Car: Int] = [.r1: 6, .r2: 6, .l1: 1]
var WaitingBeforeBridge: [Car] = []

private func cars() -> Set<Car> {
  return [.r1, .r2, .l1]
}

private func carsRight() -> Set<Car> {
  return [.r1, .r2]
}

private func carsLeft() -> Set<Car> {
  return [.l1]
}

private func bridge() -> Set<Int> {
  return [3, 4]
}

private func nextLocation(_ car: Car) -> Int {
  return carsRight().contains(car)
    ? (Location[car]! > 1 ? Location[car]! - 1 : 6)
    : (Location[car]! < 6 ? Location[car]! + 1 : 1)
}

private func carsInBridge() -> Set<Car> {
  return Set(cars().filter { car in bridge().contains(Location[car]!) })
}

private func isFree(_ position: Int) -> Bool {
  return cars().allSatisfy { cars().contains($0) && Location[$0] != position }
}

private func changeLocation(_ car: Car) {
  let next = nextLocation(car)
  if (carsRight().contains(car) && next == 5)
    || (carsLeft().contains(car) && next == 2)
  {
    WaitingBeforeBridge.append(car)
  }
  Location[car] = next
}

private func haveSameDirection(_ car: Car) -> Bool {
  return (carsRight().contains(car) && carsInBridge().isSubset(of: carsRight()))
    || (carsLeft().contains(car) && carsInBridge().isSubset(of: carsLeft()))
}

/// @fair
func moveOutsideBridge(_ car: Car) {
  if bridge().contains(nextLocation(car)) { return }
  changeLocation(car)
}

/// @fair
func moveInsideBridge(_ car: Car) {
  if !carsInBridge().contains(car) || !isFree(nextLocation(car)) { return }
  changeLocation(car)
}

/// @fair
func enterBridge(_ car: Car) {
  if WaitingBeforeBridge.isEmpty { return }
  let head = WaitingBeforeBridge[0]
  if carsInBridge().isEmpty
    || (!carsInBridge().contains(head) && haveSameDirection(head)
      && isFree(nextLocation(head)))
  {
    Location[head] = nextLocation(head)
    WaitingBeforeBridge.removeFirst()
  }
}

/// @always
func invariants() -> Bool {
  return cars().allSatisfy { first in
    cars().allSatisfy { second in
      !(bridge().contains(Location[first]!) && Location[first] == Location[second]) || first == second
    }
  } && carsInBridge().count <= bridge().count
    && carsRight().allSatisfy { right in
      carsLeft().allSatisfy { left in
        !(bridge().contains(Location[right]!) && bridge().contains(Location[left]!))
      }
    }
}

private func isInBridge(_ car: Car) -> Bool {
  return bridge().contains(Location[car]!)
}

/// @leadsTo isOutsideBridge
func carsInBridgeExit(_ car: Car) -> Bool {
  return isInBridge(car)
}

private func isOutsideBridge(_ car: Car) -> Bool {
  return !isInBridge(car)
}

/// @leadsTo isInBridge
func carsEnterBridge(_ car: Car) -> Bool {
  return isOutsideBridge(car)
}
