/// A set or a dictionary during a call: a base that nothing is known about, and what was written
/// over it. A set has a truth for each element, and a dictionary an optional for each key.
struct UnfoldedMap {
  let base: Int
  let isSet: Bool
  var writes: [(key: UnfoldedValue, value: UnfoldedValue)] = []
}

/// Where the elements of a map come from.
indirect enum UnfoldedMapBase {
  case any(name: String, key: Expression, value: Expression?)
  case empty
  case union(UnfoldedMap, UnfoldedMap)
  case intersection(UnfoldedMap, UnfoldedMap)
  case difference(UnfoldedMap, UnfoldedMap)
  /// The keys of a dictionary, as a set.
  case keys(UnfoldedMap)
}

/// What a test says about each element that a map has.
struct UnfoldedMapFact {
  enum Items { case keys, values, pairs }
  let map: UnfoldedMap
  let items: Items
  /// What every element makes true. Nil when there are no elements.
  let test: (body: Expression, name: String, values: [String: UnfoldedValue], answer: Bool)?
}

extension SilProofUnfolder {
  static let mapOperators: Set<String> = [
    "SilToSet", "SilHasDupKey", "SilDictFromPairs", "SilDictSet", "SilDictRemove", "SilIsRead",
    "SilToSetOf", "SilPlaces", "SilPairs",
  ]

  private func refuseMap() -> SilError {
    SilError(description: "a proof can't follow this use of a set or dictionary")
  }

  func makeMap(_ base: UnfoldedMapBase, isSet: Bool) -> UnfoldedMap {
    mapBases.append(base)
    return UnfoldedMap(base: mapBases.count - 1, isSet: isSet)
  }

  private func some(_ value: UnfoldedValue) -> UnfoldedValue {
    .record([("t", .atom("\"some\"", isInteger: false)), ("v", value)])
  }

  private var none: UnfoldedValue { .record([("t", .atom("\"none\"", isInteger: false))]) }

  /// Whether the value that a map has for a key says that the key is there.
  private func isPresent(_ value: UnfoldedValue, _ map: UnfoldedMap) throws -> UnfoldedValue {
    if map.isSet { return value }
    guard case .record(let fields) = value, let tag = fields.first, tag.name == "t" else {
      throw refuseMap()
    }
    return try compare(tag.value, .atom("\"some\"", isInteger: false))
  }

  // MARK: Reading

  func read(
    _ map: UnfoldedMap, at key: UnfoldedValue, _ path: UnfoldedPath
  ) throws -> [UnfoldedOutcome] {
    guard let write = map.writes.last else { return try readBase(map, at: key, path) }
    var rest = map
    rest.writes.removeLast()
    return try evaluateEquality(key, write.key, path).flatMap { isSame, path in
      isSame ? [(write.value, path)] : try read(rest, at: key, path)
    }
  }

  private func readBase(
    _ map: UnfoldedMap, at key: UnfoldedValue, _ path: UnfoldedPath
  ) throws -> [UnfoldedOutcome] {
    let known = path.mapReads[map.base] ?? []
    if !containsArray(key) {
      for read in known where !containsArray(read.key) {
        if case .bool(true) = try compare(key, read.key) { return [(read.value, path)] }
      }
    }
    func combine(
      _ left: UnfoldedMap, _ right: UnfoldedMap,
      _ join: (UnfoldedValue, UnfoldedValue) throws -> UnfoldedValue
    ) throws -> [UnfoldedOutcome] {
      try read(left, at: key, path).flatMap { first, path in
        try read(right, at: key, path).map { (try join(first, $0), $1) }
      }
    }
    let made: [UnfoldedOutcome]
    switch mapBases[map.base] {
    case .empty: return [(map.isSet ? .bool(false) : none, path)]
    case .any(let name, _, let value):
      if let value {
        made = try makeAny("\(name)_value", of: value, path)
      } else {
        let name = fresh("\(name)_has")
        var path = path
        path.steps.append(.any(name, set: "BOOLEAN"))
        made = [(.truth(name, isNegated: false), path)]
      }
    case .union(let left, let right):
      made = try combine(left, right) { try join([$0, $1], isAnd: false) }
    case .intersection(let left, let right):
      made = try combine(left, right) { try join([$0, $1], isAnd: true) }
    case .difference(let left, let right):
      made = try combine(left, right) { first, second in
        guard let other = negate(second) else { throw refuseMap() }
        return try join([first, other], isAnd: true)
      }
    case .keys(let source):
      made = try read(source, at: key, path).map { (try isPresent($0, source), $1) }
    }
    return try made.flatMap { value, path -> [UnfoldedOutcome] in
      var path = path
      // The same key always has the same value.
      for read in known {
        guard !containsArray(value), !containsArray(read.value), !containsArray(key),
          !containsArray(read.key)
        else { continue }
        let isSame = try join(
          [
            negate(try compare(key, read.key)) ?? .bool(true), try compare(value, read.value),
          ], isAnd: false)
        if case .bool(true) = isSame { continue }
        path.steps.append(.assume(try text(isSame)))
      }
      path.mapReads[map.base, default: []].append((key, value))
      var paths = [path]
      for fact in path.mapFacts where fact.map.base == map.base {
        paths = try paths.flatMap { try apply(fact, at: key, value, $0) }
      }
      return paths.map { (value, $0) }
    }
  }

