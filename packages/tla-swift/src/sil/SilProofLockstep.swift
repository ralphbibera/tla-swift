/// What the turns of a loop change: the places, and the forms that a value can have there.
struct UnfoldedLoopShape {
  var changed: Set<String> = []
  var unbounded: Set<String> = []
  var forms: [String: [UnfoldedValue]] = [:]
  var moves: [String: Int?] = [:]
}

/// A loop that the first function ran to its end.
struct UnfoldedLoopRun {
  let definition: Definition
  let shape: UnfoldedLoopShape
  let entry: [String: UnfoldedValue]
  /// The values at the start of the last turn.
  let last: [String: UnfoldedValue]
}

/// The proof that two functions do the same, turn by turn: when one starts its next turn, so does
/// the other, and what relates their values still does. What relates them is guessed, and each
/// guess that the prover refuses is dropped before the next try.
final class SilLockstep {
  /// The operators that each loop goes through, by the one that starts a turn.
  let loops: [String: Set<String>]
  let isSecond: (String) -> Bool
  var dropped: Set<String> = []
  /// How many calls of `map` and `filter` in a row leave their work to the loop that comes next.
  let mostFused: Int
  fileprivate var chains: [ArraySlice<(step: UnfoldedElementStep, isFilter: Bool)>] = []
  fileprivate(set) var guesses: [(key: String, formula: String)] = []
  fileprivate var active: Set<String> = []
  fileprivate var isScouting = false
  /// The loop of which only single turns are followed, so that code after it doesn't count.
  fileprivate var single: String?
  /// By how much each turn moves each number, where nil isn't always the same.
  fileprivate var moves: [String: [String: Int?]] = [:]

  init(
    loops: [String: Set<String>], mostFused: Int, isSecond: @escaping (String) -> Bool
  ) {
    self.mostFused = mostFused
    self.loops = loops
    self.isSecond = isSecond
  }

  func start() {
    (guesses, moves, active, isScouting, single) = ([], [:], [], false, nil)
    chains = []
  }

  /// A number that moves one way in every turn reaches the end of `Int`, where the call stops.
  func requireEnds() throws {
    for (name, places) in moves.sorted(by: { $0.key < $1.key })
    where !places.values.contains(where: { $0 != nil && $0 != 0 }) {
      let function = name.drop { $0 != "_" }.dropFirst().prefix { $0 != "_" }
      throw SilError(description: "it can't tell whether a loop in \(function) ends")
    }
  }

  fileprivate func isAfter(_ name: String) -> Bool {
    guard let single, let mark = single.range(of: "_bb", options: .backwards),
      let own = name.range(of: "_bb", options: .backwards), let turn = loops[single]
    else { return false }
    return single[..<mark.lowerBound] == name[..<own.lowerBound] && !turn.contains(name)
  }
}

extension SilProofUnfolder {
  private typealias Leaf = (place: String, value: UnfoldedValue)

  func runCompared(
    _ definition: Definition, _ given: Values, _ path: UnfoldedPath, _ lockstep: SilLockstep
  ) throws -> [Outcome] {
    let name = definition.name
    var ended = path
    if lockstep.active.contains(name) {
      ended.ended = (name, given)
      return [(.missing, ended)]
    }
    if lockstep.isAfter(name) {
      ended.ended = ("", [:])
      return [(.missing, ended)]
    }
    var given = given
    if lockstep.mostFused > 0, Self.isElementLoop(name),
      case .array(let items)? = given["silItems"]
    {
      let (source, steps) = try findSource(items)
      if steps.count < lockstep.mostFused, let made = try runBuilder(definition, given, path) {
        return made
      }
      if !steps.isEmpty, let at = given["silAt"], number(at) == 1 {
        lockstep.chains.append(steps[...])
        given["silItems"] = .array(source)
        given["silChain"] = integer(lockstep.chains.count - 1)
      }
    }
    let shape = try findShape(definition, given, path, lockstep)
    if lockstep.isScouting {
      return try forget(
        given, definition, shape.changed, shape.unbounded, shape.forms, path
      ).flatMap {
        try follow(definition, $0, $1, lockstep).filter { $0.path.ended?.loop != name }
      }
    }
    if lockstep.isSecond(name), path.pairedRuns < path.loopRuns.count {
      return try runSecond(definition, given, shape, path, lockstep)
    }
    return try runAlone(definition, given, shape, path, lockstep)
  }

