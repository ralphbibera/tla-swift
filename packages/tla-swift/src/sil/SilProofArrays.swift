/// An array during a call: a stretch of a base that nothing is known about, and what was written
/// over it. Positions count from the start of the base.
struct UnfoldedArray {
  let base: Int
  var start: UnfoldedValue
  var end: UnfoldedValue
  var writes: [(position: UnfoldedValue, value: UnfoldedValue)] = []
}

/// Where the elements of a base come from.
indirect enum UnfoldedBase {
  /// Any values of a set, or any values of the same form as the given one.
  case any(name: String, set: Expression)
  case like(UnfoldedValue)
  /// Only written positions have a value.
  case empty
  case joined(UnfoldedArray, UnfoldedArray)
  /// What a closure makes of each element, and the elements that it keeps.
  case mapped(UnfoldedArray, UnfoldedElementStep)
  case filtered(UnfoldedArray, UnfoldedElementStep, count: UnfoldedValue)
  /// What each turn of a loop adds.
  case built(UnfoldedLoopBuilder, count: UnfoldedValue)
}

/// A call of a closure for one element.
struct UnfoldedElementStep {
  let call: Expression
  /// What the closure returned, in terms of the call.
  let result: Expression
  let values: [String: UnfoldedValue]
  let memory: [(field: String, given: String)]
}

/// What a finished call of `allSatisfy` or `contains(where:)` says about each element.
struct UnfoldedElementFact {
  let array: UnfoldedArray
  let call: Expression
  let values: [String: UnfoldedValue]
  let answer: Bool
  /// Memory that the closure takes and gives back, which it must leave as it is.
  let memory: [(field: String, given: String)]
}

extension SilProofUnfolder {
  // MARK: Making arrays

  func addBase(_ base: UnfoldedBase) -> Int {
    bases.append(base)
    return bases.count - 1
  }

  func zero() -> UnfoldedValue { .atom("0", isInteger: true) }

  func integer(_ value: Int) -> UnfoldedValue { .atom(silInteger(value), isInteger: true) }

  func add(_ left: UnfoldedValue, _ right: UnfoldedValue) throws -> UnfoldedValue {
    guard let made = try combine("+", [left, right]) else { throw refuseArray() }
    return made
  }

  func subtract(_ left: UnfoldedValue, _ right: UnfoldedValue) throws -> UnfoldedValue {
    guard let made = try combine("-", [left, right]) else { throw refuseArray() }
    return made
  }

  func refuseArray() -> SilError {
    SilError(description: "a proof can't follow this use of an array")
  }

  /// A literal as an array.
  func makeArray(_ value: UnfoldedValue) throws -> UnfoldedArray {
    switch value {
    case .array(let array): return array
    case .tuple(let parts):
      return UnfoldedArray(
        base: addBase(.empty), start: zero(), end: integer(parts.count),
        writes: parts.enumerated().map { (integer($0.offset), $0.element) })
    default: throw refuseArray()
    }
  }

  func count(_ array: UnfoldedArray) throws -> UnfoldedValue {
    try subtract(array.end, array.start)
  }

  // MARK: Reading

  /// The element at a position of the base.
  func read(
    _ array: UnfoldedArray, at position: UnfoldedValue, _ path: UnfoldedPath,
    like sample: UnfoldedValue? = nil
  ) throws -> [UnfoldedOutcome] {
    let sample = sample ?? array.writes.first?.value
    for (index, write) in array.writes.enumerated().reversed() {
      let isSame = try compare(position, write.position)
      if case .bool(let same) = isSame {
        if same { return [(write.value, path)] }
        continue
      }
      var rest = array
      rest.writes = Array(array.writes[..<index])
      return try split((isSame, path)).flatMap { same, path in
        same ? [(write.value, path)] : try read(rest, at: position, path, like: sample)
      }
    }
    if case .empty = bases[array.base], let sample, !containsArray(sample) {
      // No element is here, so nothing may be concluded from its value.
      return try forgetValue(sample, path)
    }
    return try readBase(array.base, at: position, path)
  }

