import Foundation

/// A value during a call, split into parts that the prover can compare by themselves.
indirect enum UnfoldedValue {
  case bool(Bool)
  /// A formula, or its negation.
  case truth(String, isNegated: Bool)
  /// A number or a string. `isInteger` only when no other value is possible.
  case atom(String, isInteger: Bool)
  case record([(name: String, value: UnfoldedValue)])
  case tuple([UnfoldedValue])
  /// A field that a trapped call doesn't have. Nothing can use it, only pass it on.
  case missing
  case array(UnfoldedArray)
  case map(UnfoldedMap)
}

/// Loops that are followed turn by turn. A path that takes more turns ends without an answer.
struct UnrolledLoops {
  let names: Set<String>
  let most: Int
  /// Whether such a path stops the proof, which else would say nothing about it.
  var mustEnd = false
}

/// A path on which a goal may not hold, with the values that it is about.
struct UnfoldedFailure {
  let arguments: [UnfoldedValue]
  let bounds: [(name: String, set: String)]
  let path: UnfoldedPath
  let ending: String
}

typealias UnfoldedOutcome = (value: UnfoldedValue, path: UnfoldedPath)

/// One way through a call: what holds on it, and the names it gives to long numbers.
struct UnfoldedPath {
  enum Step {
    case assume(String)
    case name(String, isInteger: Bool, text: String)
    /// Any value of a set, or any value at all.
    case any(String, set: String?)
  }
  var facts: [String: Bool] = [:]
  var steps: [Step] = []
  /// The name of each expression that has one, so that equal expressions are equal at sight.
  var names: [String: String] = [:]
  /// What was read from each base of an array, by its position.
  var reads: [Int: [(position: UnfoldedValue, value: UnfoldedValue)]] = [:]
  var elementFacts: [UnfoldedElementFact] = []
  var equalArrays: [(UnfoldedArray, UnfoldedArray)] = []
  /// What was read from each base of a set or dictionary, by its key.
  var mapReads: [Int: [(key: UnfoldedValue, value: UnfoldedValue)]] = [:]
  var mapFacts: [UnfoldedMapFact] = []
  /// The loop whose next turn starts here, with the values it starts with.
  var ended: (loop: String, values: [String: UnfoldedValue])?
  /// The loops that the first of two compared functions ran, and how many have a partner.
  var loopRuns: [UnfoldedLoopRun] = []
  var pairedRuns = 0
  /// How many turns of loops that are followed one by one the path has taken.
  var turns = 0

  func formula(ending: String) -> String {
    var facts: [String] = []
    var bounded: [String] = []
    var others: [String] = []
    for step in steps {
      switch step {
      case .assume(let fact): facts.append(fact)
      case .name(let name, let isInteger, let text):
        facts.append("(\(name) = \(text))")
        if isInteger { bounded.append("\(name) \\in Int") } else { others.append(name) }
      case .any(let name, let set):
        if let set { bounded.append("\(name) \\in \(set)") } else { others.append(name) }
      }
    }
    let numbers = bounded.isEmpty ? "" : "\\A \(bounded.joined(separator: ", ")) : "
    let values = others.isEmpty ? "" : "\\A \(others.joined(separator: ", ")) : "
    if facts.isEmpty {
      return bounded.isEmpty && others.isEmpty ? ending : "(\(numbers)\(values)\(ending))"
    }
    return "(\(numbers)\(values)\(facts.joined(separator: " /\\ ")) => \(ending))"
  }
}

/// Follows every path through the calls of a theorem, so that the prover sees only what each path
/// computes. A prover that expands the operators itself copies the state at every step.
final class SilProofUnfolder {
  typealias Values = [String: UnfoldedValue]
  typealias Outcome = UnfoldedOutcome

  private let operators: [String: Definition]
  private var usedNames: Set<String> = []
  private var splits = 0
  /// What holds at the start of each turn, by the operator that starts it.
  private let loops: [String: String]
  private let objects: [String: Set<String>]
  /// For each loop that the current path is in, the values that its turns end with.
  private var turns: [String: [[String: UnfoldedValue]]] = [:]
  /// The loops of which one turn is followed to see what it adds to an array.
  var building: Set<String> = []
  var required: [String] = []
  private var quotients: [String: (dividend: String, divisor: String)] = [:]
  /// The values that each loop on the current path started with.
  private var entries: [String: Values] = [:]
  var bases: [UnfoldedBase] = []
  var mapBases: [UnfoldedMapBase] = []
  private var isInRange = false
  /// The names that each name for one of a few can stand for.
  private var members: [String: Set<String>] = [:]
  /// The parts of each text that is made of others.
  private var texts: [String: [String]] = [:]
  private let lockstep: SilLockstep?
  /// The contracts that stand for calls, by operator, and the functions where one did.
  private let contracts: [String: UnfoldedContract]
  var usedContracts: Set<String> = []
  private let unrolled: UnrolledLoops?
  /// What `unfold` puts before its formula.
  private var bounds: [String] = []
  /// How many elements an array has at most, if they are values of their own.
  private var mostElements: Int?
  /// Each sum as a constant and how often it holds each other term.
  private var sums: [String: (constant: Int, terms: [(text: String, count: Int)])] = [:]

  init(
    _ definitions: [Definition], loops: [String: String], objects: [String: Set<String>],
    lockstep: SilLockstep? = nil, unrolled: UnrolledLoops? = nil,
    contracts: [String: UnfoldedContract] = [:]
  ) {
    self.contracts = contracts
    self.lockstep = lockstep
    self.unrolled = unrolled
    self.loops = loops
    self.objects = objects
    operators = Dictionary(definitions.map { ($0.name, $0) }) { first, _ in first }
  }

  /// Each integer that a theorem is about is an `Int` of Swift. `isInRange` says so, which a rule
  /// with sums of its own needs and which makes other theorems harder for Z3.
  func unfold(_ goal: Expression, isInRange: Bool) throws -> String {
    (usedNames, members, texts) = ([], [:], [:])
    splits = 0
    required = []
    bases = []
    self.isInRange = isInRange
    var body = goal
    var bounds: [String] = []
    var starts: [(Values, UnfoldedPath)] = [([:], UnfoldedPath())]
    if goal.kind == .forall, let inner = goal.body {
      body = inner
      starts = try makeStart(goal, UnfoldedPath(), &bounds)
    }
    let inRange = bounds.filter { isInRange && $0.hasSuffix(" \\in Int") }.flatMap { bound in
      self.limits(String(bound.dropLast(" \\in Int".count)))
    }
    var formulas: [String] = []
    let outcomes = try starts.flatMap { values, path in
      var path = path
      path.steps += inRange
      return try evaluate(body, values, path)
    }
    for (value, path) in outcomes {
      switch value {
      case .bool(true): continue
      case .bool, .truth: formulas.append(path.formula(ending: try text(value)))
      default: throw refuse(body)
      }
    }
    formulas = required + formulas
    self.bounds = bounds
    return formulas.isEmpty ? "TRUE" : bounded(formulas.joined(separator: "\n  /\\ "))
  }

  /// A formula about the same values as the last goal.
  func bounded(_ formula: String) -> String {
    bounds.isEmpty ? formula : "\\A \(bounds.joined(separator: ", ")) :\n  \(formula)"
  }