  /// One turn, and everything after the loop on the paths that leave it.
  private func follow(
    _ definition: Definition, _ start: Values, _ path: UnfoldedPath, _ lockstep: SilLockstep
  ) throws -> [Outcome] {
    lockstep.active.insert(definition.name)
    defer { lockstep.active.remove(definition.name) }
    guard let chain = start["silChain"], let index = number(chain), let at = start["silAt"],
      case .array(let source)? = start["silItems"]
    else { return try evaluate(definition.body, start, path) }
    func turn(_ item: UnfoldedValue?, _ path: UnfoldedPath) throws -> [Outcome] {
      var one = start
      one["silChain"] = nil
      one["silAt"] = integer(1)
      one["silItems"] = .tuple(item.map { [$0] } ?? [])
      return try evaluate(definition.body, one, path).map { value, path in
        guard let end = path.ended, end.loop == definition.name else { return (value, path) }
        return (value, try finish(end.values, path))
      }
    }
    func finish(_ values: Values, _ path: UnfoldedPath) throws -> UnfoldedPath {
      var (values, path) = (values, path)
      values["silChain"] = chain
      values["silAt"] = try add(at, integer(1))
      values["silItems"] = .array(source)
      path.ended = (definition.name, values)
      return path
    }
    guard let isOver = try combine(">", [at, try count(source)]) else { throw refuseArray() }
    return try split((isOver, path)).flatMap { isOver, path -> [Outcome] in
      if isOver { return try turn(nil, path) }
      let position = try add(source.start, try subtract(at, integer(1)))
      return try read(source, at: position, path).flatMap { value, path in
        try apply(lockstep.chains[index], to: value, path).flatMap { item, path -> [Outcome] in
          if let item { return try turn(item, path) }
          return [(.missing, try finish(start, path))]
        }
      }
    }
  }

  private func findShape(
    _ definition: Definition, _ given: Values, _ path: UnfoldedPath, _ lockstep: SilLockstep
  ) throws -> UnfoldedLoopShape {
    let wasScouting = lockstep.isScouting
    lockstep.isScouting = true
    defer { lockstep.isScouting = wasScouting }
    var shape = UnfoldedLoopShape()
    while true {
      let count = shape.unbounded.count + shape.forms.values.map(\.count).reduce(0, +)
      shape.changed = []
      var turns: [(start: Values, end: Values)] = []
      for (start, next) in try forget(given, definition, nil, shape.unbounded, shape.forms, path) {
        for outcome in try follow(definition, start, next, lockstep) {
          guard let end = outcome.path.ended, end.loop == definition.name else { continue }
          turns.append((start, end.values))
          for parameter in definition.params.map(\.name) {
            guard let before = start[parameter], let after = end.values[parameter] else { continue }
            try compareTurn(
              parameter, before, after, &shape.changed, &shape.unbounded, &shape.forms)
          }
        }
      }
      if count == shape.unbounded.count + shape.forms.values.map(\.count).reduce(0, +) {
        for turn in turns {
          try noteMoves(definition, turn.start, turn.end, shape, &shape.moves)
        }
        return shape
      }
    }
  }

  /// A loop that has no partner. It must end, and the facts about its numbers must hold in it.
  private func runAlone(
    _ definition: Definition, _ given: Values, _ shape: UnfoldedLoopShape, _ path: UnfoldedPath,
    _ lockstep: SilLockstep
  ) throws -> [Outcome] {
    let name = definition.name
    try guessFacts(definition, given, shape, path, lockstep)
    var found: [Outcome] = []
    for (start, next) in try forget(
      given, definition, shape.changed, shape.unbounded, shape.forms, path)
    {
      var next = next
      try assumeFacts(definition, start, shape, &next, lockstep)
      if !lockstep.isSecond(name) {
        next.loopRuns.append(
          UnfoldedLoopRun(definition: definition, shape: shape, entry: given, last: start))
      }
      for outcome in try follow(definition, start, next, lockstep) {
        guard let end = outcome.path.ended, end.loop == name else {
          found.append(outcome)
          continue
        }
        var path = outcome.path
        path.ended = nil
        try requireTurn(definition, given, end.values, shape, path, lockstep)
        try noteMoves(definition, start, end.values, shape, &lockstep.moves[name, default: [:]])
      }
    }
    return found
  }