  // MARK: Facts about each element

  /// Uses what is known about every element for one key of the base.
  private func apply(
    _ fact: UnfoldedMapFact, at key: UnfoldedValue, _ value: UnfoldedValue, _ path: UnfoldedPath
  ) throws -> [UnfoldedPath] {
    var paths = [path]
    var open: [UnfoldedPath] = []
    // A key that was written later has another value in the map of the fact.
    for write in fact.map.writes {
      var next: [UnfoldedPath] = []
      for path in paths {
        for (isSame, path) in try evaluateEquality(key, write.key, path) {
          if isSame { open.append(path) } else { next.append(path) }
        }
      }
      paths = next
    }
    return try open + paths.flatMap { try hold(fact, key, value, $0) }
  }

  /// The paths on which the fact holds for a key with this value.
  private func hold(
    _ fact: UnfoldedMapFact, _ key: UnfoldedValue, _ value: UnfoldedValue, _ path: UnfoldedPath
  ) throws -> [UnfoldedPath] {
    try split((try isPresent(value, fact.map), path)).flatMap { isPresent, path -> [UnfoldedPath] in
      guard isPresent else { return [path] }
      guard let test = fact.test else { return [] }
      return try check(fact, key, value, path).filter { $0.0 == test.answer }.map(\.1)
    }
  }

  private func check(
    _ fact: UnfoldedMapFact, _ key: UnfoldedValue, _ value: UnfoldedValue, _ path: UnfoldedPath
  ) throws -> [(Bool, UnfoldedPath)] {
    guard let test = fact.test else { return [(true, path)] }
    var item = key
    if fact.items != .keys {
      guard case .record(let fields) = value,
        let inside = fields.first(where: { $0.name == "v" })?.value
      else { throw refuseMap() }
      item = fact.items == .values ? inside : .tuple([key, inside])
    }
    var values = test.values
    values[test.name] = item
    return try evaluate(test.body, values, path).flatMap(split)
  }

  /// Both answers to whether a fact holds: for every element, or not for some element.
  private func decide(
    _ fact: UnfoldedMapFact, _ path: UnfoldedPath
  ) throws -> [(Bool, UnfoldedPath)] {
    if case .keys(let source) = mapBases[fact.map.base], fact.map.writes.isEmpty {
      return try decide(UnfoldedMapFact(map: source, items: .keys, test: fact.test), path)
    }
    var every = path
    every.mapFacts.append(fact)
    var paths = [every]
    for read in path.mapReads[fact.map.base] ?? [] {
      paths = try paths.flatMap { try apply(fact, at: read.key, read.value, $0) }
    }
    for write in fact.map.writes {
      // An overwritten key still has only its last value.
      paths = try paths.flatMap { path in
        try read(fact.map, at: write.key, path).flatMap { try hold(fact, write.key, $0, $1) }
      }
    }
    var found = paths.map { (true, $0) }
    for (key, path) in try makeKey(fact.map, path) {
      for (value, path) in try read(fact.map, at: key, path) {
        for (isPresent, path) in try split((try isPresent(value, fact.map), path)) where isPresent {
          guard let test = fact.test else {
            found.append((false, path))
            continue
          }
          for (answer, path) in try check(fact, key, value, path) where answer != test.answer {
            found.append((false, path))
          }
        }
      }
    }
    return found
  }