  private func readBase(
    _ base: Int, at position: UnfoldedValue, _ path: UnfoldedPath
  ) throws -> [UnfoldedOutcome] {
    let known = path.reads[base] ?? []
    for read in known {
      if case .bool(true) = try compare(position, read.position) { return [(read.value, path)] }
    }
    let made: [UnfoldedOutcome]
    var outside: [UnfoldedOutcome] = []
    /// The paths inside the array. Outside, nothing is known but the kind of the values.
    func enter(
      _ count: UnfoldedValue, _ samples: (UnfoldedPath) throws -> [UnfoldedOutcome]
    ) throws -> [UnfoldedPath] {
      let conditions = [
        try combine("<=", [zero(), position]) ?? .bool(false),
        try combine("<", [position, count]) ?? .bool(false),
      ]
      return try split((try join(conditions, isAnd: true), path)).compactMap { isInside, path in
        if isInside { return path }
        let sample = try samples(path).first?.value
        if let sample, !containsArray(sample), !hasTag(sample) {
          outside += try forgetValue(sample, path)
        } else {
          outside.append((.missing, path))
        }
        return nil
      }
    }
    switch bases[base] {
    case .mapped(let source, let step):
      func find(_ path: UnfoldedPath) throws -> [UnfoldedOutcome] {
        try read(source, at: try add(source.start, position), path).flatMap {
          try run(step, on: $0, $1).filter { $0.kind == "ret" }.map { ($0.value, $0.path) }
        }
      }
      made = try enter(try count(source), find).flatMap(find)
    case .filtered(let source, let step, let count):
      made = try enter(count) { try read(source, at: source.start, $0) }.flatMap { path in
        try readSome(source, path).flatMap { value, path in
          try run(step, on: value, path).filter { $0.kind == "ret" }.flatMap {
            try split(($0.value, $0.path)).filter(\.0).map { (value, $0.1) }
          }
        }
      }
    case .built(let builder, let count):
      made = try enter(count) { [(builder.sample, $0)] }.flatMap {
        try readTurn(builder, position, $0)
      }
    case .any(let name, let set): made = try makeAny(name, of: set, path)
    case .like(let value): made = try forgetValue(value, path)
    case .empty: return [(.missing, path)]
    case .joined(let left, let right):
      let isLeft = try combine("<", [position, try count(left)])
      guard let isLeft else { throw refuseArray() }
      made = try split((isLeft, path)).flatMap { isLeft, path in
        isLeft
          ? try read(left, at: try add(left.start, position), path)
          : try read(
            right, at: try add(right.start, try subtract(position, try count(left))), path)
      }
    }
    return try outside
      + made.flatMap { value, path -> [UnfoldedOutcome] in
        var path = path
        if case .joined = bases[base] {
        } else {
          // The same position always has the same value.
          for read in known where !containsArray(value) && !containsArray(read.value) {
            let isSame = try join(
              [
                negate(try compare(position, read.position)) ?? .bool(true),
                try compare(value, read.value),
              ], isAnd: false)
            if case .bool(true) = isSame { continue }
            path.steps.append(.assume(try text(isSame)))
          }
        }
        for (own, other) in path.equalArrays.flatMap({ [($0.0, $0.1), ($0.1, $0.0)] })
        where own.base == base {
          for read in path.reads[other.base] ?? [] {
            try match(own, position, value, other, read.position, read.value, &path)
          }
        }
        path.reads[base, default: []].append((position, value))
        var paths = [path]
        for fact in path.elementFacts where fact.array.base == base {
          paths = try paths.flatMap { try apply(fact, at: position, value, $0) }
        }
        return paths.map { (value, $0) }
      }
  }

  /// Equal arrays have equal values at the same distance from their starts.
  private func match(
    _ left: UnfoldedArray, _ position: UnfoldedValue, _ value: UnfoldedValue,
    _ right: UnfoldedArray, _ otherPosition: UnfoldedValue, _ otherValue: UnfoldedValue,
    _ path: inout UnfoldedPath
  ) throws {
    if containsArray(value) || containsArray(otherValue) { return }
    let conditions = [
      try combine("<=", [left.start, position]) ?? .bool(false),
      try combine("<", [position, left.end]) ?? .bool(false),
      try compare(
        try subtract(position, left.start), try subtract(otherPosition, right.start)),
    ]
    guard let isElsewhere = negate(try join(conditions, isAnd: true)) else { return }
    let isSame = try join([isElsewhere, try compare(value, otherValue)], isAnd: false)
    if case .bool(true) = isSame { return }
    path.steps.append(.assume(try text(isSame)))
  }