  /// The paths on which the goal may not hold.
  func findFailures(_ goal: Expression, mostElements: Int) throws -> [UnfoldedFailure] {
    isInRange = true
    self.mostElements = mostElements
    var starts: [(Values, UnfoldedPath)] = [([:], UnfoldedPath())]
    var bounds: [String] = []
    if goal.kind == .forall { starts = try makeStart(goal, UnfoldedPath(), &bounds) }
    let limited = bounds.filter { $0.hasSuffix(" \\in Int") }.flatMap {
      limits(String($0.dropLast(" \\in Int".count)))
    }
    let known = bounds.map { bound in
      let parts = bound.components(separatedBy: " \\in ")
      return (name: parts[0], set: parts[1])
    }
    let body = goal.kind == .forall ? goal.body ?? goal : goal
    var found: [UnfoldedFailure] = []
    for (values, path) in starts {
      var path = path
      path.steps += limited
      let arguments = goal.bounds.compactMap { $0.pattern.name.flatMap { values[$0] } }
      for (value, path) in try evaluate(body, values, path) {
        if case .bool(true) = value { continue }
        found.append(
          UnfoldedFailure(
            arguments: arguments, bounds: known, path: path, ending: try text(value)))
      }
    }
    return found
  }

  /// What the goal says about the given values. Nil when that takes too many turns to tell.
  func compute(_ goal: Expression, _ arguments: [UnfoldedValue]) throws -> Bool? {
    let names = goal.bounds.compactMap(\.pattern.name)
    let values = Dictionary(zip(names, arguments)) { first, _ in first }
    splits = 0
    let body = goal.kind == .forall ? goal.body ?? goal : goal
    let outcomes = try evaluate(body, values, UnfoldedPath())
    guard outcomes.count == 1, case .bool(let isTrue) = outcomes[0].value else { return nil }
    return isTrue
  }

  private func refuse(_ expression: Expression) -> SilError {
    let name = expression.operatorName.map { " \($0)" } ?? ""
    return SilError(
      description: "a proof can't follow a \(expression.kind)\(name) in the translated code")
  }

  func fresh(_ name: String) -> String {
    var made = name
    var count = 1
    while !usedNames.insert(made).inserted {
      count += 1
      made = "\(name)_\(count)"
    }
    return made
  }