  /// The loop of the second function that keeps step with one of the first.
  private func runSecond(
    _ definition: Definition, _ given: Values, _ shape: UnfoldedLoopShape, _ path: UnfoldedPath,
    _ lockstep: SilLockstep
  ) throws -> [Outcome] {
    let name = definition.name
    let run = path.loopRuns[path.pairedRuns]
    let first = run.definition.name
    let pairs = try choosePairs(definition, given, shape, run, path, lockstep)
    try guessFacts(definition, given, shape, path, lockstep)

    func relate(_ values: Values, _ path: UnfoldedPath) throws -> [(Values, UnfoldedPath)] {
      let leaves = Dictionary(
        findLeaves(run.definition, values, run.shape).map { ($0.place, $0.value) }
      ) { $1 }
      var known: [String: UnfoldedValue] = [:]
      for pair in pairs {
        guard let value = leaves[pair.first] else { throw refuseArray() }
        known[pair.second] = try apply(pair.change, to: value)
      }
      return try forget(
        given, definition, shape.changed, shape.unbounded, shape.forms, path, known: known
      ).map { start, path in
        var path = path
        try assumeFacts(definition, start, shape, &path, lockstep)
        return (start, path)
      }
    }

    // Any turn of both.
    var turn = path
    (turn.loopRuns, turn.pairedRuns) = ([], 0)
    let outer = lockstep.single
    for (start, next) in try forget(
      run.entry, run.definition, run.shape.changed, run.shape.unbounded, run.shape.forms, turn)
    {
      var next = next
      try assumeFacts(run.definition, start, run.shape, &next, lockstep)
      lockstep.single = first
      let ends = try follow(run.definition, start, next, lockstep)
      lockstep.single = name
      for end in ends {
        var path = end.path
        let own = path.ended?.loop == first ? path.ended?.values : nil
        path.ended = nil
        for (start, path) in try relate(start, path) {
          for other in try follow(definition, start, path, lockstep) {
            let isNext = other.path.ended?.loop == name
            guard isNext == (own != nil) else {
              required.append(other.path.formula(ending: "FALSE"))
              continue
            }
            guard let own, let values = other.path.ended?.values else { continue }
            var path = other.path
            path.ended = nil
            try requirePairs(pairs, run, own, definition, values, shape, path, lockstep)
            try requireTurn(definition, given, values, shape, path, lockstep)
          }
        }
      }
    }
    lockstep.single = outer

    var last = path
    last.pairedRuns += 1
    return try relate(run.last, last).flatMap { start, path in
      try follow(definition, start, path, lockstep).filter { $0.path.ended?.loop != name }
    }
  }

  // MARK: What relates the loops

  private typealias Pair = (first: String, second: String, change: Change, key: String)

  /// How a value of the second loop follows from one of the first.
  private enum Change {
    case none
    case add(UnfoldedValue)
    case negate
  }

  /// For each value that the second loop changes, one that the first loop changes in the same way.
  private func choosePairs(
    _ definition: Definition, _ given: Values, _ shape: UnfoldedLoopShape, _ run: UnfoldedLoopRun,
    _ path: UnfoldedPath, _ lockstep: SilLockstep
  ) throws -> [Pair] {
    let others = findLeaves(run.definition, run.entry, run.shape)
    var pairs: [Pair] = []
    for (index, leaf) in findLeaves(definition, given, shape).enumerated() {
      let nearest = try others.enumerated().filter {
        Self.kind($0.element.value) == Self.kind(leaf.value)
          && run.shape.moves[$0.element.place] == shape.moves[leaf.place]
      }.map { place, other in
        (
          other: other, change: try findChange(other.value, leaf.value),
          distance: abs(place - index)
        )
      }.enumerated().sorted {
        func rank(_ item: Change?) -> Int { if case .some(.none) = item { 0 } else { 1 } }
        return (rank($0.element.change), $0.element.distance, $0.offset)
          < (rank($1.element.change), $1.element.distance, $1.offset)
      }.map(\.element)
      for (other, change, _) in nearest {
        let key = "\(run.definition.name) \(other.place) \(definition.name) \(leaf.place)"
        if lockstep.dropped.contains(key) { continue }
        if let change {
          pairs.append((other.place, leaf.place, change, key))
          break
        }
        if try requireEqual(other.value, leaf.value, path, key, lockstep) {
          pairs.append((other.place, leaf.place, .none, key))
          break
        }
        lockstep.dropped.insert(key)
      }
    }
    return pairs
  }