  // MARK: Facts about each element

  /// Uses what is known about every element of an array for one position of its base.
  private func apply(
    _ fact: UnfoldedElementFact, at position: UnfoldedValue, _ value: UnfoldedValue,
    _ path: UnfoldedPath
  ) throws -> [UnfoldedPath] {
    var conditions = [
      try combine("<=", [fact.array.start, position]) ?? .bool(false),
      try combine("<", [position, fact.array.end]) ?? .bool(false),
    ]
    for write in fact.array.writes {
      conditions.append(negate(try compare(position, write.position)) ?? .bool(false))
    }
    let isInside = try join(conditions, isAnd: true)
    return try split((isInside, path)).flatMap { isInside, path -> [UnfoldedPath] in
      isInside ? try call(fact, on: value, path).filter { $0.end == .answered }.map(\.path) : [path]
    }
  }

  private func hasTag(_ value: UnfoldedValue) -> Bool {
    switch value {
    case .record(let fields):
      return fields.first?.name == "t" || fields.contains { hasTag($0.value) }
    case .tuple, .missing: return true
    default: return false
    }
  }

  enum ElementEnd { case answered, refused, trapped }

  /// The ways in which the closure can end for one element.
  private func call(
    _ fact: UnfoldedElementFact, on value: UnfoldedValue, _ path: UnfoldedPath
  ) throws -> [(end: ElementEnd, path: UnfoldedPath)] {
    var values = fact.values
    values["silItem"] = value
    return try evaluate(fact.call, values, path).flatMap {
      result, path -> [(end: ElementEnd, path: UnfoldedPath)] in
      try requireSameMemory(fact.memory, fact.values, result)
      guard case .record(let fields) = result,
        case .atom(let kind, _)? = fields.first(where: { $0.name == "k" })?.value
      else { throw refuseArray() }
      if kind == "\"throw\"" {
        throw SilError(description: "a closure for each element that throws can't be proved yet")
      }
      guard kind == "\"ret\"", let answer = fields.first(where: { $0.name == "r" })?.value else {
        return [(.trapped, path)]
      }
      return try split((answer, path)).map {
        (end: $0 == fact.answer ? .answered : .refused, path: $1)
      }
    }
  }

  private func requireSameMemory(
    _ memory: [(field: String, given: String)], _ values: [String: UnfoldedValue],
    _ result: UnfoldedValue
  ) throws {
    guard case .record(let fields) = result else { throw refuseArray() }
    for item in memory {
      // A trapped call has no memory.
      guard let after = fields.first(where: { $0.name == item.field })?.value else { continue }
      guard let before = values[item.given], try isIdentical(before, after) else {
        throw SilError(
          description: "a closure for each element that changes state can't be proved yet")
      }
    }
  }

  func isIdentical(_ left: UnfoldedValue, _ right: UnfoldedValue) throws -> Bool {
    switch (left, right) {
    case (.record(let fields), .record(let others)):
      return try fields.map(\.name) == others.map(\.name)
        && zip(fields, others).allSatisfy { try isIdentical($0.value, $1.value) }
    case (.tuple(let parts), .tuple(let others)):
      return try parts.count == others.count
        && zip(parts, others).allSatisfy { try isIdentical($0, $1) }
    case (.array(let array), .array(let other)): return try isSameArray(array, other)
    case (.missing, .missing): return true
    case (.map(let map), .map(let other)): return try isSameMap(map, other)
    default:
      if containsArray(left) || containsArray(right) { return false }
      if case .bool(true) = try compare(left, right) { return true }
      return false
    }
  }