  /// The forms that any value of a set can have, with a variable for each part.
  private func makeValues(
    _ name: String, of set: Expression, _ path: UnfoldedPath, _ bounds: inout [String]
  ) throws -> [Outcome] {
    switch set.kind {
    case .identifier where set.name == "Int":
      let made = fresh(name)
      bounds.append("\(made) \\in Int")
      return [(.atom(made, isInteger: true), path)]
    case .identifier where set.name == "BOOLEAN":
      let made = fresh(name)
      bounds.append("\(made) \\in BOOLEAN")
      return [(.truth(made, isNegated: false), path)]
    case .identifier where set.name == "STRING":
      let made = fresh(name)
      bounds.append("\(made) \\in STRING")
      return [(.atom(made, isInteger: false), path)]
    case .recordSet:
      let parts = set.fields.map { ("\(name)_\($0.name)", $0.value) }
      return try makeParts(parts, path, &bounds).map { items, path in
        (.record(zip(set.fields, items).map { ($0.name, $1) }), path)
      }
    case .apply where set.operatorName == "Tuple":
      let parts = set.args.enumerated().map { ("\(name)_\($0.offset + 1)", $0.element) }
      return try makeParts(parts, path, &bounds).map { (.tuple($0), $1) }
    case .apply where set.operatorName == "Either":
      let form = fresh("\(name)_form")
      bounds.append(
        "\(form) \\in {\(set.args.indices.map { "\"form\($0)\"" }.joined(separator: ", "))}")
      return try set.args.enumerated().flatMap { index, part -> [Outcome] in
        var path = path
        path.steps.append(.assume("(\(form) = \"form\(index)\")"))
        return try makeValues(name, of: part, path, &bounds)
      }
    case .apply where set.operatorName == "Array" && mostElements != nil:
      return try (0...(mostElements ?? 0)).flatMap { count -> [Outcome] in
        let parts = (0..<count).map { (name: "\(name)_\(count)_\($0)", set: set.args[0]) }
        return try makeParts(parts, path, &bounds).map { (.tuple($0), $1) }
      }
    case .apply where set.operatorName == "Array" && set.args.count == 1:
      let end = fresh("\(name)_count")
      bounds.append("\(end) \\in Int")
      var path = path
      path.steps.append(.assume("(0 <= \(end))"))
      if isInRange {
        // Each element takes at least a byte, and no memory holds this many.
        path.steps.append(.assume("(\(end) < 4294967296 * 1073741824)"))
      }
      let base = addBase(.any(name: name, set: set.args[0]))
      let array = UnfoldedArray(
        base: base, start: zero(), end: .atom(end, isInteger: true))
      return [(.array(array), path)]
    case .apply where set.operatorName == "SetOf" && set.args.count == 1:
      let base = UnfoldedMapBase.any(name: name, key: set.args[0], value: nil)
      return [(.map(makeMap(base, isSet: true)), path)]
    case .apply where set.operatorName == "MapOf" && set.args.count == 2:
      let base = UnfoldedMapBase.any(name: name, key: set.args[0], value: set.args[1])
      return [(.map(makeMap(base, isSet: false)), path)]
    case .setEnumeration where set.elements.count == 1 && set.elements[0].kind == .number:
      return [(.atom(set.elements[0].text ?? "0", isInteger: true), path)]
    case .setEnumeration:
      let tags = try set.elements.map { element -> String in
        if element.kind == .string { return printerFormatString(element.stringValue ?? "") }
        guard element.kind == .record, element.fields.count == 1, element.fields[0].name == "t",
          let tag = element.fields[0].value.stringValue
        else { throw refuse(element) }
        return printerFormatString(tag)
      }
      let isRecord = set.elements[0].kind == .record
      var value = UnfoldedValue.atom(tags[0], isInteger: false)
      if tags.count > 1 {
        let made = fresh(name)
        bounds.append("\(made) \\in {\(tags.joined(separator: ", "))}")
        value = .atom(made, isInteger: false)
        members[made] = Set(tags)
      }
      return [(isRecord ? .record([("t", value)]) : value, path)]
    default: throw refuse(set)
    }
  }

  /// Any value of a set in the middle of a path.
  func makeAny(
    _ name: String, of set: Expression, _ path: UnfoldedPath
  ) throws -> [UnfoldedOutcome] {
    var bounds: [String] = []
    let made = try makeValues(name, of: set, UnfoldedPath(), &bounds)
    let steps = bounds.flatMap { bound -> [UnfoldedPath.Step] in
      let parts = bound.components(separatedBy: " \\in ")
      let any = UnfoldedPath.Step.any(parts[0], set: parts[1])
      return isInRange && parts[1] == "Int" ? [any] + limits(parts[0]) : [any]
    }
    return made.map { value, assumed in
      var path = path
      path.steps += steps + assumed.steps
      return (value, path)
    }
  }

  private func limits(_ name: String) -> [UnfoldedPath.Step] {
    ["(\(name) >= -(4294967296 * 2147483648))", "(\(name) < 4294967296 * 2147483648)"].map {
      .assume($0)
    }
  }

  private func makeParts(
    _ parts: [(name: String, set: Expression)], _ path: UnfoldedPath, _ bounds: inout [String]
  ) throws -> [([UnfoldedValue], UnfoldedPath)] {
    var known: [([UnfoldedValue], UnfoldedPath)] = [([], path)]
    for part in parts {
      var next: [([UnfoldedValue], UnfoldedPath)] = []
      for (items, path) in known {
        for (value, path) in try makeValues(part.name, of: part.set, path, &bounds) {
          next.append((items + [value], path))
        }
      }
      guard next.count <= 4096 else {
        throw SilError(description: "the values of the parameters have too many forms for a proof")
      }
      known = next
    }
    return known
  }

  private func makeStart(
    _ goal: Expression, _ path: UnfoldedPath, _ bounds: inout [String]
  ) throws -> [(Values, UnfoldedPath)] {
    let parts = try goal.bounds.map { bound in
      guard let name = bound.pattern.name else { throw refuse(goal) }
      return (name, bound.set)
    }
    return try makeParts(parts, path, &bounds).map { items, path in
      (Dictionary(zip(parts.map(\.0), items)) { first, _ in first }, path)
    }
  }

  // MARK: Paths

  func evaluate(
    _ expression: Expression, _ values: Values, _ path: UnfoldedPath
  ) throws -> [Outcome] {
    try checkEngineStack()
    var pending = [(expression, values, path)]
    var found: [Outcome] = []
    while let (expression, values, path) = pending.popLast() {
      switch expression.kind {
      case .identifier where values[expression.name ?? ""] == nil:
        let name = expression.name ?? ""
        if name == "TRUE" || name == "FALSE" {
          found.append((.bool(name == "TRUE"), path))
          continue
        }
        guard let definition = operators[name], definition.params.isEmpty else {
          throw refuse(expression)
        }
        if let contract = contracts[name] {
          found += try runContract(contract, definition, [:], path)
        } else if let unrolled, unrolled.names.contains(name) {
          var path = path
          path.turns += 1
          if try canTurn(path, unrolled) { pending.append((definition.body, [:], path)) }
        } else if let lockstep, lockstep.loops[name] != nil {
          found += try runCompared(definition, [:], path, lockstep)
        } else if loops[name] != nil {
          found += try runLoop(definition, [:], path)
        } else {
          pending.append((definition.body, [:], path))
        }
      case .ifThenElse:
        guard let condition = expression.condition, let consequent = expression.consequent,
          let alternative = expression.alternative
        else { throw refuse(expression) }
        for outcome in try evaluate(condition, values, path) {
          for (isTrue, path) in try split(outcome) {
            pending.append((isTrue ? consequent : alternative, values, path))
          }
        }
      case .letIn:
        guard let body = expression.body, expression.instances?.isEmpty ?? true,
          expression.definitions.allSatisfy({ $0.params.isEmpty && $0.kind == .operatorDef })
        else { throw refuse(expression) }
        var known = [(values, path)]
        for definition in expression.definitions {
          known = try known.flatMap { values, path in
            try evaluate(definition.body, values, path).flatMap(share).map { value, path in
              var values = values
              values[definition.name] = value
              return (values, path)
            }
          }
        }
        for (values, path) in known { pending.append((body, values, path)) }
      case .apply where operators[expression.operatorName ?? ""] != nil:
        guard let definition = operators[expression.operatorName ?? ""],
          definition.params.count == expression.args.count
        else { throw refuse(expression) }
        var known: [(Values, UnfoldedPath)] = [([:], path)]
        for (parameter, argument) in zip(definition.params, expression.args) {
          known = try known.flatMap { given, path in
            try evaluate(argument, values, path).flatMap(share).map { value, path in
              var given = given
              given[parameter.name] = value
              return (given, path)
            }
          }
        }
        for (given, path) in known {
          if let contract = contracts[definition.name] {
            found += try runContract(contract, definition, given, path)
          } else if let unrolled, unrolled.names.contains(definition.name) {
            var path = path
            path.turns += 1
            if try canTurn(path, unrolled) { pending.append((definition.body, given, path)) }
          } else if let lockstep, lockstep.loops[definition.name] != nil {
            found += try runCompared(definition, given, path, lockstep)
          } else if Self.isElementLoop(definition.name) {
            found += try runElements(definition, given, path)
          } else if loops[definition.name] != nil {
            found += try runLoop(definition, given, path)
          } else {
            pending.append((definition.body, given, path))
          }
        }
      case .apply where expression.operatorName == "=>":
        guard expression.args.count == 2 else { throw refuse(expression) }
        for outcome in try evaluate(expression.args[0], values, path) {
          for (isTrue, path) in try split(outcome) {
            if isTrue {
              pending.append((expression.args[1], values, path))
            } else {
              found.append((.bool(true), path))
            }
          }
        }
      default: found += try evaluateValue(expression, values, path)
      }
    }
    return found
  }

  private func canTurn(_ path: UnfoldedPath, _ unrolled: UnrolledLoops) throws -> Bool {
    if path.turns <= unrolled.most { return true }
    if unrolled.mustEnd { throw SilError(description: "a loop takes too many turns to follow") }
    return false
  }

  /// The translator names the operator of a library function that calls a closure this way.
  static func isElementLoop(_ name: String) -> Bool {
    name.contains(#/_each\d+_\d+$/#)
  }

  private func evaluateValue(
    _ expression: Expression, _ values: Values, _ path: UnfoldedPath
  ) throws -> [Outcome] {
    switch expression.kind {
    case .number:
      let text = expression.text ?? "\(Int(expression.value))"
      return [(.atom(text, isInteger: true), path)]
    case .string:
      // Swift calls strings equal that write the same characters with other codes.
      let text = printerFormatString(
        (expression.stringValue ?? "").precomposedStringWithCanonicalMapping)
      return [(.atom(text, isInteger: false), path)]
    case .identifier:
      guard let known = values[expression.name ?? ""] else { throw refuse(expression) }
      return [(known, path)]
    case .record:
      return try evaluateAll(expression.fields.map(\.value), values, path).map { items, path in
        (.record(zip(expression.fields, items).map { ($0.name, $1) }), path)
      }
    case .tuple:
      return try evaluateAll(expression.elements, values, path).map { (.tuple($0), $1) }
    case .setEnumeration:
      return try evaluateAll(expression.elements, values, path).map { items, path in
        var made = makeMap(.empty, isSet: true)
        made.writes = items.map { ($0, .bool(true)) }
        return (.map(made), path)
      }
    case .fieldAccess:
      guard let record = expression.record else { throw refuse(expression) }
      return try evaluate(record, values, path).map { value, path in
        switch value {
        case .record(let fields):
          return (fields.first { $0.name == expression.field }?.value ?? .missing, path)
        case .missing: return (.missing, path)
        default: throw refuse(expression)
        }
      }
    case .functionApplication:
      guard let function = expression.function, expression.args.count == 1 else {
        throw refuse(expression)
      }
      return try evaluateAll([function, expression.args[0]], values, path).flatMap {
        items, path -> [Outcome] in
        if case .missing = items[0] { return [(.missing, path)] }
        if case .map(let map) = items[0], !map.isSet {
          return try read(map, at: items[1], path).map { value, path in
            guard case .record(let fields) = value else { throw refuse(expression) }
            return (fields.first { $0.name == "v" }?.value ?? .missing, path)
          }
        }
        if case .tuple(let parts) = items[0], let index = number(items[1]),
          parts.indices.contains(index - 1)
        {
          return [(parts[index - 1], path)]
        }
        let array = try makeArray(items[0])
        let position = try add(array.start, try subtract(items[1], integer(1)))
        return try read(array, at: position, path)
      }
    case .except: return try evaluateExcept(expression, values, path)
    case .and, .or:
      return try evaluateJunction(
        expression.operands[...], isAnd: expression.kind == .and, values, path)
    case .apply: return try evaluateApply(expression, values, path)
    default: throw refuse(expression)
    }
  }

  private func evaluateAll(
    _ expressions: [Expression], _ values: Values, _ path: UnfoldedPath
  ) throws -> [([UnfoldedValue], UnfoldedPath)] {
    var known: [([UnfoldedValue], UnfoldedPath)] = [([], path)]
    for expression in expressions {
      known = try known.flatMap { items, path in
        try evaluate(expression, values, path).map { value, path in
          try requireValue(path)
          return (items + [value], path)
        }
      }
    }
    return known
  }

  private func evaluateApply(
    _ expression: Expression, _ values: Values, _ path: UnfoldedPath
  ) throws -> [Outcome] {
    let name = expression.operatorName ?? ""
    let args = expression.args
    if name == "/\\" || name == "\\/" {
      return try evaluateJunction(args[...], isAnd: name == "/\\", values, path)
    }
    if name == "\\in" || name == "\\notin" {
      guard args.count == 2 else { throw refuse(expression) }
      if args[1].kind != .setEnumeration {
        return try evaluateMembership(expression, values, path)
      }
      return try evaluateAll([args[0]] + args[1].elements, values, path).map { items, path in
        let matches = try items.dropFirst().map { try compare(items[0], $0) }
        let isMember = try join(matches, isAnd: false)
        guard let made = name == "\\in" ? isMember : negate(isMember) else {
          throw refuse(expression)
        }
        return (made, path)
      }
    }
    return try evaluateAll(args, values, path).flatMap { items, path -> [Outcome] in
      if name == "\\o", let joined = joinTexts(items, path) { return [joined] }
      if name == "SilStringLess", items.count == 2 { return [try compareTexts(items, path)] }
      let hasMap = items.contains { if case .map = $0 { true } else { false } }
      if hasMap || Self.mapOperators.contains(name),
        let found = try evaluateMap(name, items, path)
      {
        return found
      }
      if ["Len", "Head", "Tail", "Append", "SubSeq", "\\o"].contains(name) {
        return try evaluateSequence(name, items, path)
      }
      if name == "=" || name == "#", items.count == 2, items.contains(where: containsArray) {
        return try evaluateEquality(items[0], items[1], path).map {
          (.bool($0 == (name == "=")), $1)
        }
      }
      guard let made = try combine(name, items) else { throw refuse(expression) }
      return [(made, path)]
    }
  }

  /// Texts one after the other. The prover knows only that equal parts make equal texts.
  private func joinTexts(_ items: [UnfoldedValue], _ path: UnfoldedPath) -> Outcome? {
    var parts: [String] = []
    for item in items {
      guard case .atom(let text, false) = item else { return nil }
      for part in texts[text] ?? [text] where part != "\"\"" {
        if part.hasPrefix("\""), let last = parts.last, last.hasPrefix("\"") {
          parts[parts.count - 1] =
            (last.dropLast() + part.dropFirst())
            .precomposedStringWithCanonicalMapping
        } else {
          parts.append(part)
        }
      }
    }
    if parts.count < 2 { return (.atom(parts.first ?? "\"\"", isInteger: false), path) }
    let key = parts.joined(separator: " \\o ")
    var path = path
    let name = path.names[key] ?? fresh("text")
    if path.names[key] == nil {
      path.names[key] = name
      texts[name] = parts
      path.steps.append(.any(name, set: nil))
    }
    return (.atom(name, isInteger: false), path)
  }

  /// Whether one text comes before another. Exactly one of `a < b`, `b < a` and `a = b` holds.
  private func compareTexts(_ items: [UnfoldedValue], _ path: UnfoldedPath) throws -> Outcome {
    guard case .atom(let left, false) = items[0], case .atom(let right, false) = items[1] else {
      throw refuseArray()
    }
    if left == right { return (.bool(false), path) }
    if left.hasPrefix("\""), right.hasPrefix("\"") {
      throw SilError(description: "a proof can't order two texts of the code yet")
    }
    var path = path
    func order(_ first: String, _ second: String) -> String {
      let key = "\(first) before \(second)"
      if let known = path.names[key] { return known }
      let name = fresh("before")
      path.names[key] = name
      path.steps.append(.any(name, set: "BOOLEAN"))
      return name
    }
    let isKnown = path.names["\(left) before \(right)"] != nil
    let (one, other) = (order(left, right), order(right, left))
    if !isKnown {
      path.steps.append(.assume("(\(one) => ~\(other))"))
      path.steps.append(.assume("((~\(one) /\\ ~\(other)) <=> \(left) = \(right))"))
    }
    return (.truth(one, isNegated: false), path)
  }

  /// The later operands count only on the paths where the earlier ones don't settle the answer.
  private func evaluateJunction(
    _ operands: ArraySlice<Expression>, isAnd: Bool, _ values: Values, _ path: UnfoldedPath
  ) throws -> [Outcome] {
    guard let first = operands.first else { return [(.bool(isAnd), path)] }
    let rest = operands.dropFirst()
    var found: [Outcome] = []
    for outcome in try evaluate(first, values, path) {
      if rest.isEmpty {
        found.append(outcome)
        continue
      }
      if rest.count == 1, let last = rest.first, isSimple(last), case .truth = outcome.value {
        for (value, path) in try evaluate(last, values, outcome.path) {
          found.append((try join([outcome.value, value], isAnd: isAnd), path))
        }
        continue
      }
      for (isTrue, path) in try split(outcome) {
        if isTrue == isAnd {
          found += try evaluateJunction(rest, isAnd: isAnd, values, path)
        } else {
          found.append((.bool(isTrue), path))
        }
      }
    }
    return found
  }

  /// Whether the formula compares values that are already known, without calls or branches.
  private func isSimple(_ expression: Expression) -> Bool {
    switch expression.kind {
    case .number, .string: return true
    case .identifier: return operators[expression.name ?? ""] == nil
    case .apply:
      return ["<", ">", "<=", ">=", "=", "#", "+", "-", "*"].contains(expression.operatorName ?? "")
        && expression.args.allSatisfy(isSimple)
    default: return false
    }
  }

  private func evaluateExcept(
    _ expression: Expression, _ values: Values, _ path: UnfoldedPath
  ) throws -> [Outcome] {
    guard let function = expression.function else { throw refuse(expression) }
    let indices = try expression.updates.map { update in
      try update.path.filter { $0.kind == .index }.map { step -> Expression in
        guard step.args.count == 1 else { throw refuse(expression) }
        return step.args[0]
      }
    }
    var parts = [function]
    parts.append(contentsOf: expression.updates.map(\.value))
    for list in indices { parts.append(contentsOf: list) }
    return try evaluateAll(parts, values, path).flatMap { items, path -> [Outcome] in
      var numbers = items.dropFirst(1 + expression.updates.count)
      var known: [Outcome] = [(items[0], path)]
      for (update, part) in zip(expression.updates, items.dropFirst()) {
        let steps = update.path.map { step -> (field: String?, index: UnfoldedValue?) in
          step.kind == .field ? (step.name, nil) : (nil, numbers.popFirst())
        }
        known = try known.flatMap { try replace($0.value, steps[...], part, $0.path) }
      }
      return known
    }
  }

  private func replace(
    _ value: UnfoldedValue, _ steps: ArraySlice<(field: String?, index: UnfoldedValue?)>,
    _ part: UnfoldedValue, _ path: UnfoldedPath
  ) throws -> [Outcome] {
    guard let step = steps.first else { return [(part, path)] }
    switch value {
    case .record(let fields):
      guard let index = fields.firstIndex(where: { $0.name == step.field }) else {
        throw refuseArray()
      }
      return try replace(fields[index].value, steps.dropFirst(), part, path).map { made, path in
        var fields = fields
        fields[index].value = made
        return (.record(fields), path)
      }
    case .missing: return [(.missing, path)]
    case .tuple(let parts):
      if let index = step.index.flatMap(number), parts.indices.contains(index - 1) {
        return try replace(parts[index - 1], steps.dropFirst(), part, path).map { made, path in
          var parts = parts
          parts[index - 1] = made
          return (.tuple(parts), path)
        }
      }
      return try replace(.array(try makeArray(value)), steps, part, path)
    case .array(let array):
      guard let index = step.index else { throw refuseArray() }
      let position = try add(array.start, try subtract(index, integer(1)))
      let rest = steps.dropFirst()
      let olds = rest.isEmpty ? [(.missing, path)] : try read(array, at: position, path)
      return try olds.flatMap { old, path in
        try replace(old, rest, part, path).map { made, path in
          var array = array
          array.writes.append((position, made))
          return (.array(array), path)
        }
      }
    default: throw refuseArray()
    }
  }

  /// The path where the condition is true and the one where it is false.
  func split(_ outcome: Outcome) throws -> [(Bool, UnfoldedPath)] {
    try requireValue(outcome.path)
    switch outcome.value {
    case .bool(let isTrue): return [(isTrue, outcome.path)]
    case .truth(let text, let isNegated):
      if let known = outcome.path.facts[text] { return [(known != isNegated, outcome.path)] }
      splits += 1
      guard splits < 20_000 else {
        throw SilError(description: "the code has too many paths for a proof")
      }
      return [true, false].map { isTrue in
        var path = outcome.path
        path.facts[text] = isTrue
        path.steps.append(.assume(isTrue ? "(\(text))" : "~(\(text))"))
        return (isTrue != isNegated, path)
      }
    default: throw SilError(description: "a proof can't follow a condition that isn't a formula")
    }
  }

  /// The next turn of a loop must be the last thing that a turn does.
  private func requireValue(_ path: UnfoldedPath) throws {
    guard path.ended == nil else {
      throw SilError(description: "a loop is used in a way that proofs can't follow yet")
    }
  }

  /// Gives a long number a name, so that using it twice doesn't copy it.
  private func share(_ outcome: Outcome) throws -> [Outcome] {
    try requireValue(outcome.path)
    var path = outcome.path
    switch outcome.value {
    case .bool, .missing, .map: return [outcome]
    case .array(let array):
      return try shareAll([array.start, array.end], path).map { items, path in
        var array = array
        (array.start, array.end) = (items[0], items[1])
        return (.array(array), path)
      }
    case .truth(let text, _):
      return text.utf8.count > 160 ? try split(outcome).map { (.bool($0), $1) } : [outcome]
    case .atom(let text, let isInteger):
      // A remainder uses its operand several times, and Z3 divides better once.
      let isDivided = text.contains(" \\div ") || text.contains(" % ")
      guard isDivided || text.utf8.count > 60 else { return [outcome] }
      if let known = path.names[text] {
        return [(.atom(known, isInteger: isInteger), path)]
      }
      let name = fresh("x")
      path.names[text] = name
      if let (dividend, divisor) = quotients[text] {
        // Only the quotient fits between these, and the prover needs no division.
        path.steps.append(.any(name, set: "Int"))
        path.steps.append(.assume("(\(divisor) * \(name) <= \(dividend))"))
        path.steps.append(.assume("(\(dividend) < \(divisor) * \(name) + \(divisor))"))
      } else {
        path.steps.append(.name(name, isInteger: isInteger, text: text))
      }
      return [(.atom(name, isInteger: isInteger), path)]
    case .tuple(let parts): return try shareAll(parts, path).map { (.tuple($0), $1) }
    case .record(let fields):
      return try shareAll(fields.map(\.value), path).map { items, path in
        (.record(zip(fields, items).map { ($0.name, $1) }), path)
      }
    }
  }

  private func shareAll(
    _ items: [UnfoldedValue], _ path: UnfoldedPath
  ) throws -> [([UnfoldedValue], UnfoldedPath)] {
    var known: [([UnfoldedValue], UnfoldedPath)] = [([], path)]
    for item in items {
      known = try known.flatMap { made, path in
        try share((item, path)).map { (made + [$0], $1) }
      }
    }
    return known
  }

  // MARK: Loops

  func hasLoop(_ definition: Definition) -> Bool { loops[definition.name] != nil }

  /// What holds at the start of each turn of a loop.
  func evaluateTurn(_ name: String, _ start: Values, _ path: UnfoldedPath) throws -> [Outcome] {
    guard let turn = loops[name].flatMap({ operators[$0] }) else { throw refuseArray() }
    return try evaluate(turn.body, start, path)
  }

  /// Proves what holds at the start of the first turn, and then follows one turn that starts with
  /// any values for which it holds. A path that starts the next turn ends there.
  func runLoop(
    _ definition: Definition, _ given: Values, _ path: UnfoldedPath
  ) throws -> [Outcome] {
    let name = definition.name
    guard let turn = loops[name].flatMap({ operators[$0] }) else { return [] }
    if building.contains(name) {
      var path = path
      path.ended = (name, given)
      return [(.missing, path)]
    }
    if turns[name] != nil {
      turns[name]?.append(given)
      try require(turn, given, path)
      for parameter in definition.params.map(\.name) {
        guard let end = given[parameter] else { continue }
        try requireOrder(entries[name]?[parameter], end, path)
      }
      return []
    }
    var changed: Set<String> = []
    var unbounded: Set<String> = []
    var forms: [String: [UnfoldedValue]] = [:]
    var pairs: [(start: Values, end: Values)] = []
    var isStable = false
    let known = required
    while !isStable {
      let count = unbounded.count + forms.values.map(\.count).reduce(0, +)
      changed = []
      pairs = []
      for (start, trial) in try forget(given, definition, nil, unbounded, forms, path) {
        turns[name] = []
        _ = try evaluate(definition.body, start, trial)
        for end in turns.removeValue(forKey: name) ?? [] {
          pairs.append((start, end))
          for parameter in definition.params.map(\.name) {
            guard let before = start[parameter], let after = end[parameter] else { continue }
            try compareTurn(parameter, before, after, &changed, &unbounded, &forms)
          }
        }
      }
      guard objects[name]?.isDisjoint(with: changed) != false else {
        throw SilError(description: "a loop goes from one object to another")
      }
      isStable = count == unbounded.count + forms.values.map(\.count).reduce(0, +)
    }
    required = known
    try require(turn, given, path)
    var found: [Outcome] = []
    turns[name] = []
    entries[name] = given
    defer { entries[name] = nil }
    let builders = try findBuilders(definition, given, pairs, changed, unbounded, forms)
    let places = Dictionary(builders.map { ($0.place, UnfoldedValue.missing) }) { $1 }
    for (start, next) in try forget(
      given, definition, changed, unbounded, forms, path, known: places)
    {
      let (start, next) = try build(builders, start, next)
      for outcome in try evaluate(turn.body, start, next) {
        for (holds, path) in try split(outcome) where holds {
          found += try evaluate(definition.body, start, path)
        }
      }
    }
    turns[name] = nil
    return found
  }

  /// Proves what `forgetArray` takes for granted: an array never moves back or ends before it starts.
  func requireOrder(
    _ entry: UnfoldedValue?, _ end: UnfoldedValue, _ path: UnfoldedPath
  ) throws {
    switch end {
    case .record(let fields):
      var before: [(name: String, value: UnfoldedValue)] = []
      if case .record(let known)? = entry { before = known }
      for field in fields {
        try requireOrder(before.first { $0.name == field.name }?.value, field.value, path)
      }
    case .array(let array):
      var conditions = [try combine("<=", [array.start, array.end])]
      if case .array(let first)? = entry, first.base == array.base {
        conditions.append(try combine("<=", [first.start, array.start]))
      }
      for case let condition? in conditions {
        if case .bool(true) = condition { continue }
        required.append(path.formula(ending: try text(condition)))
      }
    default: return
    }
  }

  private func require(_ turn: Definition, _ given: Values, _ path: UnfoldedPath) throws {
    for (value, path) in try evaluate(turn.body, given, path) {
      if case .bool(true) = value { continue }
      required.append(path.formula(ending: try text(value)))
    }
  }

  /// Any values in place of those that a turn can change, or in place of all of them. A value that
  /// changes its form, such as an optional, gets a path for each form.
  func forget(
    _ given: Values, _ definition: Definition, _ changed: Set<String>?, _ unbounded: Set<String>,
    _ forms: [String: [UnfoldedValue]], _ path: UnfoldedPath, known: [String: UnfoldedValue] = [:]
  ) throws -> [(Values, UnfoldedPath)] {
    func forgetAll(
      _ parts: [(place: String, value: UnfoldedValue)], _ isGone: Bool, _ path: UnfoldedPath
    ) throws -> [([UnfoldedValue], UnfoldedPath)] {
      var known: [([UnfoldedValue], UnfoldedPath)] = [([], path)]
      for part in parts {
        known = try known.flatMap { items, path in
          try forget(part.value, part.place, isGone, path).map { (items + [$0], $1) }
        }
        guard known.count <= 4096 else {
          throw SilError(description: "the values in a loop have too many forms for a proof")
        }
      }
      return known
    }
    func forget(
      _ value: UnfoldedValue, _ place: String, _ isGone: Bool, _ path: UnfoldedPath
    ) throws -> [Outcome] {
      if let value = known[place] { return [(value, path)] }
      let isGone = isGone || changed?.contains(place) != false
      let others = forms[place] ?? []
      return try ([value] + others).flatMap { value -> [Outcome] in
        // The form stays, so its tag does too.
        let isGone = isGone || !others.isEmpty
        switch value {
        case .record(let fields):
          let parts = fields.map { ("\(place).\($0.name)", $0.value) }
          let hasTag = Self.tag(value) != nil
          let rest = hasTag ? Array(parts.dropFirst()) : parts
          return try forgetAll(rest, isGone, path).map { items, path in
            let all = hasTag ? [fields[0].value] + items : items
            return (.record(zip(fields, all).map { ($0.name, $1) }), path)
          }
        case .tuple(let parts):
          let named = parts.enumerated().map { ("\(place).\($0.offset)", $0.element) }
          return try forgetAll(named, isGone, path).map { (.tuple($0), $1) }
        case .missing: return [(.missing, path)]
        case .map(let map): return [(isGone ? .map(try forgetMap(map)) : value, path)]
        case .bool, .truth, .atom:
          guard isGone else { return [(value, path)] }
          let name = fresh("any")
          var path = path
          if case .atom(_, let isInteger) = value {
            let isNumber = isInteger && !unbounded.contains(place)
            path.steps.append(.any(name, set: isNumber ? "Int" : nil))
            return [(.atom(name, isInteger: isNumber), path)]
          }
          path.steps.append(.any(name, set: "BOOLEAN"))
          return [(.truth(name, isNegated: false), path)]
        case .array(let array):
          return [try forgetArray(array, place, isGone, changed, path, known)]
        }
      }
    }
    let names = definition.params.map(\.name).filter {
      given[$0] != nil && objects[definition.name]?.contains($0) != true
    }
    let parts = names.compactMap { name in given[name].map { (name, $0) } }
    return try forgetAll(parts, false, path).map { items, path in
      (given.merging(zip(names, items)) { $1 }, path)
    }
  }

  /// The same stretch of the same base when a turn only moves its ends, or any array.
  private func forgetArray(
    _ array: UnfoldedArray, _ place: String, _ isGone: Bool, _ changed: Set<String>?,
    _ path: UnfoldedPath, _ known: [String: UnfoldedValue]
  ) throws -> Outcome {
    let isStartGone = isGone || changed?.contains("\(place).start") != false
    let isEndGone = isGone || changed?.contains("\(place).end") != false
    guard isStartGone || isEndGone else { return (.array(array), path) }
    var path = path
    var made = array
    if let end = known["\(place).end"] {
      made.end = end
    } else if isEndGone {
      let end = fresh("any")
      path.steps.append(.any(end, set: "Int"))
      made.end = .atom(end, isInteger: true)
    }
    if isGone {
      made = UnfoldedArray(
        base: addBase(try forgetBase(array)), start: zero(), end: made.end)
    } else if let start = known["\(place).start"] {
      made.start = start
    } else if isStartGone {
      let start = fresh("any")
      path.steps.append(.any(start, set: "Int"))
      made.start = .atom(start, isInteger: true)
      let isLater = try combine("<=", [array.start, made.start]) ?? .bool(false)
      path.steps.append(.assume(try text(isLater)))
    }
    let isOrdered = try combine("<=", [made.start, made.end]) ?? .bool(false)
    path.steps.append(.assume(try text(isOrdered)))
    return (.array(made), path)
  }

  /// A base whose elements can be anything that the elements of the array can be.
  private func forgetBase(_ array: UnfoldedArray) throws -> UnfoldedBase {
    switch bases[array.base] {
    case .joined(let left, let right):
      let base = try forgetBase(left)
      if case .empty = base { return try forgetBase(right) }
      return base
    case .empty: return array.writes.first.map { .like($0.value) } ?? .empty
    case .filtered(let source, _, _): return try forgetBase(source)
    case .built(let builder, _): return .like(builder.sample)
    case .mapped:
      throw SilError(description: "the result of map can't be changed in a loop yet")
    case let base: return base
    }
  }

  /// Any value of the same form, for the elements of an array of which only some are known.
  func forgetValue(_ value: UnfoldedValue, _ path: UnfoldedPath) throws -> [Outcome] {
    var path = path
    switch value {
    case .record(let fields):
      guard Self.tag(value) == nil, fields.first?.name != "t" else {
        throw SilError(
          description:
            "an array of enums or optionals that starts empty can't be followed in a loop yet")
      }
      var known: [([UnfoldedValue], UnfoldedPath)] = [([], path)]
      for field in fields {
        known = try known.flatMap { items, path in
          try forgetValue(field.value, path).map { (items + [$0], $1) }
        }
      }
      return known.map { items, path in
        (.record(zip(fields, items).map { ($0.name, $1) }), path)
      }
    case .atom(_, let isInteger):
      let name = fresh("any")
      path.steps.append(.any(name, set: isInteger ? "Int" : nil))
      return [(.atom(name, isInteger: isInteger), path)]
    case .bool, .truth:
      let name = fresh("any")
      path.steps.append(.any(name, set: "BOOLEAN"))
      return [(.truth(name, isNegated: false), path)]
    case .missing: return [(.missing, path)]
    case .map(let map): return [(.map(try forgetMap(map)), path)]
    case .tuple, .array: throw refuseArray()
    }
  }

  /// The tag that an enum or optional is known to have. It is the first field.
  private static func tag(_ value: UnfoldedValue) -> String? {
    guard case .record(let fields) = value, let first = fields.first, first.name == "t",
      case .atom(let text, false) = first.value, text.hasPrefix("\"")
    else { return nil }
    return text
  }

  private static func hasSameForm(_ left: UnfoldedValue, _ right: UnfoldedValue) -> Bool {
    guard case .record(let fields) = left, case .record(let others) = right else { return true }
    return tag(left) == tag(right) && fields.map(\.name) == others.map(\.name)
  }

  /// Notes the parts that differ at the end of a turn, and the numbers that may not be integers.
  func compareTurn(
    _ place: String, _ before: UnfoldedValue, _ after: UnfoldedValue,
    _ changed: inout Set<String>, _ unbounded: inout Set<String>,
    _ forms: inout [String: [UnfoldedValue]]
  ) throws {
    let differs = SilError(
      description: "a loop changes the form of a value, which proofs can't follow yet")
    switch (before, after) {
    case (.record, .record) where !Self.hasSameForm(before, after):
      guard case .record(let fields) = before, fields.first?.name == "t" else { throw differs }
      changed.insert(place)
      if let known = forms[place]?.first(where: { Self.hasSameForm($0, after) }) {
        try compareTurn(place, known, after, &changed, &unbounded, &forms)
      } else {
        forms[place, default: []].append(after)
      }
    case (.record(let fields), .record(let others)):
      for field in fields {
        guard let other = others.first(where: { $0.name == field.name }) else { throw differs }
        try compareTurn(
          "\(place).\(field.name)", field.value, other.value, &changed, &unbounded, &forms)
      }
    case (.tuple(let parts), .tuple(let others)) where parts.count == others.count:
      for (index, pair) in zip(parts, others).enumerated() {
        try compareTurn("\(place).\(index)", pair.0, pair.1, &changed, &unbounded, &forms)
      }
    case (.atom(let text, let isInteger), .atom(let other, let isOtherInteger)):
      if text != other { changed.insert(place) }
      if isInteger, !isOtherInteger { unbounded.insert(place) }
    case (.truth(let text, let isNegated), .truth(let other, let isOtherNegated)):
      if text != other || isNegated != isOtherNegated { changed.insert(place) }
    case (.truth, .bool): changed.insert(place)
    case (.missing, .missing): return
    case (.map(let map), .map(let other)):
      if try !isSameMap(map, other) { changed.insert(place) }
    case (.array(let array), .array(let other)):
      var ends = other
      (ends.start, ends.end) = (array.start, array.end)
      if try isSameArray(array, ends) {
        for (end, before, after) in [
          ("start", array.start, other.start), ("end", array.end, other.end),
        ] {
          if case .bool(true) = try compare(before, after) { continue }
          changed.insert("\(place).\(end)")
        }
        return
      }
      changed.insert(place)
      if case .empty = try forgetBase(array) { addArrayForm(after, at: place, &forms) }
    case (.tuple, .array):
      // A literal has a fixed size, so any array becomes a form of its own.
      changed.insert(place)
      addArrayForm(after, at: place, &forms)
    case (.array, .tuple): changed.insert(place)
    case (.tuple, .tuple):
      changed.insert(place)
      addArrayForm(.array(try makeArray(after)), at: place, &forms)
    default: throw differs
    }
  }

  private func addArrayForm(
    _ value: UnfoldedValue, at place: String, _ forms: inout [String: [UnfoldedValue]]
  ) {
    let isKnown = forms[place]?.contains {
      if case .array = $0 { return true } else { return false }
    }
    if isKnown != true { forms[place, default: []].append(value) }
  }

  // MARK: Examples

  /// Whether some of a few small values make the formula true.
  /// `isPossible` also accepts values for which it can't tell, such as those after a loop.
  func findExample(_ formula: Expression, isPossible: Bool = false) throws -> Bool {
    guard formula.kind == .forall, let body = formula.body else {
      return try isTrue(formula, [:], isPossible)
    }
    (usedNames, members, texts) = ([], [:], [:])
    var bounds: [String] = []
    let starts = try makeStart(formula, UnfoldedPath(), &bounds)
    var choices = bounds.map { bound -> (name: String, values: [UnfoldedValue]) in
      let parts = bound.components(separatedBy: " \\in ")
      if parts[1] == "BOOLEAN" { return (parts[0], [.bool(true), .bool(false)]) }
      if parts[1] == "Int" {
        return (
          parts[0],
          [0, 1, 2, -1, 3, 10, 100, 1000].map { .atom(silInteger($0), isInteger: true) }
        )
      }
      if parts[1] == "STRING" {
        return (parts[0], ["", "a", "b"].map { .atom("\"\($0)\"", isInteger: false) })
      }
      let tags = parts[1].dropFirst().dropLast().components(separatedBy: ", ")
      return (parts[0], tags.map { .atom($0, isInteger: false) })
    }
    func fill(_ value: UnfoldedValue, _ chosen: Values) -> UnfoldedValue {
      switch value {
      case .atom(let text, _): return chosen[text] ?? value
      case .truth(let text, _): return chosen[text] ?? value
      case .record(let fields):
        return .record(fields.map { ($0.name, fill($0.value, chosen)) })
      case .tuple(let parts): return .tuple(parts.map { fill($0, chosen) })
      case .array(let array):
        guard let size = chosen["array sizes"].flatMap(self.number), size > 0,
          case .any(_, let set) = bases[array.base], let sample = makeSample(of: set)
        else { return .tuple([]) }
        return .tuple(Array(repeating: sample, count: size))
      case .map(let map): return .map(makeMap(.empty, isSet: map.isSet))
      default: return value
      }
    }
    if starts.contains(where: { $0.0.values.contains(where: containsArray) }) {
      choices.insert(("array sizes", [integer(0), integer(1), integer(2)]), at: 0)
    }
    for number in 0..<20_000 {
      var rest = number
      var chosen: Values = [:]
      for choice in choices {
        chosen[choice.name] = choice.values[rest % choice.values.count]
        rest /= choice.values.count
      }
      if rest > 0 { return false }
      for (values, _) in starts {
        if try isTrue(body, values.mapValues { fill($0, chosen) }, isPossible) { return true }
      }
    }
    return false
  }

  /// One value of a set, for the elements of an example.
  private func makeSample(of set: Expression) -> UnfoldedValue? {
    switch set.kind {
    case .identifier: return set.name == "Int" ? integer(1) : .bool(true)
    case .recordSet:
      let fields = set.fields.compactMap { field in
        makeSample(of: field.value).map { (name: field.name, value: $0) }
      }
      return fields.count == set.fields.count ? .record(fields) : nil
    case .setEnumeration:
      guard let first = set.elements.first else { return nil }
      if first.kind == .number { return zero() }
      let tag = first.kind == .string ? first.stringValue : first.fields.first?.value.stringValue
      guard let tag else { return nil }
      let value = UnfoldedValue.atom(printerFormatString(tag), isInteger: false)
      return first.kind == .string ? value : .record([("t", value)])
    case .apply where set.operatorName == "Either": return set.args.last.flatMap(makeSample)
    case .apply where set.operatorName == "Array": return .tuple([])
    case .apply where ["SetOf", "MapOf"].contains(set.operatorName ?? ""):
      return .map(makeMap(.empty, isSet: set.operatorName == "SetOf"))
    case .apply where set.operatorName == "Tuple":
      let parts = set.args.compactMap(makeSample)
      return parts.count == set.args.count ? .tuple(parts) : nil
    default: return nil
    }
  }

  private func isTrue(
    _ formula: Expression, _ values: Values, _ isPossible: Bool
  ) throws -> Bool {
    splits = 0
    let outcomes = try evaluate(formula, values, UnfoldedPath())
    if isPossible {
      return outcomes.contains {
        if case .bool(false) = $0.value { return false } else { return true }
      }
    }
    guard outcomes.count == 1, case .bool(true) = outcomes[0].value else { return false }
    return true
  }

  // MARK: Values

  func text(_ value: UnfoldedValue) throws -> String {
    switch value {
    case .bool(let isTrue): return isTrue ? "TRUE" : "FALSE"
    case .truth(let text, let isNegated): return isNegated ? "~(\(text))" : "(\(text))"
    case .atom(let text, _): return text
    default: throw SilError(description: "a proof can't follow a record used as a number")
    }
  }

  func number(_ value: UnfoldedValue) -> Int? {
    guard case .atom(let text, true) = value else { return nil }
    return Int(text.filter { $0 != "(" && $0 != ")" && $0 != " " })
  }

  func combine(_ name: String, _ items: [UnfoldedValue]) throws -> UnfoldedValue? {
    if name == "~", items.count == 1 { return negate(items[0]) }
    if name == "-" || name == "-.", items.count == 1, case .atom(let text, let isInteger) = items[0]
    {
      if isInteger { return addTerms("0", text, -1) }
      return .atom("(-\(text))", isInteger: isInteger)
    }
    guard items.count == 2 else { return nil }
    if name == "=" { return try compare(items[0], items[1]) }
    if name == "#" { return negate(try compare(items[0], items[1])) }
    guard case .atom(let left, let isLeftInteger) = items[0],
      case .atom(let right, let isRightInteger) = items[1]
    else { return nil }
    let isInteger = isLeftInteger && isRightInteger
    if isInteger, name == "+" || name == "-" { return addTerms(left, right, name == "+" ? 1 : -1) }
    if let a = number(items[0]), let b = number(items[1]), name == "*" {
      let made = a.multipliedReportingOverflow(by: b)
      if !made.overflow, made.partialValue.magnitude < 1 << 53 {
        return .atom(silInteger(made.partialValue), isInteger: true)
      }
    }
    switch name {
    case "+", "-", "*": return .atom("(\(left) \(name) \(right))", isInteger: isInteger)
    case "%", "\\div":
      let isPositive = number(items[1]).map { $0 > 0 } ?? false
      if isPositive, let a = number(items[0]), let b = number(items[1]) {
        // TLA+ rounds down.
        let rest = (a % b + b) % b
        return .atom(silInteger(name == "%" ? rest : (a - rest) / b), isInteger: true)
      }
      let text = "(\(left) \(name) \(right))"
      if name == "\\div", isInteger, isPositive { quotients[text] = (left, right) }
      return .atom(text, isInteger: isInteger && isPositive)
    case "^": return .atom("(\(left) \(name) \(right))", isInteger: false)
    case "<", "<=", ">", ">=":
      if isPlain(items[0]), let sign = Self.limitSign(right) {
        return .bool(name.hasPrefix("<") == (sign > 0))
      }
      if isPlain(items[1]), let sign = Self.limitSign(left) {
        return .bool(name.hasPrefix("<") == (sign < 0))
      }
      guard isInteger, let difference = number(addTerms(left, right, -1)) else {
        return .truth("\(left) \(name) \(right)", isNegated: false)
      }
      let isTrue =
        name == "<"
        ? difference < 0
        : name == "<=" ? difference <= 0 : name == ">" ? difference > 0 : difference >= 0
      return .bool(isTrue)
    default: return nil
    }
  }

  /// Whether a number is written out and far from the limits of `Int`.
  private func isPlain(_ value: UnfoldedValue) -> Bool {
    number(value).map { $0.magnitude < 1 << 53 } ?? false
  }

  /// Whether the text is the upper or the lower limit of `Int`.
  private static func limitSign(_ text: String) -> Int? {
    switch text.filter({ !"() ".contains($0) }) {
    case "4294967296*2147483648": return 1
    case "0-4294967296*2147483648", "-4294967296*2147483648", "-2147483648*4294967296": return -1
    default: return nil
    }
  }

  private func readTerms(_ text: String) -> (constant: Int, terms: [(text: String, count: Int)]) {
    if let known = sums[text] { return known }
    if let value = number(.atom(text, isInteger: true)), value.magnitude < 1 << 53 {
      return (value, [])
    }
    return (0, [(text, 1)])
  }

  /// A sum or difference with its equal terms put together, so that `(i + 1) - 1` is `i`.
  private func addTerms(_ left: String, _ right: String, _ sign: Int) -> UnfoldedValue {
    var made = readTerms(left)
    let other = readTerms(right)
    let (constant, isTooLarge) = made.constant.addingReportingOverflow(sign * other.constant)
    guard !isTooLarge, constant.magnitude < 1 << 53 else {
      return .atom("(\(left) \(sign > 0 ? "+" : "-") \(right))", isInteger: true)
    }
    made.constant = constant
    for term in other.terms {
      if let index = made.terms.firstIndex(where: { $0.text == term.text }) {
        made.terms[index].count += sign * term.count
      } else {
        made.terms.append((term.text, sign * term.count))
      }
    }
    made.terms.removeAll { $0.count == 0 }
    // A term that is added goes first, because a leading minus needs parentheses.
    if let first = made.terms.firstIndex(where: { $0.count > 0 }), first > 0 {
      made.terms.insert(made.terms.remove(at: first), at: 0)
    }
    if made.terms.isEmpty { return .atom(silInteger(made.constant), isInteger: true) }
    if made.terms.count == 1, made.terms[0].count == 1, made.constant == 0 {
      return .atom(made.terms[0].text, isInteger: true)
    }
    var text = ""
    for term in made.terms {
      let size = term.count.magnitude == 1 ? term.text : "\(term.count.magnitude) * \(term.text)"
      if text.isEmpty {
        text = term.count < 0 ? "0 - \(size)" : size
      } else {
        text = "(\(text)) \(term.count < 0 ? "-" : "+") \(size)"
      }
    }
    if made.constant != 0 {
      text = "(\(text)) \(made.constant < 0 ? "-" : "+") \(silInteger(abs(made.constant)))"
    }
    text = "(\(text.replacing(#/\(([a-zA-Z_0-9]+)\)/#) { "\($0.1)" }))"
    sums[text] = made
    return .atom(text, isInteger: true)
  }

  func negate(_ value: UnfoldedValue) -> UnfoldedValue? {
    switch value {
    case .bool(let isTrue): return .bool(!isTrue)
    case .truth(let text, let isNegated): return .truth(text, isNegated: !isNegated)
    default: return nil
    }
  }

  func compare(_ left: UnfoldedValue, _ right: UnfoldedValue) throws -> UnfoldedValue {
    switch (left, right) {
    case (.bool(let isTrue), .bool(let isOtherTrue)): return .bool(isTrue == isOtherTrue)
    case (.truth(let text, let isNegated), .bool(let isTrue)),
      (.bool(let isTrue), .truth(let text, let isNegated)):
      return .truth(text, isNegated: isNegated == isTrue)
    case (.truth(let text, let isNegated), .truth(let other, let isOtherNegated)):
      if text == other { return .bool(isNegated == isOtherNegated) }
      return .truth("(\(text)) <=> (\(other))", isNegated: isNegated != isOtherNegated)
    case (.atom(let text, let isInteger), .atom(let other, let isOtherInteger)):
      if text == other { return .bool(true) }
      let areNumbers = number(left) != nil && number(right) != nil
      let areStrings =
        !isInteger && !isOtherInteger && text.hasPrefix("\"") && other.hasPrefix("\"")
      if areNumbers || areStrings { return .bool(areNumbers && number(left) == number(right)) }
      if members[text]?.contains(other) == false && other.hasPrefix("\"")
        || members[other]?.contains(text) == false && text.hasPrefix("\"")
      {
        return .bool(false)
      }
      if (isPlain(left) && Self.limitSign(other) != nil)
        || (isPlain(right) && Self.limitSign(text) != nil)
      {
        return .bool(false)
      }
      if isInteger, isOtherInteger, let difference = number(addTerms(text, other, -1)) {
        return .bool(difference == 0)
      }
      return .truth("\(text) = \(other)", isNegated: false)
    case (.tuple(let parts), .tuple(let others)) where parts.count == others.count:
      return try join(try zip(parts, others).map(compare), isAnd: true)
    case (.record(let fields), .record(let others)):
      guard Set(fields.map(\.name)) == Set(others.map(\.name)) else { return .bool(false) }
      return try join(
        try fields.map { field in
          guard let other = others.first(where: { $0.name == field.name }) else {
            return .bool(false)
          }
          return try compare(field.value, other.value)
        }, isAnd: true)
    default: throw SilError(description: "a proof can't compare values of different kinds")
    }
  }

  func join(_ items: [UnfoldedValue], isAnd: Bool) throws -> UnfoldedValue {
    var parts: [String] = []
    var single: UnfoldedValue?
    for item in items {
      if case .bool(let isTrue) = item {
        if isTrue == isAnd { continue }
        return .bool(isTrue)
      }
      guard case .truth = item else {
        throw SilError(description: "a proof can't follow a condition that isn't a formula")
      }
      single = item
      parts.append(try text(item))
    }
    guard let single else { return .bool(isAnd) }
    if parts.count == 1 { return single }
    return .truth(parts.joined(separator: isAnd ? " /\\ " : " \\/ "), isNegated: false)
  }
}