  /// How the values that two loops start with relate, or nil when only the prover can tell.
  private func findChange(_ first: UnfoldedValue, _ second: UnfoldedValue) throws -> Change? {
    switch (first, second) {
    case (.atom(_, true), .atom(_, true)):
      let offset = try subtract(second, first)
      return number(offset).map { $0 == 0 ? Change.none : .add(offset) }
    case (.bool(let one), .bool(let other)): return one == other ? Change.none : .negate
    default: return nil
    }
  }

  private func apply(_ change: Change, to value: UnfoldedValue) throws -> UnfoldedValue {
    switch change {
    case .none: return value
    case .add(let offset): return try add(value, offset)
    case .negate:
      guard let made = negate(value) else { throw refuseArray() }
      return made
    }
  }

  private func requirePairs(
    _ pairs: [Pair], _ run: UnfoldedLoopRun, _ values: Values, _ definition: Definition,
    _ others: Values, _ shape: UnfoldedLoopShape, _ path: UnfoldedPath, _ lockstep: SilLockstep
  ) throws {
    let first = Dictionary(
      findLeaves(run.definition, values, run.shape).map { ($0.place, $0.value) }
    ) { $1 }
    let second = Dictionary(
      findLeaves(definition, others, shape).map { ($0.place, $0.value) }
    ) { $1 }
    for pair in pairs {
      guard let value = first[pair.first], let other = second[pair.second] else {
        throw refuseArray()
      }
      _ = try requireEqual(apply(pair.change, to: value), other, path, pair.key, lockstep)
    }
  }

  /// Adds what a guess needs in order to hold here. False when it can't hold on any path, and
  /// then the prover gets a formula that is false too.
  private func requireEqual(
    _ left: UnfoldedValue, _ right: UnfoldedValue, _ path: UnfoldedPath, _ key: String,
    _ lockstep: SilLockstep
  ) throws -> Bool {
    guard Self.kind(left) == Self.kind(right) else {
      lockstep.guesses.append((key, path.formula(ending: "FALSE")))
      return true
    }
    let outcomes: [(Bool, UnfoldedPath)]
    if Self.isArray(left), Self.isArray(right) || containsArray(left) || containsArray(right) {
      outcomes = try evaluateEquality(left, right, path)
    } else {
      let isSame = try compare(left, right)
      if case .bool(let isSame) = isSame {
        outcomes = [(isSame, path)]
      } else {
        lockstep.guesses.append((key, path.formula(ending: try text(isSame))))
        return true
      }
    }
    for (isSame, path) in outcomes where !isSame {
      lockstep.guesses.append((key, path.formula(ending: "FALSE")))
    }
    return outcomes.contains(where: \.0)
  }

  private enum Kind { case integer, name, truth, record, array, map, missing }

  private static func isArray(_ value: UnfoldedValue) -> Bool { kind(value) == .array }

  private static func kind(_ value: UnfoldedValue) -> Kind {
    switch value {
    case .bool, .truth: return .truth
    case .atom(_, let isInteger): return isInteger ? .integer : .name
    case .record: return .record
    case .tuple, .array: return .array
    case .map: return .map
    case .missing: return .missing
    }
  }

  /// The values that a turn changes, each as large as the part whose form can change.
  private func findLeaves(
    _ definition: Definition, _ values: Values, _ shape: UnfoldedLoopShape, isChanged: Bool = true
  ) -> [(place: String, value: UnfoldedValue)] {
    var found: [Leaf] = []
    func visit(_ place: String, _ value: UnfoldedValue) {
      if shape.changed.contains(place) || shape.forms[place]?.isEmpty == false {
        if isChanged { found.append((place, value)) }
        return
      }
      switch value {
      case .record(let fields):
        for field in fields { visit("\(place).\(field.name)", field.value) }
      case .tuple(let parts):
        for (index, part) in parts.enumerated() { visit("\(place).\(index)", part) }
      case .array(let array):
        for (end, value) in [("start", array.start), ("end", array.end)]
        where shape.changed.contains("\(place).\(end)") == isChanged {
          found.append(("\(place).\(end)", value))
        }
      default: if !isChanged { found.append((place, value)) }
      }
    }
    for parameter in definition.params.map(\.name) {
      if let value = values[parameter] { visit(parameter, value) }
    }
    return found
  }

