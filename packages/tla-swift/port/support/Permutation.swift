/// tla-ts src/permutation.ts and permutation-set.ts

private func reverseRange(_ values: inout [Int], _ start: Int, _ end: Int) {
  var left = start
  var right = end - 1
  while left < right {
    values.swapAt(left, right)
    left += 1
    right -= 1
  }
}

func advancePermutation(_ order: inout [Int], _ start: Int, _ end: Int) -> Bool {
  var pivot = end - 2
  while pivot >= start && order[pivot] > order[pivot + 1] { pivot -= 1 }
  if pivot < start {
    reverseRange(&order, start, end)
    return false
  }
  var successor = end - 1
  while order[successor] < order[pivot] { successor -= 1 }
  let atom = order[pivot]
  order[pivot] = order[successor]
  order[successor] = atom
  reverseRange(&order, pivot + 1, end)
  return true
}

func getOrbits(_ moved: [Int], _ tables: [[Int]]) -> [[Int]] {
  var roots = Array(0..<(max(0, moved.max() ?? 0) + 1))
  func findRoot(_ atom: Int) -> Int {
    if roots[atom] == atom { return atom }
    roots[atom] = findRoot(roots[atom])
    return roots[atom]
  }
  for table in tables {
    for position in 0..<table.count {
      let atom = table[position]
      let target = findRoot(moved[position])
      let source = findRoot(atom)
      roots[source] = target
    }
  }
  var indexes: [Int: Int] = [:]
  var orbits: [[Int]] = []
  for position in moved.indices {
    let root = findRoot(moved[position])
    if let index = indexes[root] {
      orbits[index].append(position)
    } else {
      indexes[root] = orbits.count
      orbits.append([position])
    }
  }
  return orbits
}

func countOrbitPermutations(_ orbits: [[Int]]) -> Double {
  orbits.reduce(1.0) { product, orbit in orbit.indices.reduce(product) { $0 * Double($1 + 1) } }
}

func createPermutationSet(
  _ elements: ValueArray, _ createPermutation: (ValueArray, ValueArray) throws -> Value
) throws -> Value {
  var count = 1
  var size = 2
  while size <= elements.length {
    count *= size
    if count > maximumArrayLength { throw TlaOutOfMemoryError() }
    size += 1
  }
  let domain = ValueArray(elements.items)
  var order = [Int](repeating: 0, count: domain.length)
  for index in 0..<order.count { order[index] = index }
  var functions = ContiguousArray<Value>()
  functions.reserveCapacity(count)
  let length = order.count
  repeat {
    let range = ValueArray(ContiguousArray(order.map { domain[$0] }))
    functions.append(try createPermutation(domain, range))
  } while advancePermutation(&order, 0, length)
  return domain.length == 0
    ? .object(createNormalizedSet(ValueArray(functions)))
    : .object(MixedSetValue(ValueArray(functions)))
}