  /// Any key that the map can have. One of the written keys or one of its base.
  private func makeKey(_ map: UnfoldedMap, _ path: UnfoldedPath) throws -> [UnfoldedOutcome] {
    let written = map.writes.map { (value: $0.key, path: path) }
    switch mapBases[map.base] {
    case .empty: return written
    case .any(let name, let key, _): return try written + makeAny("\(name)_key", of: key, path)
    case .keys(let source), .difference(let source, _), .intersection(let source, _):
      return try written + makeKey(source, path)
    case .union(let left, let right):
      return try written + makeKey(left, path) + makeKey(right, path)
    }
  }

  // MARK: Operators

  /// The value of an operator on sets and dictionaries, or nil for another operator.
  func evaluateMap(
    _ name: String, _ items: [UnfoldedValue], _ path: UnfoldedPath
  ) throws -> [UnfoldedOutcome]? {
    func map(_ index: Int) throws -> UnfoldedMap {
      guard items.indices.contains(index), case .map(let map) = items[index] else {
        throw refuseMap()
      }
      return map
    }
    switch name {
    case "SilIsRead": return [(.bool(true), path)]
    case "SilToSetOf": return [(items[0], path)]
    case "SilPlaces": return [(items[0], path)]
    case "SilPairs": return [(.record([("silPairs", .map(try map(0)))]), path)]
    case "SilToSet", "SilDictFromPairs", "SilHasDupKey":
      let array = try makeArray(items[0])
      guard let count = number(try count(array)), count <= 16 else { throw refuseMap() }
      var known: [([UnfoldedValue], UnfoldedPath)] = [([], path)]
      for index in 0..<max(count, 0) {
        known = try known.flatMap { items, path in
          try read(array, at: try add(array.start, integer(index)), path).map {
            (items + [$0], $1)
          }
        }
      }
      return try known.flatMap { items, path -> [UnfoldedOutcome] in
        if name == "SilToSet" {
          var made = makeMap(.empty, isSet: true)
          made.writes = items.map { ($0, .bool(true)) }
          return [(.map(made), path)]
        }
        let pairs = try items.map { item -> (UnfoldedValue, UnfoldedValue) in
          guard case .tuple(let parts) = item, parts.count == 2 else { throw refuseMap() }
          return (parts[0], parts[1])
        }
        if name == "SilDictFromPairs" {
          var made = makeMap(.empty, isSet: false)
          made.writes = pairs.map { ($0, some($1)) }
          return [(.map(made), path)]
        }
        var open = [path]
        var found: [UnfoldedOutcome] = []
        for (index, pair) in pairs.enumerated() {
          for other in pairs.dropFirst(index + 1) {
            var next: [UnfoldedPath] = []
            for path in open {
              for (isSame, path) in try evaluateEquality(pair.0, other.0, path) {
                if isSame { found.append((.bool(true), path)) } else { next.append(path) }
              }
            }
            open = next
          }
        }
        return found + open.map { (UnfoldedValue.bool(false), $0) }
      }
    case "SilDictSet":
      var made = try map(0)
      made.writes.append((items[1], some(items[2])))
      return [(.map(made), path)]
    case "SilDictRemove":
      var made = try map(0)
      made.writes.append((items[1], none))
      return [(.map(made), path)]
    case "\\cup", "\\union":
      let (left, right) = (try map(0), try map(1))
      if case .empty = mapBases[right.base] {
        var made = left
        made.writes += right.writes
        return [(.map(made), path)]
      }
      return [(.map(makeMap(.union(left, right), isSet: true)), path)]
    case "\\cap", "\\intersect":
      return [(.map(makeMap(.intersection(try map(0), try map(1)), isSet: true)), path)]
    case "\\":
      let (left, right) = (try map(0), try map(1))
      if case .empty = mapBases[right.base] {
        var made = left
        made.writes += right.writes.map { ($0.key, .bool(false)) }
        return [(.map(made), path)]
      }
      return [(.map(makeMap(.difference(left, right), isSet: true)), path)]
    case "DOMAIN":
      return [(.map(makeMap(.keys(try map(0)), isSet: true)), path)]
    case "Cardinality":
      _ = try map(0)
      let name = fresh("size")
      var path = path
      path.steps.append(.any(name, set: "Int"))
      path.steps.append(.assume("(0 <= \(name))"))
      return [(.atom(name, isInteger: true), path)]
    default: return nil
    }
  }

