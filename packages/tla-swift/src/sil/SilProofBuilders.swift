/// A loop that adds one element to an array in each turn, and that counts its turns. The element at
/// a position is the one that the turn of that number added.
final class UnfoldedLoopBuilder {
  let definition: Definition
  let entry: [String: UnfoldedValue]
  let changed: Set<String>
  let unbounded: Set<String>
  let forms: [String: [UnfoldedValue]]
  /// The array, and a number that grows by one in each turn.
  let place: String
  let counter: String
  let first: UnfoldedValue
  /// An element that some turn adds, for its kind.
  let sample: UnfoldedValue

  init(
    definition: Definition, entry: [String: UnfoldedValue], changed: Set<String>,
    unbounded: Set<String>, forms: [String: [UnfoldedValue]], place: String, counter: String,
    first: UnfoldedValue, sample: UnfoldedValue
  ) {
    (self.definition, self.entry, self.changed) = (definition, entry, changed)
    (self.unbounded, self.forms, self.place) = (unbounded, forms, place)
    (self.counter, self.first, self.sample) = (counter, first, sample)
  }
}

extension SilProofUnfolder {
  /// The arrays that every turn of a loop adds one element to. `pairs` are the values around a turn
  /// that starts with any values, so what holds for them holds for every turn.
  func findBuilders(
    _ definition: Definition, _ entry: Values, _ pairs: [(start: Values, end: Values)],
    _ changed: Set<String>, _ unbounded: Set<String>, _ forms: [String: [UnfoldedValue]]
  ) throws -> [UnfoldedLoopBuilder] {
    var counters: Set<String>?
    var grown: [String: UnfoldedValue]?
    for pair in pairs {
      var counting: Set<String> = []
      var growing: [String: UnfoldedValue] = [:]
      func visit(_ place: String, _ before: UnfoldedValue, _ after: UnfoldedValue) throws {
        switch (before, after) {
        case (.atom(_, true), .atom(_, true)):
          if number(try subtract(after, before)) == 1 { counting.insert(place) }
        case (.record(let fields), .record(let others)):
          for field in fields {
            guard let other = others.first(where: { $0.name == field.name }) else { continue }
            try visit("\(place).\(field.name)", field.value, other.value)
          }
        case (.tuple, .tuple), (.tuple, .array), (.array, .array):
          let (array, other) = (try makeArray(before), try makeArray(after))
          if other.base == array.base, other.writes.isEmpty, array.writes.isEmpty,
            number(try subtract(other.start, array.start)) == 1
          {
            counting.insert("\(place).start")
          }
          if let added = try addedElement(array, other) { growing[place] = added }
        default: return
        }
      }
      for name in definition.params.map(\.name) {
        if let before = pair.start[name], let after = pair.end[name] {
          try visit(name, before, after)
        }
      }
      counters = counters?.intersection(counting) ?? counting
      grown = grown?.filter { growing[$0.key] != nil } ?? growing
    }
    guard let counter = counters?.min(), let first = find(counter, in: entry) else { return [] }
    return (grown ?? [:]).sorted { $0.key < $1.key }.map { place, sample in
      UnfoldedLoopBuilder(
        definition: definition, entry: entry, changed: changed, unbounded: unbounded, forms: forms,
        place: place, counter: counter, first: first, sample: sample)
    }
  }

  /// The one element that `after` has at its end and `before` doesn't.
  private func addedElement(
    _ before: UnfoldedArray, _ after: UnfoldedArray
  ) throws -> UnfoldedValue? {
    guard after.writes.count == before.writes.count + 1, let write = after.writes.last else {
      return nil
    }
    // Two literals have bases of their own.
    if case .empty = bases[before.base], case .empty = bases[after.base],
      number(try count(before)) == 0, number(try count(after)) == 1
    {
      return write.value
    }
    var rest = after
    rest.writes.removeLast()
    rest.end = before.end
    guard try isSameArray(before, rest), number(try subtract(after.end, before.end)) == 1,
      case .bool(true) = try compare(write.position, before.end)
    else { return nil }
    return write.value
  }

  /// The arrays as they are at the start of a turn: what they started with, and then one element
  /// for each turn so far.
  func build(
    _ builders: [UnfoldedLoopBuilder], _ start: Values, _ path: UnfoldedPath
  ) throws -> (Values, UnfoldedPath) {
    var (start, path) = (start, path)
    for builder in builders {
      guard let now = find(builder.counter, in: start),
        let given = find(builder.place, in: builder.entry)
      else { throw refuseArray() }
      let turns = try subtract(now, builder.first)
      path.steps.append(.assume(try text(combine("<=", [zero(), turns]) ?? .bool(true))))
      let added = UnfoldedArray(
        base: addBase(.built(builder, count: turns)), start: zero(), end: turns)
      let before = try makeArray(given)
      let made =
        try number(count(before)) == 0
        ? added
        : UnfoldedArray(
          base: addBase(.joined(before, added)), start: zero(), end: add(count(before), turns))
      start = replace(builder.place, in: start, with: .array(made))
    }
    return (start, path)
  }

  /// What the turn of a number adds.
  func readTurn(
    _ builder: UnfoldedLoopBuilder, _ number: UnfoldedValue, _ path: UnfoldedPath
  ) throws -> [UnfoldedOutcome] {
    let name = builder.definition.name
    // What the turn must keep was proved when the loop itself was followed.
    let known = required
    let isInside = building.contains(name)
    building.insert(name)
    defer {
      required = known
      if !isInside { building.remove(name) }
    }
    let at = [builder.counter: try add(builder.first, number)]
    var found: [UnfoldedOutcome] = []
    for (start, next) in try forget(
      builder.entry, builder.definition, builder.changed, builder.unbounded, builder.forms, path,
      known: at)
    {
      // Every turn starts with what the loop keeps.
      let held = try evaluateTurn(name, start, next).flatMap(split).filter(\.0).map(\.1)
      for outcome in try held.flatMap({ try evaluate(builder.definition.body, start, $0) }) {
        guard let end = outcome.path.ended, end.loop == name else { continue }
        guard let array = find(builder.place, in: end.values),
          let write = try makeArray(array).writes.last
        else { throw refuseArray() }
        var path = outcome.path
        path.ended = nil
        found.append((write.value, path))
      }
    }
    return found
  }

  /// The part of the values at a place, such as `c6.at` or `c8.start`.
  private func find(_ place: String, in values: Values) -> UnfoldedValue? {
    func visit(_ name: String, _ value: UnfoldedValue) -> UnfoldedValue? {
      if name == place { return value }
      guard place.hasPrefix(name + ".") else { return nil }
      switch value {
      case .record(let fields):
        return fields.lazy.compactMap { visit("\(name).\($0.name)", $0.value) }.first
      case .array(let array): return place == "\(name).start" ? array.start : nil
      default: return nil
      }
    }
    return values.lazy.compactMap { visit($0.key, $0.value) }.first
  }

  private func replace(
    _ place: String, in values: Values, with made: UnfoldedValue
  ) -> Values {
    func visit(_ name: String, _ value: UnfoldedValue) -> UnfoldedValue {
      if name == place { return made }
      guard place.hasPrefix(name + "."), case .record(let fields) = value else { return value }
      return .record(fields.map { ($0.name, visit("\(name).\($0.name)", $0.value)) })
    }
    return Dictionary(uniqueKeysWithValues: values.map { ($0.key, visit($0.key, $0.value)) })
  }
}