  /// `allSatisfy` and `contains(where:)`: one answer says something about every element, and the
  /// other means that some element differs.
  func runElements(
    _ definition: Definition, _ given: [String: UnfoldedValue], _ path: UnfoldedPath
  ) throws -> [UnfoldedOutcome] {
    if let made = try runBuilder(definition, given, path) { return made }
    guard let loop = readElementLoop(definition), let items = given["silItems"] else {
      if hasLoop(definition) { return try runLoop(definition, given, path) }
      throw SilError(
        description:
          "\(definition.name.drop { $0 != "_" }.dropFirst().prefix { $0 != "_" }) calls a closure for each element in a way that proofs can't follow yet"
      )
    }
    let array = try makeArray(items)
    let fact = UnfoldedElementFact(
      array: array, call: loop.call, values: given, answer: loop.answer, memory: loop.memory)
    func finish(_ kind: String, _ answer: Bool) -> UnfoldedValue {
      let memory = loop.memory.compactMap { item in
        given[item.given].map { (name: item.field, value: $0) }
      }
      return .record(
        [("k", .atom("\"\(kind)\"", isInteger: false)), ("r", .bool(answer))] + memory)
    }
    var every = path
    every.elementFacts.append(fact)
    var paths = [every]
    for read in path.reads[array.base] ?? [] {
      paths = try paths.flatMap { try apply(fact, at: read.position, read.value, $0) }
    }
    for write in array.writes {
      // An overwritten position still has only its last value.
      paths = try paths.flatMap { path -> [UnfoldedPath] in
        let conditions = [
          try combine("<=", [array.start, write.position]) ?? .bool(false),
          try combine("<", [write.position, array.end]) ?? .bool(false),
        ]
        return try split((try join(conditions, isAnd: true), path)).flatMap {
          isInside, path -> [UnfoldedPath] in
          guard isInside else { return [path] }
          return try read(array, at: write.position, path).flatMap { value, path in
            try call(fact, on: value, path).filter { $0.end == .answered }.map(\.path)
          }
        }
      }
    }
    var found = paths.map { (finish("ret", loop.answer), $0) }
    // Some element ends the loop early or stops the program.
    for (value, path) in try readSome(array, path) {
      for (end, path) in try call(fact, on: value, path) where end != .answered {
        found.append((finish(end == .refused ? "ret" : "trap", !loop.answer), path))
      }
    }
    return found
  }

  /// `map` and `filter`: the elements of the result are found when they are read.
  func runBuilder(
    _ definition: Definition, _ given: [String: UnfoldedValue], _ path: UnfoldedPath
  ) throws -> [UnfoldedOutcome]? {
    guard let parts = readElementCall(definition), let next = parts.rest, next.kind == .apply,
      next.operatorName == definition.name, next.args.count > 2, let items = given["silItems"],
      let answer = given["silAnswer"], let at = given["silAt"], number(at) == 1,
      case .tuple(let start) = answer, start.isEmpty
    else { return nil }
    func isAppend(_ expression: Expression?, _ item: String) -> Bool {
      expression?.kind == .apply && expression?.operatorName == "Append"
        && expression?.args.map(\.name) == ["silAnswer", item]
    }
    let added = next.args[2]
    let isMap = isAppend(added, "silOne")
    let isFilter =
      added.kind == .ifThenElse && added.condition?.name == "silOne"
      && isAppend(added.consequent, "silItem") && added.alternative?.name == "silAnswer"
    guard isMap || isFilter else { return nil }
    let step = UnfoldedElementStep(
      call: parts.call, result: parts.result, values: given, memory: parts.memory)
    let memory = parts.memory.compactMap { item in
      given[item.given].map { (name: item.field, value: $0) }
    }
    func finish(_ kind: String, _ value: UnfoldedValue) -> UnfoldedValue {
      .record([("k", .atom("\"\(kind)\"", isInteger: false)), ("r", value)] + memory)
    }
    let source = try makeArray(items)
    let size = try count(source)
    var found: [UnfoldedOutcome] = []
    // Some element ends the loop early or stops the program.
    for (value, path) in try readSome(source, path) {
      for end in try run(step, on: value, path) where end.kind != "ret" {
        found.append((finish(end.kind, end.kind == "throw" ? end.value : .bool(false)), end.path))
      }
    }
    var made = UnfoldedArray(base: 0, start: zero(), end: size)
    var path = path
    if isMap {
      made = UnfoldedArray(base: addBase(.mapped(source, step)), start: zero(), end: size)
    } else {
      let name = fresh("kept")
      let kept = UnfoldedValue.atom(name, isInteger: true)
      path.steps.append(.any(name, set: "Int"))
      path.steps.append(.assume("(0 <= \(name))"))
      path.steps.append(.assume(try text(combine("<=", [kept, size]) ?? .bool(true))))
      made = UnfoldedArray(
        base: addBase(.filtered(source, step, count: kept)), start: zero(), end: kept)
    }
    return found + [(finish("ret", .array(made)), path)]
  }