  /// `TRUE \in {test : item \in map}` and `FALSE \notin {test : item \in map}`, which is how a call
  /// of a closure for each element of an unordered collection is written.
  func evaluateMembership(
    _ expression: Expression, _ values: [String: UnfoldedValue], _ path: UnfoldedPath
  ) throws -> [UnfoldedOutcome] {
    let isIn = expression.operatorName == "\\in"
    let set = expression.args[1]
    if set.kind == .setMap {
      guard let answer = expression.args[0].name, ["TRUE", "FALSE"].contains(answer),
        isIn == (answer == "TRUE"), set.bounds.count == 1, let name = set.bounds[0].pattern.name,
        let body = set.expression
      else { throw refuseMap() }
      return try evaluate(set.bounds[0].set, values, path).flatMap { items, path in
        let map: UnfoldedMap
        let kind: UnfoldedMapFact.Items
        switch items {
        case .map(let found): (map, kind) = (found, found.isSet ? .keys : .values)
        case .record(let fields):
          guard fields.map(\.name) == ["silPairs"], case .map(let found) = fields[0].value else {
            throw refuseMap()
          }
          (map, kind) = (found, .pairs)
        default: throw refuseMap()
        }
        let fact = UnfoldedMapFact(map: map, items: kind, test: (body, name, values, !isIn))
        // Every element passes, or for `\in`, every element fails.
        return try decide(fact, path).map { (UnfoldedValue.bool($0 != isIn), $1) }
      }
    }
    return try evaluate(expression.args[0], values, path).flatMap { item, path in
      try evaluate(set, values, path).flatMap { found, path -> [UnfoldedOutcome] in
        guard case .map(let map) = found, map.isSet else { throw refuseMap() }
        return try read(map, at: item, path).map { value, path in
          guard let made = isIn ? value : negate(value) else { throw refuseMap() }
          return (made, path)
        }
      }
    }
  }

  func compareMaps(
    _ left: UnfoldedValue, _ right: UnfoldedValue, _ path: UnfoldedPath
  ) throws -> [(Bool, UnfoldedPath)] {
    guard case .map(let first) = left, case .map(let second) = right, first.isSet == second.isSet
    else { throw refuseMap() }
    if try isSameMap(first, second) { return [(true, path)] }
    for (map, other) in [(first, second), (second, first)] {
      if case .empty = mapBases[other.base], other.writes.isEmpty {
        return try decide(UnfoldedMapFact(map: map, items: .keys, test: nil), path)
      }
    }
    // Nothing is concluded from equal maps. When they aren't equal, some key differs.
    let keys = try makeKey(first, path) + makeKey(second, path)
    return try [(true, path)]
      + keys.flatMap { key, path in
        try read(first, at: key, path).flatMap { value, path in
          try read(second, at: key, path).flatMap { other, path in
            try evaluateEquality(value, other, path).filter { !$0.0 }
          }
        }
      }
  }

  /// Whether both are written in the same way over the same base.
  func isSameMap(_ left: UnfoldedMap, _ right: UnfoldedMap) throws -> Bool {
    guard left.base == right.base, left.writes.count == right.writes.count else { return false }
    return try zip(left.writes, right.writes).allSatisfy {
      try isIdentical($0.key, $1.key) && isIdentical($0.value, $1.value)
    }
  }

  /// Any set or dictionary with keys and values of the same kinds.
  func forgetMap(_ map: UnfoldedMap) throws -> UnfoldedMap {
    var source = map
    while true {
      switch mapBases[source.base] {
      case .any(let name, let key, let value):
        return makeMap(.any(name: name, key: key, value: value), isSet: map.isSet)
      case .union(let left, _), .intersection(let left, _), .difference(let left, _): source = left
      case .empty, .keys:
        throw SilError(
          description: "a set or dictionary that starts empty can't be followed in a loop yet")
      }
    }
  }
}