  // MARK: Facts about one loop

  private func findFacts(
    _ definition: Definition, _ values: Values, _ shape: UnfoldedLoopShape,
    _ lockstep: SilLockstep
  ) throws -> [(key: String, fact: UnfoldedValue)] {
    let limits = findLeaves(definition, values, shape, isChanged: false).filter {
      Self.kind($0.value) == .integer && number($0.value) == nil
    }
    var found: [(key: String, fact: UnfoldedValue)] = []
    for leaf in findLeaves(definition, values, shape) {
      if Self.kind(leaf.value) == .truth, let opposite = negate(leaf.value) {
        for (name, fact) in [("true", leaf.value), ("false", opposite)] {
          let key = "\(definition.name) \(leaf.place) \(name)"
          if !lockstep.dropped.contains(key) { found.append((key, fact)) }
        }
      }
      guard Self.kind(leaf.value) == .integer else { continue }
      func add(_ name: String, _ sign: String, _ limit: UnfoldedValue) throws {
        let key = "\(definition.name) \(leaf.place) \(sign) \(name)"
        guard !lockstep.dropped.contains(key),
          let fact = try combine(sign, [leaf.value, limit])
        else { return }
        found.append((key, fact))
      }
      try add("0", ">=", zero())
      try add("limit", ">=", .atom("-(4294967296 * 2147483648)", isInteger: false))
      try add("limit", "<", .atom("4294967296 * 2147483648", isInteger: false))
      for limit in limits { try add(limit.place, "<=", limit.value) }
    }
    return found
  }

  private func guessFacts(
    _ definition: Definition, _ values: Values, _ shape: UnfoldedLoopShape, _ path: UnfoldedPath,
    _ lockstep: SilLockstep
  ) throws {
    for (key, fact) in try findFacts(definition, values, shape, lockstep) {
      if case .bool(true) = fact { continue }
      if case .bool(false) = fact { lockstep.dropped.insert(key) }
      lockstep.guesses.append((key, path.formula(ending: try text(fact))))
    }
  }

  private func assumeFacts(
    _ definition: Definition, _ values: Values, _ shape: UnfoldedLoopShape,
    _ path: inout UnfoldedPath, _ lockstep: SilLockstep
  ) throws {
    for (_, fact) in try findFacts(definition, values, shape, lockstep) {
      if case .bool(true) = fact { continue }
      path.steps.append(.assume(try text(fact)))
    }
  }

  /// What must hold for the values that a turn ends with, because the next turn starts with it.
  private func requireTurn(
    _ definition: Definition, _ entry: Values, _ values: Values, _ shape: UnfoldedLoopShape,
    _ path: UnfoldedPath, _ lockstep: SilLockstep
  ) throws {
    try guessFacts(definition, values, shape, path, lockstep)
    for parameter in definition.params.map(\.name) {
      guard let end = values[parameter] else { continue }
      try requireOrder(entry[parameter], end, path)
    }
  }

  /// Adds how a turn moves each number: by the same amount in every turn, or nil.
  private func noteMoves(
    _ definition: Definition, _ start: Values, _ end: Values, _ shape: UnfoldedLoopShape,
    _ known: inout [String: Int?]
  ) throws {
    let after = Dictionary(
      findLeaves(definition, end, shape).map { ($0.place, $0.value) }
    ) { $1 }
    for leaf in findLeaves(definition, start, shape) where Self.kind(leaf.value) == .integer {
      var change: Int?
      if let value = after[leaf.place], Self.kind(value) == .integer {
        change = number(try subtract(value, leaf.value))
      }
      if let earlier = known[leaf.place], earlier != change { change = nil }
      known[leaf.place] = .some(change)
    }
  }
}