  /// The array whose elements a chain of `map` and `filter` goes over, and the steps of the chain.
  func findSource(
    _ array: UnfoldedArray
  ) throws -> (source: UnfoldedArray, steps: [(step: UnfoldedElementStep, isFilter: Bool)]) {
    var source = array
    var steps: [(step: UnfoldedElementStep, isFilter: Bool)] = []
    while source.writes.isEmpty, number(source.start) == 0 {
      let next: UnfoldedArray
      let size: UnfoldedValue
      switch bases[source.base] {
      case .mapped(let inner, let step):
        (next, size) = (inner, try count(inner))
        steps.insert((step, false), at: 0)
      case .filtered(let inner, let step, let count):
        (next, size) = (inner, count)
        steps.insert((step, true), at: 0)
      default: return (source, steps)
      }
      guard case .bool(true) = try compare(source.end, size) else {
        return (source, Array(steps.dropFirst()))
      }
      source = next
    }
    return (source, steps)
  }

  /// What the chain makes of one element, or nil on the paths that leave it out.
  func apply(
    _ steps: ArraySlice<(step: UnfoldedElementStep, isFilter: Bool)>, to value: UnfoldedValue,
    _ path: UnfoldedPath
  ) throws -> [(value: UnfoldedValue?, path: UnfoldedPath)] {
    guard let first = steps.first else { return [(value, path)] }
    // The chain had a result, so no closure stopped or threw.
    return try run(first.step, on: value, path).filter { $0.kind == "ret" }.flatMap {
      made -> [(value: UnfoldedValue?, path: UnfoldedPath)] in
      if !first.isFilter { return try apply(steps.dropFirst(), to: made.value, made.path) }
      return try split((made.value, made.path)).flatMap { isKept, path in
        isKept ? try apply(steps.dropFirst(), to: value, path) : [(nil, path)]
      }
    }
  }

  /// How the closure can end for one element, with what it returns or throws.
  private func run(
    _ step: UnfoldedElementStep, on value: UnfoldedValue, _ path: UnfoldedPath
  ) throws -> [(kind: String, value: UnfoldedValue, path: UnfoldedPath)] {
    var values = step.values
    values["silItem"] = value
    return try evaluate(step.call, values, path).flatMap {
      result, path -> [(kind: String, value: UnfoldedValue, path: UnfoldedPath)] in
      try requireSameMemory(step.memory, step.values, result)
      guard case .record(let fields) = result,
        case .atom(let kind, _)? = fields.first(where: { $0.name == "k" })?.value
      else { throw refuseArray() }
      if kind == "\"throw\"", let error = fields.first(where: { $0.name == "r" })?.value {
        return [("throw", error, path)]
      }
      guard kind == "\"ret\"" else { return [("trap", .missing, path)] }
      var values = values
      values["silCall"] = result
      return try evaluate(step.result, values, path).map { ("ret", $0, $1) }
    }
  }

  /// The element at some position of the array.
  private func readSome(
    _ array: UnfoldedArray, _ path: UnfoldedPath
  ) throws -> [UnfoldedOutcome] {
    let size = try combine("<", [array.start, array.end]) ?? .bool(false)
    if case .bool(false) = size { return [] }
    var path = path
    let name = fresh("some")
    path.steps.append(.any(name, set: "Int"))
    let position = UnfoldedValue.atom(name, isInteger: true)
    let isInside = try join(
      [
        try combine("<=", [array.start, position]) ?? .bool(false),
        try combine("<", [position, array.end]) ?? .bool(false),
      ], isAnd: true)
    return try split((isInside, path)).filter(\.0).flatMap {
      try read(array, at: position, $0.1)
    }
  }

