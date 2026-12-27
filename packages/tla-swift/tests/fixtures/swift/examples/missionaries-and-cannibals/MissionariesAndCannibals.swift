enum Person {
  case m1, m2, m3, c1, c2, c3
}

enum Bank {
  case east, west
}

var bankOfBoat: Bank = .east
var east: Set<Person> = [.m1, .m2, .m3, .c1, .c2, .c3]
var west: Set<Person> = []

private func allPeople() -> Set<Person> {
  return [.m1, .m2, .m3, .c1, .c2, .c3]
}

private func missionaries() -> Set<Person> {
  return [.m1, .m2, .m3]
}

private func cannibals() -> Set<Person> {
  return [.c1, .c2, .c3]
}

private func isSafe(_ people: Set<Person>) -> Bool {
  return people.isSubset(of: cannibals())
    || people.intersection(cannibals()).count <= people.intersection(missionaries()).count
}

func move(_ people: Set<Person>) {
  if (people.count != 1 && people.count != 2)
    || (bankOfBoat == .east && !people.isSubset(of: east))
    || (bankOfBoat == .west && !people.isSubset(of: west))
  {
    return
  }
  if bankOfBoat == .east {
    let newEast = east.subtracting(people)
    let newWest = west.union(people)
    if isSafe(newEast) && isSafe(newWest) {
      east = newEast
      west = newWest
      bankOfBoat = .west
    }
  } else {
    let newWest = west.subtracting(people)
    let newEast = east.union(people)
    if isSafe(newEast) && isSafe(newWest) {
      east = newEast
      west = newWest
      bankOfBoat = .east
    }
  }
}

/// @always
func typeOK() -> Bool {
  return east.isSubset(of: allPeople()) && west.isSubset(of: allPeople())
}

/// @always
func solution() -> Bool {
  return east.count != 0
}