  /// The closure call for each element, what it returns, and what follows it.
  private func readElementCall(
    _ definition: Definition
  ) -> (
    call: Expression, result: Expression, rest: Expression?, end: Expression,
    memory: [(field: String, given: String)]
  )? {
    guard definition.body.kind == .ifThenElse,
      let end = definition.body.consequent, end.kind == .record,
      let item = definition.body.alternative, item.kind == .letIn,
      item.definitions.map(\.name) == ["silItem"], let next = item.body, next.kind == .letIn,
      next.definitions.map(\.name) == ["silCall"]
    else { return nil }
    var rest = next.body
    while rest?.kind == .ifThenElse { rest = rest?.alternative }
    guard let one = rest, one.kind == .letIn, one.definitions.map(\.name) == ["silOne"] else {
      return nil
    }
    let memory = end.fields.dropFirst(2).compactMap { field in
      field.value.name.map { (field: field.name, given: $0) }
    }
    guard memory.count == end.fields.count - 2 else { return nil }
    return (next.definitions[0].body, one.definitions[0].body, one.body, end, memory)
  }

  /// The closure call of a loop that ends at the first element with the other answer.
  private func readElementLoop(
    _ definition: Definition
  ) -> (call: Expression, answer: Bool, memory: [(field: String, given: String)])? {
    guard let parts = readElementCall(definition), let stop = parts.rest,
      stop.kind == .ifThenElse, let condition = stop.condition,
      let early = stop.consequent, early.kind == .record,
      early.fields.count == parts.end.fields.count,
      early.fields[1].value.kind == .identifier,
      let again = stop.alternative, again.kind == .apply, again.args.count > 2,
      let answer = again.args[2].name
    else { return nil }
    let isNegated = condition.kind == .apply && condition.operatorName == "~"
    let tested = isNegated ? condition.args.first : condition
    guard tested?.name == "silOne",
      early.fields[1].value.name == (isNegated ? "FALSE" : "TRUE"),
      answer == (isNegated ? "TRUE" : "FALSE")
    else { return nil }
    return (parts.call, isNegated, parts.memory)
  }

  // MARK: Operators

  /// An operator on sequences. A record stands for what is left of a range.
  func evaluateSequence(
    _ name: String, _ items: [UnfoldedValue], _ path: UnfoldedPath
  ) throws -> [UnfoldedOutcome] {
    if case .record(let fields) = items[0], fields.map(\.name) == ["at", "end"], items.count == 1 {
      let (at, end) = (fields[0].value, fields[1].value)
      switch name {
      case "Len": return [(try subtract(end, at), path)]
      case "Head": return [(at, path)]
      default: return [(.record([("at", try add(at, integer(1))), ("end", end)]), path)]
      }
    }
    if case .missing = items[0] { return [(.missing, path)] }
    var array = try makeArray(items[0])
    switch name {
    case "Len": return [(try count(array), path)]
    case "Head": return try read(array, at: array.start, path)
    case "Tail":
      array.start = try add(array.start, integer(1))
      return [(.array(array), path)]
    case "Append":
      array.writes.append((array.end, items[1]))
      array.end = try add(array.end, integer(1))
      return [(.array(array), path)]
    case "SubSeq":
      let first = try add(array.start, try subtract(items[1], integer(1)))
      let last = try add(array.start, items[2])
      guard let isEmpty = try combine("<", [last, first]) else { throw refuseArray() }
      return try split((isEmpty, path)).map { isEmpty, path in
        array.start = first
        array.end = isEmpty ? first : last
        return (.array(array), path)
      }
    case "\\o":
      let other = try makeArray(items[1])
      if let count = number(try count(other)), count <= 16 {
        var known: [([UnfoldedValue], UnfoldedPath)] = [([], path)]
        for index in 0..<max(count, 0) {
          known = try known.flatMap { items, path in
            try read(other, at: try add(other.start, integer(index)), path).map {
              (items + [$0], $1)
            }
          }
        }
        return try known.map { items, path in
          var array = array
          for item in items {
            array.writes.append((array.end, item))
            array.end = try add(array.end, integer(1))
          }
          return (.array(array), path)
        }
      }
      if let count = number(try count(array)), count == 0 { return [(.array(other), path)] }
      let size = try add(try count(array), try count(other))
      return [
        (
          .array(
            UnfoldedArray(base: addBase(.joined(array, other)), start: zero(), end: size)), path
        )
      ]
    default: throw refuseArray()
    }
  }

  func containsArray(_ value: UnfoldedValue) -> Bool {
    switch value {
    case .array, .map: return true
    case .record(let fields): return fields.contains { containsArray($0.value) }
    case .tuple(let parts): return parts.contains(where: containsArray)
    default: return false
    }
  }

  /// Whether two values with arrays are equal. When they aren't, some position differs.
  func evaluateEquality(
    _ left: UnfoldedValue, _ right: UnfoldedValue, _ path: UnfoldedPath
  ) throws -> [(Bool, UnfoldedPath)] {
    // Nothing is known about an element outside an array, so the path must be impossible.
    if case .missing = left { return [(false, path)] }
    if case .missing = right { return [(false, path)] }
    guard containsArray(left) || containsArray(right) else {
      return try split((try compare(left, right), path))
    }
    if case .record(let fields) = left, case .record(let others) = right {
      guard Set(fields.map(\.name)) == Set(others.map(\.name)) else { return [(false, path)] }
      let pairs = fields.compactMap { field in
        others.first { $0.name == field.name }.map { (field.value, $0.value) }
      }
      return try evaluateEqualities(pairs[...], path)
    }
    if case .tuple(let parts) = left, case .tuple(let others) = right {
      guard parts.count == others.count else { return [(false, path)] }
      return try evaluateEqualities(Array(zip(parts, others))[...], path)
    }
    if case .map = left { return try compareMaps(left, right, path) }
    let first = try makeArray(left)
    let second = try makeArray(right)
    if try isSameArray(first, second) { return [(true, path)] }
    if let size = number(try count(first)), size <= 8, number(try count(second)) == size {
      var known: [(Bool, UnfoldedPath)] = [(true, path)]
      for index in 0..<max(size, 0) {
        known = try known.flatMap { isEqual, path -> [(Bool, UnfoldedPath)] in
          guard isEqual else { return [(false, path)] }
          return try read(first, at: try add(first.start, integer(index)), path).flatMap {
            value, path in
            try read(second, at: try add(second.start, integer(index)), path).flatMap {
              try evaluateEquality(value, $0, $1)
            }
          }
        }
      }
      return known
    }
    let isSameSize = try compare(try count(first), try count(second))
    return try split((isSameSize, path)).flatMap {
      isSameSize, path -> [(Bool, UnfoldedPath)] in
      guard isSameSize else { return [(false, path)] }
      let different = try readSome(first, path).flatMap {
        value, path -> [(Bool, UnfoldedPath)] in
        guard
          case .any(let name, _)? = path.steps.last(where: { step in
            if case .any(let name, _) = step { return name.hasPrefix("some") }
            return false
          })
        else { throw refuseArray() }
        let position = try add(
          second.start, try subtract(.atom(name, isInteger: true), first.start))
        return try read(second, at: position, path).flatMap { other, path in
          try evaluateEquality(value, other, path).filter { !$0.0 }
        }
      }
      var equal = path
      if first.writes.isEmpty, second.writes.isEmpty {
        equal.equalArrays.append((first, second))
        for read in path.reads[first.base] ?? [] {
          for other in path.reads[second.base] ?? [] {
            try match(
              first, read.position, read.value, second, other.position, other.value, &equal)
          }
        }
      }
      return [(true, equal)] + different
    }
  }

  private func evaluateEqualities(
    _ pairs: ArraySlice<(UnfoldedValue, UnfoldedValue)>, _ path: UnfoldedPath
  ) throws -> [(Bool, UnfoldedPath)] {
    guard let first = pairs.first else { return [(true, path)] }
    return try evaluateEquality(first.0, first.1, path).flatMap { isEqual, path in
      isEqual ? try evaluateEqualities(pairs.dropFirst(), path) : [(false, path)]
    }
  }

  /// Whether both are written in the same way over the same base.
  func isSameArray(_ left: UnfoldedArray, _ right: UnfoldedArray) throws -> Bool {
    guard left.base == right.base, left.writes.count == right.writes.count else { return false }
    let parts =
      [(left.start, right.start), (left.end, right.end)]
      + zip(left.writes, right.writes).flatMap {
        [($0.position, $1.position), ($0.value, $1.value)]
      }
    return try parts.allSatisfy { first, second in
      if containsArray(first) || containsArray(second) { return false }
      if case .bool(true) = try compare(first, second) { return true }
      return false
    }
  }
}
